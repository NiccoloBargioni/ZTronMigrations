import SQLite

// What the typed trigger and view calls share: they read their arguments, record what they cannot lower,
// and call the fork's builder only when nothing was recorded. The result is the operation the String call
// builds with the SQL the builder returns.

/// A typed trigger, read and checked: the `CreateTrigger` its String twin builds, or the issues that
/// keep it from being built.
///
/// A trigger on a table reads the table and `app:` as a reference (S1, S4, S5), refuses `INSTEAD OF`
/// (T7), then reads the `UPDATE OF` columns (S2), the body (T9) and `dependsOn` (S1, S4). Last,
/// `DeclarationIssue.rendering` checks the names (S3) and the fragments (S11, S15) before the fork's
/// builder could trap on them. A trigger on a view reads the view (S1) in place of the table.
package struct TypedTrigger {
    /// What the reading recorded, in order. Empty when the trigger can be built.
    package let issues: [String]
    private let name: String
    private let model: String
    private let dependsOn: [String]
    private let render: () -> String

    /// The operation the String twin builds, `createTrigger(name, on: model, sql, dependsOn:)`.
    /// It calls the fork's builder, so read it only when `issues` is empty.
    package var operation: CreateTrigger {
        CreateTrigger(name: name, model: model, sql: render(), dependsOn: dependsOn)
    }

    /// Reads a trigger on a table.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - table: The table, which names the model the trigger is on.
    ///   - app: The model's app, or `nil` for the declaring app.
    ///   - timing: `BEFORE` or `AFTER`.
    ///   - event: The statement that fires the trigger.
    ///   - condition: The `WHEN` condition, or `nil` for none.
    ///   - body: The statements of the body.
    ///   - dependsOn: The tables of the models the body touches.
    package init(_ name: String, on table: Table, app: String?, _ timing: TriggerTiming, _ event: TriggerEvent,
                 when condition: SQLite.Expression<Bool?>?, _ body: [any TriggerStatement], dependsOn: [Table]) {
        var issues = [String]()
        let model = ForkName.reference(table, app: app, issues: &issues) ?? ""
        let tableName = ForkName.table(table) ?? ""
        if timing == .insteadOf {
            issues.append(DeclarationIssue.insteadOfOnTable(name, table: tableName))
        }
        self.init(name, model: model, names: ["trigger": name, "table": tableName], event, condition, body,
                  dependsOn: dependsOn, issues: issues) {
            guard let condition else {
                return table.createTrigger(name, timing, event) { body }
            }
            return table.createTrigger(name, timing, event, when: condition) { body }
        }
    }

    /// Reads a trigger on a view, which runs instead of the statement that fires it.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - view: The view, whose name is the model the state keeps the trigger on.
    ///   - event: The statement the trigger replaces.
    ///   - condition: The `WHEN` condition, or `nil` for none.
    ///   - body: The statements of the body.
    ///   - dependsOn: The tables of the models the body touches.
    package init(_ name: String, on view: View, insteadOf event: TriggerEvent,
                 when condition: SQLite.Expression<Bool?>?, _ body: [any TriggerStatement], dependsOn: [Table]) {
        var issues = [String]()
        let viewName = typedViewName(view, issues: &issues) ?? ""
        self.init(name, model: viewName, names: ["trigger": name, "view": viewName], event, condition, body,
                  dependsOn: dependsOn, issues: issues) {
            guard let condition else {
                return view.createTrigger(name, insteadOf: event) { body }
            }
            return view.createTrigger(name, insteadOf: event, when: condition) { body }
        }
    }

    private init(_ name: String, model: String, names: KeyValuePairs<String, String>, _ event: TriggerEvent,
                 _ condition: SQLite.Expression<Bool?>?, _ body: [any TriggerStatement], dependsOn: [Table],
                 issues: [String], render: @escaping () -> String) {
        var issues = issues
        var columns = [any Expressible]()
        if case .update(let list) = event {
            columns = list
            // SQLite takes bare names only after UPDATE OF: a qualified one is a syntax error.
            for column in list where ForkName.column(column, of: nil) == nil {
                issues.append(DeclarationIssue.notAColumn(column, of: "trigger \(pythonRepr(name))", table: nil))
            }
        }
        if body.isEmpty {
            issues.append(DeclarationIssue.emptyBody(name))
        }
        let dependencies = typedDependencies(dependsOn, issues: &issues)
        issues += DeclarationIssue.rendering(names, columns + (condition.map { [$0] } ?? []) + body,
                                             of: "trigger \(pythonRepr(name))")
        self.issues = issues
        self.name = name
        self.model = model
        self.dependsOn = dependencies
        self.render = render
    }
}

/// A typed view, read and checked: the `CreateView` its String twin builds, or the issues that keep it
/// from being built.
///
/// It reads the view (S1) and `dependsOn` (S1, S4), then `DeclarationIssue.rendering` checks the view's
/// name (S3) and the query (S11, S15) before the fork's builder could trap on them.
package struct TypedView {
    /// What the reading recorded, in order. Empty when the view can be built.
    package let issues: [String]
    private let name: String
    private let dependsOn: [String]
    private let render: () -> String

    /// The operation the String twin builds, `createView(name, view.create(query), dependsOn:)`. It
    /// calls the fork's builder, so read it only when `issues` is empty.
    package var operation: CreateView {
        CreateView(name: name, sql: render(), dependsOn: dependsOn)
    }

    /// Reads a view.
    ///
    /// - Parameters:
    ///   - view: The view.
    ///   - query: The query it selects.
    ///   - dependsOn: The tables of the models the query selects from.
    package init(_ view: View, as query: any QueryType, dependsOn: [Table]) {
        var issues = [String]()
        let name = typedViewName(view, issues: &issues) ?? ""
        let dependencies = typedDependencies(dependsOn, issues: &issues)
        issues += DeclarationIssue.rendering(["view": name], [query], of: "view \(pythonRepr(name))")
        self.issues = issues
        self.name = name
        self.dependsOn = dependencies
        self.render = { view.create(query) }
    }
}

/// The name of a plain `View`, recording S1 for a view with a database, an alias or a clause.
///
/// - Returns: The name, or `nil` when it recorded an issue.
package func typedViewName(_ view: View, issues: inout [String]) -> String? {
    guard let name = ForkName.table(view) else {
        issues.append(DeclarationIssue.notPlain(view, naming: "view"))
        return nil
    }
    return name
}

/// The model names of the tables a trigger or a view depends on, each read as `ForkName.modelName`
/// reads it: S1 for a table that is not plain, S4 for a name with a `.`. Such a table is left out.
package func typedDependencies(_ tables: [Table], issues: inout [String]) -> [String] {
    tables.compactMap { ForkName.modelName($0, issues: &issues) }
}

extension DeclarationIssue {
    /// T7: a trigger on a table with the timing `INSTEAD OF`, which SQLite allows only on a view.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - table: The table's name.
    package static func insteadOfOnTable(_ name: String, table: String) -> String {
        "The trigger \(pythonRepr(name)) is INSTEAD OF, which only a view can have; \(pythonRepr(table)) is a table."
    }

    /// T9: a trigger without a statement, which SQLite refuses.
    ///
    /// - Parameter name: The trigger's name.
    package static func emptyBody(_ name: String) -> String {
        "The trigger \(pythonRepr(name)) needs at least one statement."
    }
}
