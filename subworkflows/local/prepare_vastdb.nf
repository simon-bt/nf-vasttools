include { VASTTOOLS_GETDB } from '../../modules/local/vasttools/getdb/main'

workflow PREPARE_VASTDB {
    take:
    genome        // vast-tools species/assembly key
    vastdb_path   // local VASTDB directory (or null)
    db_url        // tarball URL (or null)

    main:
    if (vastdb_path) {
        // Value channel so the single VASTDB dir is reused by every align task.
        ch_vastdb = channel.value(file(vastdb_path, checkIfExists: true, type: 'dir'))
    }
    else if (db_url) {
        // Emit the VASTDB directory itself (what --dbDir expects), same as the --vastdb branch.
        ch_vastdb = VASTTOOLS_GETDB(genome, db_url).vastdb
            .map { _assembly, db -> db instanceof List ? (db.find { d -> d.name == 'VASTDB' } ?: db[0]) : db }
            .first()
    }
    else {
        error "No VASTDB available: provide --vastdb <dir> or --vastdb_url <tarball URL> for assembly '${genome}'."
    }

    emit:
    vastdb = ch_vastdb
}
