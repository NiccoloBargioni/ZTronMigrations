import SQLite

// The vocabulary of a migration: one verb per Django operation. Each returns a copy of the chain
// with the operation appended.

// MARK: - Models

extension OperationChain {
    /// Creates a model's table. Django: `CreateModel`.
    ///
    /// - Parameter model: The model, with its fields, options and constraints.
    /// - Returns: A copy with the operation appended.
    public func createModel(_ model: Model) -> Self {
        appending(CreateModel(model: model))
    }

    /// Drops a model's table. Django: `DeleteModel`.
    ///
    /// - Parameter name: The model's name.
    /// - Returns: A copy with the operation appended.
    public func deleteModel(_ name: String) -> Self {
        appending(DeleteModel(name: name))
    }

    /// Renames a model, its table, and whatever refers to it. Django: `RenameModel`.
    ///
    /// - Parameters:
    ///   - oldName: The model's current name.
    ///   - newName: The model's new name.
    /// - Returns: A copy with the operation appended.
    public func renameModel(_ oldName: String, to newName: String) -> Self {
        appending(RenameModel(oldName: oldName, newName: newName))
    }

    /// Renames a model's table. Django: `AlterModelTable`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - table: The new table name; `nil` or `""` goes back to `<app>_<model>`.
    /// - Returns: A copy with the operation appended.
    public func alterModelTable(_ name: String, to table: String?) -> Self {
        appending(AlterModelTable(name: name, table: table))
    }

    /// Changes the comment on a model's table, in state only. Django: `AlterModelTableComment`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - comment: The new comment, or `nil` for none.
    /// - Returns: A copy with the operation appended.
    public func alterModelTableComment(_ name: String, to comment: String?) -> Self {
        appending(AlterModelTableComment(name: name, tableComment: comment))
    }

    /// Changes the sets of fields that are unique together. Django: `AlterUniqueTogether`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - fields: The new sets, each a list of field names; empty removes them all.
    /// - Returns: A copy with the operation appended.
    public func alterUniqueTogether(_ name: String, _ fields: [[String]]) -> Self {
        appending(AlterUniqueTogether(name: name, uniqueTogether: fields))
    }

    /// Changes the sets of fields that are indexed together. Django: `AlterIndexTogether`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - fields: The new sets, each a list of field names; empty removes them all.
    /// - Returns: A copy with the operation appended.
    public func alterIndexTogether(_ name: String, _ fields: [[String]]) -> Self {
        appending(AlterIndexTogether(name: name, indexTogether: fields))
    }

    /// Adds or removes the `_order` column. Django: `AlterOrderWithRespectTo`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - field: The foreign key rows are ordered with respect to, or `nil` to stop ordering.
    /// - Returns: A copy with the operation appended.
    public func alterOrderWithRespectTo(_ name: String, _ field: String?) -> Self {
        appending(AlterOrderWithRespectTo(name: name, orderWithRespectTo: field))
    }

    /// Replaces the options that have no schema effect, and `managed`. Django: `AlterModelOptions`.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - options: Option name to value. An option that is left out is removed.
    /// - Returns: A copy with the operation appended.
    public func alterModelOptions(_ name: String, _ options: [String: OptionValue]) -> Self {
        appending(AlterModelOptions(name: name, options: options))
    }
}

// MARK: - Fields

extension OperationChain {
    /// Adds a column. Django: `AddField`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The new field's name.
    ///   - field: The field. A `NOT NULL` field needs a default to backfill existing rows.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with the operation appended.
    public func addField(_ model: String, _ name: String, _ field: Field, preserveDefault: Bool = true) -> Self {
        appending(AddField(modelName: model, name: name, field: field, preserveDefault: preserveDefault))
    }

    /// Removes a column. Django: `RemoveField`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The field's name.
    /// - Returns: A copy with the operation appended.
    public func removeField(_ model: String, _ name: String) -> Self {
        appending(RemoveField(modelName: model, name: name))
    }

    /// Replaces a field's definition. Django: `AlterField`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The field's name.
    ///   - field: The field as it is from now on.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with the operation appended.
    public func alterField(_ model: String, _ name: String, _ field: Field, preserveDefault: Bool = true) -> Self {
        appending(AlterField(modelName: model, name: name, field: field, preserveDefault: preserveDefault))
    }

    /// Renames a field, and whatever refers to it. Django: `RenameField`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - oldName: The field's current name.
    ///   - newName: The field's new name.
    /// - Returns: A copy with the operation appended.
    public func renameField(_ model: String, _ oldName: String, to newName: String) -> Self {
        appending(RenameField(modelName: model, oldName: oldName, newName: newName))
    }
}

// MARK: - Indexes and constraints

extension OperationChain {
    /// Creates an index. Django: `AddIndex`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - index: The index.
    /// - Returns: A copy with the operation appended.
    public func addIndex(_ model: String, _ index: Index) -> Self {
        appending(AddIndex(modelName: model, index: index))
    }

    /// Drops an index. Django: `RemoveIndex`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The index's name.
    /// - Returns: A copy with the operation appended.
    public func removeIndex(_ model: String, _ name: String) -> Self {
        appending(RemoveIndex(modelName: model, name: name))
    }

    /// Renames an index. Django: `RenameIndex` with `old_name`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - oldName: The index's current name.
    ///   - newName: The index's new name.
    /// - Returns: A copy with the operation appended.
    public func renameIndex(_ model: String, _ oldName: String, to newName: String) -> Self {
        appending(RenameIndex(modelName: model, newName: newName, oldName: oldName))
    }

    /// Names the unnamed index of an `indexTogether` set. Django: `RenameIndex` with `old_fields`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - fields: The fields the index covers.
    ///   - newName: The index's new name.
    /// - Returns: A copy with the operation appended.
    public func renameIndex(_ model: String, fields: [String], to newName: String) -> Self {
        appending(RenameIndex(modelName: model, newName: newName, oldFields: fields))
    }

    /// Adds a table constraint. Django: `AddConstraint`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - constraint: The constraint.
    /// - Returns: A copy with the operation appended.
    public func addConstraint(_ model: String, _ constraint: Constraint) -> Self {
        appending(AddConstraint(modelName: model, constraint: constraint))
    }

    /// Removes a table constraint. Django: `RemoveConstraint`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The constraint's name.
    /// - Returns: A copy with the operation appended.
    public func removeConstraint(_ model: String, _ name: String) -> Self {
        appending(RemoveConstraint(modelName: model, name: name))
    }

    /// Replaces a constraint in state without touching the database. Django: `AlterConstraint`.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The constraint's name.
    ///   - constraint: The constraint as it is from now on.
    /// - Returns: A copy with the operation appended.
    public func alterConstraint(_ model: String, _ name: String, _ constraint: Constraint) -> Self {
        appending(AlterConstraint(modelName: model, name: name, constraint: constraint))
    }
}

// MARK: - SQL, Swift, and state apart from database

extension OperationChain {
    /// Applies one list of operations to the database and another to the state.
    /// Django: `SeparateDatabaseAndState`.
    ///
    /// - Parameters:
    ///   - database: What happens to the database.
    ///   - state: What the migration history records as having happened.
    /// - Returns: A copy with the operation appended.
    public func separate(database: Operations = Operations(), state: Operations = Operations()) -> Self {
        appending(SeparateDatabaseAndState(databaseOperations: database.list, stateOperations: state.list))
    }

    /// Runs a SQL script. Django: `RunSQL`.
    ///
    /// The script is split into statements and comments are stripped; each statement is executed on its own.
    /// Several statements with bound values are `runSQL(bound:reverse:state:hints:elidable:)`, the form
    /// generated migrations use for them.
    ///
    /// - Parameters:
    ///   - sql: One or more statements.
    ///   - reverse: The script that undoes `sql`. `""` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - state: What the SQL does to the schema, for the migration history.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    /// - Returns: A copy with the operation appended.
    public func runSQL(_ sql: String, reverse: String? = nil, state: Operations = Operations(),
                       hints: [String: String] = [:], elidable: Bool = false) -> Self {
        appending(RunSQL(sql: .script(sql), reverseSQL: reverse.map { .script($0) }, stateOperations: state.list,
                         hints: hints, elidable: elidable))
    }

    /// Runs one SQL statement with bound values. Django: `RunSQL` with parameters.
    ///
    /// Several statements, or a reverse with bound values, are `runSQL(bound:reverse:state:hints:elidable:)`,
    /// which generated migrations use for them.
    ///
    /// - Parameters:
    ///   - sql: The statement, with one `?` per value.
    ///   - bindings: The values.
    ///   - reverse: The script that undoes `sql`. `""` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - state: What the SQL does to the schema, for the migration history.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    /// - Returns: A copy with the operation appended.
    public func runSQL(_ sql: String, _ bindings: [Binding?], reverse: String? = nil, state: Operations = Operations(),
                       hints: [String: String] = [:], elidable: Bool = false) -> Self {
        appending(RunSQL(sql: .statements([SQLStatement(sql, bindings)]), reverseSQL: reverse.map { .script($0) },
                         stateOperations: state.list, hints: hints, elidable: elidable))
    }

    /// Runs Swift code that has a name, so that the migration can be written to a file. Django: `RunPython`.
    ///
    /// - Parameters:
    ///   - code: The code, paired with the expression that names it.
    ///   - reverse: The code that undoes it. `.noop` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - atomic: Whether the code runs in a transaction of its own inside a non-atomic migration;
    ///     `nil` follows the migration.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    /// - Returns: A copy with the operation appended.
    public func runSwift(_ code: MigrationCode, reverse: MigrationCode? = nil, atomic: Bool? = nil,
                         hints: [String: String] = [:], elidable: Bool = false) -> Self {
        appending(RunSwift(code: code, reverseCode: reverse, atomic: atomic, hints: hints, elidable: elidable))
    }

    /// Runs a closure. It works like named code, but a migration that contains it cannot be written to a file.
    ///
    /// - Parameters:
    ///   - reverse: The code that undoes it. `.noop` undoes nothing but lets the migration be
    ///     unapplied; `nil` makes the operation irreversible.
    ///   - atomic: Whether the code runs in a transaction of its own inside a non-atomic migration;
    ///     `nil` follows the migration.
    ///   - hints: Passed to routers.
    ///   - elidable: `true` when the operation may be dropped while squashing.
    ///   - code: The code. It receives the connection and the schema as it is at that point of the history.
    /// - Returns: A copy with the operation appended.
    public func runSwift(reverse: MigrationCode? = nil, atomic: Bool? = nil, hints: [String: String] = [:],
                         elidable: Bool = false,
                         _ code: @escaping @Sendable (MigrationContext) throws -> Void) -> Self {
        runSwift(MigrationCode(anonymous: code), reverse: reverse, atomic: atomic, hints: hints, elidable: elidable)
    }
}

// MARK: - Triggers and views

extension OperationChain {
    /// Creates a trigger.
    ///
    /// - Parameters:
    ///   - name: The trigger's name, as in the statement.
    ///   - model: The model the trigger is on, as `"app.Model"` or a bare name of the same app.
    ///   - sql: The `CREATE TRIGGER` statement, as returned by the fork's `createTrigger`.
    ///   - dependsOn: The models the trigger body touches. Used to order generated operations.
    /// - Returns: A copy with the operation appended.
    public func createTrigger(_ name: String, on model: String, _ sql: String, dependsOn: [String] = []) -> Self {
        appending(CreateTrigger(name: name, model: model, sql: sql, dependsOn: dependsOn))
    }

    /// Drops a trigger that an earlier migration created.
    ///
    /// - Parameter name: The trigger's name.
    /// - Returns: A copy with the operation appended.
    public func deleteTrigger(_ name: String) -> Self {
        appending(DeleteTrigger(name: name))
    }

    /// Creates a view.
    ///
    /// - Parameters:
    ///   - name: The view's name, as in the statement.
    ///   - sql: The `CREATE VIEW` statement, as returned by the fork's `View.create`.
    ///   - dependsOn: The models the view selects from. Used to order generated operations.
    /// - Returns: A copy with the operation appended.
    public func createView(_ name: String, _ sql: String, dependsOn: [String] = []) -> Self {
        appending(CreateView(name: name, sql: sql, dependsOn: dependsOn))
    }

    /// Drops a view that an earlier migration created.
    ///
    /// - Parameter name: The view's name.
    /// - Returns: A copy with the operation appended.
    public func deleteView(_ name: String) -> Self {
        appending(DeleteView(name: name))
    }
}
