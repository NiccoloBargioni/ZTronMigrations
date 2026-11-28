import XCTest
import SQLite
@testable import ZTronMigrations

/// ES1: `deleteModel` drops the table and, with it, every trigger SQLite attached to the table, but the
/// state keeps those triggers. Unapplying the `deleteModel` creates the table again without them, so
/// the history says the `createTrigger` migration is applied while the database has no trigger, and
/// unapplying that migration then fails on `DROP TRIGGER`.
///
/// Refusing to delete a model that still has a trigger would also be a correct answer, so the proof
/// accepts a refusal (a `MigrationError`) as long as the history and the schema still agree.
final class ProofES1Tests: MigrationTestCase {
    private let author = Model("Author").field("id", .auto()).field("name", .char(10))

    private let guardSQL = """
        CREATE TRIGGER author_guard BEFORE INSERT ON app_author WHEN NEW.name = '' BEGIN
            SELECT RAISE(ABORT, 'a name is needed');
        END
        """

    private var migrator: Migrator {
        Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(author),
            Migration("0002_guard").after("0001_initial").createTrigger("author_guard", on: "Author", guardSQL),
            Migration("0003_delete").after("0002_guard").deleteModel("Author")
        )
    }

    private func triggers() throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'trigger' ORDER BY name").compactMap { $0[0] as? String }
    }

    private func history() throws -> [String] {
        try db.prepare("SELECT name FROM ztron_migrations ORDER BY id").compactMap { $0[0] as? String }
    }

    /// Applies every migration and returns `true`. A refusal returns `false`, after checking that the
    /// trigger of 0002_guard exists exactly when the history says 0002_guard is applied.
    private func applyAll() throws -> Bool {
        do {
            try migrator.migrate(db)
            return true
        } catch let error as MigrationError {
            let history = try history()
            let triggers = try triggers()
            XCTAssertEqual(history.contains("0002_guard"), triggers == ["author_guard"],
                           "ES1: after the refusal \"\(error)\" the history is \(history) but the triggers are \(triggers)")
            return false
        }
    }

    func test_ES1_unapplyingDeleteModelBringsBackTheTriggersOfTheTable() throws {
        guard try applyAll() else {
            return
        }
        try migrator.migrate(db, "app", to: "0002")
        let history = try history()
        let triggers = try triggers()
        XCTAssertEqual(["0001_initial", "0002_guard"], history, "ES1: unexpected history \(history)")
        XCTAssertEqual(["author_guard"], triggers,
                       "ES1: the history says 0002_guard is applied, but the database has the triggers \(triggers)")
        if (try? db.run("INSERT INTO app_author (name) VALUES ('')")) != nil {
            XCTFail("ES1: a row with an empty name was inserted although 0002_guard is recorded as applied")
        }
    }

    func test_ES1_everythingCanBeUnappliedAfterADeleteModel() throws {
        _ = try applyAll()
        do {
            try migrator.migrate(db, "app", to: "zero")
        } catch {
            let history = try history()
            XCTFail("ES1: unapplying every migration failed with \"\(error)\"; history is now \(history)")
        }
        let history = try history()
        XCTAssertEqual([], history, "ES1: history left behind: \(history)")
    }
}
