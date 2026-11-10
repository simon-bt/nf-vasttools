include { VASTTOOLS_ALIGN } from '../../modules/local/vasttools/align/main'

workflow ALIGN_READS {
    take:
    ch_reads    // [ meta, reads ]
    ch_vastdb   // value channel: VASTDB directory
    genome      // vast-tools species/assembly key

    main:
    VASTTOOLS_ALIGN(ch_reads, ch_vastdb, genome)

    emit:
    // [ meta, to_combine_files, cRPKM_files ] per sample
    to_combine = VASTTOOLS_ALIGN.out.to_combine
}
