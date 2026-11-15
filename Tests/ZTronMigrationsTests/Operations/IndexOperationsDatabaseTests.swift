import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the database side of test_add_index,
// test_remove_index, test_rename_index, test_rename_index_unnamed_index,
// test_rename_index_unknown_unnamed_index, test_rename_index_unnamed_index_with_unique_index,
// test_add_func_index, test_remove_func_index and SwappableOperationTests.test_indexes_ignore_swapped.

private typealias Fixtures = FieldOperationFixtures

private let swappedOut = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])

class AddIndexDatabaseTests: FieldOperationTestCase {
    func test_addIndex_createsTheIndexAndDropsItAgain() throws {
        // Django: test_add_index
        let operation = AddIndex(modelName: "Pony", index: Index("test_adin_pony_pink_idx", on: "pink"))
        let state = Fixtures.state("test_adin", Fixtures.pony())
        let newState = try forwards(operation, "test_adin", state)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertFalse(try hasIndex("test_adin_pony", on: ["pink"]))
        try apply(operation, "test_adin", from: state, to: newState)
        XCTAssertEqual(["CREATE INDEX \"test_adin_pony_pink_idx\" ON \"test_adin_pony\" (\"pink\")"], changes)
        XCTAssertTrue(try hasIndex("test_adin_pony", on: ["pink"]))
        // And test reversal
        resetTrace()
        try unapply(operation, "test_adin", from: newState, to: state)
        XCTAssertEqual(["DROP INDEX \"test_adin_pony_pink_idx\""], changes)
        XCTAssertFalse(try hasIndex("test_adin_pony", on: ["pink"]))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addIndex_createsAnIndexOnAnExpression() throws {
        // Django: test_add_func_index
        let app = "test_addfuncin"
        let name = "test_addfuncin_pony_abs_idx"
        let operation = AddIndex(modelName: "Pony", index: Index(name, expressions: Fixtures.weight.absoluteValue))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(1, try newState.model(app, "pony").indexes.count)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertFalse(try indexNames("test_addfuncin_pony").contains(name))
        // Add index.
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(["CREATE INDEX \"test_addfuncin_pony_abs_idx\" ON \"test_addfuncin_pony\" (abs(\"weight\"))"], changes)
        XCTAssertTrue(try indexNames("test_addfuncin_pony").contains(name))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertFalse(try indexNames("test_addfuncin_pony").contains(name))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addIndex_createsAPartialAndADescendingIndex() throws {
        let partial = AddIndex(modelName: "Pony", index: Index("pony_heavy_idx", on: "pink").where(Fixtures.weight > 5))
        let descending = AddIndex(modelName: "Pony", index: Index("pony_order_idx", on: "-weight", "pink"))
        let state = Fixtures.state("app", Fixtures.pony())
        try createTables(state)
        let before = try schemaSnapshot()
        try applyAll([partial, descending], "app", to: state)
        XCTAssertEqual(
            [
                "CREATE INDEX \"pony_heavy_idx\" ON \"app_pony\" (\"pink\") WHERE (\"weight\" > 5.0)",
                "CREATE INDEX \"pony_order_idx\" ON \"app_pony\" (\"weight\" DESC, \"pink\")"
            ],
            changes
        )
        try unapplyAll([partial, descending], "app", from: state)
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addIndex_ignoresASwappedOutModel() throws {
        // Django: SwappableOperationTests.test_indexes_ignore_swapped
        let operation = AddIndex(modelName: "Pony", index: Index("my_name_idx", on: "pink"))
        let state = Fixtures.state("test_adinigsw", Fixtures.pony())
        let newState = try forwards(operation, "test_adinigsw", state)
        // No database queries should be run for swapped models
        try apply(operation, "test_adinigsw", from: state, to: newState, routing: swappedOut)
        try unapply(operation, "test_adinigsw", from: newState, to: state, routing: swappedOut)
        XCTAssertEqual([], changes)
    }

    func test_addIndex_needsItsModelInTheStateItLooksAt() throws {
        let operation = AddIndex(modelName: "Pony", index: Index("my_name_idx", on: "pink"))
        let state = Fixtures.state("app", Fixtures.pony())
        assertThrows("No installed app with label 'app' has a model named 'Pony'.",
                     try apply(operation, "app", from: state, to: ProjectState()))
        assertThrows("No installed app with label 'app' has a model named 'Pony'.",
                     try unapply(operation, "app", from: ProjectState(), to: state))
    }
}

class RemoveIndexDatabaseTests: FieldOperationTestCase {
    private func indexedPony() -> Model {
        Fixtures.pony().index(Index("pony_test_idx", on: "pink", "weight"))
    }

    func test_removeIndex_dropsTheIndexAndRestoresIt() throws {
        // Django: test_remove_index
        let operation = RemoveIndex(modelName: "Pony", name: "pony_test_idx")
        let state = Fixtures.state("test_rmin", indexedPony())
        let newState = try forwards(operation, "test_rmin", state)
        XCTAssertEqual(0, try newState.model("test_rmin", "pony").indexes.count)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertTrue(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        // Test the database alteration
        try apply(operation, "test_rmin", from: state, to: newState)
        XCTAssertEqual(["DROP INDEX \"pony_test_idx\""], changes)
        XCTAssertFalse(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        // And test reversal
        try unapply(operation, "test_rmin", from: newState, to: state)
        XCTAssertTrue(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_removeIndex_isFollowedByTheRemovalOfAFieldOfTheIndex() throws {
        // Django: test_remove_index, "Also test a field dropped with index - sqlite remake issue"
        let operations: [any MigrationOperation] = [
            RemoveIndex(modelName: "Pony", name: "pony_test_idx"),
            RemoveField(modelName: "Pony", name: "pink")
        ]
        let state = Fixtures.state("test_rmin", indexedPony())
        try createTables(state)
        let before = try schemaShape()
        XCTAssertTrue(try columnNames("test_rmin_pony").contains("pink"))
        XCTAssertTrue(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        // Test database alteration
        try applyAll(operations, "test_rmin", to: state)
        XCTAssertFalse(try columnNames("test_rmin_pony").contains("pink"))
        XCTAssertFalse(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        // And test reversal
        try unapplyAll(operations, "test_rmin", from: state)
        XCTAssertTrue(try hasIndex("test_rmin_pony", on: ["pink", "weight"]))
        XCTAssertEqual(before, try schemaShape())
    }

    func test_removeIndex_dropsAnIndexOnAnExpression() throws {
        // Django: test_remove_func_index
        let app = "test_rmfuncin"
        let name = "test_rmfuncin_pony_abs_idx"
        let operation = RemoveIndex(modelName: "Pony", name: name)
        let state = Fixtures.state(app, Fixtures.pony().index(Index(name, expressions: Fixtures.weight.absoluteValue)))
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(0, try newState.model(app, "pony").indexes.count)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertTrue(try indexNames("test_rmfuncin_pony").contains(name))
        // Remove index.
        try apply(operation, app, from: state, to: newState)
        XCTAssertFalse(try indexNames("test_rmfuncin_pony").contains(name))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertTrue(try indexNames("test_rmfuncin_pony").contains(name))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_removeIndex_ignoresASwappedOutModel() throws {
        // Django: SwappableOperationTests.test_indexes_ignore_swapped
        let operation = RemoveIndex(modelName: "Pony", name: "pony_test_idx")
        let state = Fixtures.state("test_rminigsw", indexedPony())
        let newState = try forwards(operation, "test_rminigsw", state)
        try apply(operation, "test_rminigsw", from: state, to: newState, routing: swappedOut)
        try unapply(operation, "test_rminigsw", from: newState, to: state, routing: swappedOut)
        XCTAssertEqual([], changes)
    }

    func test_removeIndex_needsTheIndexInTheStateItLooksAt() throws {
        let operation = RemoveIndex(modelName: "Pony", name: "pony_test_idx")
        let with = Fixtures.state("app", indexedPony())
        let without = Fixtures.state("app", Fixtures.pony())
        try createTables(with)
        // Forwards the index comes from the state before, backwards from the state after it is restored.
        assertThrows("No index named pony_test_idx on model Pony", try apply(operation, "app", from: without, to: with))
        assertThrows("No index named pony_test_idx on model Pony",
                     try unapply(operation, "app", from: with, to: without))
        XCTAssertEqual([], changes)
    }
}

class RenameIndexDatabaseTests: FieldOperationTestCase {
    /// The model of Django's unnamed index tests.
    private func ponyIndexedTogether() -> Model {
        Model("Pony").field("id", .auto()).field("pink", .integer().default(3)).field("weight", .float())
            .indexTogether("weight", "pink")
    }

    func test_renameIndex_dropsAndCreatesTheIndexBothWays() throws {
        // Django: test_rename_index
        let app = "test_rnin"
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "pony_pink_idx")
        let state = Fixtures.state(app, Fixtures.pony().index(Index("pony_pink_idx", on: "pink")))
        let newState = try forwards(operation, app, state)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertEqual(["pony_pink_idx"], try indexNames("test_rnin_pony"))
        // Rename index. SQLite cannot rename one, so it takes Django's two queries.
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(
            [
                "DROP INDEX \"pony_pink_idx\"",
                "CREATE INDEX \"new_pony_test_idx\" ON \"test_rnin_pony\" (\"pink\")"
            ],
            changes
        )
        XCTAssertEqual(["new_pony_test_idx"], try indexNames("test_rnin_pony"))
        // Reversal.
        resetTrace()
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual(
            [
                "DROP INDEX \"new_pony_test_idx\"",
                "CREATE INDEX \"pony_pink_idx\" ON \"test_rnin_pony\" (\"pink\")"
            ],
            changes
        )
        XCTAssertEqual(["pony_pink_idx"], try indexNames("test_rnin_pony"))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_renameIndex_namesAnUnnamedIndex() throws {
        // Django: test_rename_index_unnamed_index
        let app = "test_rninui"
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])
        let state = Fixtures.state(app, ponyIndexedTogether())
        let newState = try forwards(operation, app, state)
        try createTables(state)
        XCTAssertFalse(try indexNames("test_rninui_pony").contains("new_pony_test_idx"))
        XCTAssertTrue(try hasIndex("test_rninui_pony", on: ["weight", "pink"]))
        // Rename index.
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(["new_pony_test_idx"], try indexNames("test_rninui_pony"))
        XCTAssertEqual(["weight", "pink"], try indexes("test_rninui_pony")["new_pony_test_idx"])
        // Reverse is a no-op.
        let idle = try idleSession()
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual(idle, executed)
        XCTAssertEqual(["new_pony_test_idx"], try indexNames("test_rninui_pony"))
        // Reapply, RenameIndex operation is a noop when the old and new name match.
        resetTrace()
        try apply(operation, app, from: newState, to: state)
        XCTAssertEqual([], changes)
        XCTAssertEqual(["new_pony_test_idx"], try indexNames("test_rninui_pony"))
    }

    func test_renameIndex_failsWhenNoUnnamedIndexCoversTheFields() throws {
        // Django: test_rename_index_unknown_unnamed_index
        let app = "test_rninuui"
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        try createTables(state)
        assertThrows("Found wrong number (0) of indexes for test_rninuui_pony(weight, pink).",
                     try apply(operation, app, from: state, to: newState))
        XCTAssertEqual([], changes)
    }

    func test_renameIndex_failsWhenSeveralIndexesCoverTheFields() throws {
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])
        let state = Fixtures.state("app", ponyIndexedTogether().index(Index("pony_twin_idx", on: "weight", "pink")))
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        assertThrows("Found wrong number (2) of indexes for app_pony(weight, pink).",
                     try apply(operation, "app", from: state, to: newState))
    }

    func test_renameIndex_tellsAnUnnamedIndexFromAUniqueOne() throws {
        // Django: test_rename_index_unnamed_index_with_unique_index
        let app = "test_rninuniwui"
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])
        let state = Fixtures.state(app, ponyIndexedTogether().uniqueTogether("weight", "pink"))
        let newState = try forwards(operation, app, state)
        try createTables(state)
        XCTAssertFalse(try indexNames("test_rninuniwui_pony").contains("new_pony_test_idx"))
        XCTAssertEqual(2, try indexNames("test_rninuniwui_pony").count)
        // Rename index.
        try apply(operation, app, from: state, to: newState)
        XCTAssertTrue(try indexNames("test_rninuniwui_pony").contains("new_pony_test_idx"))
        XCTAssertEqual(2, try indexNames("test_rninuniwui_pony").count)
        // The unique index is the other one, and still there.
        try db.run("INSERT INTO test_rninuniwui_pony (pink, weight) VALUES (1, 1.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO test_rninuniwui_pony (pink, weight) VALUES (1, 1.0)"))
    }

    func test_renameIndex_findsAnUnnamedIndexByItsColumns() throws {
        // The fields of the operation are translated to the columns they are stored in.
        let pony = Model("Pony").field("id", .auto()).field("pink", .integer().column("rosa")).field("weight", .float())
            .indexTogether("weight", "pink")
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])
        let state = Fixtures.state("app", pony)
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        try apply(operation, "app", from: state, to: newState)
        XCTAssertEqual(["weight", "rosa"], try indexes("app_pony")["new_pony_test_idx"])
        // A field the model before does not have is an error.
        let missing = RenameIndex(modelName: "Pony", newName: "other_idx", oldFields: ["weight", "height"])
        assertThrows("Pony has no field named 'height'", try apply(missing, "app", from: state, to: newState))
    }

    func test_renameIndex_ignoresASwappedOutModel() throws {
        let named = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "pony_pink_idx")
        let state = Fixtures.state("app", Fixtures.pony().index(Index("pony_pink_idx", on: "pink")))
        let newState = try forwards(named, "app", state)
        try apply(named, "app", from: state, to: newState, routing: swappedOut)
        try unapply(named, "app", from: newState, to: state, routing: swappedOut)
        XCTAssertEqual([], changes)
    }

    func test_renameIndex_needsTheIndexesInTheStatesItLooksAt() throws {
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "pony_pink_idx")
        let with = Fixtures.state("app", Fixtures.pony().index(Index("pony_pink_idx", on: "pink")))
        let without = Fixtures.state("app", Fixtures.pony())
        try createTables(with)
        // The old index comes from the state before, the new one from the state after.
        assertThrows("No index named pony_pink_idx on model Pony", try apply(operation, "app", from: without, to: with))
        assertThrows("No index named new_pony_test_idx on model Pony", try apply(operation, "app", from: with, to: with))
        XCTAssertEqual([], changes)
    }

    func test_renameIndex_needsAnOldNameOrOldFieldsToTouchTheDatabase() throws {
        // Django raises these when the operation is constructed; here every entry point does.
        let state = Fixtures.state("app", Fixtures.pony())
        let neither = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx")
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try apply(neither, "app", from: state, to: state))
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try unapply(neither, "app", from: state, to: state))
        let both = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "old", oldFields: ["pink"])
        assertThrows("RenameIndex.old_name and old_fields are mutually exclusive.",
                     try apply(both, "app", from: state, to: state))
        assertThrows("RenameIndex.old_name and old_fields are mutually exclusive.",
                     try unapply(both, "app", from: state, to: state))
    }
}
