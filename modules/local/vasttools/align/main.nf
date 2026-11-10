process VASTTOOLS_ALIGN {
    tag "${meta.id}"
    label 'process_high'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'

    input:
    tuple val(meta), path(reads)
    path vastdb
    val genome

    output:
    // One record per sample: splicing files for combine/merge, plus the gene
    // expression cRPKM file (empty list unless align ran with --expr).
    tuple val(meta), path("${meta.id}/to_combine/*"), path("${meta.id}/expr_out/*.cRPKM", arity: '0..*'), emit: to_combine
    tuple val("${task.process}"), val('vast-tools'), eval("vast-tools --version 2>/dev/null | head -1 || echo v2.5.1"), topic: versions

    script:
    def args = task.ext.args ?: ''
    def input_reads = reads instanceof List ? reads.join(' ') : "${reads}"
    """
    vast-tools align \\
        ${input_reads} \\
        -sp ${genome} \\
        --dbDir ${vastdb} \\
        -o ${meta.id} \\
        -n ${meta.id} \\
        -c ${task.cpus} \\
        ${args}
    """

    stub:
    def args = task.ext.args ?: ''
    def touch_expr = args.contains('--expr') ? "touch ${meta.id}/expr_out/${meta.id}.cRPKM" : ''
    """
    mkdir -p ${meta.id}/to_combine ${meta.id}/expr_out
    for ext in IR2 IR.summary_v2.txt eej2 exskX micX MULTI3X info; do
        touch ${meta.id}/to_combine/${meta.id}.\$ext
    done
    ${touch_expr}
    """
}
