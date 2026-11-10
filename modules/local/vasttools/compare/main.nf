process VASTTOOLS_COMPARE {
    tag "${meta.id}"
    label 'process_single'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'

    input:
    // meta: [id: comparison_name, contrast, control]
    // samples_control -> group A (-a), samples_contrast -> group B (-b); dPSI = B - A
    tuple val(meta), path(inclusion_table), val(samples_control), val(samples_contrast)
    path vastdb
    val genome

    output:
    tuple val(meta), path("${meta.id}/DiffAS-*.tab"), emit: diffas
    tuple val(meta), path("${meta.id}/*"),            emit: results
    tuple val("${task.process}"), val('vast-tools'), eval("vast-tools --version 2>/dev/null | head -1 || echo v2.5.1"), topic: versions

    script:
    def args = task.ext.args ?: ''
    """
    # vast-tools compare writes every output next to its input table, so the
    # table is linked into the per-comparison directory and unlinked afterwards.
    mkdir -p ${meta.id}
    ln -s ../${inclusion_table} ${meta.id}/${inclusion_table}

    vast-tools compare \\
        ${meta.id}/${inclusion_table} \\
        -a ${samples_control} \\
        -b ${samples_contrast} \\
        --name_A ${meta.control} \\
        --name_B ${meta.contrast} \\
        -sp ${genome} \\
        --dbDir ${vastdb} \\
        ${args}

    rm ${meta.id}/${inclusion_table}
    """

    stub:
    """
    mkdir -p ${meta.id}
    touch ${meta.id}/DiffAS-${meta.contrast}-vs-${meta.control}.tab
    """
}
