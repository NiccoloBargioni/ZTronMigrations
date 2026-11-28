import SQLite

// MARK: - Table remake

extension SchemaEditor {
    /// One altered field of a remake: the field under its old name, and what replaces it.
    typealias FieldAlteration = (oldName: String, old: Field, newName: String, new: Field)

    /// What a remake copies into one column of the new table: a column of the old table, or a value.
    private typealias CopySource = (column: String, source: SQLFragment)

    // Django: DatabaseSchemaEditor._remake_table
    /// Transforms a model's table by building it anew.
    ///
    /// This follows the procedure of SQLite's documentation for changes `ALTER TABLE` cannot make
    /// (https://www.sqlite.org/lang_altertable.html#caution):
    ///
    ///  1. Create a table with the updated definition called `new__<table>`.
    ///  2. Copy the data from the existing table to the new table, in one `INSERT ... SELECT`.
    ///  3. Drop the existing table.
    ///  4. Rename the new table to the name of the existing one.
    ///  5. Restore the indexes: every deferred statement of the session runs now.
    ///
    /// Unlike Django, the triggers and views that depend on the table are taken down before step 3
    /// and put back after step 5.
    ///
    /// - Parameters:
    ///   - model: The model whose table is remade.
    ///   - state: The state that holds the models the new definition refers to.
    ///   - creating: A field to add.
    ///   - deleting: The name of a field to remove.
    ///   - altering: Fields to replace.
    func remakeTable(_ model: Model, in state: ProjectState, creating: (name: String, field: Field)? = nil,
                     deleting: String? = nil, altering: [FieldAlteration] = []) throws {
        let table = model.tableName
        let (fields, mapping, renames) = remakeBody(model, creating: creating, deleting: deleting, altering: altering)
        var remade = Self.remadeModel(model, fields: fields, deleting: deleting, renames: renames)
        // A column that changes its name takes the SQL that mentions it along.
        for (oldName, old, newName, new) in altering {
            remade.renameColumnReferences(old.column(named: oldName), to: new.column(named: newName))
        }
        // Self-referential fields must resolve to the new definition, under the table's final name.
        let resolution = Self.replacing(remade, in: state)
        var renamed = remade
        renamed.dbTable = "new__" + Self.stripQuotes(table)
        // A table left without a primary key gets the automatic one, as a Django model would, unless
        // that very column is the one being removed.
        let newFields = deleting == "id" ? fields : remade.effectiveFields
        // The columns that stop existing: a trigger or view that mentions one cannot be put back.
        // They are the columns of the old table the new one does not have, whatever removed them:
        // a rename, a removal, or the automatic key making way for another primary key.
        let kept = Set(newFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) })
        let gone = model.effectiveFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) }
            .filter { !kept.contains($0) }
        let captured = try dependents(of: table)
        try requireNoRewrite(of: captured, for: gone, in: table)
        // Create a new table with the updated schema.
        try createTable(renamed, fields: newFields, in: resolution)
        // Copy data from the old table into the new table.
        let copy = Table(renamed.tableName).insert(columns: mapping.map { column($0.column) },
                                                   Table(table).select(mapping.map { $0.source }))
        try execute(copy.template, copy.bindings)
        try drop(captured)
        // Delete the old table to make way for the new.
        try deleteModel(model)
        // Rename the new table to take way for the old.
        let existing = collectedTableRenames[table]
        try alterDbTable(renamed, renamed.tableName, table)
        if collectSQL {
            // Nothing ran, so the table still exists under the name it had before the remake, not
            // under the name of the new table, where Django's bookkeeping would look for it.
            collectedTableRenames[table] = existing
        }
        // Run deferred SQL on correct table.
        try executeDeferredSQL()
        try recreate(afterCollectedRename(captured, of: table))
    }

    // Django: the first half of DatabaseSchemaEditor._remake_table
    /// The fields of the new table, what is copied into each of its columns, and the fields that
    /// change their name.
    private func remakeBody(_ model: Model, creating: (name: String, field: Field)?, deleting: String?,
                            altering: [FieldAlteration]) -> (FieldList, [CopySource], [String: String]) {
        // Work out the new fields and the copy mapping. Generated columns are never copied.
        var body = model.effectiveFields
        var mapping: [CopySource] = body.pairs.filter { $0.field.isConcrete && $0.field.generated == nil }.map {
            ($0.field.column(named: $0.name), Self.source($0.field.column(named: $0.name)))
        }
        func map(_ column: String, to source: SQLFragment?) {
            let index = mapping.firstIndex { $0.column == column }
            switch (index, source) {
            case (let index?, let source?):
                mapping[index].source = source
            case (let index?, nil):
                mapping.remove(at: index)
            case (nil, let source?):
                mapping.append((column, source))
            case (nil, nil):
                break
            }
        }
        // If any of the new or altered fields is introducing a new PK, remove the old one.
        if creating?.field.primaryKey == true || altering.contains(where: { $0.new.primaryKey }) {
            // Do not remove the old primary key when the altered field that introduces one is the same field.
            for (name, field) in body.pairs where field.primaryKey && !altering.contains(where: { $0.newName == name }) {
                body[name] = field.autoCreated ? nil : field.with { $0.primaryKey = false }
                if field.autoCreated {
                    map(field.column(named: name), to: nil)
                }
            }
        }
        // Add in any created fields.
        if let (name, field) = creating {
            body[name] = field
            // Choose a default and insert it into the copy map.
            if field.dbDefault == nil, field.generated == nil, field.isConcrete {
                map(field.column(named: name), to: SQLFragment(sql: "?", [Self.effectiveDefault(field)]))
            }
        }
        // Add in any altered fields.
        var renames = [String: String]()
        for (oldName, old, newName, new) in altering {
            body[oldName] = nil
            map(old.column(named: oldName), to: nil)
            body[newName] = new
            renames[oldName] = newName
            if new.generated == nil {
                map(new.column(named: newName), to: Self.source(old.column(named: oldName), old, becoming: new))
            }
        }
        // Remove any deleted fields.
        if let deleting, let field = body[deleting] {
            body[deleting] = nil
            map(field.column(named: deleting), to: nil)
        }
        return (body, mapping, renames)
    }

    /// The old column as the source of a copy: as it is, or with its `NULL`s replaced by the new
    /// field's default when the column becomes `NOT NULL`.
    private static func source(_ column: String, _ old: Field? = nil, becoming new: Field? = nil) -> SQLFragment {
        let quoted = quoteName(column)
        guard let old, let new, old.null, !new.null else {
            return SQLFragment(sql: quoted)
        }
        let fallback = databaseDefaultSQL(new) ?? SQLFragment(sql: "?", [effectiveDefault(new)])
        return SQLFragment(sql: "coalesce(\(quoted), \(fallback.template))", fallback.bindings)
    }

    // Django: the model DatabaseSchemaEditor._remake_table constructs for the new table
    /// The model with its new fields, and its options adjusted to them.
    private static func remadeModel(_ model: Model, fields: FieldList, deleting: String?,
                                    renames: [String: String]) -> Model {
        func renamed(_ names: [String]) -> [String] {
            names.map { renames[$0] ?? $0 }
        }
        func renamedKeepingOrder(_ name: String) -> String {
            name.hasPrefix("-") ? "-" + renamed([String(name.dropFirst())])[0] : renamed([name])[0]
        }
        var remade = model
        remade.fields = fields
        // Work out the new value of unique_together, taking renames into account.
        remade.uniqueTogether = model.uniqueTogether.map(renamed)
        // Only what Django hands to the new model's Meta survives: index_together does not.
        remade.indexTogether = []
        // An index on a deleted field goes with it.
        remade.indexes = model.indexes.filter { index in
            deleting.map { !index.fieldNames.contains($0) } ?? true
        }.map { index in
            var index = index
            index.fields = index.fields.map(renamedKeepingOrder)
            return index
        }
        remade.constraints = model.constraints.map { constraint in
            var constraint = constraint
            switch constraint.kind {
            case .check:
                break
            case .unique(let names, let expressions, let condition):
                constraint.kind = .unique(fields: renamed(names), expressions: expressions, condition: condition)
            case .foreignKey(var foreignKey):
                let target = resolveRelation(foreignKey.to, app: model.appLabel, model: model.name)
                foreignKey.fields = renamed(foreignKey.fields)
                foreignKey.toFields = target == model.key ? renamed(foreignKey.toFields) : foreignKey.toFields
                constraint.kind = .foreignKey(foreignKey)
            }
            return constraint
        }
        return remade
    }

    /// `state` with `model` in the place of the model that has its key.
    private static func replacing(_ model: Model, in state: ProjectState) -> ProjectState {
        var models = state.orderedModels.map { $0.key == model.key ? model : $0 }
        if state.models[model.key] == nil {
            models.append(model)
        }
        return ProjectState(models: models)
    }

    // Django: django.db.backends.utils.strip_quotes
    /// Strips the quotes off a quoted table name, to make it safe for use in another name.
    static func stripQuotes(_ name: String) -> String {
        name.hasPrefix("\"") && name.hasSuffix("\"") ? String(name.dropFirst().dropLast()) : name
    }
}
