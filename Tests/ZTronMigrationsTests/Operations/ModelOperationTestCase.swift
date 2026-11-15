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

    // MARK: - Running operations against the database

    /// Applies operations to state and database in one editor session. Django: `apply_operations`.
    @discardableResult
    func apply(_ app: String, _ operations: [any MigrationOperation], to state: ProjectState = ProjectState(),
               routing: MigrationRouting = MigrationRouting()) throws -> ProjectState {
        var current = state
        try db.schemaEditor(routing: routing) { editor in
            for operation in operations {
                let before = current
                try operation.stateForwards(app, &current)
                try operation.databaseForwards(app, editor, from: before, to: current)
            }
        }
        return current
    }

    /// Unapplies operations, last one first, in one editor session. `state` is the state before the
    /// first of them. Django: `unapply_operations`.
    func unapply(_ app: String, _ operations: [any MigrationOperation], from state: ProjectState) throws {
        var states = [state]
        for operation in operations {
            var next = states[states.count - 1]
            try operation.stateForwards(app, &next)
            states.append(next)
        }
        try db.schemaEditor { editor in
            for (index, operation) in operations.enumerated().reversed() {
                try operation.databaseBackwards(app, editor, from: states[index + 1], to: states[index])
            }
        }
    }

    /// Runs the database side of one operation, forwards, in an editor session of its own.
    func forwards(_ operation: any MigrationOperation, _ app: String, from: ProjectState, to: ProjectState,
                  routing: MigrationRouting = MigrationRouting()) throws {
        try db.schemaEditor(routing: routing) { try operation.databaseForwards(app, $0, from: from, to: to) }
    }

    /// Runs the database side of one operation, backwards, in an editor session of its own.
    func backwards(_ operation: any MigrationOperation, _ app: String, from: ProjectState, to: ProjectState,
                   routing: MigrationRouting = MigrationRouting()) throws {
        try db.schemaEditor(routing: routing) { try operation.databaseBackwards(app, $0, from: from, to: to) }
    }

    /// The statements one operation issues, forwards or backwards, without those of the session itself.
    func statements(of operation: any MigrationOperation, _ app: String, from: ProjectState, to: ProjectState,
                    backwards: Bool = false) throws -> [String] {
        try db.schemaEditor { editor in
            resetTrace()
            if backwards {
                try operation.databaseBackwards(app, editor, from: from, to: to)
            } else {
                try operation.databaseForwards(app, editor, from: from, to: to)
            }
            return executed
        }
    }

    // MARK: - Looking at the database

    /// The foreign keys of a table, each as `column -> table.column`, in column order.
    func foreignKeys(_ table: String) throws -> [String] {
        try db.prepare("PRAGMA foreign_key_list(\(quoteName(table)))").map { row in
            "\(row[3] ?? "?") -> \(row[2] ?? "?").\(row[4] ?? "?")"
        }.sorted()
    }

    /// The column lists of a table's indexes: the unique ones, or the plain ones.
    func indexedColumns(_ table: String, unique: Bool) throws -> [[String]] {
        try db.prepare("PRAGMA index_list(\(quoteName(table)))").compactMap { row -> [String]? in
            guard let name = row[1] as? String, (row[2] as? Int64 == 1) == unique else {
                return nil
            }
            return try db.prepare("PRAGMA index_info(\(quoteName(name)))").map { ($0[2] as? String) ?? "?" }
        }.sorted { $0.joined(separator: ",") < $1.joined(separator: ",") }
    }

    /// Asserts that a statement is refused by a constraint. Django: `assertRaises(IntegrityError)`.
    func assertViolatesConstraint(_ sql: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try db.run(sql), file: file, line: line) { error in
            XCTAssertTrue("\(error)".lowercased().contains("constraint"), "\(error)", file: file, line: line)
        }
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
