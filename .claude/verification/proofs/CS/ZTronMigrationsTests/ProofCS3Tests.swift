import XCTest
import SQLite
@testable import ZTronMigrations

/// `sqlmigrate` (Migrator.sql) prints the statements `migrate` runs for a migration. While SQL is only
/// collected, a table remake captures the triggers and views that depend on the table from the
/// database, which has not seen the table rename collected earlier in the same migration, and
/// recreates them with the old table name. The printed script does not run on the database it was
/// printed for, although `migrate` applies the same migration there.
final class ProofCS3Tests: MigrationTestCase {
    func test_CS3_printedSQLOfARenameAndRemakeRunsWhereMigrateDoes() throws {
        let trigger = "CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN " +
            "INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END"
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(Model("Gallery").field("name", .char(40)))
                .createModel(Model("Log").field("message", .text().null()))
                .createTrigger("log_names", on: "Gallery", trigger),
            Migration("0002_both").after("0001_initial").alterModelTable("Gallery", to: "pictures")
                .alterField("Gallery", "name", .char(80))
        )
        try migrator.migrate(db, "ztron", to: "0001")
        let script = try migrator.sql(db, "ztron", "0002")
        // The session settings of the schema editor, under which migrate runs the same statements.
        db.foreignKeys = false
        db.legacyAlterTable = false
        XCTAssertNoThrow(try db.execute(script), "CS3: the printed SQL fails on the database at 0001:\n\(script)")
        let restored = try db.scalar("SELECT tbl_name FROM sqlite_master WHERE name = 'log_names'") as? String
        XCTAssertEqual("pictures", restored, "CS3: the trigger is not on the renamed table after the printed SQL")
    }
}
