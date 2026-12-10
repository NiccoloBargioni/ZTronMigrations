import SQLite

// The declarations of a migrator that take the fork's values. Each lowers to the String declaration
// it mirrors; what it cannot lower is recorded in `issues` and thrown by the first verb.

extension Migrator {
    /// Names the table that records applied migrations with the fork's `Table`.
    ///
    ///     Migrator().historyTable(Table("django_migrations"))
    ///
    /// - Parameter table: A plain `Table(name)`, without a database, an alias or clauses.
    /// - Returns: A copy of the migrator, the same as `historyTable(_:)` with the table's name returns.
    public func historyTable(_ table: Table) -> Migrator {
        guard let name = ForkName.table(table) else {
            return with { $0.issues.append(DeclarationIssue.notPlain(table, naming: "history table")) }
        }
        return historyTable(name)
    }

    /// States which model fills a swappable slot, naming the model with the fork's `Table`.
    ///
    ///     Migrator().swappable("AUTH_USER_MODEL", Table("Person"), app: "people")
    ///
    /// - Parameters:
    ///   - setting: The name models and migrations refer to.
    ///   - model: A plain `Table(name)`; its name is the model's name.
    ///   - app: The label of the model's app.
    /// - Returns: A copy of the migrator, the same as `swappable(_:_:)` with `"app.name"` returns.
    public func swappable(_ setting: String, _ model: Table, app: String) -> Migrator {
        var issues = [String]()
        guard let reference = ForkName.reference(model, app: app, issues: &issues) else {
            return with { $0.issues += issues }
        }
        return swappable(setting, reference).with { $0.typedSwappables.append(reference) }
    }
}
