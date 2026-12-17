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

    // Batch processing (two-stage runs for large cohorts):
    //   stage 1: run once per samplesheet batch with --align_only, all into the same --outdir
    //   stage 2: run once on the full samplesheet with --aligned_dir <outdir>/align
    align_only: Boolean = false     // stage 1: stop after vast-tools align (no merge/combine/compare/diff)
    aligned_dir: String? = null     // stage 2: reuse published align/<id>/ results instead of QC + aligning
}


workflow {
    main:
    // ----------------------------
    // Parameter setup
    // ----------------------------
    validateParameters()
    log.info(paramsSummaryLog(workflow))

    if (params.align_only && params.aligned_dir) {
        error("--align_only (stage 1) and --aligned_dir (stage 2) are mutually exclusive: use one per run.")
    }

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

    // Per-stage outputs; each stays empty when its stage is skipped (batch mode).
    ch_fastqc        = channel.empty()
    ch_trim_log      = channel.empty()
    ch_trimmed_reads = channel.empty()
    ch_multiqc_files = channel.empty()
    ch_aligned       = channel.empty()

    if (params.aligned_dir) {
        /*
        Batch stage 2: skip read QC and alignment and pick up the vast-tools align
        results published by the stage 1 (--align_only) batch runs, i.e.
        <aligned_dir>/<sample>/to_combine/* and <aligned_dir>/<sample>/expr_out/*.cRPKM.
        The samplesheet is the full cohort (the union of all batches); sample names
        must match the stage 1 runs. FASTQs are validated but not staged.
        Emits the same [ meta, to_combine_files, cRPKM_files ] shape as ALIGN_READS.
        */
        ch_aligned = ch_samples.map { meta, _reads ->
            def dir = "${params.aligned_dir}/${meta.id}"
            def to_combine = files("${dir}/to_combine/*")
            if (!to_combine) {
                error("Sample '${meta.id}': no vast-tools align results in ${dir}/to_combine/. Was it aligned in a stage 1 (--align_only) run?")
            }
            tuple(meta, to_combine, files("${dir}/expr_out/*.cRPKM"))
        }
    }
    else {
        /*
        Read QC: FastQC on the raw reads and Trim Galore! adapter/quality trimming.
        Emits the (optionally trimmed) reads that all downstream splicing steps consume,
        plus the FastQC/Trim Galore! reports for MultiQC.
        */
        READ_QC(ch_samples, params.skip_qc, params.skip_trimming)
        ch_fastqc        = READ_QC.out.fastqc
        ch_trim_log      = READ_QC.out.trim_log
        ch_trimmed_reads = READ_QC.out.trimmed_reads
        ch_multiqc_files = READ_QC.out.multiqc_files

        /*
        Align each sample with 'vast-tools align' and score splicing events. Fans out
        one task per sample over the QC'd reads. This is the last step of a batch
        stage 1 (--align_only) run.
        */
        ALIGN_READS(READ_QC.out.reads, PREPARE_VASTDB.out.vastdb, params.genome)
        ch_aligned = ALIGN_READS.out.to_combine
    }

    // Downstream outputs; stay empty in a batch stage 1 (--align_only) run.
    ch_merged          = channel.empty()
    ch_inclusion_table = channel.empty()
    ch_expression      = channel.empty()
    ch_compare         = channel.empty()

    if (!params.align_only) {
        /*
        Optionally pool samples (e.g. sequencing lanes / technical replicates / biological groups) that
        share a 'merge_group' in the samplesheet with 'vast-tools merge'.
        With --merge_samples false, per-sample results pass through unchanged.
        */
        MERGE_SAMPLES(ch_aligned, PREPARE_VASTDB.out.vastdb, params.genome, params.merge_samples)
        ch_merged = MERGE_SAMPLES.out.merged

        /*
        Merge per-sample (or per-merge-group) results into a single inclusion table
        with 'vast-tools combine'.
        */
        QUANTIFY_SPLICING(MERGE_SAMPLES.out.to_combine, PREPARE_VASTDB.out.vastdb, params.genome)
        ch_inclusion_table = QUANTIFY_SPLICING.out.inclusion_table
        ch_expression      = QUANTIFY_SPLICING.out.expression

        /*
        Per-contrast comparisons with 'vast-tools compare' and 'vast-tools diff'.
        Each contrasts.csv row selects the samples whose samplesheet 'condition' equals
        'control' (group A) and 'contrast' (group B); results go to
        compare/<comparison_name>/ and diff/<comparison_name>/. When merging is on,
        the merged groups (not the individual subsamples) are compared.
        */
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
    }
    else {
        log.info("--align_only: stopping after vast-tools align. Run stage 2 with --aligned_dir ${params.outdir}/align.")
    }

    /*
    Aggregate all FastQC / Trim Galore! reports into one MultiQC report.
    Nothing to aggregate in a batch stage 2 (--aligned_dir) run, so MultiQC is skipped.
    nf-core MULTIQC input: [ meta, files, config, logo, replace_names, sample_names ]
    */
    ch_multiqc_input = ch_multiqc_files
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
    fastqc          = ch_fastqc
    trimgalore      = ch_trim_log
    trimmed_reads   = params.save_trimmed ? ch_trimmed_reads : channel.empty()
    vast_align      = params.aligned_dir ? channel.empty() : ch_aligned   // stage 2: already published, don't republish
    vast_merge      = ch_merged
    inclusion_table = ch_inclusion_table
    expression      = ch_expression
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
