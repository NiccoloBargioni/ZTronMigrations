import XCTest
import SQLite
@testable import ZTronMigrations

/// ES4: before a remake that removes or renames a column, the editor refuses when a dependent trigger
/// or view "mentions" the column, and a mention is any bare word of the statement, keywords included.
/// Every trigger the fork's `createTrigger` builds contains `FOR EACH ROW` and `BEGIN ... END`, so a
/// column named `end` (or `row`, `each`, `begin`, ...) can never be removed by a remake from a table
/// that has a trigger, although the trigger does not use it. SQLite's own check (`ALTER TABLE ...
/// DROP COLUMN`, which the editor uses when the column is not indexed) accepts the same removal.
final class ProofES4Tests: MigrationTestCase {
    private let start = SQLite.Expression<Int>("start")

    private func triggers() throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'trigger' ORDER BY name").compactMap { $0[0] as? String }
    }

    func test_ES4_removingAnIndexedColumnNamedEndKeepsATriggerThatDoesNotUseIt() throws {
        let booking = Model("Booking")
            .field("id", .auto())
            .field("start", .integer())
            .field("end", .integer().null().indexed())
        let checkSQL = Table("app_booking").createTrigger("booking_start_check", .before, .insert, when: NEW[start] < 0) {
            raise(.abort, "a booking cannot start before zero")
        }
        let migrator = Migrator().app(
            "app",
            Migration("0001_initial").initial().createModel(booking),
            Migration("0002_check").after("0001_initial").createTrigger("booking_start_check", on: "Booking", checkSQL),
            Migration("0003_no_end").after("0002_check").removeField("Booking", "end")
        )
        try migrator.migrate(db, "app", to: "0002")
        try db.run("INSERT INTO app_booking (start, \"end\") VALUES (1, 2)")
        do {
            try migrator.migrate(db)
        } catch {
            XCTFail("ES4: removing column \"end\", which trigger booking_start_check (\(checkSQL)) never uses, " +
                    "failed with \"\(error)\"")
        }
        let columns = try columnNames("app_booking")
        let triggers = try triggers()
        XCTAssertEqual(["id", "start"], columns, "ES4: columns are \(columns)")
        XCTAssertEqual(["booking_start_check"], triggers, "ES4: triggers are \(triggers)")
    }
}
