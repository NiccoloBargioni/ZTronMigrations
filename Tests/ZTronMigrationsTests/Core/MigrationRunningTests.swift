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

// Ported from Django 6.1.3, tests/migrations/test_operations.py: test_run_python_atomic, which is a
// test of Migration.apply and Migration.unapply. The rest of this class pins what migration.py does
// and Django's own tests reach only through the executor: the order of the calls, the states each
// operation gets, the comments of collected SQL and the message for an irreversible operation.

class MigrationApplyTests: PonyTestCase {
    private struct Hated: Error, Equatable {}

    /// Inserts a pony and then fails, like `inner_method` in Django's test.
    private static let hatePonies = MigrationCode("Ponies.hate") { context in
        _ = try context.connection.run("INSERT INTO test_app_pony (pink, weight) VALUES (1, 3.55)")
        throw Hated()
    }

    private func migration(_ name: String = "0002_test") -> Migration {
        Migration(name).bound(to: app)
    }

    // MARK: apply

    func test_apply_runsTheOperationsInOrderBetweenTheirStates() throws {
        let log = CallLog()
        let migration = migration()
            .appending(Probe(label: "one", model: probeModel("Stable"), log: log))
            .appending(Probe(label: "two", log: log))
            .appending(Probe(label: "three", model: probeModel("Rider"), log: log))
        let after = try db.schemaEditor { try migration.apply(state, $0) }
        XCTAssertEqual(["Pony", "Stable", "Rider"], modelNames(after))
        XCTAssertEqual([
            "forwards one [Pony]->[Pony,Stable]",
            "forwards two [Pony,Stable]->[Pony,Stable]",
            "forwards three [Pony,Stable]->[Pony,Stable,Rider]"
        ], log.all)
        XCTAssertEqual(["Pony"], modelNames(state), "the state that was passed in is a value and stays as it was")
    }

    func test_apply_executesThroughTheEditor() throws {
        let migration = migration()
            .runSQL("INSERT INTO test_app_pony (pink, weight) VALUES (1, 1)")
            .runSwift { context in try context.execute("INSERT INTO test_app_pony (pink, weight) VALUES (2, 2)") }
        _ = try db.schemaEditor { try migration.apply(state, $0) }
        XCTAssertEqual(2, ponies)
    }

    func test_apply_collectsDjangosComments() throws {
        let migration = migration()
            .runSQL("INSERT INTO test_app_pony (pink, weight) VALUES (1, 1); SELECT 1")
            .appending(Probe(label: "Does nothing"))
            .runSwift { _ in XCTFail("code must not run while SQL is collected") }
            .appending(Probe(label: "Not SQL", model: probeModel("Hidden"), writesSQL: false))
        let (collected, after) = try db.schemaEditor(collectSQL: true) { editor in
            let after = try migration.apply(state, editor, collectSQL: true)
            return (editor.collectedSQL, after)
        }
        XCTAssertEqual([
            "--", "-- Raw SQL operation", "--",
            "INSERT INTO test_app_pony (pink, weight) VALUES (1, 1);", "SELECT 1;",
            "--", "-- Does nothing", "--", "-- (no-op)",
            "--", "-- Raw Swift operation", "--", "-- THIS OPERATION CANNOT BE WRITTEN AS SQL",
            "--", "-- Not SQL", "--", "-- THIS OPERATION CANNOT BE WRITTEN AS SQL"
        ], collected)
        XCTAssertEqual(0, ponies)
        XCTAssertEqual(["Pony"], modelNames(after), "as in Django, an operation that is skipped does not change the state")
    }

    func test_apply_withoutCollectingWritesNoComments() throws {
        let collected = try db.schemaEditor(collectSQL: true) { editor in
            _ = try migration().runSQL("SELECT 1").appending(Probe(label: "quiet")).apply(state, editor)
            return editor.collectedSQL
        }
        XCTAssertEqual(["SELECT 1;"], collected)
    }

    // Django: test_run_python_atomic, the `can_rollback_ddl` branch, which is SQLite's.
    func test_apply_inAnAtomicSessionRollsEverythingBack() {
        let atomic = migration().runSwift(Self.hatePonies, reverse: Self.hatePonies)
        let nonAtomic = migration().runSwift(Self.hatePonies, reverse: Self.hatePonies, atomic: false)
        for migration in [atomic, nonAtomic] {
            XCTAssertThrowsError(try db.schemaEditor { try migration.apply(state, $0) }) { error in
                XCTAssertEqual(Hated(), error as? Hated)
            }
            XCTAssertEqual(0, ponies)
            XCTAssertThrowsError(try db.schemaEditor { try migration.unapply(state, $0) }) { error in
                XCTAssertEqual(Hated(), error as? Hated)
            }
            XCTAssertEqual(0, ponies)
        }
    }

    func test_apply_inANonAtomicSessionWrapsOnlyAtomicOperations() throws {
        // Without a transaction around the migration, what an operation wrote before it failed stays,
        // unless the operation is atomic: by its own choice, or by following an atomic migration.
        let cases: [(migration: Migration, expected: Int64)] = [
            (migration().runSwift(Self.hatePonies), 0),
            (migration().runSwift(Self.hatePonies, atomic: true), 0),
            (migration().runSwift(Self.hatePonies, atomic: false), 1),
            (migration().nonAtomic().runSwift(Self.hatePonies), 1),
            (migration().nonAtomic().runSwift(Self.hatePonies, atomic: true), 0),
            (migration().nonAtomic().runSwift(Self.hatePonies, atomic: false), 1),
            (migration().appending(Probe(label: "plain", statement: "INSERT INTO test_app_pony (pink, weight) VALUES (9, 9)",
                                         failure: .invalid("stop"))), 1)
        ]
        for (index, entry) in cases.enumerated() {
            try db.execute("DELETE FROM test_app_pony")
            XCTAssertThrowsError(try db.schemaEditor(atomic: false) { try entry.migration.apply(state, $0) })
            XCTAssertEqual(entry.expected, ponies, "case \(index)")
            XCTAssertFalse(db.isInTransaction, "case \(index)")
        }
    }

    func test_unapply_inANonAtomicSessionWrapsOnlyAtomicOperations() throws {
        let cases: [(migration: Migration, expected: Int64)] = [
            (migration().runSwift(.noop, reverse: Self.hatePonies), 0),
            (migration().runSwift(.noop, reverse: Self.hatePonies, atomic: false), 1),
            (migration().nonAtomic().runSwift(.noop, reverse: Self.hatePonies), 1),
            (migration().nonAtomic().runSwift(.noop, reverse: Self.hatePonies, atomic: true), 0)
        ]
        for (index, entry) in cases.enumerated() {
            try db.execute("DELETE FROM test_app_pony")
            XCTAssertThrowsError(try db.schemaEditor(atomic: false) { try entry.migration.unapply(state, $0) })
            XCTAssertEqual(entry.expected, ponies, "case \(index)")
            XCTAssertFalse(db.isInTransaction, "case \(index)")
        }
    }

    func test_apply_commitsWhatAnAtomicOperationDidInANonAtomicSession() throws {
        let code = MigrationCode("Ponies.insert") { context in
            _ = try context.connection.run("INSERT INTO test_app_pony (pink, weight) VALUES (1, 3.55)")
        }
        _ = try db.schemaEditor(atomic: false) { try migration().runSwift(code, atomic: true).apply(state, $0) }
        XCTAssertEqual(1, ponies)
        XCTAssertFalse(db.isInTransaction)
    }

    // MARK: unapply

    func test_unapply_runsTheOperationsBackwardsInReverseOrder() throws {
        let log = CallLog()
        let migration = migration()
            .appending(Probe(label: "one", model: probeModel("Stable"), log: log))
            .appending(Probe(label: "two", log: log))
            .appending(Probe(label: "three", model: probeModel("Rider"), log: log))
        let before = try db.schemaEditor { try migration.unapply(state, $0) }
        XCTAssertEqual(state, before)
        XCTAssertEqual([
            "backwards three [Pony,Stable,Rider]->[Pony,Stable]",
            "backwards two [Pony,Stable]->[Pony,Stable]",
            "backwards one [Pony,Stable]->[Pony]"
        ], log.all)
    }

    func test_unapply_refusesAnIrreversibleOperationBeforeRunningAnything() {
        let log = CallLog()
        let migration = migration("0003_irreversible")
            .appending(Probe(label: "first", log: log))
            .runSQL("DROP TABLE test_app_pony")
            .appending(Probe(label: "last", log: log))
        assertThrows("Operation <RunSQL 'DROP TABLE test_app_pony'> in test_app.0003_irreversible is not reversible",
                     try db.schemaEditor { try migration.unapply(state, $0) })
        XCTAssertThrowsError(try db.schemaEditor { try migration.unapply(state, $0) }) { error in
            guard case .irreversible? = error as? MigrationError else {
                return XCTFail("expected MigrationError.irreversible, got \(error)")
            }
        }
        XCTAssertTrue(log.all.isEmpty)
        XCTAssertEqual(["test_app_pony"], try tableNames())
        assertThrows("Operation <Probe stuck> in test_app.0002_test is not reversible",
                     try db.schemaEditor { try self.migration().appending(Probe(label: "stuck", isReversible: false))
                         .unapply(state, $0) })
    }

    func test_unapply_collectsDjangosComments() throws {
        let migration = migration()
            .runSQL("SELECT 1", reverse: "SELECT 2")
            .appending(Probe(label: "Does nothing"))
            .runSwift(.noop, reverse: MigrationCode("fail") { _ in XCTFail("code must not run while SQL is collected") })
        let collected = try db.schemaEditor(collectSQL: true) { editor in
            _ = try migration.unapply(state, editor, collectSQL: true)
            return editor.collectedSQL
        }
        XCTAssertEqual([
            "--", "-- Raw Swift operation", "--", "-- THIS OPERATION CANNOT BE WRITTEN AS SQL",
            "--", "-- Does nothing", "--", "-- (no-op)",
            "--", "-- Raw SQL operation", "--", "SELECT 2;"
        ], collected)
    }

    func test_unapply_undoesWhatApplyDid() throws {
        let migration = migration().runSQL("CREATE TABLE i_love_ponies (id int)", reverse: "DROP TABLE i_love_ponies")
        _ = try db.schemaEditor { try migration.apply(state, $0) }
        XCTAssertEqual(["i_love_ponies", "test_app_pony"], try tableNames())
        _ = try db.schemaEditor { try migration.unapply(state, $0) }
        XCTAssertEqual(["test_app_pony"], try tableNames())
    }
}
