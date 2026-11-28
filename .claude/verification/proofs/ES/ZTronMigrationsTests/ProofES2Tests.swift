import XCTest
import SQLite
@testable import ZTronMigrations

/// ES2: a remake that drops the automatic primary key `id` (because another field becomes the primary
/// key) does not count `id` among the columns that go away. A trigger or view that uses `id` is put
/// back unchanged, and fails as soon as it fires or is read, instead of the remake being refused with
/// `dependentObjectNeedsRewrite` as it is for a removed or renamed field.
final class ProofES2Tests: MigrationTestCase {
    /// No declared key: the model gets the automatic `"id" integer PRIMARY KEY AUTOINCREMENT`.
    private let writer = Model("Writer").field("name", .char(50)).field("weight", .integer().null())

    private let stampSQL = """
        CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN
            UPDATE app_writer SET weight = 0 WHERE id = NEW.id;
        END
        """

    private var migrator: Migrator {
        Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(writer),
            Migration("0002_stamp").after("0001_initial").createTrigger("writer_stamp", on: "Writer", stampSQL),
            Migration("0003_natural_key").after("0002_stamp").alterField("Writer", "name", .char(50).primaryKey())
        )
    }

    private func insertOutcome() -> String {
        do {
            try db.run("INSERT INTO app_writer (name) VALUES ('Ann')")
            return "insert works"
        } catch {
            return "insert fails with \"\(error)\""
        }
    }

    func test_ES2_droppingTheAutomaticKeyIsRefusedWhileATriggerUsesIt() throws {
        try migrator.migrate(db, "app", to: "0002")
        try db.run("INSERT INTO app_writer (name) VALUES ('Bob')")
        let before = try schemaSnapshot()
        do {
            try migrator.migrate(db)
            XCTFail("ES2: 0003 removed column id although trigger writer_stamp uses it; columns are now " +
                    "\(try columnNames("app_writer")) and \(insertOutcome())")
        } catch {
            XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "trigger writer_stamp", column: "id"),
                           error as? MigrationError, "ES2: unexpected error \(error)")
        }
        XCTAssertEqual(before, try schemaSnapshot(), "ES2: the schema changed although the migration should be refused")
    }
}
