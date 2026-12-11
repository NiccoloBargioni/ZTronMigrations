import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the state side of test_add_field,
// test_add_field_preserve_default, test_remove_field, test_alter_field, test_rename_field,
// test_rename_field_unique_together, test_rename_field_index_together, test_rename_field_with_db_column,
// test_rename_field_case, test_rename_missing_field, test_rename_referenced_field_state_forward, and
// the class FieldOperationTests. The database side is in FieldOperationsDatabaseTests.swift.
//
// Not ported, by reason:
//   ORM      test_references_field_by_through, test_reference_field_by_through_fields (many-to-many),
//            test_add_field_m2m, test_alter_field_m2m, test_repoint_field_m2m, test_remove_field_m2m,
//            test_remove_field_m2m_with_through
//   PYTHON   the deconstruct() assertions: equality of the operation values takes their place

private typealias Fixtures = FieldOperationFixtures

/// Django: `FieldOperationTests`. `AddField` stands in for the abstract `FieldOperation`.
class FieldOperationTests: FieldOperationTestCase {
    func test_referencesModel_byNameAndByForeignKey() {
        let operation = AddField(modelName: "MoDel", name: "field", field: .foreignKey("Other"))
        // Model name match.
        XCTAssertTrue(operation.referencesModel("mOdEl", "migrations"))
        // Referenced field.
        XCTAssertTrue(operation.referencesModel("oTher", "migrations"))
        // Doesn't reference.
        XCTAssertFalse(operation.referencesModel("Whatever", "migrations"))
    }

    func test_referencesModel_withoutAFieldIsByNameOnly() {
        let operation = RemoveField(modelName: "MoDel", name: "field")
        XCTAssertTrue(operation.referencesModel("model", "migrations"))
        XCTAssertFalse(operation.referencesModel("Other", "migrations"))
    }

    func test_referencesField_byName() {
        let operation = AddField(modelName: "MoDel", name: "field", field: .boolean().default(false))
        XCTAssertTrue(operation.referencesField("model", "field", "migrations"))
        // The field name is compared as written, as in Django.
        XCTAssertFalse(operation.referencesField("model", "FIELD", "migrations"))
        XCTAssertFalse(operation.referencesField("model", "other", "migrations"))
    }

    func test_referencesField_byRemoteFieldModel() {
        let operation = AddField(modelName: "Model", name: "field", field: .foreignKey("Other"))
        XCTAssertTrue(operation.referencesField("Other", "whatever", "migrations"))
        XCTAssertFalse(operation.referencesField("Missing", "whatever", "migrations"))
    }

    func test_referencesField_byToField() {
        let operation = AddField(modelName: "Model", name: "field", field: .foreignKey("Other", "field"))
        XCTAssertTrue(operation.referencesField("Other", "field", "migrations"))
        XCTAssertFalse(operation.referencesField("Other", "whatever", "migrations"))
        XCTAssertFalse(operation.referencesField("Missing", "whatever", "migrations"))
    }

    func test_referencesField_byFromFieldsOfAForeignKey() {
        // A foreign key's `from_fields` is `["self"]` in Django.
        let operation = AddField(modelName: "Model", name: "field", field: .foreignKey("Other"))
        XCTAssertTrue(operation.referencesField("Model", "self", "migrations"))
        XCTAssertFalse(operation.referencesField("Model", "to", "migrations"))
        let plain = AddField(modelName: "Model", name: "field", field: .integer())
        XCTAssertFalse(plain.referencesField("Model", "self", "migrations"))
    }

    func test_referencesField_byGeneratedField() {
        let foo = SQLite.Expression<Int>("foo")
        let bar = SQLite.Expression<Int>("bar")
        let operation = AddField(modelName: "Model", name: "field",
                                 field: .generated(foo + bar, as: .integer(), stored: true))
        XCTAssertTrue(operation.referencesField("Model", "foo", "migrations"))
        XCTAssertTrue(operation.referencesField("Model", "bar", "migrations"))
        // The expression names columns, and a field may live in a column of another name, so a
        // generated column counts as referring to every field of its own model.
        XCTAssertTrue(operation.referencesField("Model", "alien", "migrations"))
        XCTAssertFalse(operation.referencesField("Other", "foo", "migrations"))
    }

    func test_referencesField_byCompositePrimaryKeyMembers() {
        let operation = AddField(modelName: "Release", name: "pk", field: .compositePrimaryKey(["version", "name"]))
        XCTAssertTrue(operation.referencesField("Release", "version", "migrations"))
        XCTAssertTrue(operation.referencesField("Release", "name", "migrations"))
        XCTAssertFalse(operation.referencesField("Release", "other", "migrations"))
        XCTAssertFalse(operation.referencesField("Other", "version", "migrations"))
    }

    func test_referencesField_withoutAFieldIsLocalOnly() {
        let operation = RemoveField(modelName: "Model", name: "field")
        XCTAssertTrue(operation.referencesField("Model", "field", "migrations"))
        XCTAssertFalse(operation.referencesField("Model", "other", "migrations"))
        XCTAssertFalse(operation.referencesField("Other", "field", "migrations"))
    }

    func test_sameModelAndField_ignoreCase() {
        let add = AddField(modelName: "Pony", name: "Height", field: .float())
        XCTAssertEqual("pony", add.modelNameLower)
        XCTAssertEqual("height", add.nameLower)
        XCTAssertTrue(add.isSameModelOperation(RemoveField(modelName: "PONY", name: "x")))
        XCTAssertFalse(add.isSameModelOperation(RemoveField(modelName: "Rider", name: "height")))
        XCTAssertTrue(add.isSameFieldOperation(RemoveField(modelName: "pony", name: "height")))
        XCTAssertFalse(add.isSameFieldOperation(RemoveField(modelName: "pony", name: "weight")))
        // A rename is about its old name.
        XCTAssertTrue(add.isSameFieldOperation(RenameField(modelName: "Pony", oldName: "height", newName: "size")))
        XCTAssertFalse(add.isSameFieldOperation(RenameField(modelName: "Pony", oldName: "size", newName: "height")))
    }

    func test_fieldReduce_givesWayToAnElidableNeighbour() {
        let add = AddField(modelName: "Pony", name: "height", field: .float())
        let elidable = Fixtures.Elidable()
        XCTAssertEqual(1, replacement(add, elidable)?.count)
        XCTAssertTrue(replacement(add, elidable)?.first?.isEqual(to: add) ?? false)
        let rename = RenameField(modelName: "Pony", oldName: "a", newName: "b")
        XCTAssertTrue(replacement(rename, elidable)?.first?.isEqual(to: rename) ?? false)
    }

    func test_editorField_seesTheImplicitKeyAndTheOrderColumn() throws {
        let model = Model("M").field("parent", .foreignKey("P")).orderWithRespectTo("parent")
        XCTAssertEqual(true, try model.editorField(named: "id").autoCreated)
        XCTAssertEqual(.orderWithRespectTo(), try model.editorField(named: "_order"))
        XCTAssertEqual(.foreignKey("P"), try model.editorField(named: "parent"))
        assertThrows("M has no field named 'missing'", try model.editorField(named: "missing"))
    }
}

class AddFieldTests: FieldOperationTestCase {
    private let operation = AddField(modelName: "Pony", name: "height", field: .float().null().default(5.0))

    func test_addField_describesItself() {
        XCTAssertEqual("Add field height to Pony", operation.describe())
        XCTAssertEqual("+ Add field height to Pony", operation.formattedDescription())
        XCTAssertEqual("pony_height", operation.migrationNameFragment)
        XCTAssertEqual(.addition, operation.category)
        XCTAssertTrue(operation.reversible)
        XCTAssertTrue(operation.reducesToSQL)
        XCTAssertEqual("<AddField Add field height to Pony>", operation.description)
        XCTAssertEqual(.float().null().default(5.0), operation.carriedField)
    }

    func test_addField_addsTheFieldToTheState() throws {
        let state = Fixtures.state("test_adfl", Fixtures.pony())
        let newState = try forwards(operation, "test_adfl", state)
        let pony = try newState.model("test_adfl", "pony")
        XCTAssertEqual(6, pony.fields.count)
        XCTAssertEqual(.value(5.0), pony.fields["height"]?.defaultValue)
        XCTAssertEqual(["id", "pink", "weight", "green", "yellow", "height"], pony.fields.names)
        XCTAssertEqual(5, try state.model("test_adfl", "pony").fields.count)
    }

    func test_addField_dropsAOneOffDefaultFromTheState() throws {
        // Django: test_add_field_preserve_default
        let oneOff = AddField(modelName: "Pony", name: "height", field: .float().null().default(4.0),
                              preserveDefault: false)
        let newState = try forwards(oneOff, "test_adflpd", Fixtures.state("test_adflpd", Fixtures.pony()))
        let pony = try newState.model("test_adflpd", "pony")
        XCTAssertEqual(6, pony.fields.count)
        XCTAssertEqual(.notProvided, pony.fields["height"]?.defaultValue)
        // The operation keeps the default for the database.
        XCTAssertEqual(.value(4.0), oneOff.field.defaultValue)
    }

    func test_addField_needsItsModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'app' has a model named 'pony'.",
                     try operation.stateForwards("app", &state))
    }

    func test_addField_comparesByValue() {
        XCTAssertEqual(operation, AddField(modelName: "Pony", name: "height", field: .float().null().default(5.0)))
        XCTAssertNotEqual(operation, AddField(modelName: "Pony", name: "height", field: .float().null().default(5.0),
                                              preserveDefault: false))
        XCTAssertNotEqual(operation, AddField(modelName: "Pony", name: "height", field: .float().null()))
        XCTAssertFalse(operation.isEqual(to: AlterField(modelName: "Pony", name: "height",
                                                        field: .float().null().default(5.0))))
    }

    // §2.3: the operation throws the first issue of its field, before the fragment check.
    func test_addField_throwsTheFirstIssueOfItsField() {
        let broken = Field.integer().dbDefault(expression: SQLite.Expression<Int>(literal: "?"))
        let field = broken.with { $0.issues = ["first", "second"] }
        assertThrows("first", try AddField(modelName: "Pony", name: "pink", field: field).validate())
    }

    func test_addField_validatesItsFragments() {
        XCTAssertNoThrow(try operation.validate())
        let broken = SQLite.Expression<Int>("\"a\" + ? + '?'", [1])
        assertThrows(
            "The SQL fragment '\"a\" + ? + \\'?\\'' of model Pony must contain exactly one '?' per bound value, " +
                "and only as a placeholder.",
            try AddField(modelName: "Pony", name: "g", field: .generated(broken, as: .integer())).validate()
        )
        XCTAssertThrowsError(try AddField(modelName: "Pony", name: "d",
                                          field: Field(Int.self).dbDefault(expression: broken)).validate())
        XCTAssertNoThrow(try AddField(modelName: "Pony", name: "d", field: Field(Int.self).dbDefault(7)).validate())
    }

    func test_addField_reducesWithOperationsOnTheSameField() {
        let add = AddField(modelName: "Foo", name: "age", field: .integer(), preserveDefault: false)
        // AlterField: the altered field, under the name the alteration uses, keeping preserve_default.
        let alter = AlterField(modelName: "foo", name: "AGE", field: .float().default(2.4))
        XCTAssertTrue(sameOperations(
            [AddField(modelName: "Foo", name: "AGE", field: .float().default(2.4), preserveDefault: false)],
            replacement(add, alter) ?? [add]
        ))
        // RemoveField: nothing is left.
        XCTAssertEqual(0, replacement(add, RemoveField(modelName: "Foo", name: "age"))?.count)
        // RenameField: the field is added under its new name.
        XCTAssertTrue(sameOperations(
            [AddField(modelName: "Foo", name: "years", field: .integer(), preserveDefault: false)],
            replacement(add, RenameField(modelName: "Foo", oldName: "age", newName: "years")) ?? [add]
        ))
        // Another AddField of the same field is not merged.
        XCTAssertNil(replacement(add, AddField(modelName: "Foo", name: "age", field: .integer())))
    }

    func test_addField_optimizesThroughWhatDoesNotReferToIt() {
        let add = AddField(modelName: "Foo", name: "age", field: .integer())
        XCTAssertTrue(optimizesThrough(add, AddField(modelName: "Foo", name: "size", field: .integer())))
        XCTAssertTrue(optimizesThrough(add, RemoveField(modelName: "Bar", name: "age")))
        XCTAssertTrue(optimizesThrough(add, RenameField(modelName: "Foo", oldName: "a", newName: "b")))
        XCTAssertTrue(blocks(add, RenameField(modelName: "Foo", oldName: "a", newName: "age")))
        XCTAssertTrue(blocks(add, AddField(modelName: "Bar", name: "foo", field: .foreignKey("Foo", "age"))))
        // An index operation may refer to anything, so nothing passes it.
        XCTAssertTrue(blocks(add, RemoveIndex(modelName: "Foo", name: "idx")))
    }
}

class RemoveFieldTests: FieldOperationTestCase {
    private let operation = RemoveField(modelName: "Pony", name: "pink")

    func test_removeField_describesItself() {
        XCTAssertEqual("Remove field pink from Pony", operation.describe())
        XCTAssertEqual("- Remove field pink from Pony", operation.formattedDescription())
        XCTAssertEqual("remove_pony_pink", operation.migrationNameFragment)
        XCTAssertEqual(.removal, operation.category)
        XCTAssertNil(operation.carriedField)
        XCTAssertNoThrow(try operation.validate())
    }

    func test_removeField_removesTheFieldFromTheState() throws {
        let newState = try forwards(operation, "test_rmfl", Fixtures.state("test_rmfl", Fixtures.pony()))
        let pony = try newState.model("test_rmfl", "pony")
        XCTAssertEqual(4, pony.fields.count)
        XCTAssertNil(pony.fields["pink"])
    }

    func test_removeField_needsItsField() {
        var state = Fixtures.state("test_rmfl", Fixtures.pony())
        assertThrows("test_rmfl.pony has no field named 'missing'",
                     try RemoveField(modelName: "Pony", name: "missing").stateForwards("test_rmfl", &state))
    }

    func test_removeField_givesWayToTheDeletionOfItsModel() {
        let delete = DeleteModel(name: "PONY")
        XCTAssertTrue(sameOperations([delete], replacement(operation, delete) ?? []))
        XCTAssertNil(replacement(operation, DeleteModel(name: "Rider")))
    }

    func test_removeField_optimizesThroughWhatDoesNotReferToIt() {
        XCTAssertTrue(optimizesThrough(operation, RemoveField(modelName: "Pony", name: "weight")))
        XCTAssertTrue(blocks(operation, AddField(modelName: "Pony", name: "pink", field: .integer())))
        XCTAssertNil(replacement(operation, RemoveField(modelName: "Pony", name: "pink")))
    }
}

class AlterFieldTests: FieldOperationTestCase {
    private let operation = AlterField(modelName: "Pony", name: "pink", field: .integer().null())

    func test_alterField_describesItself() {
        XCTAssertEqual("Alter field pink on Pony", operation.describe())
        XCTAssertEqual("~ Alter field pink on Pony", operation.formattedDescription())
        XCTAssertEqual("alter_pony_pink", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
        XCTAssertEqual(.integer().null(), operation.carriedField)
    }

    func test_alterField_replacesTheFieldInTheState() throws {
        let state = Fixtures.state("test_alfl", Fixtures.pony())
        let newState = try forwards(operation, "test_alfl", state)
        XCTAssertEqual(false, try state.model("test_alfl", "pony").fields["pink"]?.null)
        XCTAssertEqual(true, try newState.model("test_alfl", "pony").fields["pink"]?.null)
        XCTAssertEqual(["id", "pink", "weight", "green", "yellow"], try newState.model("test_alfl", "pony").fields.names)
    }

    func test_alterField_dropsAOneOffDefaultFromTheState() throws {
        let oneOff = AlterField(modelName: "Pony", name: "green", field: .integer().default(7), preserveDefault: false)
        let newState = try forwards(oneOff, "app", Fixtures.state("app", Fixtures.pony()))
        XCTAssertEqual(.integer(), try newState.model("app", "pony").fields["green"])
    }

    func test_alterField_needsItsField() {
        var state = Fixtures.state("app", Fixtures.pony())
        assertThrows("app.pony has no field named 'missing'",
                     try AlterField(modelName: "Pony", name: "missing", field: .integer()).stateForwards("app", &state))
    }

    func test_alterField_throwsTheFirstIssueOfItsField() {
        let field = Field.integer().with { $0.issues = ["first", "second"] }
        assertThrows("first", try AlterField(modelName: "Pony", name: "pink", field: field).validate())
    }

    func test_alterField_validatesItsFragments() {
        XCTAssertNoThrow(try operation.validate())
        let broken = SQLite.Expression<Int>("?", [])
        XCTAssertThrowsError(try AlterField(modelName: "Pony", name: "g",
                                            field: .generated(broken, as: .integer())).validate())
    }

    func test_alterField_givesWayToALaterAlterationOrRemoval() {
        let later = AlterField(modelName: "pony", name: "PINK", field: .bigInteger())
        XCTAssertTrue(sameOperations([later], replacement(operation, later) ?? []))
        let remove = RemoveField(modelName: "Pony", name: "pink")
        XCTAssertTrue(sameOperations([remove], replacement(operation, remove) ?? []))
        XCTAssertNil(replacement(operation, AlterField(modelName: "Pony", name: "weight", field: .float())))
    }

    func test_alterField_movesBehindARenameOfItsField() {
        let alter = AlterField(modelName: "Foo", name: "name", field: .char(255), preserveDefault: false)
        let rename = RenameField(modelName: "Foo", oldName: "name", newName: "title")
        XCTAssertTrue(sameOperations(
            [rename, AlterField(modelName: "Foo", name: "title", field: .char(255), preserveDefault: false)],
            replacement(alter, rename) ?? []
        ))
        // With an explicit column the rename would not move the column, so the pair is left alone.
        let pinned = AlterField(modelName: "Foo", name: "name", field: .char(255).column("db_name"))
        XCTAssertNil(replacement(pinned, rename))
        XCTAssertTrue(blocks(pinned, rename))
    }
}

class RenameFieldTests: FieldOperationTestCase {
    private let operation = RenameField(modelName: "Pony", oldName: "pink", newName: "blue")

    func test_renameField_describesItself() {
        XCTAssertEqual("Rename field pink on Pony to blue", operation.describe())
        XCTAssertEqual("~ Rename field pink on Pony to blue", operation.formattedDescription())
        XCTAssertEqual("rename_pink_pony_blue", operation.migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
        XCTAssertEqual("pink", operation.name)
        XCTAssertNil(operation.carriedField)
        XCTAssertEqual("rename_field_pony_field",
                       RenameField(modelName: "PONY", oldName: "Field", newName: "FIELD").migrationNameFragment)
    }

    func test_renameField_renamesTheFieldInTheState() throws {
        let newState = try forwards(operation, "test_rnfl", Fixtures.state("test_rnfl", Fixtures.pony()))
        let pony = try newState.model("test_rnfl", "pony")
        XCTAssertNotNil(pony.fields["blue"])
        XCTAssertNil(pony.fields["pink"])
    }

    func test_renameField_renamesTheMembersOfUniqueTogether() throws {
        // Django: test_rename_field_unique_together
        let state = Fixtures.state("test_rnflut", Fixtures.pony().uniqueTogether("pink", "weight"))
        let newState = try forwards(operation, "test_rnflut", state)
        XCTAssertEqual([["blue", "weight"]], try newState.model("test_rnflut", "pony").uniqueTogether)
    }

    func test_renameField_renamesTheMembersOfIndexTogether() throws {
        // Django: test_rename_field_index_together
        let pony = Model("Pony").field("id", .auto()).field("pink", .integer().default(3)).field("weight", .float())
            .indexTogether("weight", "pink")
        let newState = try forwards(operation, "test_rnflit", Fixtures.state("test_rnflit", pony))
        XCTAssertEqual([["weight", "blue"]], try newState.model("test_rnflit", "pony").indexTogether)
    }

    func test_renameField_keepsAnExplicitColumn() throws {
        // Django: test_rename_field_with_db_column
        let pony = Model("Pony").field("id", .auto()).field("field", .integer().column("db_field"))
            .field("fk_field", .foreignKey("Pony").column("db_fk_field"))
        let state = Fixtures.state("test_rfwdbc", pony)
        let renamed = try forwards(RenameField(modelName: "Pony", oldName: "field", newName: "renamed_field"),
                                   "test_rfwdbc", state)
        XCTAssertEqual("db_field", try renamed.model("test_rfwdbc", "pony").fields["renamed_field"]?.dbColumn)
        XCTAssertNil(try renamed.model("test_rfwdbc", "pony").fields["field"])
        let renamedKey = try forwards(RenameField(modelName: "Pony", oldName: "fk_field", newName: "renamed_fk_field"),
                                      "test_rfwdbc", state)
        XCTAssertEqual("db_fk_field",
                       try renamedKey.model("test_rfwdbc", "pony").fields["renamed_fk_field"]?.dbColumn)
        XCTAssertNil(try renamedKey.model("test_rfwdbc", "pony").fields["fk_field"])
    }

    func test_renameField_canChangeOnlyTheCase() throws {
        // Django: test_rename_field_case
        let pony = Model("Pony").field("id", .auto()).field("field", .integer())
        let newState = try forwards(RenameField(modelName: "Pony", oldName: "field", newName: "FiElD"), "test_rfmx",
                                    Fixtures.state("test_rfmx", pony))
        XCTAssertNotNil(try newState.model("test_rfmx", "pony").fields["FiElD"])
    }

    func test_renameField_needsItsField() {
        // Django: test_rename_missing_field
        var state = Fixtures.state("app", Model("model"))
        assertThrows("app.model has no field named 'field'",
                     try RenameField(modelName: "model", oldName: "field", newName: "new_field")
                         .stateForwards("app", &state))
    }

    func test_renameField_repointsWhatRefersToIt() throws {
        // Django: test_rename_referenced_field_state_forward. The ForeignObject of the Django test
        // is a foreign key constraint here.
        let model = Model("Model").field("id", .auto()).field("field", .integer().unique())
        let other = Model("OtherModel").field("id", .auto()).field("fk", .foreignKey("Model", "field"))
            .foreignKey("fo", ["fk"], references: "Model", ["field"])
        let state = Fixtures.state("app", model, other)
        var newState = try forwards(RenameField(modelName: "Model", oldName: "field", newName: "renamed"), "app", state)
        var otherModel = try newState.model("app", "othermodel")
        XCTAssertEqual("renamed", otherModel.fields["fk"]?.relation?.toField)
        XCTAssertEqual(["fk"], otherModel.constraints.first?.foreignKey?.fields)
        XCTAssertEqual(["renamed"], otherModel.constraints.first?.foreignKey?.toFields)
        newState = try forwards(RenameField(modelName: "OtherModel", oldName: "fk", newName: "renamed_fk"), "app",
                                newState)
        otherModel = try newState.model("app", "othermodel")
        XCTAssertEqual("renamed", otherModel.fields["renamed_fk"]?.relation?.toField)
        XCTAssertEqual(["renamed_fk"], otherModel.constraints.first?.foreignKey?.fields)
        XCTAssertEqual(["renamed"], otherModel.constraints.first?.foreignKey?.toFields)
    }

    func test_renameField_renamesTheMembersOfACompositePrimaryKey() throws {
        // Django: the state side of test_rename_field_add_non_nullable_field_with_composite_pk
        let release = Model("Release").field("version", .integer()).field("name", .char(20))
            .primaryKey("version", "name")
        let newState = try forwards(RenameField(modelName: "Release", oldName: "name", newName: "renamed_field"),
                                    "app", Fixtures.state("app", release))
        XCTAssertEqual(["version", "renamed_field"], try newState.model("app", "release").fields["pk"]?.compositeFields)
    }

    func test_renameField_refersToItsOldAndItsNewName() {
        XCTAssertTrue(operation.referencesField("Pony", "pink", "migrations"))
        XCTAssertTrue(operation.referencesField("pony", "BLUE", "migrations"))
        XCTAssertFalse(operation.referencesField("Pony", "weight", "migrations"))
        XCTAssertFalse(operation.referencesField("Rider", "pink", "migrations"))
        XCTAssertTrue(operation.referencesModel("PONY", "migrations"))
        XCTAssertFalse(operation.referencesModel("Rider", "migrations"))
    }

    func test_renameField_chainsWithARenameOfItsNewName() {
        let next = RenameField(modelName: "pony", oldName: "BLUE", newName: "red")
        XCTAssertTrue(sameOperations([RenameField(modelName: "Pony", oldName: "pink", newName: "red")],
                                     replacement(operation, next) ?? []))
        XCTAssertNil(replacement(operation, RenameField(modelName: "Rider", oldName: "blue", newName: "red")))
        XCTAssertNil(replacement(operation, RenameField(modelName: "Pony", oldName: "green", newName: "red")))
    }

    func test_renameField_optimizesThroughWhatRefersToNeitherName() {
        XCTAssertTrue(optimizesThrough(operation, AlterField(modelName: "Pony", name: "weight", field: .float())))
        XCTAssertTrue(optimizesThrough(operation, RemoveField(modelName: "Rider", name: "pink")))
        XCTAssertTrue(blocks(operation, AlterField(modelName: "Pony", name: "pink", field: .integer())))
        XCTAssertTrue(blocks(operation, AlterField(modelName: "Pony", name: "blue", field: .integer())))
        XCTAssertTrue(blocks(operation, RenameField(modelName: "Pony", oldName: "green", newName: "pink")))
    }
}
