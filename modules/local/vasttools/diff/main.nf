process VASTTOOLS_DIFF {
    tag "${meta.id}"
    label 'process_medium'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'

    input:
    tuple val(meta), path(inclusion_table), val(samples_a), val(samples_b)
    val genome

    output:
    tuple val(meta), path("${meta.id}/*.tab"), emit: diff
    tuple val(meta), path("${meta.id}/*.pdf"), emit: plot, optional: true
    tuple val("${task.process}"), val('vast-tools'), eval("vast-tools --version 2>/dev/null | head -1 || echo v2.5.1"), topic: versions

    script:
    def args = task.ext.args ?: ''
    """
    mkdir -p ${meta.id}

    vast-tools diff \\
        --file ${meta.id}/${inclusion_table} \\
        -a ${samples_a} \\
        -b ${samples_b} \\
        -o ${meta.id} \\
        -c ${task.cpus} \\
        ${args} \\
        > ${meta.id}/${meta.id}.tab
    """

    stub:
    """
    mkdir -p ${meta.id}
    touch ${meta.id}/${meta.id}.tab
    touch ${meta.id}/${meta.id}.pdf
    """
}
