include { VASTTOOLS_COMBINE } from '../../modules/local/vasttools/combine/main'

workflow QUANTIFY_SPLICING {
    take:
    ch_to_combine   // [ meta, to_combine_files, cRPKM_files ] per sample
    ch_vastdb       // value channel: VASTDB directory
    genome          // vast-tools species/assembly key

    main:
    // Fan-in: gather every sample's splicing files and cRPKM files into two flat
    // lists for a single 'vast-tools combine' run. toList() (unlike collect())
    // still emits when the cRPKM lists are all empty, i.e. expression is off.
    ch_combine_inputs = ch_to_combine
        .map { _meta, files, crpkms -> tuple(files, crpkms) }
        .toList()
        .map { rows ->
            tuple(
                rows.collectMany { r -> (r[0] instanceof List) ? r[0] : [r[0]] },
                rows.collectMany { r -> (r[1] instanceof List) ? r[1] : [r[1]] },
            )
        }

    VASTTOOLS_COMBINE(
        ch_combine_inputs.map { files, _crpkms -> files },
        ch_combine_inputs.map { _files, crpkms -> crpkms },
        ch_vastdb,
        genome,
    )

    emit:
    inclusion_table = VASTTOOLS_COMBINE.out.inclusion_table
    expression      = VASTTOOLS_COMBINE.out.expression
}
