import XCTest
import SQLite
@testable import ZTronMigrations

/// ES6: a remake copies the rows into `new__<table>`, drops the table and renames the copy, and SQLite
/// drops the table's `sqlite_sequence` row with it. The copy's row holds only the largest id that is
/// still in the table, so ids of deleted rows are handed out again: the `AUTOINCREMENT` guarantee
/// ("at least one larger than the largest ROWID that has ever before existed in that same table")
/// that the automatic key `"id" integer PRIMARY KEY AUTOINCREMENT` is declared for is lost.
final class ProofES6Tests: MigrationTestCase {
    func test_ES6_aRemakeKeepsTheAutoincrementHighWaterMark() throws {
        let author = Model("Author").field("id", .auto()).field("name", .char(10)).field("weight", .integer().null())
        let migrator = Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(author),
            Migration("0002_weight").after("0001_initial").alterField("Author", "weight", .bigInteger().null())
        )
        try migrator.migrate(db, "app", to: "0001")
        try db.run("INSERT INTO app_author (name) VALUES ('a'), ('b'), ('c')")
        try db.run("DELETE FROM app_author WHERE id = 3")
        try migrator.migrate(db)
        let sequence = try db.scalar("SELECT seq FROM sqlite_sequence WHERE name = 'app_author'") as? Int64
        try db.run("INSERT INTO app_author (name) VALUES ('d')")
        let id = try db.scalar("SELECT id FROM app_author WHERE name = 'd'") as? Int64
        XCTAssertEqual(4, id, "ES6: the row inserted after the remake got id \(id.map(String.init) ?? "nil"), the id of " +
                       "a deleted row; sqlite_sequence held \(sequence.map(String.init) ?? "nil") after the remake instead of 3")
    }
}
