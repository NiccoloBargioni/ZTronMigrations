import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the state side of test_add_index,
// test_remove_index, test_rename_index, test_rename_index_arguments, test_rename_index_unnamed_index,
// test_add_index_state_forwards, test_remove_index_state_forwards, test_rename_index_state_forwards,
// test_rename_index_state_forwards_unnamed_index and test_add_func_index. The database side is in
// IndexOperationsDatabaseTests.swift.

private typealias Fixtures = FieldOperationFixtures

class AddIndexTests: FieldOperationTestCase {
    private let index = Index("test_adin_pony_pink_idx", on: "pink")

    func test_addIndex_requiresAName() {
        assertThrows(
            "Indexes passed to AddIndex operations require a name argument. <Index: fields=['pink']> doesn't have one.",
            try AddIndex(modelName: "Pony", index: Index("", on: "pink")).validate()
        )
        XCTAssertNoThrow(try AddIndex(modelName: "Pony", index: index).validate())
    }

    func test_addIndex_runsDjangosIndexChecks() {
        let weight = Fixtures.weight
        assertThrows("An index must be named to use condition.",
                     try AddIndex(modelName: "Pony", index: Index("", on: "pink").where(weight > 0)).validate())
        assertThrows("At least one field or expression is required to define an index.",
                     try AddIndex(modelName: "Pony", index: Index("idx", on: [])).validate())
        let mixed = Index(name: "idx", fields: ["pink"], expressions: [SQLFragment(weight.absoluteValue)])
        assertThrows("Index.fields and expressions are mutually exclusive.",
                     try AddIndex(modelName: "Pony", index: mixed).validate())
        assertThrows("An index must be named to use expressions.",
                     try AddIndex(modelName: "Pony", index: Index("", expressions: weight.absoluteValue)).validate())
    }

    // §2.3: the operation throws the first issue of its index, before Django's checks.
    func test_addIndex_throwsTheFirstIssueOfItsIndex() {
        var index = Index("", on: [])
        index.issues = ["first", "second"]
        assertThrows("first", try AddIndex(modelName: "Pony", index: index).validate())
        XCTAssertNotEqual(AddIndex(modelName: "Pony", index: index), AddIndex(modelName: "Pony", index: Index("", on: [])))
    }

    // §4.y: a typed index's issues reach validate().
    func test_addIndex_throwsTheIssueOfATypedIndex() {
        let weight = SQLite.Expression<Int>("weight")
        assertThrows("'abs(\"weight\")' does not name a field of index 'idx': a field is named by its column, " +
                        "SQLite.Expression<V>(name), bare. An index on expressions is declared with Index(_:expressions:).",
                     try AddIndex(modelName: "Pony", index: Index("idx", on: weight.absoluteValue)).validate())
        assertThrows("The SQL of index 'idx' is the bound value 'abs(weight)', not an expression: a Swift value passed as " +
                        "SQL is bound, not parsed. Write it with the SQLite.swift DSL.",
                     try AddIndex(modelName: "Pony", index: Index("idx", expressions: "abs(weight)")).validate())
        XCTAssertNoThrow(try AddIndex(modelName: "Pony", index: Index("idx", on: weight)).validate())
    }

    func test_addIndex_validatesItsFragments() {
        let broken = SQLite.Expression<Bool>("\"weight\" > ? OR \"pink\" = ?", [1])
        assertThrows(
            "The SQL fragment '\"weight\" > ? OR \"pink\" = ?' of model Pony must contain exactly one '?' per " +
                "bound value, and only as a placeholder.",
            try AddIndex(modelName: "Pony", index: Index("idx", on: "pink").where(broken)).validate()
        )
        XCTAssertThrowsError(try AddIndex(modelName: "Pony", index: Index("idx", expressions: broken)).validate())
    }

    func test_addIndex_describesItself() {
        let operation = AddIndex(modelName: "Pony", index: index)
        XCTAssertEqual("Create index test_adin_pony_pink_idx on field(s) pink of model Pony", operation.describe())
        XCTAssertEqual("+ Create index test_adin_pony_pink_idx on field(s) pink of model Pony",
                       operation.formattedDescription())
        XCTAssertEqual("pony_test_adin_pony_pink_idx", operation.migrationNameFragment)
        XCTAssertEqual(.addition, operation.category)
        XCTAssertEqual("pony", operation.modelNameLower)
        let multi = AddIndex(modelName: "Pony", index: Index("Pony_Test_IDX", on: "pink", "-weight"))
        XCTAssertEqual("Create index Pony_Test_IDX on field(s) pink, -weight of model Pony", multi.describe())
        XCTAssertEqual("pony_pony_test_idx", multi.migrationNameFragment)
    }

    func test_addIndex_describesAnExpressionIndex() {
        // Django: test_add_func_index, where the expression prints as `Abs(F(weight))`.
        let operation = AddIndex(modelName: "Pony", index: Index("test_addfuncin_pony_abs_idx",
                                                                 expressions: Fixtures.weight.absoluteValue,
                                                                 Fixtures.pink))
        XCTAssertEqual("Create index test_addfuncin_pony_abs_idx on abs(\"weight\"), \"pink\" on model Pony",
                       operation.describe())
        XCTAssertEqual("pony_test_addfuncin_pony_abs_idx", operation.migrationNameFragment)
        XCTAssertNoThrow(try operation.validate())
    }

    func test_addIndex_addsTheIndexToTheState() throws {
        let state = Fixtures.state("test_adin", Fixtures.pony())
        let newState = try forwards(AddIndex(modelName: "Pony", index: index), "test_adin", state)
        XCTAssertEqual([index], try newState.model("test_adin", "pony").indexes)
        XCTAssertEqual([], try state.model("test_adin", "pony").indexes)
    }

    func test_addIndex_needsItsModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'app' has a model named 'pony'.",
                     try AddIndex(modelName: "Pony", index: index).stateForwards("app", &state))
    }

    func test_addIndex_mayReferToAnything() {
        // Django's IndexOperation keeps the base class's answers.
        let operation = AddIndex(modelName: "Pony", index: index)
        XCTAssertTrue(operation.referencesModel("Whatever", "migrations"))
        XCTAssertTrue(operation.referencesField("Whatever", "whatever", "migrations"))
    }

    func test_addIndex_cancelsWithItsRemoval() {
        let operation = AddIndex(modelName: "Pony", index: index)
        XCTAssertEqual(0, replacement(operation, RemoveIndex(modelName: "Pony", name: "test_adin_pony_pink_idx"))?.count)
        XCTAssertNil(replacement(operation, RemoveIndex(modelName: "Pony", name: "other")))
        XCTAssertTrue(blocks(operation, RemoveIndex(modelName: "Pony", name: "other")))
    }

    func test_addIndex_takesTheNameOfALaterRename() {
        let operation = AddIndex(modelName: "Pony", index: index)
        let rename = RenameIndex(modelName: "Pony", newName: "new_name", oldName: "test_adin_pony_pink_idx")
        XCTAssertTrue(sameOperations([AddIndex(modelName: "Pony", index: Index("new_name", on: "pink"))],
                                     replacement(operation, rename) ?? []))
        XCTAssertNil(replacement(operation, RenameIndex(modelName: "Pony", newName: "new_name", oldName: "other")))
        XCTAssertNil(replacement(operation, RenameIndex(modelName: "Pony", newName: "new_name", oldFields: ["pink"])))
        XCTAssertTrue(sameOperations([operation], replacement(operation, Fixtures.Elidable()) ?? []))
    }

    func test_addIndex_comparesByValue() {
        XCTAssertEqual(AddIndex(modelName: "Pony", index: index), AddIndex(modelName: "Pony", index: index))
        XCTAssertNotEqual(AddIndex(modelName: "Pony", index: index),
                          AddIndex(modelName: "Pony", index: Index("test_adin_pony_pink_idx", on: "weight")))
    }
}

class RemoveIndexTests: FieldOperationTestCase {
    private let operation = RemoveIndex(modelName: "Pony", name: "pony_test_idx")

    func test_removeIndex_describesItself() {
        XCTAssertEqual("Remove index pony_test_idx from Pony", operation.describe())
        XCTAssertEqual("- Remove index pony_test_idx from Pony", operation.formattedDescription())
        XCTAssertEqual("remove_pony_pony_test_idx", operation.migrationNameFragment)
        XCTAssertEqual("remove_pony_idx", RemoveIndex(modelName: "PONY", name: "IDX").migrationNameFragment)
        XCTAssertEqual(.removal, operation.category)
        XCTAssertNoThrow(try operation.validate())
    }

    func test_removeIndex_removesTheIndexFromTheState() throws {
        let pony = Fixtures.pony().index(Index("pony_test_idx", on: "pink", "weight"))
        let newState = try forwards(operation, "test_rmin", Fixtures.state("test_rmin", pony))
        XCTAssertEqual([], try newState.model("test_rmin", "pony").indexes)
    }

    func test_removeIndex_leavesOtherIndexesAlone() throws {
        let pony = Fixtures.pony().index(Index("other_idx", on: "pink"))
        let newState = try forwards(operation, "app", Fixtures.state("app", pony))
        XCTAssertEqual(["other_idx"], try newState.model("app", "pony").indexes.map(\.name))
    }

    func test_removeIndex_reducesOnlyByTheElidableRule() {
        XCTAssertTrue(blocks(operation, RemoveIndex(modelName: "Pony", name: "pony_test_idx")))
        XCTAssertTrue(blocks(operation, AddIndex(modelName: "Pony", index: Index("pony_test_idx", on: "pink"))))
        XCTAssertTrue(sameOperations([operation], replacement(operation, Fixtures.Elidable()) ?? []))
        XCTAssertTrue(operation.referencesModel("Whatever", "migrations"))
    }
}

class RenameIndexTests: FieldOperationTestCase {
    private let named = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "pony_pink_idx")
    private let unnamed = RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldFields: ["weight", "pink"])

    func test_renameIndex_describesItself() {
        XCTAssertEqual("Rename index pony_pink_idx on Pony to new_pony_test_idx", named.describe())
        XCTAssertEqual("~ Rename index pony_pink_idx on Pony to new_pony_test_idx", named.formattedDescription())
        XCTAssertEqual("rename_pony_pink_idx_new_pony_test_idx", named.migrationNameFragment)
        XCTAssertEqual(.alteration, named.category)
        XCTAssertEqual("rename_old_new", RenameIndex(modelName: "Pony", newName: "NEW", oldName: "OLD")
            .migrationNameFragment)
    }

    func test_renameIndex_describesAnUnnamedIndexByItsFields() {
        // Django: test_rename_index_unnamed_index
        XCTAssertEqual("Rename unnamed index for ('weight', 'pink') on Pony to new_pony_test_idx", unnamed.describe())
        XCTAssertEqual("rename_pony_weight_pink_new_pony_test_idx", unnamed.migrationNameFragment)
        XCTAssertEqual("Rename unnamed index for ('weight',) on Pony to idx",
                       RenameIndex(modelName: "Pony", newName: "idx", oldFields: ["weight"]).describe())
    }

    func test_renameIndex_describesItselfEvenWithoutAnIndexToFind() {
        // Such an operation fails `validate()`, and whatever reports that can still show it.
        let neither = RenameIndex(modelName: "Pony", newName: "idx")
        XCTAssertEqual("Rename unnamed index for () on Pony to idx", neither.describe())
        XCTAssertEqual("rename_pony__idx", neither.migrationNameFragment)
    }

    func test_renameIndex_needsExactlyOneWayToFindTheIndex() {
        // Django: test_rename_index_arguments
        assertThrows("RenameIndex.old_name and old_fields are mutually exclusive.",
                     try RenameIndex(modelName: "Pony", newName: "new_idx_name", oldName: "old_idx_name",
                                     oldFields: ["weight", "pink"]).validate())
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try RenameIndex(modelName: "Pony", newName: "new_idx_name").validate())
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try RenameIndex(modelName: "Pony", newName: "new_idx_name", oldName: "", oldFields: []).validate())
        XCTAssertNoThrow(try named.validate())
        XCTAssertNoThrow(try unnamed.validate())
    }

    func test_renameIndex_renamesTheIndexInTheState() throws {
        // Django: test_rename_index_state_forwards
        let pony = Fixtures.pony().index(Index("pony_pink_idx", on: "pink"))
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_pink_idx", oldName: "pony_pink_idx")
        let newState = try forwards(operation, "test_rnidsf", Fixtures.state("test_rnidsf", pony))
        XCTAssertEqual([Index("new_pony_pink_idx", on: "pink")], try newState.model("test_rnidsf", "pony").indexes)
    }

    func test_renameIndex_turnsIndexTogetherIntoANamedIndex() throws {
        // Django: test_rename_index_state_forwards_unnamed_index
        let pony = Model("Pony").field("id", .auto()).field("pink", .integer().default(3)).field("weight", .float())
            .indexTogether("weight", "pink").indexTogether("pink", "id")
        let operation = RenameIndex(modelName: "Pony", newName: "new_pony_pink_idx", oldFields: ["weight", "pink"])
        let newState = try forwards(operation, "test_rnidsfui", Fixtures.state("test_rnidsfui", pony))
        let model = try newState.model("test_rnidsfui", "pony")
        XCTAssertEqual([Index("new_pony_pink_idx", on: "weight", "pink")], model.indexes)
        XCTAssertEqual([["pink", "id"]], model.indexTogether)
    }

    func test_renameIndex_refusesToRunWithoutAnOldNameOrOldFields() {
        var state = Fixtures.state("app", Fixtures.pony())
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try RenameIndex(modelName: "Pony", newName: "idx").stateForwards("app", &state))
    }

    func test_renameIndex_chainsWithARenameOfItsNewName() {
        let next = RenameIndex(modelName: "pony", newName: "new_name", oldName: "NEW_PONY_TEST_IDX")
        XCTAssertTrue(sameOperations(
            [RenameIndex(modelName: "Pony", newName: "new_name", oldName: "pony_pink_idx")],
            replacement(named, next) ?? []
        ))
        XCTAssertTrue(sameOperations(
            [RenameIndex(modelName: "Pony", newName: "new_name", oldFields: ["weight", "pink"])],
            replacement(unnamed, next) ?? []
        ))
        // A rename that finds its index by fields does not continue this one.
        XCTAssertNil(replacement(named, RenameIndex(modelName: "Pony", newName: "new_name", oldFields: ["weight"])))
        XCTAssertNil(replacement(named, RenameIndex(modelName: "Rider", newName: "new_name",
                                                    oldName: "new_pony_test_idx")))
        XCTAssertNil(replacement(named, RenameIndex(modelName: "Pony", newName: "new_name", oldName: "other")))
        XCTAssertTrue(sameOperations([named], replacement(named, Fixtures.Elidable()) ?? []))
    }

    func test_renameIndex_comparesByValue() {
        XCTAssertEqual(named, RenameIndex(modelName: "Pony", newName: "new_pony_test_idx", oldName: "pony_pink_idx"))
        XCTAssertNotEqual(named, unnamed)
        XCTAssertEqual("new_pony_test_idx", named.newNameLower)
    }
}
