import XCTest
import SQLite
@testable import ZTronMigrations

class ProjectStateTests: XCTestCase {
    private func tag(nameLength: Int = 100) -> Model {
        stateModel("migrations", "Tag", ["id": .auto(), "name": .char(nameLength), "hidden": .boolean()])
    }

    // MARK: - Equality

    // Django: StateTests.test_equality
    func test_equality_comparesModels() throws {
        // Test two things that should be equal
        var state = ProjectState()
        state.addModel(tag())
        try state.resolve()
        let other = state
        XCTAssertEqual(state, state)
        XCTAssertEqual(state, other)
        XCTAssertFalse(state != other)

        // Make a very small change (max_len 99) and see if that affects it
        var changed = ProjectState()
        changed.addModel(tag(nameLength: 99))
        XCTAssertNotEqual(changed, other)
        XCTAssertFalse(changed == other)
    }

    func test_equality_ignoresInsertionOrderResolutionAndCaches() throws {
        var first = ProjectState(models: [tag(), stateModel("migrations", "Other", ["id": .auto()])])
        let second = ProjectState(models: [stateModel("migrations", "Other", ["id": .auto()]), tag()])
        XCTAssertEqual(first, second)
        _ = first.relations
        try first.resolve()
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, ProjectState(models: [tag()]))
        XCTAssertNotEqual(first, ProjectState(models: [tag(), stateModel("migrations", "Different", ["id": .auto()])]))
    }

    func test_equality_comparesRealAppsTriggersAndViews() throws {
        let base = ProjectState(models: [tag()])
        XCTAssertNotEqual(base, ProjectState(models: [tag()], realApps: ["contenttypes"]))
        XCTAssertNotEqual(ProjectState(models: [tag()], realApps: ["a"], realModels: [stateModel("a", "M")]),
                          ProjectState(models: [tag()], realApps: ["a"]))
        var first = base
        var second = base
        try first.addTrigger(TriggerState(app: "a", name: "one", model: "Tag", sql: "CREATE TRIGGER one"))
        try first.addTrigger(TriggerState(app: "a", name: "two", model: "Tag", sql: "CREATE TRIGGER two"))
        XCTAssertNotEqual(first, second)
        try second.addTrigger(TriggerState(app: "a", name: "two", model: "Tag", sql: "CREATE TRIGGER two"))
        try second.addTrigger(TriggerState(app: "a", name: "one", model: "Tag", sql: "CREATE TRIGGER one"))
        XCTAssertEqual(first, second)
        try first.addView(ViewState(app: "b", name: "v", sql: "CREATE VIEW v"))
        try first.addView(ViewState(app: "a", name: "v", sql: "CREATE VIEW v"))
        XCTAssertNotEqual(first, second)
        try second.addView(ViewState(app: "a", name: "v", sql: "CREATE VIEW v"))
        try second.addView(ViewState(app: "b", name: "v", sql: "CREATE VIEW v"))
        XCTAssertEqual(first, second)
    }

    // Django: ModelStateTests.test_fields_ordering_equality
    func test_modelState_equalityIgnoresTheOrderOfFields() {
        let state = tag()
        // Purposely re-ordered.
        let reordered = stateModel("migrations", "Tag", ["id": .auto(), "hidden": .boolean(), "name": .char(100)])
        XCTAssertTrue(state.hasSameState(as: reordered))
        XCTAssertNotEqual(state, reordered)
        XCTAssertEqual(ProjectState(models: [state]), ProjectState(models: [reordered]))
        XCTAssertFalse(state.hasSameState(as: tag(nameLength: 99)))
        XCTAssertFalse(state.hasSameState(as: reordered.table("TAG")))
    }

    func test_modelState_equalityTreatsTogetherOptionsAsSets() {
        let first = tag().uniqueTogether("id", "name").uniqueTogether("hidden", "name").indexTogether("a", "b")
            .indexTogether("a")
        let second = tag().uniqueTogether("hidden", "name").uniqueTogether("id", "name").indexTogether("a")
            .indexTogether("a", "b")
        XCTAssertTrue(first.hasSameState(as: second))
        XCTAssertFalse(first.hasSameState(as: second.uniqueTogether("name", "id")))
    }

    // Django: StateTests.test_modelstate_get_field_no_order_wrt_order_field and
    // test_get_order_field_after_removed_order_with_respect_to_field
    func test_modelState_orderIsAnOrdinaryFieldWithoutOrderWithRespectTo() throws {
        var state = ProjectState(models: [
            stateModel("migrations", "HistoricalRecord", ["_order": .positiveSmallInteger()])
        ])
        let record = try state.model("migrations", "historicalrecord")
        XCTAssertEqual(.positiveSmallInteger(), record.field(named: "_order"))
        XCTAssertNil(record.field(named: "_order")?.relation)
        try state.alterModel("migrations", "historicalrecord") { $0.orderWithRespectTo = nil }
        XCTAssertEqual(.positiveSmallInteger(), try state.model("migrations", "historicalrecord").field(named: "_order"))
    }

    // MARK: - Declarations

    // Django: ModelStateTests.test_explicit_index_name and test_from_model_constraints
    func test_initMigrator_keepsIndexesAndConstraints() {
        let size = SQLite.Expression<Int>("size")
        let migrator = Migrator().models(
            "migrations",
            Model("TestModel").field("name", .char(50)).field("size", .integer())
                .index(Index("foo_idx", on: "name")).check("size_gt_1", size > 1)
        )
        let model = ProjectState(migrator: migrator).models[ModelKey("migrations", "testmodel")]
        XCTAssertEqual(["foo_idx"], model?.indexes.map(\.name))
        XCTAssertEqual([.check("size_gt_1", size > 1)], model?.constraints)
    }

    func test_initMigrator_takesTheDeclaredSchemaOfEveryApp() {
        let migrator = Migrator()
            .models("ztron", Model("Tool").field("name", Field(String.self).primaryKey()))
            .unmigrated("legacy", Model("Old").field("id", .auto()))
            .models("ztron", Model("Gallery").field("tool", .foreignKey("Tool")))
            .trigger("ztron", "t", on: "Tool", "CREATE TRIGGER t")
            .view("legacy", "v", "CREATE VIEW v", dependsOn: ["Old"])
        let state = ProjectState(migrator: migrator)
        XCTAssertEqual([ModelKey("ztron", "tool"), ModelKey("ztron", "gallery"), ModelKey("legacy", "old")], state.modelKeys)
        XCTAssertEqual([TriggerState(app: "ztron", name: "t", model: "Tool", sql: "CREATE TRIGGER t")], state.triggers)
        XCTAssertEqual([ViewState(app: "legacy", name: "v", sql: "CREATE VIEW v", dependsOn: ["Old"])], state.views)
        XCTAssertTrue(state.realApps.isEmpty)
        XCTAssertFalse(state.isResolved)
        XCTAssertEqual(ProjectState(), ProjectState(migrator: Migrator()))
    }

    // Django: StateTests.test_ignore_order_wrt
    func test_initMigrator_doesNotIncludeTheOrderField() {
        let migrator = Migrator().models(
            "migrations",
            Model("Author").field("id", .auto()).field("name", .text()),
            Model("Book").field("id", .auto()).field("author", .foreignKey("Author")).orderWithRespectTo("author")
        )
        let state = ProjectState(migrator: migrator)
        XCTAssertEqual(["id", "author"], state.models[ModelKey("migrations", "book")]?.fields.names)
    }

    // Django: StateTests.test_composite_pk_state
    func test_initMigrator_keepsACompositePrimaryKeyAsAField() {
        let migrator = Migrator().models(
            "migrations",
            Model("Foo").primaryKey("account_id", "id").field("account_id", .smallInteger()).field("id", .smallInteger())
        )
        let model = ProjectState(migrator: migrator).models[ModelKey("migrations", "foo")]
        XCTAssertEqual([], model?.constraints)
        XCTAssertEqual([], model?.indexes)
        XCTAssertEqual(3, model?.fields.count)
        XCTAssertEqual(["pk", "account_id", "id"], model?.fields.names)
    }

    // MARK: - Related fields

    private func relatedState() -> ProjectState {
        ProjectState(
            models: [
                stateModel("ztron", "Tool", ["id": .bigAuto(), "name": .char(30), "count": .positiveInteger()]),
                stateModel("ztron", "Gallery", [
                    "name": Field(String.self), "tool": .foreignKey("Tool"), "tool_name": .foreignKey("ztron.Tool", "name"),
                    "tool_count": .foreignKey("Tool", "count"), "parent": .foreignKey("self", "tool"),
                    "typed": Field(Int.self).references("Tool")
                ]).primaryKey("name", "tool"),
                stateModel("ztron", "Label", ["gallery": .oneToOne("Gallery", "tool").primaryKey()])
            ],
            realApps: ["legacy"],
            realModels: [stateModel("legacy", "Old", ["code": Field(String.self).primaryKey()])]
        )
    }

    func test_relatedField_resolvesThePrimaryKeyOrTheNamedField() throws {
        let state = relatedState()
        let gallery = try state.model("ztron", "gallery")
        let tool = try state.relatedField(of: XCTUnwrap(gallery.fields["tool"]?.relation), from: gallery)
        XCTAssertEqual("Tool", tool.model.name)
        XCTAssertEqual("id", tool.name)
        XCTAssertEqual("id", tool.column)
        XCTAssertEqual(.bigAuto(), tool.field)
        let name = try state.relatedField(of: XCTUnwrap(gallery.fields["tool_name"]?.relation), from: gallery)
        XCTAssertEqual("name", name.name)
        let parent = try state.relatedField(of: XCTUnwrap(gallery.fields["parent"]?.relation), from: gallery)
        XCTAssertEqual("Gallery", parent.model.name)
        XCTAssertEqual("tool", parent.name)
    }

    func test_relatedField_findsImplicitKeysAndRealModels() throws {
        var state = relatedState()
        state.addModel(stateModel("ztron", "Plain", ["title": .text()]))
        let owner = try state.model("ztron", "tool")
        XCTAssertEqual("id", try state.relatedField(of: FieldRelation(to: "Plain"), from: owner).name)
        XCTAssertEqual(true, try state.relatedField(of: FieldRelation(to: "Plain"), from: owner).field.autoCreated)
        let old = try state.relatedField(of: FieldRelation(to: "legacy.Old"), from: owner)
        XCTAssertEqual("code", old.column)
        XCTAssertEqual("Old", state.renderedModel(ModelKey("legacy", "old"))?.name)
        XCTAssertEqual("Tool", state.renderedModel(ModelKey("ztron", "tool"))?.name)
        XCTAssertNil(state.renderedModel(ModelKey("legacy", "missing")))
        XCTAssertNil(state.models[ModelKey("legacy", "old")])
    }

    func test_relatedField_reportsWhatItCannotResolve() throws {
        let state = relatedState()
        let gallery = try state.model("ztron", "gallery")
        assertThrows("Related model 'ztron.Missing' cannot be resolved",
                     try state.relatedField(of: FieldRelation(to: "ztron.Missing"), from: gallery))
        var named = FieldRelation(to: "Tool")
        named.toField = "missing"
        assertThrows("Tool has no field named 'missing'", try state.relatedField(of: named, from: gallery))
        assertThrows(
            "ztron.Gallery has a composite primary key; a foreign key to it must name its columns with a foreign " +
                "key constraint.",
            try state.relatedField(of: FieldRelation(to: "ztron.Gallery"), from: gallery)
        )
    }

    func test_datatype_followsForeignKeysToTheirColumn() throws {
        let state = relatedState()
        let gallery = try state.model("ztron", "gallery")
        func datatype(_ name: String) throws -> String? {
            try state.datatype(of: XCTUnwrap(gallery.fields[name]), in: gallery)
        }
        XCTAssertEqual("TEXT", try datatype("name"))
        // A foreign key to an automatic key takes the key's related type.
        XCTAssertEqual("bigint", try datatype("tool"))
        XCTAssertEqual("varchar(30)", try datatype("tool_name"))
        XCTAssertEqual("integer", try datatype("tool_count"))
        // A foreign key to a foreign key follows the chain.
        XCTAssertEqual("bigint", try datatype("parent"))
        XCTAssertEqual("INTEGER", try datatype("typed"))
        XCTAssertNil(try datatype("pk"))
        let label = try state.model("ztron", "label")
        XCTAssertEqual("bigint", try state.datatype(of: XCTUnwrap(label.fields["gallery"]), in: label))
    }

    func test_datatype_reportsACycle() throws {
        let state = ProjectState(models: [
            stateModel("a", "One", ["two": .oneToOne("Two").primaryKey()]),
            stateModel("a", "Two", ["one": .oneToOne("One").primaryKey()])
        ])
        let one = try state.model("a", "one")
        XCTAssertThrowsError(try state.datatype(of: XCTUnwrap(one.fields["two"]), in: one)) { error in
            XCTAssertTrue("\(error)".hasSuffix("refer to each other in a cycle."), "\(error)")
        }
    }
}
