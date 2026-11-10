include { FASTQC }     from '../../modules/nf-core/fastqc/main'
include { TRIMGALORE } from '../../modules/nf-core/trimgalore/main'

workflow READ_QC {
    take:
    ch_reads       // [ meta, reads ]
    skip_qc        // bool: skip FastQC
    skip_trimming  // bool: skip Trim Galore! (pass raw reads through)

    main:
    // --- FastQC on the raw reads (reports flow to the multiqc_files topic) ---
    if (!skip_qc) {
        FASTQC(ch_reads)
    }

    // --- Adapter/quality trimming; trimmed reads are what downstream steps use ---
    if (!skip_trimming) {
        TRIMGALORE(ch_reads)
        ch_qc_reads = TRIMGALORE.out.reads
    }
    else {
        ch_qc_reads = ch_reads
    }

    emit:
    reads = ch_qc_reads
}
