import XCTest
import SQLite
@testable import ZTronMigrations

/// The guarantees of design section 8 that concern a whole run: atomicity (Q7), reversibility (Q8),
/// the cost of a launch with nothing to do (P4), and the environment of a migrator.
class MigrateGuaranteeTests: MigrationTestCase {
    private struct Abort: Error {}

    /// The schema, the history and every row of every table, as text.
    private func snapshot() throws -> [String] {
        var lines = try schemaSnapshot()
        for table in try tableNames() {
            lines.append("-- \(table)")
            lines += try rows(table).map { $0.joined(separator: " | ") }
        }
        return lines
    }

    /// A copy of `migration` with an operation that throws inserted before operation `index`.
    private func failing(_ migration: Migration, before index: Int) -> Migration {
        var operations = migration.operations.list
        let abort = Operations().runSwift { _ in throw Abort() }.list
        operations.insert(contentsOf: abort, at: index)
        return migration.with(Operations(operations))
    }

    // Design Q7. The failure is injected between operations rather than between statements: an
    // operation is the unit a migration author writes, and each one spans one or more statements.
    func test_atomicMigration_leavesEverythingAsItWasWhenItFailsAnywhere() throws {
        try Migrator().app("migrations", Library.initial).migrate(db)
        try db.run("INSERT INTO \"migrations_author\" (\"name\", \"slug\", \"age\", \"silly_field\") VALUES ('Ann', 'ann', 30, 0)")
        try db.run("INSERT INTO \"migrations_tribble\" (\"fluffy\", \"bool\") VALUES (1, 0)")
        let before = try snapshot()
        for index in 0...Library.second.operations.list.count {
            let migrator = Migrator().app("migrations", Library.initial, failing(Library.second, before: index))
            XCTAssertThrowsError(try migrator.migrate(db), "operation \(index)") { error in
                XCTAssertTrue(error is Abort, "operation \(index): \(error)")
            }
            XCTAssertEqual(before, try snapshot(), "operation \(index)")
        }
        // The same migration without the injected failure applies.
        try Library.migrator.migrate(db)
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history())
    }

    func test_atomicMigration_leavesEverythingAsItWasWhenUnapplyingFails() throws {
        try Library.migrator.migrate(db)
        try db.run("INSERT INTO \"migrations_author\" (\"name\", \"age\", \"rating\") VALUES ('Ann', 30, 5)")
        let before = try snapshot()
        // Unapplying runs the operations in reverse, so a failing operation at any position is reached.
        for index in 0...Library.second.operations.list.count {
            let reversible = Operations().runSwift(MigrationCode("noop") { _ in }, reverse: MigrationCode("abort") { _ in
                throw Abort()
            }).list
            var operations = Library.second.operations.list
            operations.insert(contentsOf: reversible, at: index)
            let migrator = Migrator().app("migrations", Library.initial, Library.second.with(Operations(operations)))
            XCTAssertThrowsError(try migrator.migrate(db, "migrations", to: "0001"), "operation \(index)")
            XCTAssertEqual(before, try snapshot(), "operation \(index)")
        }
    }

    // Design Q8.
    func test_applyThenUnapply_restoresTheSchema() throws {
        let empty = try schemaSnapshot()
        try Library.migrator.migrate(db, "migrations", to: "0001")
        let afterInitial = try schemaSnapshot()
        try Library.migrator.migrate(db)
        try Library.migrator.migrate(db, "migrations", to: "0001")
        XCTAssertEqual(afterInitial, try schemaSnapshot())
        try Library.migrator.migrate(db, "migrations", to: "zero")
        // Only the history table remains, and the table SQLite keeps for AUTOINCREMENT, which cannot be dropped.
        XCTAssertEqual(empty, try schemaSnapshot().filter {
            !$0.contains("ztron_migrations") && !$0.contains("sqlite_sequence")
        })
    }

    // Design P4: a launch with nothing to migrate costs a few read statements and writes nothing.
    func test_migrate_withNothingToApplyOnlyReads() throws {
        var migrator = Migrator()
        for app in 0..<10 {
            let migrations = (1...20).map { number -> Migration in
                let migration = Migration(String(format: "%04d_step", number))
                return number == 1 ? migration : migration.after(String(format: "%04d_step", number - 1))
            }
            migrator = migrator.app("app\(app)", migrations)
        }
        try migrator.fake().migrate(db)
        resetTrace()
        XCTAssertEqual([], try migrator.migrate(db))
        let statements = executed
        XCTAssertLessThanOrEqual(statements.count, 5, "\(statements)")
        for statement in statements {
            XCTAssertTrue(statement.uppercased().hasPrefix("SELECT"), statement)
        }
    }

    func test_migrate_usesTheNamedHistoryTable() throws {
        try Library.migrator.historyTable("django_migrations").migrate(db)
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history("django_migrations"))
        XCTAssertFalse(try tableNames().contains("ztron_migrations"))
        XCTAssertEqual(["id", "app", "name", "applied"], try columnNames("django_migrations"))
    }

    // Design section 12: `PRAGMA foreign_keys` is a no-op inside a transaction.
    func test_migrate_refusesToRunInsideATransactionThatEnforcesForeignKeys() throws {
        db.foreignKeys = true
        XCTAssertThrowsError(try db.transaction { try Library.migrator.migrate(db) }) { error in
            XCTAssertEqual(
                "SQLite schema editor cannot be used while foreign key constraint checks are enabled. Make sure to " +
                    "disable them before entering a transaction.atomic() context because SQLite does not support " +
                    "disabling them in the middle of a multi-statement transaction.",
                "\(error)"
            )
        }
        XCTAssertEqual([], try schemaTables())
        // Outside a transaction the same connection migrates, and gets its setting back.
        try Library.migrator.migrate(db)
        XCTAssertTrue(db.foreignKeys)
    }

    // Django: test_commands.MigrateTests.test_migrate_syncdb_app_label and neighbours
    func test_syncingUnmigrated_createsTheTablesOfAppsWithoutMigrations() throws {
        let legacy = Model("Note").field("id", .auto()).field("text", .text())
        let migrator = Library.migrator.unmigrated("legacy", legacy, Model("External").field("id", .auto()).unmanaged())
        let output = BufferedOutput()
        try migrator.syncingUnmigrated().output(output).migrate(db)
        XCTAssertEqual(["legacy_note", "migrations_author", "migrations_book"], try schemaTables())
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history())
        XCTAssertTrue(output.text.hasPrefix("""
            Operations to perform:
              Synchronize unmigrated apps: legacy
              Apply all migrations: migrations
            Synchronizing apps without migrations:
              Creating tables...
                Creating table legacy_note
                Running deferred SQL...
            Running migrations:

            """))
        // A second run finds the table and creates nothing.
        let again = BufferedOutput()
        try migrator.syncingUnmigrated().output(again, verbosity: 3).migrate(db)
        XCTAssertFalse(again.text.contains("Creating table legacy_note"))
    }

    func test_syncingUnmigrated_takesOneAppAndRefusesAMigratedOne() throws {
        let migrator = Library.migrator.unmigrated("legacy", Model("Note").field("id", .auto()))
        let output = BufferedOutput()
        try migrator.syncingUnmigrated().output(output, verbosity: 3).migrate(db, "legacy")
        XCTAssertEqual(["legacy_note"], try schemaTables())
        XCTAssertTrue(output.text.contains("  Synchronize unmigrated app: legacy\n  Apply all migrations: (none)\n"))
        XCTAssertTrue(output.text.contains("    Processing legacy.Note model\n    Creating table legacy_note\n"))
        assertThrows("Can't use run_syncdb with app 'migrations' as it has migrations.",
                     try migrator.syncingUnmigrated().migrate(db, "migrations"))
    }

    // Django: tests/migrations/test_multidb.py
    func test_router_keepsModelsOffADatabaseButRecordsTheMigration() throws {
        struct OnlyAuthors: MigrationRouter {
            func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
                model == nil || model == "author"
            }
        }
        try Library.migrator.router(OnlyAuthors()).migrate(db)
        XCTAssertEqual(["migrations_author"], try schemaTables())
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history())
    }

    func test_changeDetector_addsDjangosHintWhenNothingIsApplied() throws {
        try Library.migrator.migrate(db)
        let hinting = Library.migrator.with { $0.changeDetector = { _, _ in ["zeta", "alpha"] } }
        let output = BufferedOutput()
        try hinting.output(output).migrate(db)
        XCTAssertTrue(output.text.hasSuffix("""
              No migrations to apply.
              Your models in app(s): 'alpha', 'zeta' have changes that are not yet reflected in a migration, and so \
            won't be applied.
              Run 'makemigrations' to make new migrations, and then re-run 'migrate' to apply them.

            """))
        // Nothing is said when nothing changed, or when nobody listens.
        let quiet = BufferedOutput()
        try Library.migrator.with { $0.changeDetector = { _, _ in [] } }.output(quiet).migrate(db)
        XCTAssertTrue(quiet.text.hasSuffix("  No migrations to apply.\n"))
        XCTAssertEqual([], try hinting.migrate(db))
    }
}
