include { VASTTOOLS_MERGE } from '../../modules/local/vasttools/merge/main'

workflow MERGE_SAMPLES {
    take:
    ch_to_combine   // [ meta, to_combine_files, cRPKM_files ] per sample; meta.merge_group (optional)
    ch_vastdb       // value channel: VASTDB directory
    genome          // vast-tools species/assembly key
    merge_samples   // bool: pool samples by merge_group before combine

    main:
    if (merge_samples) {
        // Group samples by merge_group; samples without one form their own group.
        ch_groups = ch_to_combine
            .map { meta, files, crpkms -> tuple(meta.merge_group ?: meta.id, meta, files, crpkms) }
            .groupTuple(by: 0)
            .map { group, metas, file_lists, crpkm_lists ->
                def conditions = metas.collect { m -> m.condition }.unique()
                if (conditions.size() > 1) {
                    error "merge_group '${group}' mixes conditions ${conditions}; all samples in a merge group must share one condition."
                }
                def subsamples = metas.collect { m -> m.id }.sort()
                if (subsamples.size() > 1 && subsamples.contains(group)) {
                    error "merge_group '${group}' has the same name as one of its samples; vast-tools merge would overwrite that sample's files."
                }
                def files  = file_lists.collectMany { fl -> (fl instanceof List) ? fl : [fl] }
                def crpkms = crpkm_lists.collectMany { fl -> (fl instanceof List) ? fl : [fl] }
                if (crpkms && crpkms.size() != subsamples.size()) {
                    error "merge_group '${group}': cRPKM files found for only ${crpkms.size()} of ${subsamples.size()} samples; 'vast-tools merge --expr' needs all of them."
                }
                tuple([id: group, condition: conditions[0], subsamples: subsamples], files, crpkms)
            }
            .branch { meta, _files, _crpkms ->
                // A sample alone in a group with its own name needs no merging.
                passthrough: meta.subsamples == [meta.id]
                to_merge: true
            }

        VASTTOOLS_MERGE(ch_groups.to_merge, ch_vastdb, genome)

        ch_merged = VASTTOOLS_MERGE.out.to_combine
        ch_out = ch_merged.mix(ch_groups.passthrough)
    }
    else {
        ch_merged = channel.empty()
        ch_out = ch_to_combine
    }

    emit:
    to_combine = ch_out     // [ meta, to_combine_files, cRPKM_files ] per (merged) sample
    merged     = ch_merged  // vast-tools merge outputs only (for publishing)
}
