#!/usr/bin/env nextflow

include { validateParameters; paramsSummaryLog; samplesheetToList } from 'plugin/nf-schema'

include { READ_QC }               from './subworkflows/local/read_qc'
include { PREPARE_VASTDB }        from './subworkflows/local/prepare_vastdb'
include { ALIGN_READS }           from './subworkflows/local/align_reads'
include { MERGE_SAMPLES }         from './subworkflows/local/merge_samples'
include { QUANTIFY_SPLICING }     from './subworkflows/local/quantify_splicing'
include { DIFFERENTIAL_SPLICING } from './subworkflows/local/differential_splicing'
include { MULTIQC }               from './modules/nf-core/multiqc/main'


workflow {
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
    and pushes FastQC/Trim Galore! reports to the 'multiqc_files' topic.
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
    if (params.contrasts) {
        ch_contrasts = channel
            .fromList(samplesheetToList(params.contrasts, "${projectDir}/assets/schema_contrasts.json"))
            .map { contrast, control, comparison_name ->
                if (contrast == control) {
                    error "Contrast '${comparison_name}': contrast and control are both '${contrast}'."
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
    }
    else {
        log.info("No --contrasts file given: skipping vast-tools compare and diff.")
    }

    /*
    Aggregate all QC reports collected on the 'multiqc_files' topic into one report.
    */
    ch_multiqc_files = channel.topic('multiqc_files').collect()
    MULTIQC(ch_multiqc_files)

    // ----------------------------
    // Software versions
    // ----------------------------
    channel.topic('versions')
        .map { process, tool, version ->
            [process[process.lastIndexOf(':') + 1..-1], "  ${tool}: ${version}"]
        }
        .groupTuple(by: 0)
        .map { process, tool_versions ->
            "${process}:\n${tool_versions.unique().sort().join('\n')}"
        }
        .collectFile(
            name: 'software_versions.yml',
            storeDir: "${params.outdir}/pipeline_info",
            sort: true,
            newLine: true,
        )
}
