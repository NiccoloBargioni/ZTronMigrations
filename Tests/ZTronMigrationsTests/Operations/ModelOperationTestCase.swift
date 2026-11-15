import XCTest
import SQLite
@testable import ZTronMigrations

/// What the tests of the model operations share: Django's test models, a way to run operations
/// against state and database, and the optimizer assertions of Django's `OptimizerTestBase`.
class ModelOperationTestCase: MigrationTestCase {
    // MARK: - Django's test models (tests/migrations/test_base.py, set_up_test_model)

    /// `Pony`, the model most of Django's operation tests start from.
    func pony() -> Model {
        Model("Pony")
            .field("id", .auto())
            .field("pink", .integer().default(3))
            .field("weight", .float())
            .field("green", .integer().null())
            .field("yellow", .char(20).blank().null().dbDefault("Yellow"))
    }

    /// `Rider`, with a foreign key to `Pony` and one to itself.
    func rider() -> Model {
        Model("Rider")
            .field("id", .auto())
            .field("pony", .foreignKey("Pony"))
            .field("friend", .foreignKey("self").null())
    }

    /// `ShetlandPony`, a model that inherits from `Pony` through a one-to-one primary key.
    func shetlandPony(_ app: String) -> Model {
        Model("ShetlandPony")
            .field("pony_ptr", .oneToOne("Pony", "id").primaryKey())
            .field("cuteness", .integer().default(1))
            .inheriting("\(app).Pony")
    }

    // MARK: - Running operations

    /// The state after `operations`, without touching a database.
    func makeState(_ app: String, after operations: [any MigrationOperation],
                   from state: ProjectState = ProjectState()) throws -> ProjectState {
        var state = state
        for operation in operations {
            try operation.stateForwards(app, &state)
        }
        return state
    }

    /// The state that holds `models`, as `CreateModel` leaves it.
    func makeState(_ app: String, _ models: Model...) throws -> ProjectState {
        try makeState(app, after: models.map { CreateModel(model: $0) })
    }

    // MARK: - The optimizer (tests/migrations/test_base.py, OptimizerTestBase)

    /// Asserts what a list of operations optimizes to and, optionally, in how many passes.
    func assertOptimizesTo(_ operations: [any MigrationOperation], _ expected: [any MigrationOperation],
                           exact: Int? = nil, lessThan: Int? = nil, app: String = "migrations",
                           file: StaticString = #filePath, line: UInt = #line) {
        var optimizer = MigrationOptimizer()
        let result = optimizer.optimize(operations, app)
        if !sameOperations(result, expected) {
            XCTFail("optimized to\n\(dumped(result))\ninstead of\n\(dumped(expected))", file: file, line: line)
        }
        if let exact, optimizer.iterations != exact {
            XCTFail("Optimization did not take exactly \(exact) iterations (it took \(optimizer.iterations))",
                    file: file, line: line)
        }
        if let lessThan, optimizer.iterations >= lessThan {
            XCTFail("Optimization did not take less than \(lessThan) iterations (it took \(optimizer.iterations))",
                    file: file, line: line)
        }
    }

    /// Asserts that the optimizer leaves a list of operations as it is.
    func assertDoesNotOptimize(_ operations: [any MigrationOperation], app: String = "migrations",
                               file: StaticString = #filePath, line: UInt = #line) {
        assertOptimizesTo(operations, operations, app: app, file: file, line: line)
    }

    private func dumped(_ operations: [any MigrationOperation]) -> String {
        var text = ""
        for operation in operations {
            dump(operation, to: &text, maxDepth: 6)
        }
        return text.isEmpty ? "(nothing)" : text
    }

    /// An operation that does nothing, for tests of how the model operations combine with others.
    struct Inert: MigrationOperation, Equatable {
        var label = "inert"
        var isElidable = false

        var elidable: Bool { isElidable }

        func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

        func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                              to: ProjectState) throws {}

        func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                               to: ProjectState) throws {}

        func describe() -> String { label }
    }
}
