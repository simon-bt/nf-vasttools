include { FASTQC }     from '../../modules/nf-core/fastqc/main'
include { TRIMGALORE } from '../../modules/nf-core/trimgalore/main'

workflow READ_QC {
    take:
    ch_reads       // [ meta, reads ]
    skip_qc        // bool: skip FastQC
    skip_trimming  // bool: skip Trim Galore! (pass raw reads through)

    main:
    ch_fastqc     = channel.empty()
    ch_fastqc_zip = channel.empty()
    ch_trim_log   = channel.empty()
    ch_trimmed    = channel.empty()

    // --- FastQC on the raw reads ---
    if (!skip_qc) {
        FASTQC(ch_reads)
        ch_fastqc     = FASTQC.out.html.join(FASTQC.out.zip)   // [ meta, html(s), zip(s) ]
        ch_fastqc_zip = FASTQC.out.zip                          // [ meta, zip(s) ]
    }

    // --- Adapter/quality trimming; trimmed reads are what downstream steps use ---
    if (!skip_trimming) {
        TRIMGALORE(ch_reads)
        ch_qc_reads = TRIMGALORE.out.reads
        ch_trimmed  = TRIMGALORE.out.reads
        ch_trim_log = TRIMGALORE.out.log
    }
    else {
        ch_qc_reads = ch_reads
    }

    // Report files only (no meta) for MultiQC: FastQC zips + Trim Galore! reports.
    // Each item may hold one file (single-end) or a list (paired-end).
    ch_multiqc_files = ch_fastqc_zip
        .mix(ch_trim_log)
        .flatMap { _meta, f -> (f instanceof List) ? f : [f] }

    emit:
    reads         = ch_qc_reads       // [ meta, reads ] (trimmed, or raw if skip_trimming)
    trimmed_reads = ch_trimmed        // [ meta, trimmed reads ] (empty if skip_trimming)
    fastqc        = ch_fastqc         // [ meta, html(s), zip(s) ]
    trim_log      = ch_trim_log       // [ meta, trimming report(s) ]
    multiqc_files = ch_multiqc_files  // report files for MultiQC
}