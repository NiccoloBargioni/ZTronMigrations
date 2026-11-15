import SQLite

/// Behaviour of the schema editor that depends on the version of SQLite.
package enum SchemaFeature {
    /// `CREATE TABLE ... STRICT`
    case strictTables

    /// Whether the feature exists in a version of SQLite.
    package func isSupported(by version: SQLiteVersion) -> Bool {
        switch self {
        case .strictTables:
            version >= SQLiteVersion(major: 3, minor: 37)
        }
    }
}
