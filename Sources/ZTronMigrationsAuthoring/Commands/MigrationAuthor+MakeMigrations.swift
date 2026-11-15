import SQLite
import ZTronMigrations

// Placeholder until the autodetector is merged.
extension MigrationAuthor {
    func performMakeMigrations(checking db: Connection?, _ apps: [String]) throws -> [MigrationKey] {
        throw MigrationError.notSupported("makemigrations is not implemented yet.")
    }

    func performHasChanges(_ apps: [String]) throws -> Bool {
        throw MigrationError.notSupported("makemigrations is not implemented yet.")
    }
}
