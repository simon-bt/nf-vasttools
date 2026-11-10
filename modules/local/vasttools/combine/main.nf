process VASTTOOLS_COMBINE {
    tag "${genome}"
    label 'process_medium'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'

    input:
    path(to_combine_files, stageAs: 'to_combine/*')
    path(crpkm_files, stageAs: 'expr_out/*', arity: '0..*')   // empty unless align ran with --expr
    path vastdb
    val genome

    output:
    tuple val(['id': genome]), path("vast_out/INCLUSION_LEVELS_FULL*.tab"), emit: inclusion_table
    // combine builds gene expression tables automatically when expr_out/*.cRPKM exist
    tuple val(['id': genome]), path("vast_out/{cRPKM,TPM,COUNTS}*.tab"), emit: expression, optional: true
    tuple val("${task.process}"), val('vast-tools'), eval("vast-tools --version 2>/dev/null | head -1 || echo v2.5.1"), topic: versions

    script:
    def args = task.ext.args ?: ''
    """
    mkdir -p vast_out
    mv to_combine vast_out/to_combine
    if [ -d expr_out ]; then mv expr_out vast_out/expr_out; fi

    vast-tools combine \\
        -o vast_out \\
        -sp ${genome} \\
        --dbDir ${vastdb} \\
        ${args}
    """

    stub:
    def touch_expr = crpkm_files ? "touch vast_out/cRPKM-${genome}-${crpkm_files.size()}.tab" : ''
    """
    mkdir -p vast_out
    touch vast_out/INCLUSION_LEVELS_FULL-${genome}.tab
    ${touch_expr}
    """
}
