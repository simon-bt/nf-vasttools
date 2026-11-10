process VASTTOOLS_GETDB {
    tag "${genome}"
    label 'process_single'
    container 'docker.io/vastgroup/vast-tools:v2.5.1'
    // storeDir is set in conf/modules.config (persistent cache: download skipped if present)

    input:
    val genome
    val url

    output:
    tuple val(genome), path("VASTDB", type: 'dir'), emit: vastdb
    tuple val("${task.process}"), val('vast-tools'), val('2.5.1'), topic: versions

    script:
    """
    set -o pipefail
    # VASTDB tarballs unpack to the species key (e.g. Hs2/), so extract into VASTDB/
    mkdir -p VASTDB
    curl -fSL '${url}' | tar -xzf - -C VASTDB
    """

    stub:
    """
    mkdir -p VASTDB/${genome}
    touch VASTDB/${genome}/.stub
    """
}
