import SQLite
import ZTronMigrations

// The dependency declarations of an author that take the fork's values. Each lowers to the String
// declaration it mirrors. What it cannot lower, a model the migrator does not declare and a field the
// dependent model does not declare are recorded on the author's migrator and thrown by the first verb.

extension MigrationAuthor {
    /// States that a model needs another model to exist first, naming both with the fork's `Table`.
    ///
    ///     author.depending("ztron", gallery, on: "ztron", tool)
    ///
    /// Both models must be declared by the migrator, compared as model keys compare, ignoring case.
    ///
    /// - Parameters:
    ///   - app: The label of the dependent model's app.
    ///   - model: A plain `Table(name)`; its name is the dependent model's name.
    ///   - otherApp: The label of the needed model's app.
    ///   - otherModel: A plain `Table(name)`; its name is the needed model's name.
    /// - Returns: A copy of the author, the same as `depending(_:_:on:_:)` with the tables' names returns.
    public func depending(_ app: String, _ model: Table, on otherApp: String, _ otherModel: Table) -> MigrationAuthor {
        var issues = [String]()
        let name = ForkName.modelName(model, issues: &issues)
        let otherName = ForkName.modelName(otherModel, issues: &issues)
        guard let name, let otherName else {
            return reporting(issues)
        }
        let missing = undeclared([(app, name), (otherApp, otherName)])
        return missing.isEmpty ? depending(app, name, on: otherApp, otherName) : reporting(missing)
    }

    /// States that a field needs another model to exist first, naming the models with the fork's
    /// `Table` and the field with its column.
    ///
    ///     author.depending("ztron", label, field: image, on: "ztron", visualMedia)
    ///
    /// Both models must be declared by the migrator, and the field by the dependent model, under the
    /// column's name.
    ///
    /// - Parameters:
    ///   - app: The label of the field's app.
    ///   - model: A plain `Table(name)`; its name is the field's model's name.
    ///   - field: The field's column, as `SQLite.Expression<V>("name")` or `model[column]`; its name is the
    ///     field's name.
    ///   - otherApp: The label of the needed model's app.
    ///   - otherModel: A plain `Table(name)`; its name is the needed model's name.
    /// - Returns: A copy of the author, the same as `depending(_:_:field:on:_:)` with the names returns.
    public func depending<V>(_ app: String, _ model: Table, field: SQLite.Expression<V>, on otherApp: String,
                             _ otherModel: Table) -> MigrationAuthor {
        var issues = [String]()
        let name = ForkName.modelName(model, issues: &issues)
        let column = name.flatMap { ForkName.fields([field], of: "model \($0)", table: $0, issues: &issues).first }
        let otherName = ForkName.modelName(otherModel, issues: &issues)
        guard let name, let column, let otherName else {
            return reporting(issues)
        }
        let missing = undeclared([(app, name), (otherApp, otherName)], field: column)
        return missing.isEmpty ? depending(app, name, field: column, on: otherApp, otherName) : reporting(missing)
    }

    /// The state's message for each model the migrator does not declare, and for a `field` the first
    /// model does not declare (D7). The declared models are fixed when `authoring()` copies the
    /// migrator, so checking here is checking at the verb.
    private func undeclared(_ models: [(app: String, name: String)], field: String? = nil) -> [String] {
        let declared = Dictionary(migrator.apps.flatMap { $0.models.map { ($0.key, $0) } }) { first, _ in first }
        var missing = models.filter { declared[ModelKey($0.app, $0.name)] == nil }
            .map { ProjectState.missingModel($0.app, $0.name.lowercased()).description }
        if let field, let first = models.first, let model = declared[ModelKey(first.app, first.name)],
           model.field(named: field) == nil {
            missing.append(ProjectState.missingField(first.app, model.nameLower, field).description)
        }
        return missing
    }

    /// A copy whose migrator carries more issues, which the first verb throws.
    private func reporting(_ issues: [String]) -> MigrationAuthor {
        with { $0.migrator.issues += issues }
    }
}
