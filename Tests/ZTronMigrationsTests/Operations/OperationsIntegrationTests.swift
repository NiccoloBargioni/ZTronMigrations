import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3: the cases that need operations of more than one family, which the
// tests of each family left out.
//   tests/migrations/test_optimizer.py: the last case of test_optimize_through_create, and
//     test_swapping_fields_names with its CreateModel and RunPython
//   tests/migrations/test_operations.py: test_separate_database_and_state2
class OperationsIntegrationTests: ModelOperationTestCase {
    private func named(_ name: String) -> Model {
        Model(name).field("name", .char(255))
    }

    // Django: OptimizerTests.test_optimize_through_create, the last case
    func test_createAndDelete_collapseThroughFieldsThatComeAndGo() {
        let reviewedBook = Model("Review").field("book", .foreignKey("test_app.Book"))
        assertOptimizesTo(
            [
                CreateModel(model: named("Book")),
                CreateModel(model: named("Person")),
                AddField(modelName: "book", name: "author", field: .foreignKey("test_app.Person")),
                CreateModel(model: reviewedBook),
                CreateModel(model: named("Reviewer")),
                AddField(modelName: "review", name: "reviewer", field: .foreignKey("test_app.Reviewer")),
                RemoveField(modelName: "book", name: "author"),
                DeleteModel(name: "Person")
            ],
            [
                CreateModel(model: named("Book")),
                CreateModel(model: named("Reviewer")),
                CreateModel(model: reviewedBook.field("reviewer", .foreignKey("test_app.Reviewer")))
            ],
            app: "test_app"
        )
    }

    // Django: OptimizerTests.test_swapping_fields_names
    func test_swappingFieldNames_doesNotOptimizeThroughCode() {
        assertDoesNotOptimize([
            CreateModel(model: Model("MyModel").field("field_a", .integer()).field("field_b", .integer())),
            RunSwift(code: .noop),
            RenameField(modelName: "MyModel", oldName: "field_a", newName: "field_c"),
            RenameField(modelName: "MyModel", oldName: "field_b", newName: "field_a"),
            RenameField(modelName: "MyModel", oldName: "field_c", newName: "field_b")
        ])
    }

    // Django: OperationTests.test_separate_database_and_state2
    /// A complex SeparateDatabaseAndState operation: multiple operations both for state and database.
    /// Verifies the state dependencies within each list and that state operations don't affect the database.
    func test_separateDatabaseAndState_keepsTheTwoListsApart() throws {
        let app = "test_separatedatabaseandstate2"
        let projectState = try apply(app, [CreateModel(model: pony())])
        func identified(_ name: String, _ id: Field = .auto()) -> Model {
            Model(name).field("id", id).table(name.lowercased())
        }
        let operation = SeparateDatabaseAndState(
            databaseOperations: [
                CreateModel(model: identified("ILovePonies")),
                // Django uses an IntegerField here, because the model is deleted immediately and an
                // AutoField fails on Oracle.
                CreateModel(model: identified("ILoveMorePonies", .integer().primaryKey())),
                DeleteModel(name: "ILoveMorePonies"),
                CreateModel(model: identified("ILoveEvenMorePonies"))
            ],
            stateOperations: [
                CreateModel(model: identified("SomethingElse")),
                DeleteModel(name: "SomethingElse"),
                CreateModel(model: identified("SomethingCompletelyDifferent"))
            ]
        )
        // Test the state alteration
        var newState = projectState
        try operation.stateForwards(app, &newState)
        func assertModelsAndTables(afterDatabase: Bool, line: UInt = #line) throws {
            // Tables and models exist, or don't, as they should:
            XCTAssertNil(newState.models[ModelKey(app, "somethingelse")], line: line)
            XCTAssertEqual(1, try newState.model(app, "somethingcompletelydifferent").fields.count, line: line)
            XCTAssertNil(newState.models[ModelKey(app, "iloveponies")], line: line)
            XCTAssertNil(newState.models[ModelKey(app, "ilovemoreponies")], line: line)
            XCTAssertNil(newState.models[ModelKey(app, "iloveevenmoreponies")], line: line)
            let tables = try tableNames()
            XCTAssertFalse(tables.contains("somethingelse"), line: line)
            XCTAssertFalse(tables.contains("somethingcompletelydifferent"), line: line)
            XCTAssertFalse(tables.contains("ilovemoreponies"), line: line)
            XCTAssertEqual(afterDatabase, tables.contains("iloveponies"), line: line)
            XCTAssertEqual(afterDatabase, tables.contains("iloveevenmoreponies"), line: line)
        }
        try assertModelsAndTables(afterDatabase: false)
        // Test the database alteration
        try forwards(operation, app, from: projectState, to: newState)
        try assertModelsAndTables(afterDatabase: true)
        // And test reversal
        XCTAssertTrue(operation.reversible)
        try backwards(operation, app, from: newState, to: projectState)
        try assertModelsAndTables(afterDatabase: false)
    }

    // MARK: - Renames and the operations that name the renamed field

    /// The states two lists of operations lead to, to tell whether an optimization is sound.
    private func assertSameState(_ lhs: [any MigrationOperation], _ rhs: [any MigrationOperation], app: String = "migrations",
                                 from state: ProjectState = ProjectState(), file: StaticString = #filePath, line: UInt = #line) throws {
        let left = try makeState(app, after: lhs, from: state)
        let right = try makeState(app, after: rhs, from: state)
        XCTAssertEqual(left.modelKeys.sorted(), right.modelKeys.sorted(), file: file, line: line)
        for model in left.orderedModels {
            XCTAssertTrue(try right.model(model.appLabel, model.name).hasSameState(as: model),
                          "\(model.label) differs", file: file, line: line)
        }
    }

    /// A generated column names the columns it uses. Django's `reduce` lets its `AddField` pass the
    /// rename of such a column, because the rename does not mention the generated field; behind the
    /// rename the column would use a name that is gone.
    func test_generatedColumn_doesNotPassTheRenameOfAColumnItUses() throws {
        let weight = SQLite.Expression<Int>("weight")
        let start = try makeState("migrations", after: [CreateModel(model: Model("Pony").field("weight", .integer()))])
        let double = Field.generated(weight * 2, as: .integer())
        let operations: [any MigrationOperation] = [
            AddField(modelName: "Pony", name: "double", field: double),
            RenameField(modelName: "Pony", oldName: "weight", newName: "mass"),
            RenameField(modelName: "Pony", oldName: "double", newName: "twice")
        ]
        // The second rename still merges into the AddField, which stays in front of the first.
        let expected: [any MigrationOperation] = [
            AddField(modelName: "Pony", name: "twice", field: double),
            RenameField(modelName: "Pony", oldName: "weight", newName: "mass")
        ]
        assertOptimizesTo(operations, expected)
        try assertSameState(operations, expected, from: start)
        // Both apply, and the column ends up using the renamed one.
        try apply("migrations", [CreateModel(model: Model("Pony").field("weight", .integer()))] + expected)
        let table = try XCTUnwrap(try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'migrations_pony'") as? String)
        XCTAssertTrue(table.contains("\"twice\" integer GENERATED ALWAYS AS (\"mass\" * 2)"), table)
    }

    /// A foreign key to a named field, and a foreign key constraint, name the field they point at.
    /// Django's `reduce` lets the rename of that field move in front of the model that has the key.
    func test_foreignKeyToANamedField_doesNotPassTheRenameOfThatField() {
        let code = CreateModel(model: Model("Country").field("code", .char(2).unique()))
        let rename = RenameField(modelName: "Country", oldName: "code", newName: "iso")
        assertDoesNotOptimize([code, CreateModel(model: Model("City").field("country", .foreignKey("Country", "code"))), rename])
        assertDoesNotOptimize([
            code,
            CreateModel(model: Model("City").field("country", .char(2))
                .foreignKey("city_country_fk", ["country"], references: "Country", ["code"])),
            rename
        ])
        // A constraint that is added later is taken into its model, and the rename stays behind both.
        let constrained = CreateModel(model: Model("City").field("country", .char(2))
            .foreignKey("city_country_fk", ["country"], references: "Country", ["code"]))
        assertOptimizesTo(
            [
                code,
                CreateModel(model: Model("City").field("country", .char(2))),
                AddConstraint(modelName: "City",
                              constraint: .foreignKey("city_country_fk", ["country"], references: "Country", ["code"])),
                rename
            ],
            [code, constrained, rename]
        )
        // A model that has nothing to do with the field is still passed, and the rename merges.
        assertOptimizesTo(
            [code, CreateModel(model: Model("River").field("name", .char(40))), rename],
            [CreateModel(model: Model("River").field("name", .char(40))),
             CreateModel(model: Model("Country").field("iso", .char(2).unique()))]
        )
    }

    /// `order_with_respect_to` names a field. Django's state leaves it alone when the field is renamed
    /// and its `CreateModel.reduce` renames it; here both do.
    func test_orderWithRespectTo_followsARenameWithAndWithoutTheOptimizer() throws {
        let operations: [any MigrationOperation] = [
            CreateModel(model: Model("Rider").field("pony", .integer()).field("name", .char(20)).orderWithRespectTo("pony")),
            RenameField(modelName: "Rider", oldName: "pony", newName: "horse")
        ]
        let optimized = MigrationOptimizer.optimize(operations, "migrations")
        XCTAssertEqual(1, optimized.count)
        try assertSameState(operations, optimized)
        XCTAssertEqual("horse", try makeState("migrations", after: operations).model("migrations", "rider").orderWithRespectTo)
    }

    /// A foreign key names the model it points at. Django's `reduce` lets the rename of that model
    /// move in front of the model that has the key, which then points at a model that is gone.
    func test_foreignKey_doesNotPassTheRenameOfTheModelItPointsAt() throws {
        let rename = RenameModel(oldName: "Country", newName: "Nation")
        let operations: [any MigrationOperation] = [
            CreateModel(model: named("Country")),
            CreateModel(model: Model("City").field("country", .foreignKey("Country"))),
            rename
        ]
        assertDoesNotOptimize(operations)
        // The same with the key in a constraint, and with an existing model that gets a key later.
        assertDoesNotOptimize([
            CreateModel(model: named("Country")),
            CreateModel(model: Model("City").field("country", .integer())
                .foreignKey("city_country_fk", ["country"], references: "Country", ["id"])),
            rename
        ])
        let start = try makeState("migrations", named("Country"))
        let later: [any MigrationOperation] = [
            CreateModel(model: Model("City").field("country", .foreignKey("Country"))),
            rename,
            AddField(modelName: "City", name: "name", field: .char(40))
        ]
        let optimized = MigrationOptimizer.optimize(later, "migrations")
        try assertSameState(later, optimized, from: start)
    }

    /// A name that a rename moved away from can be used again. Django asks a rename that moves about
    /// its new name only, so it slips behind the model that takes the old one.
    func test_renameModel_doesNotPassAModelThatTakesItsOldName() throws {
        let start = try makeState("migrations", named("Country"))
        let operations: [any MigrationOperation] = [
            RenameModel(oldName: "Country", newName: "Nation"),
            CreateModel(model: Model("Country").field("code", .char(2))),
            RenameModel(oldName: "Nation", newName: "State")
        ]
        let optimized = MigrationOptimizer.optimize(operations, "migrations")
        try assertSameState(operations, optimized, from: start)
        XCTAssertEqual(["country", "state"], try makeState("migrations", after: optimized, from: start).modelKeys.map(\.name).sorted())
    }

    /// A rename and the rename back are nothing. Django merges them into a rename of the model to
    /// its own name, for which its state deletes the model.
    func test_renameModel_andTheRenameBackCancel() {
        assertOptimizesTo([RenameModel(oldName: "Country", newName: "Nation"), RenameModel(oldName: "nation", newName: "Country")],
                          [])
        assertOptimizesTo([RenameModel(oldName: "Country", newName: "Nation"), RenameModel(oldName: "Nation", newName: "State")],
                          [RenameModel(oldName: "Country", newName: "State")])
    }
}
