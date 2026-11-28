// MARK: - Models

extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.add_model
    /// Adds a model, or replaces the model that has the same app and name.
    ///
    /// - Parameter model: The model, with its app label set.
    package mutating func addModel(_ model: Model) {
        let previous = insert(model)
        updateRelations { relations in
            if let previous {
                relations.remove(previous)
            }
            relations.add(model)
        }
    }

    // Django: django.db.migrations.state.ProjectState.remove_model
    /// Removes a model.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func removeModel(_ appLabel: String, _ modelName: String) throws {
        let key = ModelKey(appLabel, modelName)
        guard remove(key) != nil else {
            throw Self.missingModel(appLabel, modelName)
        }
        updateRelations { $0.removeModel(key) }
    }

    // Django: django.db.migrations.state.ProjectState.rename_model
    /// Renames a model and points every foreign key that referred to it at the new name.
    ///
    /// As in Django the renamed model moves to the end of the models, and `bases` that name the old
    /// model are left alone.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no model called `oldName`.
    package mutating func renameModel(_ appLabel: String, _ oldName: String, _ newName: String) throws {
        let oldKey = ModelKey(appLabel, oldName)
        let newKey = ModelKey(appLabel, newName)
        // Add a new model.
        guard var renamed = models[oldKey] else {
            throw Self.missingModel(appLabel, oldName)
        }
        renamed.name = newName
        // The triggers and views follow the table before the state loses its old name.
        if let old = models[oldKey] {
            renameTableInSchemaObjects(old.tableName, to: renamed.tableName)
        }
        renameModelInSchemaObjects(oldKey, to: newName)
        insert(renamed)
        // Repoint all fields pointing to the old model to the new one.
        let repointed = repoint(references(to: oldKey), to: "\(appLabel).\(newName)")
        guard oldKey != newKey else {
            // Only the case of the name changed: the model keeps its key and there is nothing to remove.
            refreshRelations(of: repointed)
            return
        }
        updateRelations { $0.renameModel(oldKey, to: newKey) }
        // Remove the old model.
        try removeModel(appLabel, oldKey.name)
        refreshRelations(of: repointed)
    }

    /// Points the fields and foreign key constraints of `references` at `remote`.
    ///
    /// - Returns: The keys of the models that were changed.
    private mutating func repoint(_ references: [StateReference], to remote: String) -> [ModelKey] {
        update(references) { model, reference in
            switch reference.source {
            case .field(let field):
                model.fields[reference.name] = field.with { $0.relation?.to = remote }
            case .constraint(let constraint):
                let repointed = constraint.withForeignKey { $0.to = remote }
                model.constraints = model.constraints.map { $0 == constraint ? repointed : $0 }
            }
            return true
        }
    }

    /// Hands each reference to `change` together with the model that holds it, and stores the models
    /// for which `change` returns `true`.
    ///
    /// - Returns: The keys of the models that were changed, in model order.
    private mutating func update(_ references: [StateReference],
                                 _ change: (inout Model, StateReference) -> Bool) -> [ModelKey] {
        var changed = [ModelKey]()
        for var model in orderedModels {
            var isChanged = false
            for reference in references where reference.model == model.key {
                isChanged = change(&model, reference) || isChanged
            }
            if isChanged {
                insert(model)
                changed.append(model.key)
            }
        }
        return changed
    }

    /// Copies the current fields and constraints of the given models into the relations that hold them.
    private mutating func refreshRelations(of keys: [ModelKey]) {
        let current = keys.compactMap { models[$0] }
        updateRelations { relations in
            for model in current {
                relations.refresh(model)
            }
        }
    }
}

// MARK: - Fields

extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.add_field
    /// Adds a field at the end of a model, or replaces the field of the same name.
    ///
    /// - Parameters:
    ///   - appLabel: The model's app.
    ///   - modelName: The model's name.
    ///   - name: The name of the field.
    ///   - field: The field.
    ///   - preserveDefault: `false` to keep the field's default out of the state: it was only there to
    ///     backfill existing rows.
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func addField(_ appLabel: String, _ modelName: String, _ name: String, _ field: Field,
                                   preserveDefault: Bool) throws {
        // If preserve default is off, don't use the default for future state.
        let field = preserveDefault ? field : field.with { $0.defaultValue = .notProvided }
        let key = ModelKey(appLabel, modelName)
        let replaced = try modify(appLabel, modelName) { model -> Field? in
            let replaced = model.fields[name]
            model.fields[name] = field
            return replaced
        }
        updateRelations { relations in
            if let replaced {
                relations.remove(replaced, named: name, of: key)
            }
            relations.add(field, named: name, of: key)
        }
    }

    // Django: django.db.migrations.state.ProjectState.remove_field
    /// Removes a field.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model or the model no such field.
    package mutating func removeField(_ appLabel: String, _ modelName: String, _ name: String) throws {
        let key = ModelKey(appLabel, modelName)
        let oldField = try modify(appLabel, modelName) { model -> Field in
            guard let oldField = model.fields.remove(name) else {
                throw Self.missingField(appLabel, modelName, name)
            }
            return oldField
        }
        updateRelations { $0.remove(oldField, named: name, of: key) }
    }

    // Django: django.db.migrations.state.ProjectState.alter_field
    /// Replaces a field, which keeps its position.
    ///
    /// - Parameters:
    ///   - appLabel: The model's app.
    ///   - modelName: The model's name.
    ///   - name: The name of the field.
    ///   - field: The new field.
    ///   - preserveDefault: `false` to keep the field's default out of the state.
    /// - Throws: `MigrationError.invalid` when the state has no such model or the model no such field.
    package mutating func alterField(_ appLabel: String, _ modelName: String, _ name: String, _ field: Field,
                                     preserveDefault: Bool) throws {
        let field = preserveDefault ? field : field.with { $0.defaultValue = .notProvided }
        let key = ModelKey(appLabel, modelName)
        // A field that moves to another column takes the triggers and views that mention it along.
        if let model = models[key], let old = model.fields[name], old.isConcrete, field.isConcrete {
            renameColumnInSchemaObjects(model.tableName, old.column(named: name), to: field.column(named: name))
        }
        let oldField = try modify(appLabel, modelName) { model -> Field in
            guard let oldField = model.fields[name] else {
                throw Self.missingField(appLabel, modelName, name)
            }
            model.fields[name] = field
            // A field that moves to another column takes the SQL that mentions it along.
            model.renameColumnReferences(oldField.column(named: name), to: field.column(named: name))
            return oldField
        }
        updateRelations { relations in
            relations.remove(oldField, named: name, of: key)
            relations.add(field, named: name, of: key)
        }
    }

    // Django: django.db.migrations.state.ProjectState.rename_field
    /// Renames a field and everything that refers to it by name: the members of a composite primary
    /// key, `unique_together` and `index_together`, the columns of the model's foreign key constraints,
    /// and the `to` fields of the foreign keys that point at it.
    ///
    /// As in Django the renamed field moves to the end of the model's fields. Unlike Django, the
    /// indexes, the constraints and `order_with_respect_to` of the model follow the rename as well,
    /// the SQL of checks, conditions and generated columns included: SQLite renames the column in
    /// all of them, and a state that kept the old name would write it back at the next table remake.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model or the model no such field.
    package mutating func renameField(_ appLabel: String, _ modelName: String, _ oldName: String,
                                      _ newName: String) throws {
        let key = ModelKey(appLabel, modelName)
        // The triggers and views follow the column before the state loses its old name.
        if let model = models[key], let field = model.fields[oldName], field.isConcrete {
            renameColumnInSchemaObjects(model.tableName, field.column(named: oldName), to: field.column(named: newName))
        }
        // Rename the field.
        let (found, replaced) = try modify(appLabel, modelName) { model -> (Field, Field?) in
            guard let found = model.fields.remove(oldName) else {
                throw Self.missingField(appLabel, modelName, oldName)
            }
            let replaced = model.fields[newName]
            model.fields[newName] = found
            model.renameFieldReferences(oldName, to: newName)
            return (found, replaced)
        }
        // Fix to_fields to refer to the new field.
        let referrers = references(to: key, field: (oldName, found))
        let changed = renameTargets(of: referrers, from: oldName, to: newName)
        updateRelations { relations in
            if let replaced {
                // As in a Python dict, a field that already had the new name is overwritten.
                relations.remove(replaced, named: newName, of: key)
            }
            relations.renameField(oldName, to: newName, of: key)
        }
        refreshRelations(of: changed + [key])
    }

    /// Rewrites the `to` field of the foreign keys, and the `to` fields of the foreign key constraints,
    /// that name a renamed field.
    ///
    /// - Returns: The keys of the models that were changed.
    private mutating func renameTargets(of references: [StateReference], from oldName: String,
                                        to newName: String) -> [ModelKey] {
        update(references) { model, reference in
            switch reference.source {
            case .field(let field):
                guard field.relation?.toField == oldName else {
                    return false
                }
                model.fields[reference.name] = field.with { $0.relation?.toField = newName }
            case .constraint(let constraint):
                let renamed = constraint.withForeignKey { foreignKey in
                    foreignKey.toFields = foreignKey.toFields.map { $0 == oldName ? newName : $0 }
                }
                model.constraints = model.constraints.map { $0 == constraint ? renamed : $0 }
            }
            return true
        }
    }
}

extension Model {
    // Django: django.db.migrations.state.ProjectState.rename_field, the fixes inside the field's own model
    /// Renames a field wherever this model refers to it by name. `CreateModel` uses it too, when it
    /// absorbs a `RenameField`.
    mutating func renameFieldReferences(_ oldName: String, to newName: String) {
        func renamed(_ names: [String]) -> [String] {
            names.map { $0 == oldName ? newName : $0 }
        }
        func renamedSet(_ together: [[String]]) -> [[String]] {
            together.map(renamed).reduce(into: [[String]]()) { unique, fields in
                if !unique.contains(fields) {
                    unique.append(fields)
                }
            }
        }
        // Fix field names (e.g. for CompositePrimaryKey) to refer to the new field.
        for (name, field) in fields.pairs {
            if let members = field.compositeFields, members.contains(oldName) {
                fields[name] = field.with { $0.compositeFields = renamed(members) }
            }
        }
        // Fix index/unique_together to refer to the new field.
        indexTogether = renamedSet(indexTogether)
        uniqueTogether = renamedSet(uniqueTogether)
        // Fix from_fields to refer to the new field: here, the columns of the foreign key constraints.
        constraints = constraints.map { constraint in
            constraint.withForeignKey { $0.fields = renamed($0.fields) }
        }
        // Not in Django: the fields of indexes and unique constraints.
        indexes = indexes.map { index in
            var index = index
            index.fields = index.fields.map { name in
                name.hasPrefix("-") ? "-" + renamed([String(name.dropFirst())])[0] : renamed([name])[0]
            }
            return index
        }
        constraints = constraints.map { constraint in
            guard case .unique(let names, let expressions, let condition) = constraint.kind else {
                return constraint
            }
            return Constraint(name: constraint.name,
                              kind: .unique(fields: renamed(names), expressions: expressions, condition: condition))
        }
        // Not in Django either, whose `CreateModel.reduce` does it and whose state does not.
        if orderWithRespectTo == oldName {
            orderWithRespectTo = newName
        }
        // The column follows the field unless the field names its column.
        if let field = fields[newName] {
            renameColumnReferences(field.column(named: oldName), to: field.column(named: newName))
        }
    }

    /// Renames a column in the SQL the model carries: checks, the conditions and expressions of
    /// indexes and unique constraints, and the expressions of generated columns.
    mutating func renameColumnReferences(_ old: String, to new: String) {
        guard old != new else {
            return
        }
        constraints = constraints.map { constraint in
            var constraint = constraint
            switch constraint.kind {
            case .check(let condition):
                constraint.kind = .check(condition.renaming(old, to: new))
            case .unique(let names, let expressions, let condition):
                constraint.kind = .unique(fields: names, expressions: expressions.map { $0.renaming(old, to: new) },
                                          condition: condition?.renaming(old, to: new))
            case .foreignKey:
                break
            }
            return constraint
        }
        indexes = indexes.map { index in
            var index = index
            index.expressions = index.expressions.map { $0.renaming(old, to: new) }
            index.condition = index.condition?.renaming(old, to: new)
            return index
        }
        for (name, field) in fields.pairs {
            if let generated = field.generated {
                fields[name] = field.with { $0.generated?.expression = generated.expression.renaming(old, to: new) }
            }
        }
    }
}
