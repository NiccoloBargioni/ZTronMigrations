import XCTest
import SQLite
@testable import ZTronMigrations

/// DeleteTrigger and DeleteView promise: "It can be undone, because the state still has the statement
/// that created the trigger" (the view). When a later migration renamed a column or the table the
/// object refers to (renameField, alterModelTable, renameModel), SQLite rewrote the object in the
/// database, but the state kept the statement as first written. Undoing the deletion executes that
/// stale statement: the trigger or view comes back broken, and the rollback cannot go further.
/// (Merged with ES3, which proved the renameModel facet.)
final class ProofCS1Tests: MigrationTestCase {
    private var gallery: Model {
        Model("Gallery").field("name", .char(40))
    }

    private var logModel: Model {
        Model("Log").field("message", .text().null())
    }

    private let namesView = "CREATE VIEW \"names\" AS SELECT \"name\" FROM \"ztron_gallery\""

    /// The statement SQLite holds for an object, for the messages.
    private func storedSQL(_ name: String) -> String {
        String(describing: (try? db.scalar("SELECT sql FROM sqlite_master WHERE name = ?", name)) ?? nil)
    }

    func test_CS1_undoingDeleteTriggerAfterRenameFieldBringsBackAWorkingTrigger() throws {
        let trigger = "CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN " +
            "INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END"
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(gallery).createModel(logModel)
                .createTrigger("log_names", on: "Gallery", trigger),
            Migration("0002_rename").after("0001_initial").renameField("Gallery", "name", to: "title"),
            Migration("0003_drop").after("0002_rename").deleteTrigger("log_names")
        )
        try migrator.migrate(db)
        // Undo 0003: the database should be what applying 0002 left, a trigger that logs each title.
        try migrator.migrate(db, "ztron", to: "0002")
        XCTAssertNoThrow(try db.run("INSERT INTO \"ztron_gallery\" (\"title\") VALUES ('first')"),
                         "CS1: after undoing DeleteTrigger an insert into the table fails; the trigger came back as " +
                            storedSQL("log_names"))
        XCTAssertEqual(["first"], try db.prepare("SELECT \"message\" FROM \"ztron_log\"").map { $0[0] as? String },
                       "CS1: the restored trigger does not log the new row")
        XCTAssertNoThrow(try migrator.migrate(db, "ztron", to: "0001"),
                         "CS1: the rollback cannot continue past the restored trigger")
    }

    func test_CS1_undoingDeleteViewAfterAlterModelTableBringsBackAWorkingView() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(gallery)
                .createView("names", namesView, dependsOn: ["Gallery"]),
            Migration("0002_table").after("0001_initial").alterModelTable("Gallery", to: "pictures"),
            Migration("0003_drop").after("0002_table").deleteView("names")
        )
        try migrator.migrate(db)
        try db.run("INSERT INTO \"pictures\" (\"name\") VALUES ('first')")
        // Undo 0003: the database should be what applying 0002 left, a view over the renamed table.
        try migrator.migrate(db, "ztron", to: "0002")
        XCTAssertNoThrow(try db.scalar("SELECT count(*) FROM \"names\""),
                         "CS1: after undoing DeleteView the view cannot be read; it came back as " +
                            storedSQL("names"))
        XCTAssertNoThrow(try migrator.migrate(db, "ztron", to: "0001"),
                         "CS1: the rollback cannot continue past the restored view")
    }

    func test_CS1_undoingDeleteViewAfterRenameModelBringsBackAWorkingView() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(gallery)
                .createView("names", namesView, dependsOn: ["Gallery"]),
            Migration("0002_model").after("0001_initial").renameModel("Gallery", to: "Picture"),
            Migration("0003_drop").after("0002_model").deleteView("names")
        )
        try migrator.migrate(db)
        try db.run("INSERT INTO \"ztron_picture\" (\"name\") VALUES ('first')")
        // Undo 0003: the database should be what applying 0002 left, a view over the renamed table.
        try migrator.migrate(db, "ztron", to: "0002")
        XCTAssertNoThrow(try db.scalar("SELECT count(*) FROM \"names\""),
                         "CS1: after undoing DeleteView the view cannot be read; it came back as " +
                            storedSQL("names"))
        XCTAssertNoThrow(try migrator.migrate(db, "ztron", to: "0001"),
                         "CS1: the rollback cannot continue past the restored view")
    }
}
