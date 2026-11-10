#!/usr/bin/env nextflow

include { validateParameters; paramsSummaryLog; samplesheetToList } from 'plugin/nf-schema'

include { PREPARE_VASTDB }        from './subworkflows/local/prepare_vastdb'
include { READ_QC }               from './subworkflows/local/read_qc'
include { ALIGN_READS }           from './subworkflows/local/align_reads'
include { MERGE_SAMPLES }         from './subworkflows/local/merge_samples'
include { QUANTIFY_SPLICING }     from './subworkflows/local/quantify_splicing'
include { DIFFERENTIAL_SPLICING } from './subworkflows/local/differential_splicing'
include { MULTIQC }               from './modules/nf-core/multiqc/main'


// Params consumed only by config (tool *_args, quantify_expression) are declared in
// nextflow.config, because conf/modules.config closures cannot see script params.
// 'outdir' and 'publish_dir_mode' are in both: config options depend on them.
params {
    // Input / output
    input: Path = 'samplesheet.csv'
    outdir: String = 'results'
    publish_dir_mode: String = 'copy'

    // Reference (VASTDB)
    genome: String = 'hg38'         // vast-tools species/assembly key (-sp)
    vastdb: Path? = null            // optional local VASTDB directory (takes priority over vastdb_url)
    vastdb_url: String? = 'https://vastdb.crg.eu/libs/vastdb.hs2.23.06.20.tar.gz'

    // Read QC
    skip_qc: Boolean = false        // skip FastQC entirely
    skip_trimming: Boolean = false  // skip Trim Galore! (align raw reads)
    save_trimmed: Boolean = false   // publish Trim Galore! trimmed FASTQs to <outdir>/trimgalore/fastq

    // Sample merging
    merge_samples: Boolean = true   // pool samples by samplesheet 'merge_group' with vast-tools merge

    // Comparisons: CSV with contrast,control,comparison_name (condition labels from
    // the samplesheet). Drives vast-tools compare and diff; skipped when null.
    contrasts: Path? = 'contrasts.csv'
}


workflow {
    main:
    // ----------------------------
    // Parameter setup
    // ----------------------------
    validateParameters()
    log.info(paramsSummaryLog(workflow))

    // One item per samplesheet row:
    // [ meta(id, condition, merge_group, single_end), [fastq_1, (fastq_2)] ]
    ch_samples = channel
        .fromList(samplesheetToList(params.input, "${projectDir}/assets/schema_input.json"))
        .map { meta, fastq_1, fastq_2 ->
            def reads = fastq_2 ? [fastq_1, fastq_2] : [fastq_1]
            tuple(meta + [single_end: !fastq_2], reads)
        }

    // ----------------------------
    // Pipeline run
    // ----------------------------
    /*
    Resolve VASTDB once (local dir or downloaded tarball) into a value channel so
    every alignment task reuses the same reference.
    */
    PREPARE_VASTDB(params.genome, params.vastdb, params.vastdb_url)

    /*
    Read QC: FastQC on the raw reads and Trim Galore! adapter/quality trimming.
    Emits the (optionally trimmed) reads that all downstream splicing steps consume,
    plus the FastQC/Trim Galore! reports for MultiQC.
    */
    READ_QC(ch_samples, params.skip_qc, params.skip_trimming)

    /*
    Align each sample with 'vast-tools align' and score splicing events. Fans out
    one task per sample over the QC'd reads.
    */
    ALIGN_READS(READ_QC.out.reads, PREPARE_VASTDB.out.vastdb, params.genome)

    /*
    Optionally pool samples (e.g. sequencing lanes / technical replicates / biological groups) that
    share a 'merge_group' in the samplesheet with 'vast-tools merge'.
    With --merge_samples false, per-sample results pass through unchanged.
    */
    MERGE_SAMPLES(ALIGN_READS.out.to_combine, PREPARE_VASTDB.out.vastdb, params.genome, params.merge_samples)

    /*
    Merge per-sample (or per-merge-group) results into a single inclusion table
    with 'vast-tools combine'.
    */
    QUANTIFY_SPLICING(MERGE_SAMPLES.out.to_combine, PREPARE_VASTDB.out.vastdb, params.genome)

    /*
    Per-contrast comparisons with 'vast-tools compare' and 'vast-tools diff'.
    Each contrasts.csv row selects the samples whose samplesheet 'condition' equals
    'control' (group A) and 'contrast' (group B); results go to
    compare/<comparison_name>/ and diff/<comparison_name>/. When merging is on,
    the merged groups (not the individual subsamples) are compared.
    */
    ch_compare = channel.empty()
    if (params.contrasts) {
        ch_contrasts = channel
            .fromList(samplesheetToList(params.contrasts, "${projectDir}/assets/schema_contrasts.json"))
            .map { contrast, control, comparison_name ->
                if (contrast == control) {
                    error("Contrast '${comparison_name}': contrast and control are both '${contrast}'.")
                }
                [id: comparison_name, contrast: contrast, control: control]
            }

        DIFFERENTIAL_SPLICING(
            QUANTIFY_SPLICING.out.inclusion_table,
            MERGE_SAMPLES.out.to_combine,
            ch_contrasts,
            PREPARE_VASTDB.out.vastdb,
            params.genome,
        )
        ch_compare = DIFFERENTIAL_SPLICING.out.results
    }
    else {
        log.info("No --contrasts file given: skipping vast-tools compare and diff.")
    }

    /*
    Aggregate all FastQC / Trim Galore! reports into one MultiQC report.
    nf-core MULTIQC input: [ meta, files, config, logo, replace_names, sample_names ]
    */
    ch_multiqc_input = READ_QC.out.multiqc_files
        .collect()
        .map { files -> tuple([id: 'multiqc'], files, [], [], [], []) }
    MULTIQC(ch_multiqc_input)

    // ----------------------------
    // Software versions
    // ----------------------------
    ch_versions = channel.topic('versions')
        .map { process, tool, version ->
            [process[process.lastIndexOf(':') + 1..-1], "  ${tool}: ${version}"]
        }
        .groupTuple(by: 0)
        .map { process, tool_versions ->
            "${process}:\n${tool_versions.unique().sort().join('\n')}"
        }
        .collectFile(name: 'software_versions.yml', sort: true, newLine: true)

    publish:
    reference       = PREPARE_VASTDB.out.downloaded
    fastqc          = READ_QC.out.fastqc
    trimgalore      = READ_QC.out.trim_log
    trimmed_reads   = params.save_trimmed ? READ_QC.out.trimmed_reads : channel.empty()
    vast_align      = ALIGN_READS.out.to_combine
    vast_merge      = MERGE_SAMPLES.out.merged
    inclusion_table = QUANTIFY_SPLICING.out.inclusion_table
    expression      = QUANTIFY_SPLICING.out.expression
    compare         = ch_compare
    multiqc         = MULTIQC.out.report.mix(MULTIQC.out.data)
    versions        = ch_versions
}


// Published layout under outputDir (= --outdir). Files keep their path relative
// to the task directory, e.g. align/<sample>/to_combine/*, compare/<comparison>/*.
output {
    reference {
        path 'reference'   // -> reference/VASTDB/<species>/ ; reuse with --vastdb <outdir>/reference/VASTDB
    }
    fastqc {
        path 'fastqc'
    }
    trimgalore {
        path 'trimgalore'
    }
    trimmed_reads {
        path 'trimgalore/fastq'
    }
    vast_align {
        path 'align'
    }
    vast_merge {
        path 'merge'
    }
    inclusion_table {
        path 'combine'
    }
    expression {
        path 'combine'
    }
    compare {
        path 'compare'
    }
    multiqc {
        path 'multiqc'
    }
    versions {
        path 'pipeline_info'
    }
}
