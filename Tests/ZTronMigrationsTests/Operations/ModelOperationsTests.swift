import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the state side of Django's tests/migrations/test_operations.py for DeleteModel and
// RenameModel. Not ported, with the reason codes of Documentation/Parity.md:
//   ORM  test_delete_proxy_model, test_rename_model_with_self_referential_m2m,
//        test_rename_model_with_m2m, test_rename_model_with_m2m_models_in_different_apps_with_same_name,
//        test_rename_model_with_db_table_rename_m2m, test_rename_m2m_target_model,
//        test_rename_m2m_through_model, test_rename_m2m_model_after_rename_field,
//        test_rename_m2m_field_with_2_references (implicit many-to-many tables)
class DeleteModelTests: ModelOperationTestCase {
    // Django: test_delete_model
    func test_deleteModel_describesItself() {
        let operation = DeleteModel(name: "Pony")
        XCTAssertEqual("Delete model Pony", operation.describe())
        XCTAssertEqual("- Delete model Pony", operation.formattedDescription())
        XCTAssertEqual("delete_pony", operation.migrationNameFragment)
        XCTAssertEqual(.removal, operation.category)
        XCTAssertTrue(operation.reversible)
        XCTAssertEqual("pony", operation.nameLower)
    }

    // Django: test_delete_model
    func test_stateForwards_removesTheModel() throws {
        let projectState = try makeState("test_dlmo", pony())
        let newState = try makeState("test_dlmo", after: [DeleteModel(name: "Pony")], from: projectState)
        XCTAssertNil(newState.models[ModelKey("test_dlmo", "pony")])
        XCTAssertNotNil(projectState.models[ModelKey("test_dlmo", "pony")])
    }

    // Django: test_delete_mti_model
    func test_stateForwards_removesOnlyTheChildOfAnInheritedModel() throws {
        let projectState = try makeState("test_dlmtimo", pony(), shetlandPony("test_dlmtimo"))
        let newState = try makeState("test_dlmtimo", after: [DeleteModel(name: "ShetlandPony")], from: projectState)
        XCTAssertNotNil(projectState.models[ModelKey("test_dlmtimo", "shetlandpony")])
        XCTAssertNil(newState.models[ModelKey("test_dlmtimo", "shetlandpony")])
        XCTAssertNotNil(newState.models[ModelKey("test_dlmtimo", "pony")])
    }

    func test_stateForwards_reportsAMissingModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'test_dlmo' has a model named 'pony'.",
                     try DeleteModel(name: "Pony").stateForwards("test_dlmo", &state))
    }

    func test_referencesModel_isAlwaysTrue() {
        let operation = DeleteModel(name: "Pony")
        XCTAssertTrue(operation.referencesModel("Pony", "migrations"))
        XCTAssertTrue(operation.referencesModel("Unrelated", "other"))
        XCTAssertTrue(operation.referencesField("Unrelated", "field", "other"))
    }

    func test_reduce_neverLetsTheOptimizerThroughAnotherDeletion() {
        // A deleted model may refer to any other model, so nothing can be moved across its deletion.
        guard case .blocked = DeleteModel(name: "Foo").reduce(DeleteModel(name: "Bar"), "migrations") else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_letsTheOptimizerThroughAnUnrelatedCreation() {
        let unrelated = CreateModel(model: Model("Bar").field("size", .integer()))
        guard case .optimizeThrough = DeleteModel(name: "Foo").reduce(unrelated, "migrations") else {
            return XCTFail("expected optimizeThrough")
        }
        let related = CreateModel(model: Model("Bar").field("foo", .foreignKey("Foo")))
        guard case .blocked = DeleteModel(name: "Foo").reduce(related, "migrations") else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_givesWayToAnElidableNeighbour() {
        let delete = DeleteModel(name: "Foo")
        guard case .replace(let kept) = delete.reduce(Inert(isElidable: true), "migrations") else {
            return XCTFail("expected replace")
        }
        XCTAssertTrue(sameOperations(kept, [delete]))
    }

    func test_equality_comparesTheName() {
        XCTAssertEqual(DeleteModel(name: "Pony"), DeleteModel(name: "Pony"))
        XCTAssertNotEqual(DeleteModel(name: "Pony"), DeleteModel(name: "pony"))
    }
}

class RenameModelTests: ModelOperationTestCase {
    // Django: test_rename_model
    func test_renameModel_describesItself() {
        let operation = RenameModel(oldName: "Pony", newName: "Horse")
        XCTAssertEqual("Rename model Pony to Horse", operation.describe())
        XCTAssertEqual("~ Rename model Pony to Horse", operation.formattedDescription())
        XCTAssertEqual("rename_pony_horse", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
        XCTAssertEqual("Pony", operation.name)
        XCTAssertEqual("pony", operation.oldNameLower)
        XCTAssertEqual("horse", operation.newNameLower)
    }

    // Django: test_rename_model
    func test_stateForwards_renamesTheModelAndRepointsForeignKeys() throws {
        let projectState = try makeState("test_rnmo", pony(), rider())
        XCTAssertNotNil(projectState.models[ModelKey("test_rnmo", "pony")])
        XCTAssertNil(projectState.models[ModelKey("test_rnmo", "horse")])
        let newState = try makeState("test_rnmo", after: [RenameModel(oldName: "Pony", newName: "Horse")],
                                     from: projectState)
        XCTAssertNil(newState.models[ModelKey("test_rnmo", "pony")])
        XCTAssertNotNil(newState.models[ModelKey("test_rnmo", "horse")])
        XCTAssertEqual("Horse", try newState.model("test_rnmo", "horse").name)
        // RenameModel also repoints all incoming foreign keys.
        XCTAssertEqual("test_rnmo.Horse", try newState.model("test_rnmo", "rider").fields["pony"]?.relation?.to)
        XCTAssertEqual("Pony", try projectState.model("test_rnmo", "rider").fields["pony"]?.relation?.to)
    }

    // Django: test_rename_model_state_forwards
    func test_stateForwards_worksOnAStateWithAndWithoutResolvedRelations() throws {
        var state = try makeState("migrations", Model("Foo"))
        try RenameModel(oldName: "Foo", newName: "Bar").stateForwards("migrations", &state)
        XCTAssertFalse(state.isResolved)
        XCTAssertNil(state.models[ModelKey("migrations", "foo")])
        XCTAssertNotNil(state.models[ModelKey("migrations", "bar")])
        // Now with the state resolved.
        try state.resolve()
        try RenameModel(oldName: "Bar", newName: "Foo").stateForwards("migrations", &state)
        XCTAssertTrue(state.isResolved)
        XCTAssertNil(state.models[ModelKey("migrations", "bar")])
        XCTAssertNotNil(state.models[ModelKey("migrations", "foo")])
    }

    // Django: test_rename_model_with_self_referential_fk
    func test_stateForwards_keepsASelfReferentialForeignKeyRecursive() throws {
        let projectState = try makeState("test_rmwsrf", pony(), rider())
        let operation = RenameModel(oldName: "Rider", newName: "HorseRider")
        XCTAssertEqual("Rename model Rider to HorseRider", operation.describe())
        let newState = try makeState("test_rmwsrf", after: [operation], from: projectState)
        XCTAssertNil(newState.models[ModelKey("test_rmwsrf", "rider")])
        XCTAssertNotNil(newState.models[ModelKey("test_rmwsrf", "horserider")])
        XCTAssertEqual("self", try newState.model("test_rmwsrf", "horserider").fields["friend"]?.relation?.to)
    }

    // Django: test_rename_model_with_superclass_fk
    func test_stateForwards_leavesTheRelationsOfASuperclassAlone() throws {
        let projectState = try makeState("test_rmwsc", pony(), rider(), shetlandPony("test_rmwsc"))
        let operation = RenameModel(oldName: "ShetlandPony", newName: "LittleHorse")
        XCTAssertEqual("Rename model ShetlandPony to LittleHorse", operation.describe())
        let newState = try makeState("test_rmwsc", after: [operation], from: projectState)
        XCTAssertNil(newState.models[ModelKey("test_rmwsc", "shetlandpony")])
        XCTAssertNotNil(newState.models[ModelKey("test_rmwsc", "littlehorse")])
        XCTAssertEqual(try projectState.model("test_rmwsc", "rider").fields["pony"]?.relation?.to,
                       try newState.model("test_rmwsc", "rider").fields["pony"]?.relation?.to)
    }

    func test_stateForwards_repointsForeignKeyConstraints() throws {
        let gallery = Model("Gallery")
            .field("tool", Field(String.self))
            .foreignKey("gallery_tool_fk", ["tool"], references: "Tool", ["name"])
        let projectState = try makeState("ztron", Model("Tool").field("name", Field(String.self).primaryKey()), gallery)
        let newState = try makeState("ztron", after: [RenameModel(oldName: "Tool", newName: "Instrument")],
                                     from: projectState)
        XCTAssertEqual("ztron.Instrument",
                       try newState.model("ztron", "gallery").constraints.first?.foreignKey?.to)
    }

    func test_stateForwards_reportsAMissingModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'migrations' has a model named 'Foo'.",
                     try RenameModel(oldName: "Foo", newName: "Bar").stateForwards("migrations", &state))
    }

    func test_referencesModel_matchesTheOldAndTheNewName() {
        let operation = RenameModel(oldName: "Pony", newName: "Horse")
        XCTAssertTrue(operation.referencesModel("pony", "migrations"))
        XCTAssertTrue(operation.referencesModel("HORSE", "migrations"))
        XCTAssertFalse(operation.referencesModel("Rider", "migrations"))
        XCTAssertTrue(operation.referencesField("Horse", "id", "migrations"))
        XCTAssertFalse(operation.referencesField("Rider", "id", "migrations"))
    }

    func test_reduce_letsTheOptimizerThroughWhatDoesNotMentionTheNewName() {
        let rename = RenameModel(oldName: "Foo", newName: "Bar")
        // The old name is free again after the rename, so an operation on it is unrelated.
        guard case .optimizeThrough = rename.reduce(AlterModelTable(name: "Foo", table: "t"), "migrations") else {
            return XCTFail("expected optimizeThrough")
        }
        guard case .blocked = rename.reduce(AlterModelTable(name: "Bar", table: "t"), "migrations") else {
            return XCTFail("expected blocked")
        }
        guard case .blocked = rename.reduce(DeleteModel(name: "Baz"), "migrations") else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_givesWayToAnElidableNeighbour() {
        let rename = RenameModel(oldName: "Foo", newName: "Bar")
        guard case .replace(let kept) = rename.reduce(Inert(isElidable: true), "migrations") else {
            return XCTFail("expected replace")
        }
        XCTAssertTrue(sameOperations(kept, [rename]))
    }

    func test_equality_comparesBothNames() {
        XCTAssertEqual(RenameModel(oldName: "A", newName: "B"), RenameModel(oldName: "A", newName: "B"))
        XCTAssertNotEqual(RenameModel(oldName: "A", newName: "B"), RenameModel(oldName: "A", newName: "C"))
        XCTAssertNotEqual(RenameModel(oldName: "A", newName: "B"), RenameModel(oldName: "X", newName: "B"))
    }
}
