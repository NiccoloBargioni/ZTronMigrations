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
}
