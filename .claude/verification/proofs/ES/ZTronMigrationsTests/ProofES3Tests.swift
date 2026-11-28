import XCTest
import SQLite
@testable import ZTronMigrations

/// ES3: the state keeps a trigger or view as the statement it was created with, and `renameField` and
/// `renameModel` never rewrite that statement, although SQLite rewrites the stored one. Unapplying a
/// later `deleteTrigger` or `deleteView` executes the stale statement: the trigger is put back naming a
/// column that no longer exists, so every insert into its table fails, and the view is put back naming
/// a table that no longer exists, so the rename cannot be unapplied.
final class ProofES3Tests: MigrationTestCase {
    private func history() throws -> [String] {
        try db.prepare("SELECT name FROM ztron_migrations ORDER BY id").compactMap { $0[0] as? String }
    }

    func test_ES3_unapplyingDeleteTriggerAfterARenameFieldPutsBackAWorkingTrigger() throws {
        let author = Model("Author").field("id", .auto()).field("name", .char(10)).field("weight", .integer().null())
        let weighSQL = """
            CREATE TRIGGER author_weigh AFTER INSERT ON app_author BEGIN
                UPDATE app_author SET weight = 1 WHERE id = NEW.id;
            END
            """
        let migrator = Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(author),
            Migration("0002_weigh").after("0001_initial").createTrigger("author_weigh", on: "Author", weighSQL),
            Migration("0003_mass").after("0002_weigh").renameField("Author", "weight", to: "mass"),
            Migration("0004_no_weigh").after("0003_mass").deleteTrigger("author_weigh")
        )
        try migrator.migrate(db)
        try migrator.migrate(db, "app", to: "0003")
        do {
            try db.run("INSERT INTO app_author (name) VALUES ('Ann')")
        } catch {
            let restored = (try? db.scalar("SELECT sql FROM sqlite_master WHERE name = 'author_weigh'")) ?? nil
            XCTFail("ES3: after unapplying 0004, inserting into app_author fails with \"\(error)\"; " +
                    "the trigger was put back as \(restored.map { "\($0)" } ?? "nothing")")
        }
        let mass = try db.scalar("SELECT mass FROM app_author WHERE name = 'Ann'") as? Int64
        XCTAssertEqual(1, mass, "ES3: the trigger put back by unapplying 0004 did not set mass: \(String(describing: mass))")
    }

    func test_ES3_unapplyingDeleteViewAfterARenameModelLeavesTheWayBackOpen() throws {
        let author = Model("Author").field("id", .auto()).field("name", .char(10))
        let migrator = Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(author),
            Migration("0002_names").after("0001_initial")
                .createView("author_names", "CREATE VIEW author_names AS SELECT name FROM app_author", dependsOn: ["Author"]),
            Migration("0003_writer").after("0002_names").renameModel("Author", to: "Writer"),
            Migration("0004_no_names").after("0003_writer").deleteView("author_names")
        )
        try migrator.migrate(db)
        do {
            try migrator.migrate(db, "app", to: "zero")
        } catch {
            let history = try history()
            let tables = try tableNames()
            XCTFail("ES3: unapplying every migration failed with \"\(error)\"; history is now \(history) " +
                    "and the tables are \(tables)")
        }
        let history = try history()
        XCTAssertEqual([], history, "ES3: history left behind: \(history)")
    }
}
