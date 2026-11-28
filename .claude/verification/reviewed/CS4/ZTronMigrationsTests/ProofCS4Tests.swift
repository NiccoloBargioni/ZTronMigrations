import XCTest
import SQLite
@testable import ZTronMigrations

/// The scan behind a table remake promises that "a correctly written reference cannot be missed"
/// (SchemaEditor.dependents(of:)), and the design (4.5) that "a false negative is impossible for
/// correctly quoted or unquoted identifiers". SQLite takes every character above U+007F as part of an
/// unquoted identifier, so the Catalan name col·lecció is one identifier to it. The scan reads only
/// letters, digits, "_" and "$" as parts of a word and splits the name at the middle dot (U+00B7):
/// the remake neither keeps the trigger that names the table nor refuses to drop a column a trigger
/// names, although Documentation/Index.md says "A table remake preserves the triggers and views that
/// depend on the table". (Merged with ES5, which proved the view and non-atomic facets.)
final class ProofCS4Tests: MigrationTestCase {
    /// What a statement throws, for the messages.
    private func failure(_ body: () throws -> Void) -> String {
        do {
            try body()
            return "no error"
        } catch {
            return "\(error)"
        }
    }

    func test_CS4_remakeKeepsATriggerThatNamesTheTableUnquoted() throws {
        let trigger = "CREATE TRIGGER log_items AFTER INSERT ON ztron_log BEGIN " +
            "INSERT INTO col·leccions (nom) VALUES (NEW.message); END"
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("Collection").table("col·leccions").field("nom", .char(40)))
                .createModel(Model("Log").field("message", .text().null()))
                .createTrigger("log_items", on: "Log", trigger),
            Migration("0002_longer").after("0001_initial").alterField("Collection", "nom", .char(80))
        )
        try migrator.migrate(db, "ztron", to: "0001")
        XCTAssertNoThrow(try migrator.migrate(db),
                         "CS4: the remake of col·leccions fails instead of keeping the trigger that inserts into it")
        try db.run("INSERT INTO \"ztron_log\" (\"message\") VALUES ('first')")
        XCTAssertEqual(["first"], try db.prepare("SELECT \"nom\" FROM \"col·leccions\"").map { $0[0] as? String },
                       "CS4: the trigger does not insert into col·leccions after the remake")
    }

    func test_CS4_removingAColumnThatATriggerNamesUnquotedIsRefused() throws {
        let trigger = "CREATE TRIGGER log_items AFTER INSERT ON ztron_gallery BEGIN " +
            "INSERT INTO ztron_log (message) VALUES (NEW.col·lecció); END"
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("Gallery").field("name", .char(40)).field("col·lecció", .char(40).null().unique()))
                .createModel(Model("Log").field("message", .text().null()))
                .createTrigger("log_items", on: "Gallery", trigger),
            Migration("0002_drop").after("0001_initial").removeField("Gallery", "col·lecció")
        )
        do {
            try migrator.migrate(db)
            let insert = failure { try db.run("INSERT INTO \"ztron_gallery\" (\"name\") VALUES ('first')") }
            XCTFail("CS4: removing the column was not refused; the trigger came back naming it, and the next insert " +
                    "into the table gives: \(insert)")
        } catch let error as MigrationError {
            guard case .dependentObjectNeedsRewrite = error else {
                return XCTFail("CS4: refused for another reason: \(error)")
            }
        }
    }

    /// The facet ES5 proved: in a non-atomic migration the old table is already dropped when the rename
    /// of the new one fails on the view that was not taken down, so the rows are left in new__col·leccions.
    func test_CS4_aNonAtomicRemakeLeavesTheTableUnderItsName() throws {
        let view = "CREATE VIEW collection_names AS SELECT nom FROM col·leccions"
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("Collection").table("col·leccions").field("nom", .char(40)))
                .createView("collection_names", view, dependsOn: ["Collection"]),
            Migration("0002_longer").after("0001_initial").alterField("Collection", "nom", .char(80)).nonAtomic()
        )
        try migrator.migrate(db, "ztron", to: "0001")
        try db.run("INSERT INTO \"col·leccions\" (\"nom\") VALUES ('first')")
        let outcome = failure { try migrator.migrate(db) }
        let tables = try tableNames()
        XCTAssertTrue(tables.contains("col·leccions"),
                      "CS4: after the migration (\(outcome)) the table col·leccions is gone; the tables are \(tables)")
    }
}
