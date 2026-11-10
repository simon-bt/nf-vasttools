include { FASTQC }     from '../../modules/nf-core/fastqc/main'
include { TRIMGALORE } from '../../modules/nf-core/trimgalore/main'

workflow READ_QC {
    take:
    ch_reads       // [ meta, reads ]
    skip_qc        // bool: skip FastQC
    skip_trimming  // bool: skip Trim Galore! (pass raw reads through)

    main:
    ch_fastqc   = channel.empty()
    ch_trim_log = channel.empty()

    // --- FastQC on the raw reads ---
    if (!skip_qc) {
        FASTQC(ch_reads)
        ch_fastqc = FASTQC.out.html.mix(FASTQC.out.zip)
    }

    // --- Adapter/quality trimming; trimmed reads are what downstream steps use ---
    if (!skip_trimming) {
        TRIMGALORE(ch_reads)
        ch_qc_reads = TRIMGALORE.out.reads
        ch_trim_log = TRIMGALORE.out.log
    }
    else {
        ch_qc_reads = ch_reads
    }

    // Report files only (no meta) for MultiQC: FastQC zips + Trim Galore! reports
    ch_multiqc_files = ch_fastqc
        .filter { _meta, f -> f.name.endsWith('.zip') }
        .mix(ch_trim_log)
        .flatMap { _meta, f -> (f instanceof List) ? f : [f] }

    emit:
    reads         = ch_qc_reads       // [ meta, reads ]
    fastqc        = ch_fastqc         // [ meta, html|zip ]
    trim_log      = ch_trim_log       // [ meta, trimming report(s) ]
    multiqc_files = ch_multiqc_files  // report files for MultiQC
}
