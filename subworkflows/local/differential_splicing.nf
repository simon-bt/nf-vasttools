include { VASTTOOLS_COMPARE } from '../../modules/local/vasttools/compare/main'
//include { VASTTOOLS_DIFF }    from '../../modules/local/vasttools/diff/main'

workflow DIFFERENTIAL_SPLICING {
    take:
    ch_inclusion_table   // [ [id: genome], inclusion_table ]
    ch_samples           // [ meta, to_combine_files, cRPKM_files ] per (merged) sample; meta.condition drives grouping
    ch_contrasts         // [ id: comparison_name, contrast, control ] one per contrasts.csv row
    ch_vastdb            // value channel: VASTDB directory
    genome               // vast-tools species/assembly key

    main:
    // condition -> sorted sample ids, built once from the samples that went into combine.
    ch_condition_samples = ch_samples
        .map { meta, _files, _crpkms -> [meta.condition, meta.id] }
        .toList()
        .map { rows ->
            rows.groupBy { r -> r[0] }.collectEntries { condition, rs -> [condition, rs.collect { r -> r[1] }.sort()] }
        }

    // One record per contrast: [ meta, inclusion_table, control_ids, contrast_ids ]
    ch_contrast_inputs = ch_contrasts
        .combine(ch_condition_samples)
        .combine(ch_inclusion_table)
        .map { contrast, by_condition, _meta_db, table ->
            [contrast.control, contrast.contrast].each { condition ->
                if (!by_condition.containsKey(condition)) {
                    error "Contrast '${contrast.id}': no samples with condition '${condition}' (samplesheet conditions: ${by_condition.keySet().sort()})."
                }
            }
            tuple(contrast, table, by_condition[contrast.control].join(','), by_condition[contrast.contrast].join(','))
        }

    // Thresholded dPSI comparison; results land in compare/<comparison_name>/
    VASTTOOLS_COMPARE(ch_contrast_inputs, ch_vastdb, genome)

    // Bayesian differential splicing on the same groups; results land in diff/<comparison_name>/
    //VASTTOOLS_DIFF(ch_contrast_inputs, genome)

    emit:
    compare = VASTTOOLS_COMPARE.out.diffas
    results = VASTTOOLS_COMPARE.out.results
    //diff    = VASTTOOLS_DIFF.out.diff
}
