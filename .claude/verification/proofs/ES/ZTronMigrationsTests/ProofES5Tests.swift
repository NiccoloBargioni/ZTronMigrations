import XCTest
import SQLite
@testable import ZTronMigrations

/// ES5: the identifier scan that finds the triggers and views depending on a table splits an unquoted
/// identifier at the first character that Swift does not call a letter or a number, while SQLite takes
/// every non-ASCII character as part of an identifier. A view that names the table `col·lecció`
/// without quotes is not taken down, so the remake fails at its `ALTER TABLE ... RENAME` with "error in
/// view ...: no such table". In a non-atomic migration the old table has already been dropped at that
/// point, so the table is left behind as `new__col·lecció` and its name no longer exists.
final class ProofES5Tests: MigrationTestCase {
    private let table = "col·lecció"

    private func migrator(atomic: Bool) -> Migrator {
        let piece = Model("Piece").field("id", .auto()).field("name", .char(20)).field("year", .integer().null()).table(table)
        let widen = Migration("0003_year").after("0002_names").alterField("Piece", "year", .bigInteger().null())
        return Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(piece),
            Migration("0002_names").after("0001_initial")
                .createView("piece_names", "CREATE VIEW piece_names AS SELECT name FROM \(table)", dependsOn: ["Piece"]),
            atomic ? widen : widen.nonAtomic()
        )
    }

    private func objects() throws -> [String] {
        try db.prepare("SELECT type || ' ' || name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name")
            .compactMap { $0[0] as? String }
    }

    func test_ES5_aRemakeKeepsAViewThatNamesTheTableWithoutQuotes() throws {
        let migrator = migrator(atomic: true)
        try migrator.migrate(db, "app", to: "0002")
        try db.run("INSERT INTO \"\(table)\" (name) VALUES ('Mural')")
        do {
            try migrator.migrate(db)
        } catch {
            XCTFail("ES5: the remake of \(table) failed with \"\(error)\"")
        }
        let names = (try? db.prepare("SELECT name FROM piece_names").compactMap { $0[0] as? String }) ?? []
        let objects = try objects()
        XCTAssertEqual(["Mural"], names, "ES5: the view no longer reads the table; objects are \(objects)")
    }

    func test_ES5_aNonAtomicRemakeLeavesTheTableUnderItsName() throws {
        let migrator = migrator(atomic: false)
        try migrator.migrate(db, "app", to: "0002")
        try db.run("INSERT INTO \"\(table)\" (name) VALUES ('Mural')")
        var outcome = "success"
        do {
            try migrator.migrate(db)
        } catch {
            outcome = "\"\(error)\""
        }
        let tables = try tableNames()
        let objects = try objects()
        XCTAssertTrue(tables.contains(table), "ES5: after \(outcome) the table \(table) is gone; the objects are \(objects)")
    }
}
