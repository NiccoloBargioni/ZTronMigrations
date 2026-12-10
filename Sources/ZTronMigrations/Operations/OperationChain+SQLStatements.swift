import SQLite

// SQL as statements with their values: the fork's statement values, which keep their values bound, and
// the list of statements and values the writer writes for them.

extension OperationChain {
    /// Runs statements built by the fork, each with its values bound. Django: `RunSQL` with a list of
    /// statements and their parameters.
    ///
    ///     .runSQL(statements: galleries.filter(ordinal == nil).update(ordinal <- 0), reverse: [])
    ///
    /// It takes an insert, an update, a delete or a select such as an `exists`, and appends what
    /// `runSQL(bound:reverse:state:hints:elidable:)` appends for their templates and values: one
    /// statement without a reverse is `runSQL(_:_:)`, no statement is `runSQL("")`, and `reverse: []`
    /// is `reverse: ""`. A statement whose `?` and values differ in number, or with a value SQLite cannot
    /// bind, is an issue: the chain then holds it, which validation reports. DDL from the fork's builders
    /// is a `String`, which `runSQL(_:reverse:state:hints:elidable:)` takes.
    ///
    /// - Parameters:
    ///   - statements: The statements, run one by one.
    ///   - reverse: The statements that undo them. `[]` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - state: What the SQL does to the schema, for the migration history.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    /// - Returns: A copy with the operation appended.
    public func runSQL(statements: any TriggerStatement..., reverse: [any TriggerStatement]? = nil,
                       state: Operations = Operations(), hints: [String: String] = [:], elidable: Bool = false) -> Self {
        var issues = [String]()
        for statement in statements + (reverse ?? []) {
            let expression = statement.expression
            if !expression.bindings.allSatisfy({ quoteValue($0) != nil }) {
                issues.append(DeclarationIssue.unbindable(expression.template))
            }
            let expected = sqlPlaceholderCount(expression.template)
            if expected != expression.bindings.count {
                issues.append(DeclarationIssue.valueCount(expression.template, expected: expected,
                                                          passed: expression.bindings.count))
            }
        }
        return appending([RunSQL(sql: SQLScript(statements), reverseSQL: reverse.map { SQLScript($0) },
                                 stateOperations: state.list, hints: hints, elidable: elidable)], unless: issues)
    }

    /// Runs statements with their values bound. Django: `RunSQL` with a list of `(sql, params)` pairs.
    ///
    ///     .runSQL(bound: [("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE \"name\" = ?", [5, "intro"])], reverse: [])
    ///
    /// This is the form generated migrations use for several statements with values, and for a reverse
    /// with values. `[]` runs nothing, as `runSQL("")` does. Placeholders and values are compared when a
    /// statement runs.
    ///
    /// - Parameters:
    ///   - statements: Each statement, with one `?` per value, and its values.
    ///   - reverse: The statements that undo them. `[]` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - state: What the SQL does to the schema, for the migration history.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    /// - Returns: A copy with the operation appended.
    public func runSQL(bound statements: [(sql: String, bindings: [Binding?])],
                       reverse: [(sql: String, bindings: [Binding?])]? = nil, state: Operations = Operations(),
                       hints: [String: String] = [:], elidable: Bool = false) -> Self {
        appending(RunSQL(sql: SQLScript(statements), reverseSQL: reverse.map { SQLScript($0) },
                         stateOperations: state.list, hints: hints, elidable: elidable))
    }
}

extension SQLScript {
    /// The script of a list of statements with their values: `noop` for no statement.
    package init(_ statements: [(sql: String, bindings: [Binding?])]) {
        self = statements.isEmpty ? .noop : .statements(statements.map { SQLStatement($0.sql, $0.bindings) })
    }

    /// The script of the fork's statements, each with its template and its values.
    package init(_ statements: [any TriggerStatement]) {
        self.init(statements.map { (sql: $0.expression.template, bindings: $0.expression.bindings) })
    }
}

extension DeclarationIssue {
    /// Q1: a statement whose `?` and values differ in number, in the words of the schema editor, which
    /// counts parameters as SQLite does.
    ///
    /// - Parameters:
    ///   - sql: The statement's template.
    ///   - expected: The number of values it expects.
    ///   - passed: The number of values it has.
    package static func valueCount(_ sql: String, expected: Int, passed: Int) -> String {
        "\(expected) values expected, \(passed) passed to: \(sql)"
    }

    /// Q2: a statement with a value SQLite cannot bind, in the words of the schema editor.
    ///
    /// - Parameter sql: The statement's template.
    package static func unbindable(_ sql: String) -> String {
        "A value of a type SQLite cannot bind was passed to: \(sql)"
    }
}
