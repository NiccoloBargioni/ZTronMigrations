import SQLite

// MARK: - Tables

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor.create_model
    /// Creates a model's table. Its indexes and `unique_together` wait for the end of the session.
    ///
    /// - Parameters:
    ///   - model: The model to create.
    ///   - state: The state that holds the models `model` refers to.
    package func createModel(_ model: Model, in state: ProjectState) throws {
        try createTable(model, fields: model.effectiveFields, in: state)
    }

    // Django: BaseDatabaseSchemaEditor.table_sql and create_model
    /// Creates the table of `model` with exactly `fields`.
    ///
    /// A remake passes the fields itself, because the table it builds may be the one case without a
    /// primary key: the one whose key column is being removed.
    func createTable(_ model: Model, fields: FieldList, in state: ProjectState) throws {
        if model.isStrict, !SchemaFeature.strictTables.isSupported(by: version) {
            throw MigrationError.notSupported(
                "STRICT tables need SQLite 3.37 or later (found \(version.major).\(version.minor).\(version.point))."
            )
        }
        let table = model.tableName
        try Self.requireRenderable(table)
        // Add any unique_togethers (always deferred, as some fields might be created afterwards).
        for names in model.uniqueTogether {
            deferredSQL.append(try uniqueStatement(model, names, in: fields))
        }
        for (name, field) in fields.pairs {
            if let expression = field.generated?.expression {
                try requireColumns(of: expression, in: fields, of: model, "the generated column \(pythonRepr(name))")
            }
        }
        let columns = try fields.pairs.compactMap { try columnSpec($0.name, $0.field, of: model, in: state) }
        let constraints = try constraintDefinitions(model, fields: fields, in: state)
        let primaryKey = try compositePrimaryKey(model, fields: fields)
        let sql = Table(table).create(withoutRowid: model.isWithoutRowid, strict: model.isStrict) { builder in
            for column in columns {
                builder.column(column)
            }
            for define in constraints {
                define(builder)
            }
            if !primaryKey.isEmpty {
                builder.primaryKey(primaryKey)
            }
        }
        try execute(sql)
        noteAffected(table)
        // Add any field index (deferred as the remake of a table needs it).
        deferredSQL.append(contentsOf: try modelIndexStatements(model, fields: fields))
    }

    // Django: BaseDatabaseSchemaEditor._pk_constraint_sql
    /// The columns of a composite primary key, or nothing when the key is a column.
    private func compositePrimaryKey(_ model: Model, fields: FieldList) throws -> [Expressible] {
        let key = fields.pairs.first { $0.field.primaryKey && !$0.field.isConcrete }
        guard let members = key?.field.compositeFields else {
            return []
        }
        return try members.map { member in
            let name = try columnName(member, in: fields, of: model)
            try Self.requireRenderable(name)
            return column(name)
        }
    }

    // Django: BaseDatabaseSchemaEditor._model_indexes_sql
    /// The statements for a model's field indexes and declared indexes.
    func modelIndexStatements(_ model: Model, fields: FieldList) throws -> [DeferredStatement] {
        guard model.managed, routing.swapped(model) == nil else {
            return []
        }
        var statements = [DeferredStatement]()
        for (name, field) in fields.pairs where field.isConcrete && Self.shouldBeIndexed(field) {
            statements.append(fieldIndexStatement(model.tableName, field.column(named: name)))
        }
        for index in model.indexes {
            statements.append(try indexStatement(model, index, in: fields))
        }
        return statements
    }

    // Django: BaseDatabaseSchemaEditor.delete_model
    /// Drops a model's table, and the pending statements that refer to it.
    package func deleteModel(_ model: Model) throws {
        let table = model.tableName
        try Self.requireRenderable(table)
        try execute(Table(table).drop())
        // Remove all deferred statements referencing the deleted table.
        deferredSQL.removeAll { $0.referencesTable(table) }
        noteAffected(table)
    }

    // Django: BaseDatabaseSchemaEditor.alter_db_table
    /// Renames the table a model points to. Nothing happens when the names differ only in case.
    ///
    /// - Parameters:
    ///   - model: The model whose table is renamed.
    ///   - old: The table's current name.
    ///   - new: The table's new name.
    package func alterDbTable(_ model: Model, _ old: String, _ new: String) throws {
        guard old != new, old.lowercased() != new.lowercased() else {
            return
        }
        try Self.requireRenderable(old)
        try Self.requireRenderable(new)
        try execute(Table(old).rename(Table(new)))
        if collectSQL {
            // The rename isn't executed, so later introspection of the new table name must be
            // redirected to the still-existing old one, following any earlier rename of the same table.
            let existing = collectedTableRenames.removeValue(forKey: old) ?? old
            collectedTableRenames[new] = existing
        }
        // Rename all references to the old table name.
        for index in deferredSQL.indices {
            deferredSQL[index].renameTableReferences(old, new)
        }
        affectedTables.remove(old.lowercased())
        noteAffected(new)
    }

    // Django: BaseDatabaseSchemaEditor.alter_db_table_comment
    /// Does nothing: SQLite has no table comments. The comment lives in state only, as in Django.
    package func alterDbTableComment(_ model: Model, _ old: String?, _ new: String?) throws {}
}
