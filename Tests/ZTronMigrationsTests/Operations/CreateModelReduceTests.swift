import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the cases of Django's tests/migrations/test_optimizer.py whose reductions have a model
// operation on the left. Not ported, with the reason codes of Documentation/Parity.md:
//   PYTHON  test_none_app_label (the app label is a `String`)
//   ORM     test_create_alter_model_managers, test_create_model_add_field_not_through_m2m_through
// The cases about field, index and constraint operations alone are in FieldOperationsOptimizerTests,
// and the ones that mix families (the last case of test_optimize_through_create, the full
// test_swapping_fields_names) in OperationsIntegrationTests.
class CreateModelReduceTests: ModelOperationTestCase {
    private let weight = SQLite.Expression<Int>("weight")

    private func foo(_ name: String = "Foo") -> Model {
        Model(name).field("name", .char(255))
    }

    private func bar() -> Model {
        Model("Bar").field("size", .integer())
    }

    /// Django's `Foo` with options, a base and (there) managers, which every merge must carry over.
    private func decoratedFoo(_ change: (Model) -> Model = { $0 }) -> CreateModel {
        CreateModel(model: change(foo()).option("verbose_name", "Foo").inheriting("migrations.UnicodeModel"))
    }

    // Django: test_single
    func test_optimize_leavesASingleOperationAloneInOnePass() {
        assertOptimizesTo([DeleteModel(name: "Foo")], [DeleteModel(name: "Foo")], exact: 1)
    }

    // Django: test_create_delete_model
    func test_createModel_andDeleteModel_collapseIntoNothing() {
        assertOptimizesTo([CreateModel(model: foo()), DeleteModel(name: "Foo")], [])
        assertOptimizesTo([CreateModel(model: foo()), DeleteModel(name: "foo")], [])
    }

    // Django: test_create_rename_model
    func test_createModel_absorbsRenameModel() {
        assertOptimizesTo(
            [decoratedFoo(), RenameModel(oldName: "Foo", newName: "Bar")],
            [CreateModel(model: foo("Bar").option("verbose_name", "Foo").inheriting("migrations.UnicodeModel"))]
        )
    }

    // D12: the model's own references follow the rename, as ProjectState.renameModel points them.
    func test_createModel_absorbingRenameModel_repointsItsOwnReferencesToTheOldName() {
        let vertex = Model("Vertex").field("name", .char(255).unique())
            .field("bare", .foreignKey("Vertex").null())
            .field("qualified", .foreignKey("migrations.vertex").null())
            .field("own", .foreignKey("self").null())
            .field("other", .foreignKey("Tool").null())
            .field("elsewhere", .foreignKey("guides.Vertex").null())
            .field("plain", .integer())
            .foreignKey("vertex_bare_fk", ["name"], references: "Vertex", ["name"])
            .foreignKey("vertex_qualified_fk", ["name"], references: "migrations.Vertex", ["name"])
            .foreignKey("vertex_own_fk", ["name"], references: "self", ["name"])
            .foreignKey("vertex_tool_fk", ["name"], references: "Tool", ["name"])
            .unique("vertex_name_unique", "name")
        let node = Model("Node").field("name", .char(255).unique())
            .field("bare", .foreignKey("migrations.Node").null())
            .field("qualified", .foreignKey("migrations.Node").null())
            .field("own", .foreignKey("self").null())
            .field("other", .foreignKey("Tool").null())
            .field("elsewhere", .foreignKey("guides.Vertex").null())
            .field("plain", .integer())
            .foreignKey("vertex_bare_fk", ["name"], references: "migrations.Node", ["name"])
            .foreignKey("vertex_qualified_fk", ["name"], references: "migrations.Node", ["name"])
            .foreignKey("vertex_own_fk", ["name"], references: "self", ["name"])
            .foreignKey("vertex_tool_fk", ["name"], references: "Tool", ["name"])
            .unique("vertex_name_unique", "name")
        assertOptimizesTo([CreateModel(model: vertex), RenameModel(oldName: "Vertex", newName: "Node")],
                          [CreateModel(model: node)])
        // In another app a bare name resolves there, so only the references to that app's model move.
        assertOptimizesTo(
            [CreateModel(model: vertex), RenameModel(oldName: "Vertex", newName: "Node")],
            [CreateModel(model: Model("Node").field("name", .char(255).unique())
                .field("bare", .foreignKey("guides.Node").null())
                .field("qualified", .foreignKey("migrations.vertex").null())
                .field("own", .foreignKey("self").null())
                .field("other", .foreignKey("Tool").null())
                .field("elsewhere", .foreignKey("guides.Node").null())
                .field("plain", .integer())
                .foreignKey("vertex_bare_fk", ["name"], references: "guides.Node", ["name"])
                .foreignKey("vertex_qualified_fk", ["name"], references: "migrations.Vertex", ["name"])
                .foreignKey("vertex_own_fk", ["name"], references: "self", ["name"])
                .foreignKey("vertex_tool_fk", ["name"], references: "Tool", ["name"])
                .unique("vertex_name_unique", "name"))],
            app: "guides"
        )
    }

    // D12: the merged operation leaves the state the two operations it replaces leave.
    func test_createModel_absorbingRenameModel_leavesTheStateOfTheTwoOperations() throws {
        let vertex = Model("Vertex").field("name", .char(255).unique())
            .field("parent", .foreignKey("Vertex").null())
            .field("root", .foreignKey("self").null())
            .foreignKey("vertex_parent_fk", ["name"], references: "migrations.Vertex", ["name"])
        var optimizer = MigrationOptimizer()
        let merged = optimizer.optimize([CreateModel(model: vertex), RenameModel(oldName: "Vertex", newName: "Node")],
                                        "migrations")
        var separate = ProjectState()
        try CreateModel(model: vertex).stateForwards("migrations", &separate)
        try RenameModel(oldName: "Vertex", newName: "Node").stateForwards("migrations", &separate)
        var together = ProjectState()
        for operation in merged {
            try operation.stateForwards("migrations", &together)
        }
        XCTAssertEqual(together.models[ModelKey("migrations", "node")], separate.models[ModelKey("migrations", "node")])
        XCTAssertEqual(together.models[ModelKey("migrations", "node")]?.fields["parent"]?.relation?.to, "migrations.Node")
        XCTAssertEqual(together.models[ModelKey("migrations", "node")]?.fields["root"]?.relation?.to, "self")
    }

    // Django: test_rename_model_self
    func test_renameModel_absorbsALaterRenameOfTheSameModel() {
        assertOptimizesTo(
            [RenameModel(oldName: "Foo", newName: "Baa"), RenameModel(oldName: "Baa", newName: "Bar")],
            [RenameModel(oldName: "Foo", newName: "Bar")]
        )
    }

    // Django: test_create_alter_model_options
    func test_createModel_absorbsAlterModelOptions() {
        assertOptimizesTo(
            [CreateModel(model: Model("Foo")), AlterModelOptions(name: "Foo", options: ["verbose_name_plural": "Foozes"])],
            [CreateModel(model: Model("Foo").option("verbose_name_plural", "Foozes"))]
        )
        assertOptimizesTo(
            [CreateModel(model: Model("Foo")), AlterModelOptions(name: "Foo", options: ["managed": false])],
            [CreateModel(model: Model("Foo").unmanaged())]
        )
    }

    // Django: test_create_alter_model_table
    func test_createModel_absorbsAlterModelTable() {
        assertOptimizesTo([CreateModel(model: Model("Foo")), AlterModelTable(name: "foo", table: "foo")],
                          [CreateModel(model: Model("Foo").table("foo"))])
    }

    // Django: test_create_alter_model_table_comment
    func test_createModel_absorbsAlterModelTableComment() {
        assertOptimizesTo(
            [CreateModel(model: Model("Foo")), AlterModelTableComment(name: "foo", tableComment: "A lovely table.")],
            [CreateModel(model: Model("Foo").comment("A lovely table."))]
        )
    }

    // Django: test_create_model_and_remove_model_options
    func test_createModel_dropsTheOptionsAlterModelOptionsLeavesOut() {
        assertOptimizesTo(
            [CreateModel(model: Model("MyModel").option("verbose_name", "My Model")),
             AlterModelOptions(name: "MyModel", options: [:])],
            [CreateModel(model: Model("MyModel"))]
        )
        assertOptimizesTo(
            [CreateModel(model: Model("MyModel").option("verbose_name", "My Model")
                .option("verbose_name_plural", "My Model plural")),
             AlterModelOptions(name: "MyModel", options: ["verbose_name": "My Model"])],
            [CreateModel(model: Model("MyModel").option("verbose_name", "My Model"))]
        )
        // An option that AlterModelOptions does not own survives, and `managed` goes back to its default.
        assertOptimizesTo(
            [CreateModel(model: Model("MyModel").option("custom", 1).unmanaged()),
             AlterModelOptions(name: "MyModel", options: [:])],
            [CreateModel(model: Model("MyModel").option("custom", 1))]
        )
    }

    // Django: _test_create_alter_foo_delete_model
    private func assertCreateAlterDeleteCollapses(_ alter: any MigrationOperation, line: UInt = #line) {
        assertOptimizesTo(
            [CreateModel(model: foo()), AlterModelTable(name: "Foo", table: "woohoo"), alter, DeleteModel(name: "Foo")],
            [], line: line
        )
    }

    // Django: test_create_alter_unique_delete_model
    func test_createAlterUniqueDeleteModel_collapseIntoNothing() {
        assertCreateAlterDeleteCollapses(AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "b"]]))
    }

    // Django: test_create_alter_index_delete_model
    func test_createAlterIndexDeleteModel_collapseIntoNothing() {
        assertCreateAlterDeleteCollapses(AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]]))
    }

    // Django: test_create_alter_owrt_delete_model
    func test_createAlterOrderDeleteModel_collapseIntoNothing() {
        assertCreateAlterDeleteCollapses(AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "a"))
    }

    // Django: test_alter_alter_table_model
    func test_alterModelTable_givesWayToALaterOne() {
        assertOptimizesTo([AlterModelTable(name: "Foo", table: "a"), AlterModelTable(name: "Foo", table: "b")],
                          [AlterModelTable(name: "Foo", table: "b")])
    }

    // Django: test_alter_alter_unique_model
    func test_alterUniqueTogether_givesWayToALaterOne() {
        assertOptimizesTo(
            [AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "b"]]),
             AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "c"]])],
            [AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "c"]])]
        )
    }

    // Django: test_alter_alter_index_model
    func test_alterIndexTogether_givesWayToALaterOne() {
        assertOptimizesTo(
            [AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]]),
             AlterIndexTogether(name: "Foo", indexTogether: [["a", "c"]])],
            [AlterIndexTogether(name: "Foo", indexTogether: [["a", "c"]])]
        )
    }

    // Django: test_alter_alter_owrt_model
    func test_alterOrderWithRespectTo_givesWayToALaterOne() {
        assertOptimizesTo(
            [AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "a"),
             AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "b")],
            [AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "b")]
        )
    }

    func test_alterUniqueTogether_reducesAcrossAlterIndexTogether() {
        // The two together operations do not touch each other's option.
        assertOptimizesTo(
            [AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "b"]]),
             AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]]),
             AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "c"]])],
            [AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]]),
             AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "c"]])]
        )
    }

    // Django: test_optimize_through_create, except its last case
    func test_createAndDelete_collapseThroughUnrelatedCreations() {
        let createBar = CreateModel(model: bar())
        assertOptimizesTo([CreateModel(model: foo()), createBar, DeleteModel(name: "Foo")], [createBar])
        assertOptimizesTo([CreateModel(model: foo()), createBar, DeleteModel(name: "Bar"), DeleteModel(name: "Foo")], [])
        assertOptimizesTo([CreateModel(model: foo()), createBar, DeleteModel(name: "Foo"), DeleteModel(name: "Bar")], [])
    }

    // Django: test_optimize_through_create, the foreign key cases
    func test_createAndDelete_doNotCollapseThroughAForeignKeyToTheModel() {
        let qualified = CreateModel(model: Model("Bar").field("other", .foreignKey("testapp.Foo")))
        // The operations are optimized if the foreign key references a model from the other app.
        assertOptimizesTo([CreateModel(model: foo()), qualified, DeleteModel(name: "Foo")], [qualified], app: "otherapp")
        // But it shouldn't work if a foreign key references a model with the same app label.
        assertDoesNotOptimize([CreateModel(model: foo()),
                               CreateModel(model: Model("Bar").field("other", .foreignKey("Foo"))),
                               DeleteModel(name: "Foo")])
        assertDoesNotOptimize([CreateModel(model: foo()), qualified, DeleteModel(name: "Foo")], app: "testapp")
    }

    // Django: test_optimize_through_create, the bases cases
    func test_createAndDelete_doNotCollapseThroughAModelThatInherits() {
        // This should not work: bases should block it.
        assertDoesNotOptimize([CreateModel(model: foo()), CreateModel(model: bar().inheriting("Foo")),
                               DeleteModel(name: "Foo")])
        let qualified = CreateModel(model: bar().inheriting("testapp.Foo"))
        assertDoesNotOptimize([CreateModel(model: foo()), qualified, DeleteModel(name: "Foo")], app: "testapp")
        // The same operations should be optimized if none of the bases belong to that app.
        assertOptimizesTo([CreateModel(model: foo()), qualified, DeleteModel(name: "Foo")], [qualified], app: "otherapp")
    }

    // Django: test_create_model_add_field
    func test_createModel_absorbsAddField() {
        assertOptimizesTo(
            [decoratedFoo(), AddField(modelName: "Foo", name: "age", field: .integer())],
            [decoratedFoo { $0.field("age", .integer()) }]
        )
    }

    // Django: test_create_model_reordering
    func test_createModel_movesBehindTheModelItsNewForeignKeyPointsAt() {
        let link = CreateModel(model: Model("Link").field("url", .text()))
        assertOptimizesTo(
            [CreateModel(model: foo()), link,
             AddField(modelName: "Foo", name: "link", field: .foreignKey("migrations.Link"))],
            [link, CreateModel(model: foo().field("link", .foreignKey("migrations.Link")))]
        )
    }

    // Django: test_create_model_reordering_circular_fk
    func test_createModel_reorderingEndsWhenForeignKeysPointBothWays() {
        let addBarFK = AddField(modelName: "Foo", name: "bar_fk", field: .foreignKey("migrations.Bar"))
        assertOptimizesTo(
            [CreateModel(model: Model("Bar").field("url", .text())), CreateModel(model: foo()),
             AddField(modelName: "Bar", name: "foo_fk", field: .foreignKey("migrations.Foo")), addBarFK],
            [CreateModel(model: foo()),
             CreateModel(model: Model("Bar").field("url", .text()).field("foo_fk", .foreignKey("migrations.Foo"))),
             addBarFK]
        )
    }

    // Django: test_create_model_no_reordering_for_unrelated_fk
    func test_createModel_staysInPlaceForAForeignKeyOfAnotherModel() {
        assertDoesNotOptimize([
            CreateModel(model: foo()), CreateModel(model: Model("Link").field("url", .text())),
            AddField(modelName: "Other", name: "link", field: .foreignKey("migrations.Link"))
        ])
    }

    // Django: test_create_model_no_reordering_of_inherited_model
    func test_createModel_isNotMovedAheadOfItsParent() {
        let parent = CreateModel(model: Model("ParentModel").field("bar", .char(255)))
        let child = CreateModel(model: Model("ChildModel").field("baz", .char(255)).inheriting("migrations.parentmodel"))
        let other = Model("Other").field("foo", .char(255))
        assertOptimizesTo(
            [CreateModel(model: other), parent, child,
             AddField(modelName: "Other", name: "fk", field: .foreignKey("migrations.ChildModel"))],
            [parent, child, CreateModel(model: other.field("fk", .foreignKey("migrations.ChildModel")))]
        )
    }

    // Django: test_create_model_alter_field
    func test_createModel_absorbsAlterField() {
        assertOptimizesTo(
            [decoratedFoo(), AlterField(modelName: "Foo", name: "name", field: .integer())],
            [CreateModel(model: Model("Foo").field("name", .integer()).option("verbose_name", "Foo")
                .inheriting("migrations.UnicodeModel"))]
        )
    }

    /// A check names a column where Django's names a field, so when `AlterField` moves the field
    /// to another column the SQL of the merged `CreateModel` has to follow, as the state's does.
    func test_createModel_absorbingAlterField_renamesTheColumnInItsSQL() throws {
        let mass = SQLite.Expression<Int>("mass")
        let create = CreateModel(model: Model("Foo").field("weight", .integer())
            .check("foo_weight_gte_0", weight >= 0)
            .index(Index("foo_heavy_idx", on: "weight").where(weight > 5)))
        let alter = AlterField(modelName: "Foo", name: "weight", field: .integer().column("mass"))
        let merged = CreateModel(model: Model("Foo").field("weight", .integer().column("mass"))
            .check("foo_weight_gte_0", mass >= 0)
            .index(Index("foo_heavy_idx", on: "weight").where(mass > 5)))
        assertOptimizesTo([create, alter], [merged])
        XCTAssertEqual(try makeState("migrations", after: [create, alter]), try makeState("migrations", after: [merged]))
        // The editor refuses a check that names a column the table does not have.
        try apply("migrations", [merged])
        XCTAssertEqual(["id", "mass"], try columnNames("migrations_foo"))
        assertViolatesConstraint("INSERT INTO migrations_foo (mass) VALUES (-1)")
        // Going back to the column named after the field takes the SQL back as well.
        let back = AlterField(modelName: "Foo", name: "weight", field: .integer())
        assertOptimizesTo([merged, back], [create])
    }

    // Django: test_create_model_rename_field
    func test_createModel_absorbsRenameField() {
        assertOptimizesTo(
            [decoratedFoo(), RenameField(modelName: "Foo", oldName: "name", newName: "title")],
            [CreateModel(model: Model("Foo").field("title", .char(255)).option("verbose_name", "Foo")
                .inheriting("migrations.UnicodeModel"))]
        )
    }

    // Django: test_create_model_remove_field
    func test_createModel_absorbsRemoveField() {
        assertOptimizesTo(
            [decoratedFoo { $0.field("age", .integer()) }, RemoveField(modelName: "Foo", name: "age")],
            [decoratedFoo()]
        )
    }

    // Django: test_optimize_through_fields
    func test_optimize_collapsesAModelToNothingAndAnotherToOneField() {
        assertOptimizesTo(
            [
                CreateModel(model: foo()), CreateModel(model: bar()),
                AddField(modelName: "Foo", name: "age", field: .integer()),
                AddField(modelName: "Bar", name: "width", field: .integer()),
                AlterField(modelName: "Foo", name: "age", field: .integer()),
                RenameField(modelName: "Bar", oldName: "size", newName: "dimensions"),
                RemoveField(modelName: "Foo", name: "age"),
                RenameModel(oldName: "Foo", newName: "Phou"),
                RemoveField(modelName: "Bar", name: "dimensions"),
                RenameModel(oldName: "Phou", newName: "Fou"),
                DeleteModel(name: "Fou")
            ],
            [CreateModel(model: Model("Bar").field("width", .integer()))]
        )
    }

    // Django: test_optimize_elidable_operation
    func test_optimize_dropsElidableOperations() {
        let elidable = Inert(isElidable: true)
        assertOptimizesTo(
            [elidable, CreateModel(model: foo()), elidable, CreateModel(model: bar()), elidable,
             RenameModel(oldName: "Foo", newName: "Phou"), DeleteModel(name: "Bar"), elidable],
            [CreateModel(model: foo("Phou"))]
        )
    }

    // Django: test_create_model_add_index
    func test_createModel_absorbsAddIndex() {
        let pony = Model("Pony").field("weight", .integer()).field("age", .integer())
            .index(Index("idx_pony_age", on: "age"))
        assertOptimizesTo(
            [CreateModel(model: pony), AddIndex(modelName: "Pony", index: Index("idx_pony_weight", on: "weight"))],
            [CreateModel(model: pony.index(Index("idx_pony_weight", on: "weight")))]
        )
    }

    // Django: test_create_model_remove_index
    func test_createModel_absorbsRemoveIndex() {
        let pony = Model("Pony").field("weight", .integer()).field("age", .integer())
        assertOptimizesTo(
            [CreateModel(model: pony.index(Index("idx_pony_age", on: "age")).index(Index("idx_pony_weight", on: "weight"))),
             RemoveIndex(modelName: "Pony", name: "idx_pony_age")],
            [CreateModel(model: pony.index(Index("idx_pony_weight", on: "weight")))]
        )
    }

    // Django: test_create_model_rename_index_no_old_fields
    func test_createModel_doesNotAbsorbRenameIndex() {
        let pony = Model("Pony").field("weight", .integer()).field("age", .integer())
            .index(Index("idx_pony_age", on: "age"))
        assertDoesNotOptimize([
            CreateModel(model: pony),
            RenameIndex(modelName: "Pony", newName: "idx_pony_age_new", oldName: "idx_pony_age")
        ])
    }

    // Django: test_create_model_add_constraint
    func test_createModel_absorbsAddConstraint() {
        let pony = Model("Pony").field("weight", .integer())
        let constraint = Constraint.check("pony_weight_gt_0", weight > 0)
        assertOptimizesTo([CreateModel(model: pony), AddConstraint(modelName: "Pony", constraint: constraint)],
                          [CreateModel(model: pony.constraint(constraint))])
    }

    // Django: test_create_model_alter_constraint
    func test_createModel_absorbsAlterConstraintAtTheEnd() {
        let pony = Model("Pony").field("weight", .integer())
        let original = Constraint.check("pony_weight_gt_0", weight > 0)
        let altered = Constraint.check("pony_weight_gt_0", weight > 1)
        let unique = Constraint.unique("pony_weight_unique", "weight")
        assertOptimizesTo(
            [CreateModel(model: pony.constraint(original).constraint(unique)),
             AlterConstraint(modelName: "Pony", name: "pony_weight_gt_0", constraint: altered)],
            [CreateModel(model: pony.constraint(unique).constraint(altered))]
        )
    }

    // Django: test_create_model_remove_constraint
    func test_createModel_absorbsRemoveConstraint() {
        let pony = Model("Pony").field("weight", .integer())
        let unique = Constraint.unique("pony_weight_unique", "weight")
        assertOptimizesTo(
            [CreateModel(model: pony.check("pony_weight_gt_0", weight > 0).constraint(unique)),
             RemoveConstraint(modelName: "Pony", name: "pony_weight_gt_0")],
            [CreateModel(model: pony.constraint(unique))]
        )
    }

    func test_createModel_leavesOperationsOnOtherModelsAlone() {
        let operations: [any MigrationOperation] = [
            AlterModelTable(name: "Other", table: "t"),
            AddIndex(modelName: "Other", index: Index("i", on: "a")),
            RemoveIndex(modelName: "Other", name: "i"),
            AddConstraint(modelName: "Other", constraint: .unique("u", "a")),
            AlterConstraint(modelName: "Other", name: "u", constraint: .unique("u", "b")),
            RemoveConstraint(modelName: "Other", name: "u"),
            AlterField(modelName: "Other", name: "a", field: .integer()),
            RemoveField(modelName: "Other", name: "a"),
            RenameField(modelName: "Other", oldName: "a", newName: "b"),
            RenameModel(oldName: "Other", newName: "Another"),
            DeleteModel(name: "Other")
        ]
        for operation in operations {
            if case .replace = CreateModel(model: foo()).reduce(operation, "migrations") {
                XCTFail("CreateModel absorbed \(operation)")
            }
        }
    }
}

/// What `CreateModel.reduce` does beyond Django's own test cases.
class CreateModelReduceDetailTests: ModelOperationTestCase {
    private func abc() -> Model {
        Model("Foo").field("a", .integer()).field("b", .integer()).field("c", .integer())
    }

    // Django: _test_create_alter_foo_field, for AlterUniqueTogether, AlterIndexTogether and
    // AlterOrderWithRespectTo
    private func assertCreateAlterFieldMerges(_ alter: any MigrationOperation, _ option: (Model, String) -> Model,
                                              removed: (Model) -> Model, line: UInt = #line) {
        let twoFields = Model("Foo").field("a", .integer()).field("b", .integer())
        // AddField
        assertOptimizesTo(
            [CreateModel(model: twoFields), alter, AddField(modelName: "Foo", name: "c", field: .integer())],
            [CreateModel(model: option(abc(), "b"))], line: line
        )
        // AlterField
        assertOptimizesTo(
            [CreateModel(model: twoFields), alter, AlterField(modelName: "Foo", name: "b", field: .char(255))],
            [CreateModel(model: option(Model("Foo").field("a", .integer()).field("b", .char(255)), "b"))], line: line
        )
        assertOptimizesTo(
            [CreateModel(model: abc()), alter, AlterField(modelName: "Foo", name: "c", field: .char(255))],
            [CreateModel(model: option(Model("Foo").field("a", .integer()).field("b", .integer()).field("c", .char(255)), "b"))],
            line: line
        )
        // RenameField
        let renamed = Model("Foo").field("a", .integer()).field("c", .integer())
        assertOptimizesTo(
            [CreateModel(model: twoFields), alter, RenameField(modelName: "Foo", oldName: "b", newName: "c")],
            [CreateModel(model: option(renamed, "c"))], line: line
        )
        assertOptimizesTo(
            [CreateModel(model: twoFields), alter, RenameField(modelName: "Foo", oldName: "b", newName: "x"),
             RenameField(modelName: "Foo", oldName: "x", newName: "c")],
            [CreateModel(model: option(renamed, "c"))], line: line
        )
        assertOptimizesTo(
            [CreateModel(model: abc()), alter, RenameField(modelName: "Foo", oldName: "c", newName: "d")],
            [CreateModel(model: option(Model("Foo").field("a", .integer()).field("b", .integer()).field("d", .integer()), "b"))],
            line: line
        )
        // RemoveField
        assertOptimizesTo(
            [CreateModel(model: twoFields), alter, RemoveField(modelName: "Foo", name: "b")],
            [CreateModel(model: removed(Model("Foo").field("a", .integer())))], line: line
        )
        assertOptimizesTo(
            [CreateModel(model: abc()), alter, RemoveField(modelName: "Foo", name: "c")],
            [CreateModel(model: option(twoFields, "b"))], line: line
        )
    }

    // Django: test_create_alter_unique_field
    func test_createAlterUniqueTogether_mergesWithFieldOperations() {
        assertCreateAlterFieldMerges(AlterUniqueTogether(name: "Foo", uniqueTogether: [["a", "b"]]),
                                     { $0.uniqueTogether("a", $1) }, removed: { $0.uniqueTogether("a") })
    }

    // Django: test_create_alter_index_field
    func test_createAlterIndexTogether_mergesWithFieldOperations() {
        assertCreateAlterFieldMerges(AlterIndexTogether(name: "Foo", indexTogether: [["a", "b"]]),
                                     { $0.indexTogether("a", $1) }, removed: { $0.indexTogether("a") })
    }

    // Django: test_create_alter_owrt_field
    func test_createAlterOrderWithRespectTo_mergesWithFieldOperations() {
        assertCreateAlterFieldMerges(AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: "b"),
                                     { $0.orderWithRespectTo($1) }, removed: { $0 })
    }

    func test_createModel_absorbsAlterOrderWithRespectToNil() {
        assertOptimizesTo(
            [CreateModel(model: abc().orderWithRespectTo("b")), AlterOrderWithRespectTo(name: "Foo", orderWithRespectTo: nil)],
            [CreateModel(model: abc())]
        )
    }

    func test_removeField_dropsEmptyAndDuplicateSetsFromTheTogetherOptions() {
        let model = abc().uniqueTogether("a", "b").uniqueTogether("b").uniqueTogether("a").indexTogether("b", "c")
        assertOptimizesTo(
            [CreateModel(model: model), RemoveField(modelName: "Foo", name: "b")],
            [CreateModel(model: Model("Foo").field("a", .integer()).field("c", .integer()).uniqueTogether("a")
                .indexTogether("c"))]
        )
    }

    func test_removeField_matchesTheTogetherOptionsByLowerCasedName() {
        // As in Django, the field is removed whatever its case, but the together options are searched
        // for the lower-cased name only.
        let model = Model("Foo").field("a", .integer()).field("B", .integer()).uniqueTogether("a", "B")
        assertOptimizesTo(
            [CreateModel(model: model), RemoveField(modelName: "Foo", name: "B")],
            [CreateModel(model: Model("Foo").field("a", .integer()).uniqueTogether("a", "B"))]
        )
    }

    func test_renameField_rewritesCompositeKeysAndForeignKeyConstraints() {
        let gallery = Model("Gallery")
            .field("name", Field(String.self))
            .field("tool", Field(String.self))
            .primaryKey("name", "tool")
            .foreignKey("gallery_tool_fk", ["tool"], references: "Tool", ["name"])
        assertOptimizesTo(
            [CreateModel(model: gallery), RenameField(modelName: "Gallery", oldName: "tool", newName: "instrument")],
            [CreateModel(model: Model("Gallery")
                .field("name", Field(String.self))
                .field("instrument", Field(String.self))
                .primaryKey("name", "instrument")
                .foreignKey("gallery_tool_fk", ["instrument"], references: "Tool", ["name"]))]
        )
    }

    func test_renameField_ontoAnExistingField_isReportedByValidate() {
        var optimizer = MigrationOptimizer()
        let result = optimizer.optimize(
            [CreateModel(model: abc()), RenameField(modelName: "Foo", oldName: "a", newName: "b")], "migrations"
        )
        XCTAssertEqual(1, result.count)
        assertThrows("Found duplicate value b in CreateModel fields argument.", try result.first?.validate())
    }

    func test_addField_ofAnExistingName_isReportedByValidate() {
        var optimizer = MigrationOptimizer()
        let result = optimizer.optimize(
            [CreateModel(model: abc()), AddField(modelName: "Foo", name: "a", field: .text())], "migrations"
        )
        XCTAssertEqual(1, result.count)
        assertThrows("Found duplicate value a in CreateModel fields argument.", try result.first?.validate())
    }

    func test_alterField_ofAMissingField_isDropped() {
        assertOptimizesTo([CreateModel(model: abc()), AlterField(modelName: "Foo", name: "missing", field: .text())],
                          [CreateModel(model: abc())])
    }

    func test_createModel_doesNotAbsorbAnOptionOperationItDoesNotKnow() {
        /// An option operation of a kind `CreateModel` has no rule for.
        struct Touch: ModelOptionOperation, Equatable {
            var name: String

            func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

            func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {}

            func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {}

            func describe() -> String { "Touch \(name)" }
        }
        assertDoesNotOptimize([CreateModel(model: abc()), Touch(name: "Foo")])
        // Like every option operation it still gives way to the deletion of its model.
        assertOptimizesTo([Touch(name: "Foo"), Touch(name: "foo"), DeleteModel(name: "Foo")], [DeleteModel(name: "Foo")])
        XCTAssertEqual(.alteration, Touch(name: "Foo").category)
    }

    func test_fieldOperations_matchTheModelInAnyCase() {
        assertOptimizesTo([CreateModel(model: abc()), RemoveField(modelName: "FOO", name: "c")],
                          [CreateModel(model: Model("Foo").field("a", .integer()).field("b", .integer()))])
    }

    /// The state after a merged operation is the state after the two it replaces (design gate Q9),
    /// for every merge that involves model operations only.
    func test_merging_keepsTheResultingState() throws {
        let create = CreateModel(model: pony().option("verbose_name", "Pony").uniqueTogether("pink", "weight"))
        let followers: [any MigrationOperation] = [
            AlterModelOptions(name: "Pony", options: ["managed": false, "ordering": ["pink"]]),
            AlterModelOptions(name: "Pony", options: [:]),
            AlterModelTable(name: "Pony", table: "PONY"),
            AlterModelTable(name: "Pony", table: nil),
            AlterModelTableComment(name: "Pony", tableComment: "a pony"),
            AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "green"], ["pink", "green"]]),
            AlterUniqueTogether(name: "Pony", uniqueTogether: []),
            AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]]),
            AlterOrderWithRespectTo(name: "Pony", orderWithRespectTo: "pink"),
            RenameModel(oldName: "Pony", newName: "Horse"),
            DeleteModel(name: "Pony")
        ]
        for follower in followers {
            let optimized = MigrationOptimizer.optimize([create, follower], "test_q9")
            XCTAssertLessThan(optimized.count, 2, "\(follower) was not merged")
            XCTAssertEqual(try makeState("test_q9", after: [create, follower]), try makeState("test_q9", after: optimized),
                           "\(follower)")
        }
    }
}
