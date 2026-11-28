import ZTronMigrations

// The generators for fields: renamed, added, removed and altered.

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.create_renamed_fields
    /// Works out renamed fields.
    func createRenamedFields() throws {
        renamedOperations = []
        var oldKeys = oldFieldKeys
        for key in newFieldKeys.subtracting(oldKeys).sorted() {
            let oldModel = try self.oldModel(for: key.model)
            let field = try self.field(key.field, of: try newModel(for: key.model))
            // Scan to see if this is actually a rename!
            let fieldDefinition = deepDeconstruct(field, in: key.model)
            for removedKey in oldKeys.subtracting(newFieldKeys).sorted() where removedKey.model == key.model {
                let oldField = try self.field(removedKey.field, of: oldModel)
                guard isRename(of: oldField, named: removedKey.field, in: oldModel.key, to: fieldDefinition),
                      questioner.askRename(key.model.name, from: removedKey.field, to: key.field,
                                           kind: field.kind.className) else {
                    continue
                }
                // A db_column mismatch requires a prior noop AlterField for the subsequent RenameField
                // to be a noop on attempts at preserving the old name.
                renamedOperations.append(RenamedField(model: key.model, oldColumn: oldField.dbColumn,
                                                      oldName: removedKey.field, field: field, newName: key.field))
                oldKeys.remove(removedKey)
                oldKeys.insert(key)
                renamedFields[key] = removedKey.field
                try renamedFromState.renameField(key.model.app, key.model.name, removedKey.field, key.field)
                break
            }
        }
    }

    // Django: the comparison in
    // django.db.migrations.autodetector.MigrationAutodetector.create_renamed_fields
    /// Whether an old field and a new one are the same field under two names: equal as they are, or
    /// equal once the old one is given its old column name explicitly.
    private func isRename(of oldField: Field, named oldName: String, in oldModel: ModelKey,
                          to fieldDefinition: Field) -> Bool {
        var oldDefinition = deepDeconstruct(oldField, in: oldModel)
        if fieldDefinition.relation != nil, let oldTarget = oldDefinition.relation?.to,
           let renamedTarget = renamedModelsRel[oldTarget] {
            oldDefinition.relation?.to = renamedTarget
        }
        let oldColumn = oldField.column(named: oldName)
        return oldDefinition == fieldDefinition || oldDefinition.with { $0.dbColumn = oldColumn } == fieldDefinition
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_renamed_fields
    /// Generates `RenameField` operations.
    func generateRenamedFields() {
        for renamed in renamedOperations {
            let key = renamed.model
            // A db_column mismatch requires a prior noop AlterField for the subsequent RenameField to
            // be a noop on attempts at preserving the old name.
            if renamed.oldColumn != renamed.field.dbColumn {
                addOperation(key.app, AlterField(modelName: key.name, name: renamed.oldName, field: renamed.field))
            }
            addOperation(key.app, RenameField(modelName: key.name, oldName: renamed.oldName, newName: renamed.newName))
            oldFieldKeys.remove(FieldKey(key, renamed.oldName))
            oldFieldKeys.insert(FieldKey(key, renamed.newName))
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_added_fields
    /// Makes `AddField` operations.
    func generateAddedFields() throws {
        for key in newFieldKeys.subtracting(oldFieldKeys).sorted() {
            try generateAddedField(key)
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._generate_added_field
    private func generateAddedField(_ key: FieldKey) throws {
        var field = try self.field(key.field, of: try newModel(for: key.model))
        // You can't just add NOT NULL fields with no default or fields which don't allow empty strings
        // as default.
        let autoFields: [Field.Kind] = [.auto, .smallAuto, .bigAuto]
        let preserveDefault = field.null || field.hasDefault || field.dbDefault != nil
            || (field.blank && field.emptyStringsAllowed) || autoFields.contains(field.kind)
            || !field.isConcrete || field.generated != nil
        if !preserveDefault {
            field.defaultValue = .value(try questioner.askNotNullAddition(key.field, model: key.model.name))
        }
        if field.unique, case .callable = field.defaultValue {
            try questioner.askUniqueCallableDefaultAddition(key.field, model: key.model.name)
        }
        addOperation(key.model.app, AddField(modelName: key.model.name, name: key.field, field: field,
                                             preserveDefault: preserveDefault))
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_removed_fields
    /// Makes `RemoveField` operations.
    func generateRemovedFields() {
        for key in oldFieldKeys.subtracting(newFieldKeys).sorted() {
            // Django: django.db.migrations.autodetector.MigrationAutodetector._generate_removed_field
            addOperation(key.model.app, RemoveField(modelName: key.model.name, name: key.field))
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_fields
    /// Makes `AlterField` operations.
    ///
    /// Django falls back to a `RemoveField` and an `AddField` when a field turns into a many-to-many
    /// field or stops being one; there are no many-to-many fields here.
    func generateAlteredFields() throws {
        for key in oldFieldKeys.intersection(newFieldKeys).sorted() {
            // Did the field change?
            let oldFieldName = renamedFields[key] ?? key.field
            let oldModel = try self.oldModel(for: key.model)
            let oldField = try self.field(oldFieldName, of: oldModel)
            let newField = try self.field(key.field, of: try newModel(for: key.model))
            let oldDefinition = deepDeconstruct(oldField, in: oldModel.key)
            let newDefinition = beforeRenames(deepDeconstruct(newField, in: key.model), in: key.model)
            guard oldDefinition != newDefinition, oldFieldName == key.field else {
                continue
            }
            var field = newField
            var preserveDefault = true
            if oldField.null, !newField.null, !newField.hasDefault, newField.dbDefault == nil,
               case .value(let newDefault) = try questioner.askNotNullAlteration(key.field, model: key.model.name) {
                field.defaultValue = .value(newDefault)
                preserveDefault = false
            }
            addOperation(key.model.app, AlterField(modelName: key.model.name, name: key.field, field: field,
                                                   preserveDefault: preserveDefault))
        }
    }

    // Django: the renaming-related part of
    // django.db.migrations.autodetector.MigrationAutodetector.generate_altered_fields
    /// A new field as it read before the renames of this run: pointing at a renamed model under its
    /// old name, and at a renamed field of it under its old name. A rename alone is then not taken
    /// for an alteration.
    ///
    /// Django overwrites the new field's target with the old field's, whatever that was, and so misses
    /// a foreign key that was repointed to a model renamed in the same run. Here the target is mapped
    /// back through the rename, and the operation, if one is needed, carries the field as declared.
    private func beforeRenames(_ definition: Field, in model: ModelKey) -> Field {
        if let members = definition.compositeFields {
            // A composite primary key names its members, and the old state names them as they were
            // before the renames of this run: `RenameField` rewrites them in the state.
            return definition.with { $0.compositeFields = members.map { renamedFields[FieldKey(model, $0)] ?? $0 } }
        }
        guard let relation = definition.relation else {
            return definition
        }
        let renameKey = resolveRelation(relation.to, app: model.app, model: model.name)
        return definition.with { field in
            if let oldName = renamedModels[renameKey] {
                field.relation?.to = ModelKey(renameKey.app, oldName).description
            }
            if let toField = relation.toField, let oldName = renamedFields[FieldKey(renameKey, toField)] {
                field.relation?.toField = oldName
            }
        }
    }
}
