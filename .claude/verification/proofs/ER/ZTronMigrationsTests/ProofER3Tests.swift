import XCTest
import SQLite
@testable import ZTronMigrations

/// Django's `MigrationRecorder.has_table` asks `introspection.table_names(cursor)`, which leaves views out
/// (`include_views=False`). A view that has the history table's name is therefore no history table:
/// `ensure_schema` fails before any migration runs. The port takes the view for the history table, runs
/// a non-atomic migration, and only then fails to record it.
final class ProofER3Tests: MigrationTestCase {
    private func tableExists(_ name: String) throws -> Bool {
        try db.scalar("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?", name) as? Int64 == 1
    }

    func test_ER3_aViewWithTheHistoryTablesNameIsNotTheHistoryTable() throws {
        try db.run("CREATE TABLE shared_history (id integer PRIMARY KEY, app text, name text, applied text)")
        try db.run("CREATE VIEW ztron_migrations AS SELECT id, app, name, applied FROM shared_history")
        let migrator = Migrator().app(
            "a", Migration("0001_initial").nonAtomic().runSQL("CREATE TABLE t (x)", reverse: "DROP TABLE t")
        )
        XCTAssertThrowsError(try migrator.migrate(db), "ER3: migrate did not fail") { error in
            guard case MigrationError.schemaMissing = error else {
                XCTFail("ER3: expected MigrationError.schemaMissing before anything ran, got \(error)")
                return
            }
        }
        XCTAssertFalse(try tableExists("t"),
                       "ER3: a.0001_initial created its table but is not recorded: the history is out of step")
    }
}
