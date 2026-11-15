import SQLite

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

    /// The script the way Python's `repr` shows the argument of `RunSQL`.
    fileprivate var pythonDescription: String {
        switch self {
        case .script(let script):
            return pythonRepr(script)
        case .statements(let statements):
            let pairs = statements.map { statement in
                "(\(pythonRepr(statement.sql)), [\(statement.bindings.map { quoteValue($0) ?? "?" }.joined(separator: ", "))])"
            }
            return "[\(pairs.joined(separator: ", "))]"
        }
    }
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

/// Django's `NotImplementedError` for an operation that has nothing to undo itself with.
private let cannotReverse = MigrationError.irreversible("You cannot reverse this operation")

// Django: the keyword arguments in django.db.migrations.operations.base.Operation.__repr__
/// The keyword part of an operation's description: ` a=1, b=2`, or nothing.
private func keywordDescription(_ keywords: [(name: String, value: String)]) -> String {
    keywords.map { " \($0.name)=\($0.value)" }.joined(separator: ",")
}

/// A dictionary of hints the way Python's `repr` shows it, in key order.
private func hintsDescription(_ hints: [String: String]) -> String {
    let pairs = hints.sorted { $0.key < $1.key }.map { "\(pythonRepr($0.key)): \(pythonRepr($0.value))" }
    return "{" + pairs.joined(separator: ", ") + "}"
}

// MARK: - SeparateDatabaseAndState

// Django: django.db.migrations.operations.special.SeparateDatabaseAndState
/// Applies one list of operations to the database and another to the state.
///
/// It lets an operation that has no state effect get one, and a change that is already in the
/// database enter the history without being made again.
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

    package var category: OperationCategory? {
        .mixed
    }

    /// Runs the checks of both lists, which Django runs when the inner operations are constructed.
    package func validate() throws {
        for operation in databaseOperations + stateOperations {
            try operation.validate()
        }
    }

    // Django: SeparateDatabaseAndState.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        for operation in stateOperations {
            try operation.stateForwards(appLabel, &state)
        }
    }

    // Django: SeparateDatabaseAndState.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        // We calculate state separately in here since our state functions aren't useful.
        var fromState = from
        for operation in databaseOperations {
            var toState = fromState
            try operation.stateForwards(appLabel, &toState)
            try operation.databaseForwards(appLabel, editor, from: fromState, to: toState)
            fromState = toState
        }
    }

    // Django: SeparateDatabaseAndState.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        // We calculate state separately in here since our state functions aren't useful. Django keys
        // the states by operation; they are kept by position here, which is the same thing unless one
        // operation object is listed twice.
        var toStates = [ProjectState]()
        var toState = to
        for operation in databaseOperations {
            toStates.append(toState)
            try operation.stateForwards(appLabel, &toState)
        }
        // `toState` now has the states of all the database operations applied, which is the `from`
        // state for the backwards migration of the last operation.
        for (index, operation) in databaseOperations.enumerated().reversed() {
            let fromState = toState
            toState = toStates[index]
            try operation.databaseBackwards(appLabel, editor, from: fromState, to: toState)
        }
    }

    // Django: SeparateDatabaseAndState.describe
    package func describe() -> String {
        "Custom state/database change combination"
    }

    /// Django's `repr` of the operation, with both lists as keyword arguments.
    package var description: String {
        var keywords = [(name: String, value: String)]()
        if !databaseOperations.isEmpty {
            keywords.append(("database_operations", "[\(databaseOperations.map(\.description).joined(separator: ", "))]"))
        }
        if !stateOperations.isEmpty {
            keywords.append(("state_operations", "[\(stateOperations.map(\.description).joined(separator: ", "))]"))
        }
        return "<SeparateDatabaseAndState \(keywordDescription(keywords))>"
    }
}

// MARK: - RunSQL

// Django: django.db.migrations.operations.special.RunSQL
/// Runs SQL, and optionally other SQL to undo it.
///
/// It can also carry the operations that say what the SQL did to the schema, so that the history
/// knows about a table or column the SQL created.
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

    // Django: RunSQL.reversible
    package var reversible: Bool {
        reverseSQL != nil
    }

    package var category: OperationCategory? {
        .sql
    }

    /// Runs the checks of the state operations, which Django runs when they are constructed, and
    /// makes sure that SQL with bindings is one statement at a time.
    package func validate() throws {
        for operation in stateOperations {
            try operation.validate()
        }
        for case .statements(let statements)? in [sql, reverseSQL] {
            for statement in statements {
                try Self.requireOneStatement(statement.sql)
            }
        }
    }

    // Python: sqlite3.ProgrammingError, "You can only execute one statement at a time."
    /// Refuses a text that holds more than one statement. SQLite prepares only the first statement
    /// of a text, so with bindings a second one would be dropped without a word.
    private static func requireOneStatement(_ sql: String) throws {
        if splitSQLStatements(sql).count > 1 {
            throw MigrationError.badMigration("You can only execute one statement at a time: \(sql)")
        }
    }

    // Django: RunSQL.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        for operation in stateOperations {
            try operation.stateForwards(appLabel, &state)
        }
    }

    // Django: RunSQL.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        if editor.routing.allowMigrate(app: appLabel, hints: hints) {
            try run(sql, editor)
        }
    }

    // Django: RunSQL.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        guard let reverseSQL else {
            throw cannotReverse
        }
        if editor.routing.allowMigrate(app: appLabel, hints: hints) {
            try run(reverseSQL, editor)
        }
    }

    // Django: RunSQL._run_sql
    /// Sends every statement through the editor, one by one, which is why collected SQL lists them
    /// one by one. A script is split first and loses its comments; the empty script, `noop`, has no
    /// statements.
    private func run(_ script: SQLScript, _ editor: SchemaEditor) throws {
        switch script {
        case .statements(let statements):
            for statement in statements {
                try Self.requireOneStatement(statement.sql)
                editor.noteArbitrarySQL()
                try editor.execute(statement.sql, statement.bindings)
            }
        case .script(let text):
            for statement in splitSQLStatements(text) {
                editor.noteArbitrarySQL()
                try editor.execute(statement)
            }
        }
    }

    // Django: RunSQL.describe
    package func describe() -> String {
        "Raw SQL operation"
    }

    /// Django's `repr` of the operation as it is usually written: the SQL first, the rest by keyword.
    package var description: String {
        var keywords = [(name: String, value: String)]()
        if let reverseSQL {
            keywords.append(("reverse_sql", reverseSQL.pythonDescription))
        }
        if !stateOperations.isEmpty {
            keywords.append(("state_operations", "[\(stateOperations.map(\.description).joined(separator: ", "))]"))
        }
        if !hints.isEmpty {
            keywords.append(("hints", hintsDescription(hints)))
        }
        if isElidable {
            keywords.append(("elidable", "True"))
        }
        return "<RunSQL \(sql.pythonDescription)\(keywordDescription(keywords))>"
    }
}

// MARK: - RunSwift

// Django: django.db.migrations.operations.special.RunPython
/// Runs Swift code, and optionally other code to undo it.
///
/// The code receives a `MigrationContext`: the connection, and the tables and columns as they are
/// at that point of the history.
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

    // Django: RunPython.reversible
    package var reversible: Bool {
        reverseCode != nil
    }

    // Django: RunPython.reduces_to_sql
    package var reducesToSQL: Bool {
        false
    }

    package var category: OperationCategory? {
        .code
    }

    // Django: RunPython.state_forwards
    /// Running code has no state effect. To give it one, combine it with `SeparateDatabaseAndState`.
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

    // Django: RunPython.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        if editor.routing.allowMigrate(app: appLabel, hints: hints) {
            try run(code, appLabel, editor, from)
        }
    }

    // Django: RunPython.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        guard let reverseCode else {
            throw cannotReverse
        }
        if editor.routing.allowMigrate(app: appLabel, hints: hints) {
            try run(reverseCode, appLabel, editor, from)
        }
    }

    /// Calls the code with the schema as it is where the operation stands. In both directions that is
    /// the `from` state, as in Django, and since the operation has no state effect it is also the `to`
    /// state.
    private func run(_ code: MigrationCode, _ appLabel: String, _ editor: SchemaEditor, _ state: ProjectState) throws {
        if code != .noop {
            // The code may change any row, so a foreign key check limited to some tables is not enough.
            editor.noteArbitrarySQL()
        }
        try code.body(MigrationContext(appLabel: appLabel, state: state, editor: editor))
    }

    // Django: RunPython.describe
    package func describe() -> String {
        "Raw Swift operation"
    }

    /// The operation in the form of Django's `repr`, with the code shown by the name it was given.
    package var description: String {
        var keywords = [(name: String, value: String)]()
        if let reverseCode {
            keywords.append(("reverse_code", reverseCode.pythonDescription))
        }
        if let isAtomic {
            keywords.append(("atomic", isAtomic ? "True" : "False"))
        }
        if !hints.isEmpty {
            keywords.append(("hints", hintsDescription(hints)))
        }
        if isElidable {
            keywords.append(("elidable", "True"))
        }
        return "<RunSwift \(code.pythonDescription)\(keywordDescription(keywords))>"
    }
}

extension MigrationCode {
    /// The name the code was given, or a placeholder for an anonymous closure.
    fileprivate var pythonDescription: String {
        reference ?? "<closure>"
    }
}
