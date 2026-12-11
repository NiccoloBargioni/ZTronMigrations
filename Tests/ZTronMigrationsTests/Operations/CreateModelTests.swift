import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the state side of Django's tests/migrations/test_operations.py for CreateModel. Not ported,
// with the reason codes of Documentation/Parity.md:
//   ORM      test_create_model_with_duplicate_manager_name, test_create_model_m2m,
//            test_create_proxy_model, test_create_model_managers, and the class bases of
//            test_create_model_with_duplicate_base (a base is always a string here)
//   BACKEND  test_create_model_with_deferred_unique_constraint,
//            test_create_model_with_covering_unique_constraint (not supported by SQLite)
class CreateModelTests: ModelOperationTestCase {
    private let pink = SQLite.Expression<Int>("pink")

    private var createPony: CreateModel {
        CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(1)))
    }

    // Django: test_create_model
    func test_createModel_describesItself() {
        XCTAssertEqual("Create model Pony", createPony.describe())
        XCTAssertEqual("+ Create model Pony", createPony.formattedDescription())
        XCTAssertEqual("pony", createPony.migrationNameFragment)
        XCTAssertEqual(.addition, createPony.category)
        XCTAssertEqual("Pony", createPony.name)
        XCTAssertEqual("pony", createPony.nameLower)
        XCTAssertTrue(createPony.reversible)
        XCTAssertTrue(createPony.reducesToSQL)
        XCTAssertEqual("<CreateModel Create model Pony>", createPony.description)
    }

    // Django: test_create_model
    func test_stateForwards_addsTheModelUnderTheMigrationsApp() throws {
        let projectState = ProjectState()
        var newState = projectState
        try createPony.stateForwards("test_crmo", &newState)
        let model = try newState.model("test_crmo", "pony")
        XCTAssertEqual("Pony", model.name)
        XCTAssertEqual("test_crmo", model.appLabel)
        XCTAssertEqual(2, model.fields.count)
        XCTAssertEqual("test_crmo_pony", model.tableName)
        XCTAssertTrue(projectState.models.isEmpty)
        XCTAssertEqual("", createPony.model.appLabel)
    }

    func test_stateForwards_replacesAModelOfTheSameName() throws {
        var state = try makeState("test_crmo", pony())
        try CreateModel(model: Model("PONY").field("id", .auto())).stateForwards("test_crmo", &state)
        XCTAssertEqual(1, state.models.count)
        XCTAssertEqual(["id"], try state.model("test_crmo", "pony").fields.names)
    }

    // Django: test_create_model_with_duplicate_field_name
    func test_validate_reportsADuplicateFieldName() {
        let operation = CreateModel(model: Model("Pony")
            .field("id", .auto())
            .field("pink", .text())
            .field("pink", .integer().default(1)))
        assertThrows("Found duplicate value pink in CreateModel fields argument.", try operation.validate())
    }

    // Django: test_create_model_with_duplicate_base
    func test_validate_reportsADuplicateBase() {
        let message = "Found duplicate value test_crmo.pony in CreateModel bases argument."
        assertThrows(message, try CreateModel(model: Model("Pony").inheriting("test_crmo.Pony", "test_crmo.Pony")).validate())
        assertThrows(message, try CreateModel(model: Model("Pony").inheriting("test_crmo.Pony", "test_crmo.pony")).validate())
    }

    // §4.y: the issues of a typed model and of its parts reach validate().
    func test_validate_reportsTheIssuesOfATypedModel() {
        let ponies = Table("PONY")
        let plain = "a model is named by a plain Table(name), without a database, an alias or a clause."
        assertThrows("'SELECT * FROM \"PONY\" AS \"p\"' does not name a model: \(plain)",
                     try CreateModel(model: Model(ponies.alias("p")).field("id", .auto())).validate())
        assertThrows("'abs(\"pink\")' does not name a field of model PONY: a field is named by its column, " +
                        "SQLite.Expression<V>(name), bare or qualified by 'PONY'.",
                     try CreateModel(model: Model(ponies).field(pink).unique("u", pink.absoluteValue)).validate())
        assertThrows("'abs(\"pink\")' does not name a field of index 'i': a field is named by its column, " +
                        "SQLite.Expression<V>(name), bare. An index on expressions is declared with Index(_:expressions:).",
                     try CreateModel(model: Model(ponies).field(pink).index(Index("i", on: pink.absoluteValue))).validate())
        assertThrows("The SQL of constraint 'c' is the bound value 'pink > 0', not an expression: a Swift value passed as " +
                        "SQL is bound, not parsed. Write it with the SQLite.swift DSL.",
                     try CreateModel(model: Model(ponies).field(pink).check("c", "pink > 0")).validate())
        XCTAssertNoThrow(try CreateModel(model: Model(ponies).field(pink).field(ponies[SQLite.Expression<String>("name")]))
            .validate())
    }

    func test_validate_acceptsAWellFormedModel() {
        XCTAssertNoThrow(try createPony.validate())
        XCTAssertNoThrow(try CreateModel(model: shetlandPony("test_crmoih")).validate())
    }

    // Django: test_create_model_with_constraint
    func test_stateForwards_keepsConstraintsAndIndexes() throws {
        let operation = CreateModel(model: Model("Pony")
            .field("id", .auto())
            .field("pink", .integer().default(3))
            .check("test_constraint_pony_pink_gt_2", pink > 2)
            .index(Index("pony_pink_idx", on: "pink")))
        let state = try makeState("test_crmo", after: [operation])
        XCTAssertEqual(1, try state.model("test_crmo", "pony").constraints.count)
        XCTAssertEqual(["pony_pink_idx"], try state.model("test_crmo", "pony").indexes.map(\.name))
    }

    // Django: test_create_model_inheritance
    func test_stateForwards_addsAModelThatInherits() throws {
        let projectState = try makeState("test_crmoih", pony())
        let newState = try makeState("test_crmoih", after: [CreateModel(model: shetlandPony("test_crmoih"))],
                                 from: projectState)
        XCTAssertNotNil(newState.models[ModelKey("test_crmoih", "shetlandpony")])
        XCTAssertEqual(["test_crmoih.Pony"], try newState.model("test_crmoih", "ShetlandPony").bases)
        XCTAssertNil(projectState.models[ModelKey("test_crmoih", "shetlandpony")])
    }

    // Django: test_create_unmanaged_model and SwappableOperationTests.test_create_ignore_swapped
    func test_stateForwards_addsUnmanagedAndSwappableModelsToo() throws {
        let unmanaged = CreateModel(model: Model("UnmanagedPony").field("id", .auto()).unmanaged())
        let swappable = CreateModel(model: Model("Pony").field("id", .auto()).swappable("TEST_SWAP_MODEL"))
        let state = try makeState("test_crummo", after: [unmanaged, swappable])
        XCTAssertFalse(try state.model("test_crummo", "unmanagedpony").managed)
        XCTAssertEqual("TEST_SWAP_MODEL", try state.model("test_crummo", "pony").swappable)
    }

    func test_referencesModel_matchesItsOwnNameInAnyCase() {
        XCTAssertTrue(createPony.referencesModel("Pony", "migrations"))
        XCTAssertTrue(createPony.referencesModel("PONY", "migrations"))
        XCTAssertFalse(createPony.referencesModel("Rider", "migrations"))
    }

    func test_referencesModel_followsBases() {
        let bare = CreateModel(model: Model("Bar").field("size", .integer()).inheriting("Foo"))
        XCTAssertTrue(bare.referencesModel("Foo", "migrations"))
        XCTAssertTrue(bare.referencesModel("foo", "testapp"))
        let qualified = CreateModel(model: Model("Bar").field("size", .integer()).inheriting("testapp.Foo"))
        XCTAssertTrue(qualified.referencesModel("Foo", "testapp"))
        XCTAssertFalse(qualified.referencesModel("Foo", "otherapp"))
        XCTAssertFalse(qualified.referencesModel("Baz", "testapp"))
    }

    func test_referencesModel_followsForeignKeyFields() {
        let bare = CreateModel(model: Model("Bar").field("other", .foreignKey("Foo")))
        XCTAssertTrue(bare.referencesModel("Foo", "migrations"))
        let qualified = CreateModel(model: Model("Bar").field("other", .foreignKey("testapp.Foo")))
        XCTAssertTrue(qualified.referencesModel("Foo", "testapp"))
        XCTAssertFalse(qualified.referencesModel("Foo", "otherapp"))
        let recursive = CreateModel(model: Model("Bar").field("parent", .foreignKey("self").null()))
        XCTAssertTrue(recursive.referencesModel("Bar", "migrations"))
        XCTAssertFalse(recursive.referencesModel("Foo", "migrations"))
        let typed = CreateModel(model: Model("Bar").field("other", Field(String.self).references("Foo", "name")))
        XCTAssertTrue(typed.referencesModel("Foo", "migrations"))
    }

    func test_referencesModel_followsForeignKeyConstraints() {
        let operation = CreateModel(model: Model("Gallery")
            .field("tool", Field(String.self))
            .field("tab", Field(String.self))
            .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "ztron.Tool", ["name", "tab"]))
        XCTAssertTrue(operation.referencesModel("Tool", "ztron"))
        XCTAssertFalse(operation.referencesModel("Tool", "guides"))
        XCTAssertFalse(operation.referencesModel("Map", "ztron"))
    }

    // Django: TestCreateModel.test_references_model_mixin
    func test_referencesModel_isFalseForAnUnrelatedModel() {
        let operation = CreateModel(model: Model("name").inheriting("migrations.Mixin"))
        XCTAssertFalse(operation.referencesModel("other_model", "migrations"))
    }

    func test_referencesField_followsReferencesModel() {
        XCTAssertTrue(createPony.referencesField("Pony", "pink", "migrations"))
        XCTAssertFalse(createPony.referencesField("Rider", "pink", "migrations"))
    }

    func test_equality_comparesTheModel() {
        XCTAssertEqual(createPony, createPony)
        XCTAssertTrue(createPony.isEqual(to: createPony))
        XCTAssertNotEqual(createPony, CreateModel(model: Model("Pony").field("id", .auto())))
        XCTAssertFalse(createPony.isEqual(to: DeleteModel(name: "Pony")))
    }
}
