import Foundation
import SQLite

// Django: django.db.migrations.recorder.MigrationRecorder
/// Stores which migrations are applied, in the history table.
///
/// The table is the one thing migrations cannot create themselves, so the recorder creates it. If a
/// migration is unapplied its row is removed: a row always means an applied migration. The table
/// has the shape and the formats of Django's `django_migrations`.
package final class MigrationRecorder {
    package let connection: Connection

    /// The name of the history table.
    package let tableName: String

    private let now: @Sendable () -> Date

    /// Django: `_has_table`. Only a positive answer is remembered.
    private var tableConfirmed = false

    private static let app = SQLite.Expression<String>("app")
    private static let name = SQLite.Expression<String>("name")
    private static let applied = SQLite.Expression<String>("applied")
    private static let storedApplied = SQLite.Expression<String?>("applied")
    private static let type = SQLite.Expression<String>("type")

    /// Creates a recorder.
    ///
    /// - Parameters:
    ///   - connection: The database whose history is recorded.
    ///   - table: The name of the history table.
    ///   - now: The time source for the `applied` column.
    package init(_ connection: Connection, table: String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.connection = connection
        self.tableName = table
        self.now = now
    }

    private var table: Table {
        Table(tableName)
    }

    /// The statement that creates the history table, in the shape of Django's.
    package var createTableSQL: String {
        table.create { builder in
            builder.column(ColumnSpec("id", datatype: "INTEGER", primaryKey: .autoincrement, null: false))
            builder.column(ColumnSpec("app", datatype: "varchar(255)", null: false))
            builder.column(ColumnSpec("name", datatype: "varchar(255)", null: false))
            builder.column(ColumnSpec("applied", datatype: "datetime", null: false))
        }
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.has_table
    /// `true` if the history table exists. Once it has been seen, it is not looked for again.
    /// A view of that name is not the table.
    package func hasTable() throws -> Bool {
        if tableConfirmed {
            return true
        }
        let query = Table("sqlite_master")
            .select(Self.name)
            .filter(Self.type == "table" && Self.name == tableName)
        tableConfirmed = try connection.pluck(query) != nil
        return tableConfirmed
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.ensure_schema
    /// Creates the history table unless it exists.
    ///
    /// - Throws: `MigrationError.schemaMissing` when the table cannot be created.
    package func ensureSchema() throws {
        if try hasTable() {
            return
        }
        // The rule of validateDeclarations(), for a recorder used on its own: a `?` in a schema statement
        // is only ever a placeholder.
        guard !tableName.isEmpty, !tableName.contains("?") else {
            throw MigrationError.schemaMissing(
                "Unable to create the \(tableName) table (its name must not be empty or contain '?')"
            )
        }
        do {
            try connection.run(createTableSQL)
        } catch {
            throw MigrationError.schemaMissing("Unable to create the \(tableName) table (\(error))")
        }
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.applied_migrations
    /// Every applied migration with the time it was applied, in the order of the rows. The time is
    /// `nil` when the stored text is in a form the recorder cannot read.
    ///
    /// When the history table does not exist nothing is applied, and the table is not created.
    package func appliedMigrations() throws -> MigrationMap<Date?> {
        var result = MigrationMap<Date?>()
        guard try hasTable() else {
            return result
        }
        let query = table.select(Self.app, Self.name, Self.storedApplied).order(rowid.asc)
        let rows = try connection.prepareRowIterator(query)
        while let row = try rows.failableNext() {
            let key = MigrationKey(try row.get(Self.app), try row.get(Self.name))
            result.set(try row.get(Self.storedApplied).flatMap(DjangoDateTime.date(from:)), for: key)
        }
        return result
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.record_applied
    /// Records that a migration was applied.
    package func recordApplied(_ app: String, _ name: String) throws {
        try ensureSchema()
        try connection.run(table.insert(
            Self.app <- app, Self.name <- name, Self.applied <- DjangoDateTime.string(from: now())
        ))
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.record_unapplied
    /// Records that a migration was unapplied.
    package func recordUnapplied(_ app: String, _ name: String) throws {
        try ensureSchema()
        try connection.run(table.filter(Self.app == app && Self.name == name).delete())
    }

    // Django: django.db.migrations.recorder.MigrationRecorder.flush
    /// Deletes all migration records. Useful for testing migrations.
    package func flush() throws {
        try connection.run(table.delete())
    }
}
