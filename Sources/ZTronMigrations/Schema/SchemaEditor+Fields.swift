import SQLite

// MARK: - Fields

extension SchemaEditor {
    // Django: DatabaseSchemaEditor.add_field and BaseDatabaseSchemaEditor.add_field
    /// Creates a field on a model: with `ALTER TABLE ... ADD COLUMN` where SQLite allows it, by
    /// remaking the table otherwise.
    ///
    /// - Parameters:
    ///   - model: The model before the change, without the field.
    ///   - name: The field's name.
    ///   - field: The field to add.
    ///   - state: The state after the change, which holds the models the field refers to.
    package func addField(_ model: Model, _ name: String, _ field: Field, in state: ProjectState) throws {
        // If a composite primary key was added, the existing primary key field had to be altered too,
        // resulting in an AddField, AlterField migration. The table cannot be re-created on AddField,
        // it would result in a duplicate primary key error.
        guard field.isConcrete else {
            return
        }
        var needsRemake = field.primaryKey || field.unique || !field.null
        // Fields with default values cannot be handled by ALTER TABLE ADD COLUMN, because DROP DEFAULT
        // is not supported in ALTER TABLE.
        needsRemake = needsRemake || Self.effectiveDefault(field) != nil
        // Fields with non-constant defaults cannot be handled by ALTER TABLE ADD COLUMN.
        if case .expression = field.dbDefault {
            needsRemake = true
        }
        guard !needsRemake, let spec = try columnSpec(name, field, of: model, in: state) else {
            return try remakeTable(model, in: state, creating: (name, field))
        }
        if let expression = field.generated?.expression {
            // As for a table that is created: SQLite would read a name no column has as a string.
            var fields = model.effectiveFields
            fields[name] = field
            try requireColumns(of: expression, in: fields, of: model, "the generated column \(pythonRepr(name))")
        }
        let table = model.tableName
        try Self.requireRenderable(table)
        try execute(Table(table).addColumn(spec))
        noteAffected(table)
        // Add an index, if required.
        if Self.shouldBeIndexed(field) {
            deferredSQL.append(fieldIndexStatement(table, field.column(named: name)))
        }
    }

    // Django: DatabaseSchemaEditor.remove_field and BaseDatabaseSchemaEditor.remove_field
    /// Removes a field from a model: with `ALTER TABLE ... DROP COLUMN` where SQLite allows it, by
    /// remaking the table otherwise.
    ///
    /// - Parameters:
    ///   - model: The model before the change, which still has the field.
    ///   - name: The field's name.
    ///   - state: The state before the change, which holds the models `model` refers to.
    package func removeField(_ model: Model, _ name: String, in state: ProjectState) throws {
        guard let field = model.effectiveFields[name] else {
            throw MigrationError.invalid("\(model.name) has no field named \(pythonRepr(name))")
        }
        // It might not actually have a column behind it.
        guard field.isConcrete else {
            return
        }
        // Primary keys, unique fields, indexed fields, and foreign keys are not supported in
        // ALTER TABLE DROP COLUMN.
        guard !field.primaryKey, !field.unique, !field.dbIndex, !Self.hasForeignKeyConstraint(field) else {
            return try remakeTable(model, in: state, deleting: name)
        }
        let table = model.tableName
        let dropped = field.column(named: name)
        try Self.requireRenderable(table)
        try Self.requireRenderable(dropped)
        try execute(Table(table).dropColumn(column(dropped)))
        // Remove all deferred statements referencing the deleted column.
        deferredSQL.removeAll { $0.referencesColumn(table, dropped) }
        noteAffected(table)
    }

    // Django: BaseDatabaseSchemaEditor.alter_field and DatabaseSchemaEditor._alter_field
    /// Changes a field's type, uniqueness, nullability, default, column or constraints.
    ///
    /// Nothing happens when the definitions differ only in ways the database cannot see. A change of
    /// the column name alone is `ALTER TABLE ... RENAME COLUMN`. Everything else remakes the table,
    /// and then every table with a foreign key to the column if its type or collation changed.
    ///
    /// - Parameters:
    ///   - model: The model that holds the field under its old name.
    ///   - name: The field's old name.
    ///   - old: The field before the change.
    ///   - new: The field after the change.
    ///   - newName: The field's new name, when the change renames it.
    ///   - state: The state after the change, which holds the models the new field refers to.
    ///   - before: The state before the change, which holds the models the old field refers to.
    ///     `nil` means `state`.
    ///   - strict: Unused on SQLite, where the table is remade from the model anyway.
    package func alterField(_ model: Model, _ name: String, from old: Field, to new: Field, newName: String? = nil,
                            in state: ProjectState, before: ProjectState? = nil, strict: Bool = false) throws {
        let newName = newName ?? name
        let before = before ?? state
        guard fieldShouldBeAltered(model, from: (name, old, before), to: (newName, new, state)) else {
            return
        }
        let oldType = try before.datatype(of: old, in: model)
        let newType = try state.datatype(of: new, in: model)
        guard oldType != nil, newType != nil else {
            throw MigrationError.invalid(
                "Cannot alter field \(model.label).\(name) into \(model.label).\(newName) - they do not properly " +
                    "define db_type (are you using a badly-written custom field?)"
            )
        }
        let generatedChanged = (old.generated == nil) != (new.generated == nil) ||
            (new.generated != nil && (old.generated?.stored != new.generated?.stored ||
                    old.generated?.expression != new.generated?.expression))
        if generatedChanged {
            throw MigrationError.invalid(
                "Modifying GeneratedFields is not supported - the field \(model.label).\(newName) must be " +
                    "removed and re-added with the new definition."
            )
        }
        // Use "ALTER TABLE ... RENAME COLUMN" if only the column name changed and there aren't any
        // constraints.
        let (oldColumn, newColumn) = (old.column(named: name), new.column(named: newName))
        if oldColumn != newColumn, !Self.hasForeignKeyConstraint(old), !Self.hasForeignKeyConstraint(new),
           try sameColumnDefinition(model, (old, before), (new, state)) {
            return try renameColumn(model.tableName, oldColumn, newColumn)
        }
        // Alter by remaking table.
        try remakeTable(model, in: state, altering: [(name, old, newName, new)])
        // Rebuild tables with FKs pointing to this field.
        let oldCollation = try collationName(of: old, in: model, before)
        if try oldType != newType || oldCollation != collationName(of: new, in: model, state) {
            for related in Self.referencingModels(model, newName, new, in: state) {
                try remakeTable(related, in: state)
            }
        }
    }

    // Django: BaseDatabaseSchemaEditor._rename_field_sql
    private func renameColumn(_ table: String, _ old: String, _ new: String) throws {
        for name in [table, old, new] {
            try Self.requireRenderable(name)
        }
        try execute(Table(table).renameColumn(column(old), to: column(new)))
        // Rename all references to the old column name. Django's SQLite editor leaves them as they
        // are, which fails later when a pending index still names the old column.
        for index in deferredSQL.indices {
            deferredSQL[index].renameColumnReferences(table, old, new)
        }
        noteAffected(table)
    }

    // Django: django.db.backends.base.schema._related_non_m2m_objects and _is_relevant_relation
    /// The models with a foreign key to a column of `model`, as a field or as a constraint, the
    /// models with a key to those keys, and so on, in the order of the state. `model` is left out.
    static func referencingModels(_ model: Model, _ fieldName: String, _ field: Field,
                                  in state: ProjectState) -> [Model] {
        var result = [Model]()
        var visited = Set<String>()
        var pending = [(key: model.key, name: fieldName, isPrimaryKey: field.primaryKey)]
        while !pending.isEmpty {
            let target = pending.removeFirst()
            guard visited.insert("\(target.key).\(target.name)").inserted else {
                continue
            }
            for candidate in state.orderedModels {
                var keys = [String]()
                for (name, field) in candidate.fields.pairs {
                    guard let relation = field.relation,
                          resolveRelation(relation.to, app: candidate.appLabel, model: candidate.name) == target.key,
                          relation.toField == target.name || (relation.toField == nil && target.isPrimaryKey) else {
                        continue
                    }
                    keys.append(name)
                }
                for foreignKey in candidate.constraints.compactMap(\.foreignKey)
                where resolveRelation(foreignKey.to, app: candidate.appLabel, model: candidate.name) == target.key {
                    keys += zip(foreignKey.fields, foreignKey.toFields).filter { $0.1 == target.name }.map { $0.0 }
                }
                guard !keys.isEmpty else {
                    continue
                }
                if candidate.key != model.key, !result.contains(where: { $0.key == candidate.key }) {
                    result.append(candidate)
                }
                pending += keys.map { name in
                    (key: candidate.key, name: name, isPrimaryKey: candidate.fields[name]?.primaryKey == true)
                }
            }
        }
        return result
    }
}
