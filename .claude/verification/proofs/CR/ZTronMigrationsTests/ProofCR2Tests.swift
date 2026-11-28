import SQLite
import XCTest
@testable import ZTronMigrations

/// `Migrator.validate()` lists "an operation that does not fit the state the earlier migrations leave
/// behind" among the mistakes it finds, and promises: "Every verb performs the same checks before it
/// touches a database". CONTRIBUTING: "Mistakes are reported by the first verb, as a `MigrationError`."
final class ProofCR2Tests: MigrationTestCase {
    /// 0002 adds a field to a model that no migration creates.
    private let migrator = Migrator().app(
        "library",
        Migration("0001_initial").createModel(Model("Author").field("name", .char(100))),
        Migration("0002_ghost").after("0001_initial").addField("Ghost", "name", .char(100))
    )

    private func outcome(_ body: () throws -> Any) -> String {
        do {
            return "returned \(try body())"
        } catch {
            return "threw \(error)"
        }
    }

    func test_CR2_migrateReportsTheMistakeBeforeTouchingTheDatabase() throws {
        let validation = outcome { try migrator.validate() }
        let migration = outcome { try migrator.migrate(db).map(\.description) }
        let recorded = try history()
        let tables = try schemaTables()
        XCTAssertTrue(validation.hasPrefix("threw "), "CR2: validate() \(validation)")
        XCTAssertEqual(validation, migration, "CR2: migrate(db) \(migration)")
        XCTAssertEqual([], recorded, "CR2: migrate(db) recorded \(recorded) before it reported the mistake")
        XCTAssertEqual([], tables, "CR2: migrate(db) created \(tables) before it reported the mistake")
    }

    func test_CR2_planReportsTheMistakeValidateFinds() {
        let validation = outcome { try migrator.validate() }
        let planned = outcome { try migrator.plan(db).map(\.description) }
        XCTAssertTrue(validation.hasPrefix("threw "), "CR2: validate() \(validation)")
        XCTAssertEqual(validation, planned, "CR2: plan(db) \(planned)")
    }
}
