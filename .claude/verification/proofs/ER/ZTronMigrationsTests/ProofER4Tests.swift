import XCTest
import SQLite
@testable import ZTronMigrations

/// SQLite compares identifiers ignoring the case of ASCII letters only: `"ÄRGER"` and `"ärger"` are two
/// tables. `fakeInitial()` must look for the tables of an initial migration the way SQLite does, or it
/// records a migration as applied whose table does not exist.
final class ProofER4Tests: MigrationTestCase {
    private func tableExists(_ name: String) throws -> Bool {
        try db.scalar("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?", name) as? Int64 == 1
    }

    func test_ER4_fakeInitialDoesNotTakeAnotherTableForTheMigrationsOwn() throws {
        try db.run("CREATE TABLE \"ÄRGER\" (\"id\" integer PRIMARY KEY)")
        let grudge = Model("Grudge").field("id", .auto()).table("ärger")
        let migrator = Migrator().app("a", Migration("0001_initial").initial().createModel(grudge))
        try migrator.fakeInitial().migrate(db)
        let recorded = try db.scalar("SELECT count(*) FROM ztron_migrations WHERE app = 'a'") as? Int64
        XCTAssertEqual(1, recorded, "ER4: a.0001_initial is not recorded")
        XCTAssertTrue(try tableExists("ärger"),
                      "ER4: a.0001_initial is recorded as applied, but its table \"ärger\" does not exist; " +
                          "only \"ÄRGER\" does, which SQLite treats as another table")
    }
}
