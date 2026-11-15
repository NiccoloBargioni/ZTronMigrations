import SQLite

// MARK: - Constraints

extension SchemaEditor {
    // Django: DatabaseSchemaEditor.add_constraint
    /// Adds a constraint to a model's table.
    ///
    /// A unique constraint with a condition or expressions is a unique index. Every other constraint
    /// is part of the table's definition, so the table is remade.
    ///
    /// - Parameters:
    ///   - model: The model after the change, which already declares the constraint.
    ///   - constraint: The constraint to add.
    ///   - state: The state that holds `model` and the models it refers to.
    package func addConstraint(_ model: Model, _ constraint: Constraint, in state: ProjectState) throws {
        if let statement = try uniqueIndexStatement(model, constraint, in: model.effectiveFields) {
            try execute(statement.sql())
        } else {
            try remakeTable(model, in: state)
        }
    }

    // Django: DatabaseSchemaEditor.remove_constraint
    /// Removes a constraint from a model's table.
    ///
    /// - Parameters:
    ///   - model: The model after the change, which no longer declares the constraint.
    ///   - constraint: The constraint to remove.
    ///   - state: The state that holds `model` and the models it refers to.
    package func removeConstraint(_ model: Model, _ constraint: Constraint, in state: ProjectState) throws {
        if Self.isUniqueIndex(constraint) {
            try Self.requireRenderable(model.tableName)
            try Self.requireRenderable(constraint.name)
            try execute(Table(model.tableName).dropIndex(named: constraint.name))
        } else {
            try remakeTable(model, in: state)
        }
    }

    /// `true` for a unique constraint that SQLite can only express as a unique index.
    static func isUniqueIndex(_ constraint: Constraint) -> Bool {
        if case .unique(_, let expressions, let condition) = constraint.kind {
            return condition != nil || !expressions.isEmpty
        }
        return false
    }

    // Django: django.db.models.constraints.UniqueConstraint.create_sql
    /// The `CREATE UNIQUE INDEX` statement of a unique constraint with a condition or expressions,
    /// or `nil` for a constraint that belongs to the table's definition.
    func uniqueIndexStatement(_ model: Model, _ constraint: Constraint,
                              in fields: FieldList) throws -> DeferredStatement? {
        guard Self.isUniqueIndex(constraint), case .unique(let names, let expressions, let condition) = constraint.kind
        else {
            return nil
        }
        return try uniqueStatement(model, names, in: fields, name: constraint.name, expressions: expressions,
                                   condition: condition)
    }

    // Django: the constraint part of BaseDatabaseSchemaEditor.table_sql: CheckConstraint.constraint_sql and
    // UniqueConstraint.constraint_sql (BaseDatabaseSchemaEditor._check_sql and _unique_sql)
    /// What each constraint of a model adds to the `CREATE TABLE` under construction.
    ///
    /// A unique constraint that is an index adds nothing here; its statement is deferred instead.
    func constraintDefinitions(_ model: Model, fields: FieldList,
                               in state: ProjectState) throws -> [(TableBuilder) -> Void] {
        var definitions = [(TableBuilder) -> Void]()
        for constraint in model.constraints {
            let name = constraint.name
            try Self.requireRenderable(name)
            switch constraint.kind {
            case .check(let condition):
                try Self.requireRenderable(condition)
                try requireColumns(of: condition, in: fields, of: model, "the check constraint \(pythonRepr(name))")
                definitions.append { $0.check(condition, name: name) }
            case .unique(let names, _, _):
                if let statement = try uniqueIndexStatement(model, constraint, in: fields) {
                    deferredSQL.append(statement)
                } else {
                    let columns = try renderableColumns(names, in: fields, of: model)
                    definitions.append { $0.unique(columns, name: name) }
                }
            case .foreignKey(let foreignKey):
                definitions.append(try foreignKeyDefinition(model, name, foreignKey, fields: fields, in: state))
            }
        }
        return definitions
    }

    /// A named table-level `FOREIGN KEY` of any arity, which Django does not model.
    private func foreignKeyDefinition(_ model: Model, _ name: String, _ foreignKey: Constraint.ForeignKey,
                                      fields: FieldList, in state: ProjectState) throws -> (TableBuilder) -> Void {
        let key = resolveRelation(foreignKey.to, app: model.appLabel, model: model.name)
        guard let target = state.models[key] else {
            throw MigrationError.unresolvedRelation("Related model \(pythonRepr(foreignKey.to)) cannot be resolved")
        }
        guard !foreignKey.fields.isEmpty, foreignKey.fields.count == foreignKey.toFields.count else {
            throw MigrationError.badMigration(
                "The foreign key constraint \(pythonRepr(name)) of \(model.label) must name as many " +
                    "referenced fields as referencing fields, and at least one."
            )
        }
        let columns = try renderableColumns(foreignKey.fields, in: fields, of: model)
        // A key to the model itself refers to the columns of the table being built.
        let targetFields = target.key == model.key ? fields : target.effectiveFields
        let referenced = try renderableColumns(foreignKey.toFields, in: targetFields, of: target)
        try Self.requireRenderable(target.tableName)
        let table = Table(target.tableName)
        return { builder in
            builder.foreignKey(columns, references: table, referenced, update: foreignKey.onUpdate,
                               delete: foreignKey.onDelete, deferrable: foreignKey.deferrable, name: name)
        }
    }

    /// The columns of the named fields, as expressions the builders accept.
    private func renderableColumns(_ names: [String], in fields: FieldList, of model: Model) throws -> [Expressible] {
        try names.map { name in
            let resolved = try columnName(name, in: fields, of: model)
            try Self.requireRenderable(resolved)
            return column(resolved)
        }
    }
}
