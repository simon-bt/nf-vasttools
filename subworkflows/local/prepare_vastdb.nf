include { VASTTOOLS_GETDB } from '../../modules/local/vasttools/getdb/main'

workflow PREPARE_VASTDB {
    take:
    genome        // vast-tools species/assembly key
    vastdb_path   // local VASTDB directory (or null)
    db_url        // tarball URL (or null)

    main:
    ch_downloaded = channel.empty()   // only populated when GETDB fetches the tarball

    if (vastdb_path) {
        // Value channel so the single VASTDB dir is reused by every align task.
        ch_vastdb = channel.value(file(vastdb_path, checkIfExists: true, type: 'dir'))
    }
    else if (db_url) {
        // Emit the VASTDB directory itself (what --dbDir expects), same as the --vastdb branch.
        // All GETDB inputs are values, so its output is already a value channel.
        VASTTOOLS_GETDB(genome, db_url)
        ch_vastdb     = VASTTOOLS_GETDB.out.vastdb.map { _assembly, db -> db }
        ch_downloaded = ch_vastdb
    }
    else {
        error("No VASTDB available: provide --vastdb <dir> or --vastdb_url <tarball URL> for assembly '${genome}'.")
    }

    emit:
    vastdb     = ch_vastdb       // VASTDB dir used by all vast-tools steps
    downloaded = ch_downloaded   // VASTDB dir, only if downloaded (for publishing)
}
