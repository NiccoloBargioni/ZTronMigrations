import XCTest
import SQLite
@testable import ZTronMigrations

/// Django's `OperationTestBase.set_up_test_model`, as far as the field, index and constraint
/// operations need it: the `Pony` model and its relatives.
enum FieldOperationFixtures {
    static let pink = SQLite.Expression<Int>("pink")
    static let weight = SQLite.Expression<Double>("weight")

    /// The `Pony` model of Django's operation tests.
    static func pony() -> Model {
        Model("Pony")
            .field("id", .auto())
            .field("pink", .integer().default(3))
            .field("weight", .float())
            .field("green", .integer().null())
            .field("yellow", .char(20).blank().null().dbDefault("Yellow"))
            .swappable("TEST_SWAP_MODEL")
    }

    /// `Rider`, with a foreign key to `Pony` and one to itself.
    static func rider() -> Model {
        Model("Rider")
            .field("id", .auto())
            .field("pony", .foreignKey("Pony"))
            .field("friend", .foreignKey("self").null())
    }

    /// `Stable`, a model nothing refers to.
    static func stable() -> Model {
        Model("Stable").field("id", .auto())
    }

    /// A state of `app` with the given models, in order.
    static func state(_ app: String, _ models: Model...) -> ProjectState {
        var state = ProjectState()
        for model in models {
            state.addModel(model.with { $0.appLabel = app })
        }
        return state
    }

    /// An operation that may be dropped while squashing, for the elidable rule.
    struct Elidable: MigrationOperation, Equatable {
        var elidable: Bool { true }

        func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

        func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                              to: ProjectState) throws {}

        func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                               to: ProjectState) throws {}

        func describe() -> String { "Elidable" }
    }
}

/// The base of the tests of field, index and constraint operations.
class FieldOperationTestCase: MigrationTestCase {
    /// The state after `operation`, leaving `state` as it was. Django: `make_test_state`.
    func forwards(_ operation: any MigrationOperation, _ app: String, _ state: ProjectState) throws -> ProjectState {
        var newState = state
        try operation.stateForwards(app, &newState)
        return newState
    }

    /// Django: `OptimizerTestBase.assertOptimizesTo`.
    func assertOptimizesTo(_ operations: [any MigrationOperation], _ expected: [any MigrationOperation],
                           exact: Int? = nil, app: String = "migrations", file: StaticString = #filePath,
                           line: UInt = #line) {
        var optimizer = MigrationOptimizer()
        let result = optimizer.optimize(operations, app)
        XCTAssertTrue(sameOperations(result, expected),
                      "\(result.map(\.description)) is not \(expected.map(\.description))", file: file, line: line)
        if let exact {
            XCTAssertEqual(exact, optimizer.iterations, "Optimization did not take exactly \(exact) iterations",
                           file: file, line: line)
        }
    }

    /// Django: `OptimizerTestBase.assertDoesNotOptimize`.
    func assertDoesNotOptimize(_ operations: [any MigrationOperation], app: String = "migrations",
                               file: StaticString = #filePath, line: UInt = #line) {
        assertOptimizesTo(operations, operations, app: app, file: file, line: line)
    }

    /// The operations a reduction replaces a pair with, or `nil` when it does not replace them.
    func replacement(_ left: any MigrationOperation, _ right: any MigrationOperation,
                     app: String = "migrations") -> [any MigrationOperation]? {
        if case .replace(let operations) = left.reduce(right, app) {
            return operations
        }
        return nil
    }

    /// Whether the optimizer may look past `left` when it meets `right`.
    func optimizesThrough(_ left: any MigrationOperation, _ right: any MigrationOperation,
                          app: String = "migrations") -> Bool {
        left.reduce(right, app).isOptimizeThrough
    }

    /// Whether `left` stops the optimizer when it meets `right`.
    func blocks(_ left: any MigrationOperation, _ right: any MigrationOperation, app: String = "migrations") -> Bool {
        if case .blocked = left.reduce(right, app) {
            return true
        }
        return false
    }
}
