import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the state side of Django's tests/migrations/test_operations.py for the operations that
// change one option of a model. Not ported, with the reason codes of Documentation/Parity.md:
//   ORM  test_alter_model_table_m2m, test_alter_model_table_m2m_field (implicit many-to-many tables),
//        test_alter_model_managers, test_alter_model_managers_emptying (managers)
class AlterModelTableTests: ModelOperationTestCase {
    // Django: test_alter_model_table
    func test_alterModelTable_describesItself() {
        let operation = AlterModelTable(name: "Pony", table: "test_almota_pony_2")
        XCTAssertEqual("Rename table for Pony to test_almota_pony_2", operation.describe())
        XCTAssertEqual("~ Rename table for Pony to test_almota_pony_2", operation.formattedDescription())
        XCTAssertEqual("alter_pony_table", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
    }

    // Django: test_alter_model_table_none
    func test_alterModelTable_describesTheDefaultTable() {
        XCTAssertEqual("Rename table for Pony to (default)", AlterModelTable(name: "Pony", table: nil).describe())
    }

    // Django: test_alter_model_table and test_alter_model_table_noop
    func test_stateForwards_setsTheTable() throws {
        let projectState = try makeState("test_almota", pony())
        let newState = try makeState("test_almota", after: [AlterModelTable(name: "Pony", table: "test_almota_pony_2")],
                                     from: projectState)
        XCTAssertEqual("test_almota_pony_2", try newState.model("test_almota", "pony").dbTable)
        XCTAssertEqual("test_almota_pony_2", try newState.model("test_almota", "pony").tableName)
        XCTAssertNil(try projectState.model("test_almota", "pony").dbTable)
        let same = try makeState("test_almota", after: [AlterModelTable(name: "Pony", table: "test_almota_pony")],
                                 from: projectState)
        XCTAssertEqual("test_almota_pony", try same.model("test_almota", "pony").dbTable)
        let back = try makeState("test_almota", after: [AlterModelTable(name: "PONY", table: nil)], from: newState)
        XCTAssertNil(try back.model("test_almota", "pony").dbTable)
    }

    func test_stateForwards_reportsAMissingModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'test_almota' has a model named 'pony'.",
                     try AlterModelTable(name: "Pony", table: "t").stateForwards("test_almota", &state))
    }

    func test_referencesModel_matchesItsModelOnly() {
        let operation = AlterModelTable(name: "Pony", table: "t")
        XCTAssertTrue(operation.referencesModel("PONY", "migrations"))
        XCTAssertFalse(operation.referencesModel("Rider", "migrations"))
        XCTAssertTrue(operation.referencesField("Pony", "pink", "migrations"))
        XCTAssertFalse(operation.referencesField("Rider", "pink", "migrations"))
    }

    func test_equality_comparesNameAndTable() {
        XCTAssertEqual(AlterModelTable(name: "Pony", table: "t"), AlterModelTable(name: "Pony", table: "t"))
        XCTAssertNotEqual(AlterModelTable(name: "Pony", table: "t"), AlterModelTable(name: "Pony", table: nil))
    }
}

class AlterModelTableCommentTests: ModelOperationTestCase {
    // Django: test_alter_model_table_comment
    func test_alterModelTableComment_describesItself() {
        let operation = AlterModelTableComment(name: "Pony", tableComment: "Custom pony comment")
        XCTAssertEqual("Alter Pony table comment", operation.describe())
        XCTAssertEqual("~ Alter Pony table comment", operation.formattedDescription())
        XCTAssertEqual("alter_pony_table_comment", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
    }

    // Django: test_alter_model_table_comment
    func test_stateForwards_setsAndRemovesTheComment() throws {
        let projectState = try makeState("test_almotaco", pony())
        let operation = AlterModelTableComment(name: "Pony", tableComment: "Custom pony comment")
        let newState = try makeState("test_almotaco", after: [operation], from: projectState)
        XCTAssertEqual("Custom pony comment", try newState.model("test_almotaco", "pony").dbTableComment)
        XCTAssertNil(try projectState.model("test_almotaco", "pony").dbTableComment)
        let removed = try makeState("test_almotaco", after: [AlterModelTableComment(name: "Pony", tableComment: nil)],
                                    from: newState)
        XCTAssertNil(try removed.model("test_almotaco", "pony").dbTableComment)
    }
}

class AlterTogetherTests: ModelOperationTestCase {
    // Django: test_alter_unique_together
    func test_alterUniqueTogether_describesItself() {
        let operation = AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        XCTAssertEqual("Alter unique_together for Pony (1 constraint(s))", operation.describe())
        XCTAssertEqual("~ Alter unique_together for Pony (1 constraint(s))", operation.formattedDescription())
        XCTAssertEqual("alter_pony_unique_together", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
    }

    // Django: test_alter_unique_together_remove
    func test_alterUniqueTogether_describesARemoval() {
        XCTAssertEqual("Alter unique_together for Pony (0 constraint(s))",
                       AlterUniqueTogether(name: "Pony", uniqueTogether: []).describe())
    }

    // Django: test_alter_index_together and test_alter_index_together_remove
    func test_alterIndexTogether_describesItself() {
        let operation = AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]])
        XCTAssertEqual("Alter index_together for Pony (1 constraint(s))", operation.describe())
        XCTAssertEqual("alter_pony_index_together", operation.migrationNameFragment)
        let removal = AlterIndexTogether(name: "Pony", indexTogether: [])
        XCTAssertEqual("Alter index_together for Pony (0 constraint(s))", removal.describe())
        XCTAssertEqual("~ Alter index_together for Pony (0 constraint(s))", removal.formattedDescription())
    }

    // Django: test_alter_unique_together
    func test_stateForwards_setsUniqueTogether() throws {
        let projectState = try makeState("test_alunto", pony())
        let operation = AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        let newState = try makeState("test_alunto", after: [operation], from: projectState)
        XCTAssertEqual(0, try projectState.model("test_alunto", "pony").uniqueTogether.count)
        XCTAssertEqual([["pink", "weight"]], try newState.model("test_alunto", "pony").uniqueTogether)
        // Applying the same value again leaves one set.
        let again = try makeState("test_alunto", after: [operation], from: newState)
        XCTAssertEqual(1, try again.model("test_alunto", "pony").uniqueTogether.count)
        let removed = try makeState("test_alunto", after: [AlterUniqueTogether(name: "Pony", uniqueTogether: [])],
                                    from: newState)
        XCTAssertEqual(0, try removed.model("test_alunto", "pony").uniqueTogether.count)
    }

    // Django: test_alter_index_together
    func test_stateForwards_setsIndexTogether() throws {
        let projectState = try makeState("test_alinto", pony())
        let operation = AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]])
        let newState = try makeState("test_alinto", after: [operation], from: projectState)
        XCTAssertEqual(0, try projectState.model("test_alinto", "pony").indexTogether.count)
        XCTAssertEqual([["pink", "weight"]], try newState.model("test_alinto", "pony").indexTogether)
        XCTAssertEqual(0, try newState.model("test_alinto", "pony").uniqueTogether.count)
    }

    func test_optionValue_dropsDuplicateSets() throws {
        let operation = AlterUniqueTogether(name: "Pony", uniqueTogether: [["a", "b"], ["c"], ["a", "b"], ["b", "a"]])
        XCTAssertEqual([["a", "b"], ["c"], ["b", "a"]], operation.optionValue)
        XCTAssertEqual("Alter unique_together for Pony (3 constraint(s))", operation.describe())
        let state = try makeState("migrations", after: [operation], from: makeState("migrations", pony()))
        XCTAssertEqual([["a", "b"], ["c"], ["b", "a"]], try state.model("migrations", "pony").uniqueTogether)
    }

    func test_equality_comparesTheSetsInAnyOrder() {
        XCTAssertEqual(AlterUniqueTogether(name: "Pony", uniqueTogether: [["a", "b"], ["c"]]),
                       AlterUniqueTogether(name: "Pony", uniqueTogether: [["c"], ["a", "b"], ["c"]]))
        XCTAssertNotEqual(AlterUniqueTogether(name: "Pony", uniqueTogether: [["a", "b"]]),
                          AlterUniqueTogether(name: "Pony", uniqueTogether: [["b", "a"]]))
        XCTAssertNotEqual(AlterUniqueTogether(name: "Pony", uniqueTogether: [["a"]]),
                          AlterUniqueTogether(name: "Rider", uniqueTogether: [["a"]]))
        XCTAssertEqual(AlterIndexTogether(name: "Pony", indexTogether: [["a"], ["b"]]),
                       AlterIndexTogether(name: "Pony", indexTogether: [["b"], ["a"]]))
        XCTAssertNotEqual(AlterIndexTogether(name: "Pony", indexTogether: [["a"]]),
                          AlterIndexTogether(name: "Pony", indexTogether: []))
        XCTAssertFalse(AlterIndexTogether(name: "Pony", indexTogether: [["a"]])
            .isEqual(to: AlterUniqueTogether(name: "Pony", uniqueTogether: [["a"]])))
    }

    func test_referencesField_looksInsideTheSets() {
        let operation = AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        XCTAssertTrue(operation.referencesField("Pony", "pink", "migrations"))
        XCTAssertTrue(operation.referencesField("pony", "weight", "migrations"))
        XCTAssertFalse(operation.referencesField("Pony", "green", "migrations"))
        XCTAssertFalse(operation.referencesField("Rider", "pink", "migrations"))
        // Without any set left, the operation may be about any field of the model.
        let removal = AlterIndexTogether(name: "Pony", indexTogether: [])
        XCTAssertTrue(removal.referencesField("Pony", "green", "migrations"))
        XCTAssertFalse(removal.referencesField("Rider", "green", "migrations"))
    }

    func test_canReduceThrough_letsTheOtherTogetherOperationPass() {
        let unique = AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "b"]])
        let index = AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]])
        XCTAssertTrue(unique.canReduceThrough(index, "migrations"))
        XCTAssertTrue(index.canReduceThrough(unique, "migrations"))
        XCTAssertFalse(unique.canReduceThrough(AlterUniqueTogether(name: "Foo", uniqueTogether: []), "migrations"))
        XCTAssertFalse(unique.canReduceThrough(AlterModelTable(name: "Foo", table: "t"), "migrations"))
        XCTAssertTrue(unique.canReduceThrough(AlterModelTable(name: "Bar", table: "t"), "migrations"))
    }
}

class AlterOrderWithRespectToTests: ModelOperationTestCase {
    // Django: test_alter_order_with_respect_to
    func test_alterOrderWithRespectTo_describesItself() {
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony")
        XCTAssertEqual("Set order_with_respect_to on Rider to pony", operation.describe())
        XCTAssertEqual("~ Set order_with_respect_to on Rider to pony", operation.formattedDescription())
        XCTAssertEqual("alter_rider_order_with_respect_to", operation.migrationNameFragment)
        XCTAssertEqual("Set order_with_respect_to on Rider to None",
                       AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: nil).describe())
    }

    // Django: test_alter_order_with_respect_to
    func test_stateForwards_setsAndRemovesTheOption() throws {
        let projectState = try makeState("test_alorwrtto", pony(), rider())
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony")
        let newState = try makeState("test_alorwrtto", after: [operation], from: projectState)
        XCTAssertNil(try projectState.model("test_alorwrtto", "rider").orderWithRespectTo)
        XCTAssertEqual("pony", try newState.model("test_alorwrtto", "rider").orderWithRespectTo)
        XCTAssertEqual(["id", "pony", "friend", "_order"],
                       try newState.model("test_alorwrtto", "rider").effectiveFields.names)
        let removed = try makeState("test_alorwrtto",
                                    after: [AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: nil)],
                                    from: newState)
        XCTAssertNil(try removed.model("test_alorwrtto", "rider").orderWithRespectTo)
    }

    func test_referencesField_matchesTheFieldItOrdersBy() {
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony")
        XCTAssertTrue(operation.referencesField("Rider", "pony", "migrations"))
        XCTAssertFalse(operation.referencesField("Rider", "friend", "migrations"))
        XCTAssertFalse(operation.referencesField("Pony", "pony", "migrations"))
        // Removing the option may be about any field of the model.
        let removal = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: nil)
        XCTAssertTrue(removal.referencesField("Rider", "friend", "migrations"))
        XCTAssertFalse(removal.referencesField("Pony", "friend", "migrations"))
    }
}

class AlterModelOptionsTests: ModelOperationTestCase {
    private let permissions: OptionValue = [["can_groom", "Can groom"]]

    // Django: test_alter_model_options
    func test_alterModelOptions_describesItself() {
        let operation = AlterModelOptions(name: "Pony", options: ["permissions": permissions])
        XCTAssertEqual("Change Meta options on Pony", operation.describe())
        XCTAssertEqual("~ Change Meta options on Pony", operation.formattedDescription())
        XCTAssertEqual("alter_pony_options", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
    }

    // Django: test_alter_model_options
    func test_stateForwards_setsTheOptions() throws {
        let projectState = try makeState("test_almoop", pony())
        let operation = AlterModelOptions(name: "Pony", options: ["permissions": permissions])
        let newState = try makeState("test_almoop", after: [operation], from: projectState)
        XCTAssertNil(try projectState.model("test_almoop", "pony").extras["permissions"])
        XCTAssertEqual(permissions, try newState.model("test_almoop", "pony").extras["permissions"])
    }

    // Django: test_alter_model_options_emptying
    func test_stateForwards_removesTheOptionsThatAreLeftOut() throws {
        let projectState = try makeState("test_almoop", pony().option("permissions", permissions).unmanaged()
            .option("custom", "kept"))
        let operation = AlterModelOptions(name: "Pony", options: [:])
        XCTAssertEqual("Change Meta options on Pony", operation.describe())
        let newState = try makeState("test_almoop", after: [operation], from: projectState)
        XCTAssertEqual(permissions, try projectState.model("test_almoop", "pony").extras["permissions"])
        XCTAssertNil(try newState.model("test_almoop", "pony").extras["permissions"])
        // `managed` is one of the options the operation owns; an option it does not own stays.
        XCTAssertTrue(try newState.model("test_almoop", "pony").managed)
        XCTAssertEqual("kept", try newState.model("test_almoop", "pony").extras["custom"])
    }

    func test_stateForwards_setsManaged() throws {
        let projectState = try makeState("test_almoop", pony())
        let newState = try makeState("test_almoop", after: [AlterModelOptions(name: "Pony", options: ["managed": false])],
                                     from: projectState)
        XCTAssertFalse(try newState.model("test_almoop", "pony").managed)
    }

    func test_databaseEffects_areNone() throws {
        let operation = AlterModelOptions(name: "Pony", options: ["verbose_name": "pony"])
        let editor = SchemaEditor(connection: db)
        resetTrace()
        try operation.databaseForwards("test_almoop", editor, from: ProjectState(), to: ProjectState())
        try operation.databaseBackwards("test_almoop", editor, from: ProjectState(), to: ProjectState())
        XCTAssertTrue(executed.isEmpty)
    }

    func test_equality_comparesNameAndOptions() {
        XCTAssertEqual(AlterModelOptions(name: "Pony", options: ["a": 1]), AlterModelOptions(name: "Pony", options: ["a": 1]))
        XCTAssertNotEqual(AlterModelOptions(name: "Pony", options: ["a": 1]), AlterModelOptions(name: "Pony", options: [:]))
    }
}

class ModelOptionReduceTests: ModelOperationTestCase {
    func test_reduce_givesWayToALaterOperationOfTheSameKindOnTheSameModel() {
        let first = AlterModelTable(name: "Foo", table: "a")
        let second = AlterModelTable(name: "foo", table: "b")
        guard case .replace(let kept) = first.reduce(second, "migrations") else { return XCTFail("expected replace") }
        XCTAssertTrue(sameOperations(kept, [second]))
    }

    func test_reduce_givesWayToTheDeletionOfItsModel() {
        let delete = DeleteModel(name: "Foo")
        let operations: [any MigrationOperation] = [
            AlterModelTable(name: "Foo", table: "a"), AlterModelTableComment(name: "Foo", tableComment: "c"),
            AlterUniqueTogether(name: "Foo", uniqueTogether: [["a"]]), AlterIndexTogether(name: "Foo", indexTogether: [["a"]]),
            AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "a"), AlterModelOptions(name: "Foo", options: [:])
        ]
        for operation in operations {
            guard case .replace(let kept) = operation.reduce(delete, "migrations") else {
                return XCTFail("expected replace for \(operation)")
            }
            XCTAssertTrue(sameOperations(kept, [delete]))
        }
    }

    func test_reduce_keepsOperationsOfDifferentKindsOrModelsApart() {
        let table = AlterModelTable(name: "Foo", table: "a")
        guard case .blocked = table.reduce(AlterModelTableComment(name: "Foo", tableComment: "c"), "migrations") else {
            return XCTFail("expected blocked")
        }
        guard case .optimizeThrough = table.reduce(AlterModelTable(name: "Bar", table: "b"), "migrations") else {
            return XCTFail("expected optimizeThrough")
        }
        guard case .blocked = table.reduce(DeleteModel(name: "Bar"), "migrations") else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_givesWayToAnElidableNeighbour() {
        let table = AlterModelTable(name: "Foo", table: "a")
        guard case .replace(let kept) = table.reduce(Inert(isElidable: true), "migrations") else {
            return XCTFail("expected replace")
        }
        XCTAssertTrue(sameOperations(kept, [table]))
    }
}
