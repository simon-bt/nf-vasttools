process VASTTOOLS_MERGE {
    tag "${meta.id}"
    label 'process_medium'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'

    input:
    // meta.id = merge group name, meta.subsamples = ids of the samples pooled into it
    // groups.tsv subsample names must equal the align '-n' names (= meta.id of each sample)
    tuple val(meta), path(to_combine_files, stageAs: 'to_combine/*'), path(crpkm_files, stageAs: 'expr_out/*', arity: '0..*')
    path vastdb
    val genome

    output:
    // --move_to_PARTS moves the subsample inputs into */PARTS/, so only the merged
    // <group>.* files remain at the top level (type: 'file' skips PARTS/).
    tuple val(meta), path("vast_out/to_combine/*", type: 'file'), path("vast_out/expr_out/*.cRPKM", type: 'file', arity: '0..*'), emit: to_combine
    tuple val("${task.process}"), val('vast-tools'), eval("vast-tools --version 2>/dev/null | head -1 || echo v2.5.1"), topic: versions

    script:
    def args = task.ext.args ?: ''
    // Merge cRPKMs too whenever align produced them (align run with --expr).
    // --sp is required for --expr: merge recomputes cRPKMs from VASTDB effective lengths.
    def expr_flag = crpkm_files ? '--expr' : ''
    def groups_cmds = meta.subsamples.collect { s ->
        "printf '%s\\t%s\\n' '${s}' '${meta.id}' >> groups.tsv"
    }.join('\n    ')
    """
    ${groups_cmds}

    mkdir -p vast_out
    mv to_combine vast_out/to_combine
    if [ -d expr_out ]; then mv expr_out vast_out/expr_out; fi

    vast-tools merge \\
        -g groups.tsv \\
        -o vast_out \\
        --sp ${genome} \\
        --dbDir ${vastdb} \\
        --move_to_PARTS \\
        ${expr_flag} \\
        ${args}
    """

    stub:
    def touch_expr = crpkm_files ? "mkdir -p vast_out/expr_out/PARTS && touch vast_out/expr_out/${meta.id}.cRPKM" : ''
    """
    mkdir -p vast_out/to_combine/PARTS
    for ext in IR2 IR.summary_v2.txt eej2 exskX micX MULTI3X info; do
        touch vast_out/to_combine/${meta.id}.\$ext
    done
    ${touch_expr}
    """
}
