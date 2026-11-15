import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_autodetector.py, class MigrationSuggestNameTests:
// every test, with operations that carry the name fragments Django's CreateModel, DeleteModel,
// AddConstraint and RunSQL have.

class MigrationSuggestNameTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_794_052_800) // 2026-11-07 12:00:00 UTC
    private let utc = TimeZone(identifier: "UTC") ?? .current

    /// Stands in for `CreateModel(name)`, whose fragment is the model name in lower case.
    private func create(_ name: String) -> Probe {
        Probe(label: "create \(name)", fragment: name.lowercased())
    }

    /// Stands in for `DeleteModel(name)`, whose fragment is `delete_<name>`.
    private func delete(_ name: String) -> Probe {
        Probe(label: "delete \(name)", fragment: "delete_\(name.lowercased())")
    }

    private func suggested(_ migration: Migration) -> String {
        migration.suggestName(now: noon, timeZone: utc)
    }

    func test_suggestName_noOperations() {
        XCTAssertEqual("auto_20261107_1200", suggested(Migration("some_migration")))
    }

    func test_suggestName_noOperationsInitial() {
        XCTAssertEqual("initial", suggested(Migration("some_migration").initial()))
    }

    func test_suggestName_singleOperation() {
        XCTAssertEqual("person", suggested(Migration("0001_initial").appending(create("Person"))))
        XCTAssertEqual("delete_person", suggested(Migration("0002_initial").appending(delete("Person"))))
    }

    func test_suggestName_singleOperationLongName() {
        let long = String(repeating: "A", count: 53)
        XCTAssertEqual(String(repeating: "a", count: 53), suggested(Migration("some_migration").appending(create(long))))
    }

    func test_suggestName_twoOperations() {
        XCTAssertEqual("person_delete_animal",
                       suggested(Migration("some_migration").appending(create("Person")).appending(delete("Animal"))))
    }

    func test_suggestName_twoCreateModels() {
        XCTAssertEqual("person_animal",
                       suggested(Migration("0001_initial").appending(create("Person")).appending(create("Animal"))))
    }

    func test_suggestName_twoCreateModelsWithInitialTrue() {
        XCTAssertEqual("initial", suggested(Migration("0001_initial").initial().appending(create("Person"))
            .appending(create("Animal"))))
    }

    func test_suggestName_manyOperationsSuffix() {
        let migration = Migration("some_migration")
            .appending(create("Person1")).appending(create("Person2")).appending(create("Person3"))
            .appending(delete("Person4")).appending(delete("Person5"))
        XCTAssertEqual("person1_person2_person3_delete_person4_and_more", suggested(migration))
    }

    func test_suggestName_operationWithNoSuggestedName() {
        let migration = Migration("some_migration").appending(create("Person")).runSQL("SELECT 1 FROM person;")
        XCTAssertEqual("auto_20261107_1200", suggested(migration))
    }

    func test_suggestName_operationWithInvalidCharsInSuggestedName() {
        // AddConstraint("Person", UniqueConstraint(name="person.name-*~unique!")) has this fragment.
        let migration = Migration("some_migration")
            .appending(Probe(label: "constraint", fragment: "person_person.name-*~unique!"))
        XCTAssertEqual("person_person_name_unique_", suggested(migration))
    }

    func test_suggestName_noneName() {
        XCTAssertEqual("auto_20261107_1200", suggested(Migration("0001_initial").runSQL("SELECT 1 FROM person;")))
    }

    func test_suggestName_noneNameWithInitialTrue() {
        XCTAssertEqual("initial", suggested(Migration("0001_initial").initial().runSQL("SELECT 1 FROM person;")))
    }

    func test_suggestName_auto() {
        XCTAssertTrue(suggested(Migration("0001_initial")).hasPrefix("auto_"))
    }

    func test_suggestName_explicitlyNotInitialUsesTheOperations() {
        XCTAssertEqual("person", suggested(Migration("0002_x").initial(false).appending(create("Person"))))
    }

    func test_suggestName_ignoresAnEmptyFragment() {
        let migration = Migration("some_migration").appending(Probe(label: "empty", fragment: ""))
        XCTAssertEqual("auto_20261107_1200", suggested(migration))
    }

    func test_suggestName_stopsAtFiftyTwoCharacters() {
        // 26 + 1 + 25 = 52 characters is still a name; one more is not.
        let fits = Migration("m").appending(create(String(repeating: "a", count: 26)))
            .appending(create(String(repeating: "b", count: 25)))
        XCTAssertEqual(52, suggested(fits).count)
        let over = Migration("m").appending(create(String(repeating: "a", count: 26)))
            .appending(create(String(repeating: "b", count: 26)))
        XCTAssertEqual(String(repeating: "a", count: 26) + "_and_more", suggested(over))
    }

    func test_suggestName_usesTheNamesOfTheTriggerAndViewOperations() {
        let migration = Migration("m")
            .createTrigger("Forbid", on: "ztron.Label", "CREATE TRIGGER Forbid")
            .deleteView("Summary")
        XCTAssertEqual("label_forbid_delete_summary", suggested(migration))
    }

    func test_nameTimestamp_isWrittenInTheGivenTimeZone() {
        XCTAssertEqual("20261107_1200", Migration.nameTimestamp(noon, timeZone: utc))
        let rome = TimeZone(identifier: "Europe/Rome") ?? utc
        XCTAssertEqual("20261107_1300", Migration.nameTimestamp(noon, timeZone: rome))
        XCTAssertEqual(13, Migration.nameTimestamp(noon).count)
    }
}
