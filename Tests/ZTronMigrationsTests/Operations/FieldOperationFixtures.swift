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

    // MARK: - Database

    /// Creates the table of every model of `state`. Django's `set_up_test_model` applies `CreateModel`
    /// operations; these tests go through the schema editor, because `CreateModel` is not theirs.
    func createTables(_ state: ProjectState) throws {
        try db.schemaEditor { editor in
            for model in state.orderedModels {
                try editor.createModel(model, in: state)
                // Django: CreateModel.database_forwards, which creates the indexes of `index_together`
                // itself because the schema editor no longer knows the option.
                try editor.alterIndexTogether(model, [], model.indexTogether)
            }
        }
        resetTrace()
    }

    /// Runs the database side of an operation forwards, in a schema editor session of its own.
    func apply(_ operation: any MigrationOperation, _ app: String, from: ProjectState, to: ProjectState,
               routing: MigrationRouting = MigrationRouting()) throws {
        try db.schemaEditor(routing: routing) { editor in
            try operation.databaseForwards(app, editor, from: from, to: to)
        }
    }

    /// Runs the database side of an operation backwards: `from` is the state after the operation and
    /// `to` the state before it, as Django passes them.
    func unapply(_ operation: any MigrationOperation, _ app: String, from: ProjectState, to: ProjectState,
                 routing: MigrationRouting = MigrationRouting()) throws {
        try db.schemaEditor(routing: routing) { editor in
            try operation.databaseBackwards(app, editor, from: from, to: to)
        }
    }

    /// Django: `OperationTestBase.apply_operations`. Runs the operations forwards in one session,
    /// each on the state the one before it left, and returns the state after the last.
    @discardableResult
    func applyAll(_ operations: [any MigrationOperation], _ app: String, to state: ProjectState) throws -> ProjectState {
        var current = state
        try db.schemaEditor { editor in
            for operation in operations {
                let next = try forwards(operation, app, current)
                try operation.databaseForwards(app, editor, from: current, to: next)
                current = next
            }
        }
        return current
    }

    /// Django: `OperationTestBase.unapply_operations`. Runs the operations backwards in one session,
    /// last first. `state` is the state before the first of them, as Django's `Migration.unapply` takes it.
    func unapplyAll(_ operations: [any MigrationOperation], _ app: String, from state: ProjectState) throws {
        var steps = [(operation: any MigrationOperation, before: ProjectState, after: ProjectState)]()
        var current = state
        for operation in operations {
            let next = try forwards(operation, app, current)
            steps.append((operation, current, next))
            current = next
        }
        try db.schemaEditor { editor in
            for step in steps.reversed() {
                try step.operation.databaseBackwards(app, editor, from: step.after, to: step.before)
            }
        }
    }

    /// What a schema editor session executes when nothing is asked of it. A session that executes
    /// exactly this ran no statement for its operations: Django's `assertNumQueries(0)`.
    func idleSession() throws -> [String] {
        resetTrace()
        try db.schemaEditor { _ in }
        defer { resetTrace() }
        return executed
    }

    /// The statements seen so far that change the schema or the rows, which leaves out what a
    /// session itself issues (pragmas, the transaction) and what introspection reads.
    var changes: [String] {
        executed.filter { statement in
            ["CREATE", "DROP", "ALTER", "INSERT", "UPDATE", "DELETE"].contains { statement.hasPrefix($0) }
        }
    }

    /// Whether a column of a table is declared `NOT NULL`.
    func isNotNull(_ table: String, _ column: String) throws -> Bool {
        try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))").contains { row in
            row[1] as? String == column && row[3] as? Int64 == 1
        }
    }

    /// The declared type of a column of a table, in lower case: newer SQLite versions report the
    /// standard type names in upper case, whatever the statement said.
    func declaredType(_ table: String, _ column: String) throws -> String? {
        let row = try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))").first { $0[1] as? String == column }
        return (row?[2] as? String)?.lowercased()
    }

    /// The schema without the order of a table's columns: every column, foreign key and index of
    /// every table, and every other object with its statement.
    ///
    /// A table remake puts an altered or restored column last, as Django's does, so this is what an
    /// operation that goes through one restores when it is reversed. `schemaSnapshot()` is the
    /// stricter comparison for everything else, and the only one that sees what a table's statement
    /// alone shows: its checks and its collations.
    func schemaShape() throws -> [String] {
        func text(_ values: [Binding?]) -> String {
            values.map { $0.map { "\($0)" } ?? "NULL" }.joined(separator: " | ")
        }
        var shape = try schemaSnapshot().filter { !$0.hasPrefix("table | ") && !$0.contains("sqlite_autoindex_") }
        for table in try tableNames() {
            for row in try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))") {
                // name, type, notnull, dflt_value, pk, hidden
                let type = (row[2] as? String ?? "").lowercased()
                shape.append("\(table) column \(type) | " + text([row[1], row[3], row[4], row[5], row[6]]))
            }
            for row in try db.prepare("PRAGMA foreign_key_list(\(quoteName(table)))") {
                // table, from, to, on_update, on_delete
                shape.append("\(table) foreign key " + text(Array(row[2...6])))
            }
            for row in try db.prepare("PRAGMA index_list(\(quoteName(table)))") {
                // unique, origin, partial; the name of an index SQLite made itself depends on the order.
                let name = row[1] as? String ?? ""
                let columns = try db.prepare("PRAGMA index_info(\(quoteName(name)))").map { $0[2] }
                let shown = name.hasPrefix("sqlite_autoindex_") ? "sqlite_autoindex" : name
                shape.append("\(table) index \(shown) " + text(Array(row[2...4])) + " on " + text(columns))
            }
        }
        return shape.sorted()
    }

    /// The columns of every index of a table, by index name, constraints' own indexes included.
    func indexes(_ table: String) throws -> [String: [String]] {
        var result = [String: [String]]()
        for row in try db.prepare("PRAGMA index_list(\(quoteName(table)))") {
            guard let name = row[1] as? String else { continue }
            result[name] = try db.prepare("PRAGMA index_info(\(quoteName(name)))").compactMap { $0[2] as? String }
        }
        return result
    }

    /// Django: `assertIndexExists`, by columns.
    func hasIndex(_ table: String, on columns: [String]) throws -> Bool {
        try indexes(table).values.contains(columns)
    }

    /// The statement that created a table, as SQLite keeps it.
    func tableSQL(_ table: String) throws -> String {
        try XCTUnwrap(db.scalar("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?", table) as? String,
                      "no table \(table)")
    }

    /// The foreign keys of a table as `from -> table.to`, sorted.
    func foreignKeys(_ table: String) throws -> [String] {
        try db.prepare("PRAGMA foreign_key_list(\(quoteName(table)))").map { row in
            "\(row[3] as? String ?? "?") -> \(row[2] as? String ?? "?").\(row[4] as? String ?? "?")"
        }.sorted()
    }

    /// One value of a table, as a SQL literal.
    func value(_ column: String, of table: String, where condition: String = "1") throws -> String? {
        let value = try db.scalar("SELECT \(quoteName(column)) FROM \(quoteName(table)) WHERE \(condition)")
        return quoteValue(value)
    }

    // MARK: - Optimizer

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
