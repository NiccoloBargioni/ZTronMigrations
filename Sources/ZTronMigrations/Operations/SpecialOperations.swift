import SQLite

// The storage of these operations is fixed; what they do is filled in by the operations work package.

/// The error a method of an operation throws until the operations work package provides it.
package func pendingOperation(_ name: String) -> MigrationError {
    .notSupported("\(name) is not implemented yet.")
}

/// The SQL of a `RunSQL` operation.
package enum SQLScript: Equatable, Sendable {
    /// One or more statements as text. It is split, and comments are stripped, when it runs. An empty
    /// script is Django's `RunSQL.noop`.
    case script(String)

    /// Statements with the values of their `?` placeholders.
    case statements([SQLStatement])

    /// Django: `RunSQL.noop`.
    package static let noop = SQLScript.script("")
}

/// One statement and its bindings.
package struct SQLStatement: Equatable, Sendable {
    package var sql: String
    package var bindings: [Binding?]

    package init(_ sql: String, _ bindings: [Binding?] = []) {
        self.sql = sql
        self.bindings = bindings
    }

    package static func == (lhs: SQLStatement, rhs: SQLStatement) -> Bool {
        lhs.sql == rhs.sql && lhs.bindings.count == rhs.bindings.count &&
            zip(lhs.bindings, rhs.bindings).allSatisfy { sameLiteral($0, $1) }
    }
}

// Django: django.db.migrations.operations.special.SeparateDatabaseAndState
/// Applies one list of operations to the database and another to the state.
package struct SeparateDatabaseAndState: MigrationOperation, Equatable {
    package var databaseOperations: [any MigrationOperation]
    package var stateOperations: [any MigrationOperation]

    package init(databaseOperations: [any MigrationOperation] = [], stateOperations: [any MigrationOperation] = []) {
        self.databaseOperations = databaseOperations
        self.stateOperations = stateOperations
    }

    package static func == (lhs: SeparateDatabaseAndState, rhs: SeparateDatabaseAndState) -> Bool {
        sameOperations(lhs.databaseOperations, rhs.databaseOperations) &&
            sameOperations(lhs.stateOperations, rhs.stateOperations)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("SeparateDatabaseAndState")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("SeparateDatabaseAndState")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("SeparateDatabaseAndState")
    }

    package func describe() -> String {
        "SeparateDatabaseAndState"
    }
}

// Django: django.db.migrations.operations.special.RunSQL
/// Runs SQL, and optionally other SQL to undo it.
package struct RunSQL: MigrationOperation, Equatable {
    package var sql: SQLScript

    /// The SQL that undoes `sql`; `nil` makes the operation irreversible.
    package var reverseSQL: SQLScript?

    /// What the SQL does to the schema, expressed as operations on the state.
    package var stateOperations: [any MigrationOperation]

    /// Passed to routers.
    package var hints: [String: String]
    package var isElidable: Bool

    package init(sql: SQLScript, reverseSQL: SQLScript? = nil, stateOperations: [any MigrationOperation] = [],
                 hints: [String: String] = [:], elidable: Bool = false) {
        self.sql = sql
        self.reverseSQL = reverseSQL
        self.stateOperations = stateOperations
        self.hints = hints
        self.isElidable = elidable
    }

    package static func == (lhs: RunSQL, rhs: RunSQL) -> Bool {
        lhs.sql == rhs.sql && lhs.reverseSQL == rhs.reverseSQL && lhs.hints == rhs.hints &&
            lhs.isElidable == rhs.isElidable && sameOperations(lhs.stateOperations, rhs.stateOperations)
    }

    package var elidable: Bool {
        isElidable
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RunSQL")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RunSQL")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RunSQL")
    }

    package func describe() -> String {
        "RunSQL"
    }
}

// Django: django.db.migrations.operations.special.RunPython
/// Runs Swift code, and optionally other code to undo it.
package struct RunSwift: MigrationOperation, Equatable {
    package var code: MigrationCode

    /// The code that undoes `code`; `nil` makes the operation irreversible.
    package var reverseCode: MigrationCode?

    /// Whether the code runs in a transaction of its own inside a non-atomic migration; `nil`
    /// follows the migration.
    package var isAtomic: Bool?

    /// Passed to routers.
    package var hints: [String: String]
    package var isElidable: Bool

    package init(code: MigrationCode, reverseCode: MigrationCode? = nil, atomic: Bool? = nil,
                 hints: [String: String] = [:], elidable: Bool = false) {
        self.code = code
        self.reverseCode = reverseCode
        self.isAtomic = atomic
        self.hints = hints
        self.isElidable = elidable
    }

    package var atomic: Bool? {
        isAtomic
    }

    package var elidable: Bool {
        isElidable
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RunSwift")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RunSwift")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RunSwift")
    }

    package func describe() -> String {
        "RunSwift"
    }
}
