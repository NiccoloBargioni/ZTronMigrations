import ZTronMigrations

// The generators for whole models: renamed, created and deleted.

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_renamed_models
    /// Finds any renamed models, generates the operations for them, and removes the old entry from
    /// the model lists. Must be run before other model-level generation.
    func generateRenamedModels() throws {
        renamedModels = [:]
        renamedModelsRel = [:]
        let addedModels = newModelKeys.subtracting(oldModelKeys)
        for key in addedModels.sorted() {
            let model = try newModel(for: key)
            let fieldsDefinition = onlyRelationAgnosticFields(model.fields)
            // Django iterates a set here. Sorted, the same states always propose the same rename.
            for removedKey in oldModelKeys.subtracting(newModelKeys).sorted() where removedKey.app == key.app {
                let removed = try fromState.model(removedKey.app, removedKey.name)
                guard fieldsDefinition == onlyRelationAgnosticFields(removed.fields),
                      questioner.askRenameModel(key.app, from: removed.name, to: model.name) else {
                    continue
                }
                try renamedFromState.renameModel(key.app, removed.name, model.name)
                addOperation(key.app, RenameModel(oldName: removed.name, newName: model.name))
                renamedModels[key] = removedKey.name
                renamedModelsRel["\(removed.appLabel).\(removed.nameLower)"] = "\(model.appLabel).\(model.nameLower)"
                oldModelKeys.remove(removedKey)
                oldModelKeys.insert(key)
                break
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.swappable_first_key
    /// Places potential swappable models first in lists of created models (only real way to solve
    /// Django's #22783).
    ///
    /// Django also recognizes a swappable model by the bases `AbstractUser` and `AbstractBaseUser` and
    /// by the one setting `AUTH_USER_MODEL`; here a model is swappable when it says so or when any
    /// swappable setting names it.
    func swappableFirstKey(_ key: ModelKey) -> ModelKey {
        let isNamed = swappables.values.contains { resolveRelation($0, app: key.app, model: key.name) == key }
        guard toState.models[key]?.swappable != nil || isNamed else {
            return key
        }
        return ModelKey("___" + key.app, "___" + key.name)
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_created_models
    /// Finds all new models (both managed and unmanaged) and makes create operations for them as well
    /// as separate operations to create any foreign key relationships (these are optimized later, if
    /// possible).
    ///
    /// Defers any model options that refer to collections of fields that might be deferred (e.g.
    /// `unique_together`).
    func generateCreatedModels() throws {
        let oldKeys = oldModelKeys.union(oldUnmanagedKeys)
        let addedModels = newModelKeys.subtracting(oldKeys)
        let addedUnmanagedModels = newUnmanagedKeys.subtracting(oldKeys)
        let allAddedModels = addedModels.sorted { swappableFirstKey($1) < swappableFirstKey($0) }
            + addedUnmanagedModels.sorted { swappableFirstKey($1) < swappableFirstKey($0) }
        for key in allAddedModels {
            try generateCreatedModel(key)
        }
    }

    // Django: the body of the loop in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_created_models
    /// Makes the `CreateModel` of one new model and the operations that follow it: its foreign keys,
    /// its order, its indexes, its constraints and its `unique_together`.
    private func generateCreatedModel(_ key: ModelKey) throws {
        let model = try newModel(for: key)
        // Gather related fields
        let relatedFields = model.fields.pairs.filter { $0.field.isRelation && !$0.field.primaryKey }
            .sorted { pythonLess($0.name, $1.name) }
        // Are there indexes/unique_together to defer?
        let created = model.with { model in
            model.appLabel = ""
            for related in relatedFields {
                model.fields.remove(related.name)
            }
            model.indexes = []
            model.constraints = []
            model.uniqueTogether = []
            model.orderWithRespectTo = nil
        }
        // Generate creation operation
        addOperation(key.app, CreateModel(model: created), beginning: true)

        // Don't add operations which modify the database for unmanaged models
        guard model.managed else {
            return
        }
        // Generate operations for each related field
        for related in relatedFields {
            addOperation(key.app, AddField(modelName: key.name, name: related.name, field: related.field))
        }
        // Generate other opns
        if let orderWithRespectTo = model.orderWithRespectTo {
            addOperation(key.app, AlterOrderWithRespectTo(name: key.name, orderWithRespectTo: orderWithRespectTo))
        }
        for index in model.indexes {
            addOperation(key.app, AddIndex(modelName: key.name, index: index))
        }
        for constraint in model.constraints {
            addOperation(key.app, AddConstraint(modelName: key.name, constraint: constraint))
        }
        if !model.uniqueTogether.isEmpty {
            addOperation(key.app, AlterUniqueTogether(name: key.name, uniqueTogether: model.uniqueTogether))
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_deleted_models
    /// Finds all deleted models (managed and unmanaged) and makes delete operations for them as well
    /// as separate operations to delete any foreign key relationships (these are optimized later, if
    /// possible).
    ///
    /// Also brings forward removal of any model options that refer to collections of fields - the
    /// inverse of `generateCreatedModels()`.
    func generateDeletedModels() throws {
        let newKeys = newModelKeys.union(newUnmanagedKeys)
        let deletedModels = oldModelKeys.subtracting(newKeys)
        let deletedUnmanagedModels = oldUnmanagedKeys.subtracting(newKeys)
        for key in deletedModels.sorted() + deletedUnmanagedModels.sorted() {
            let model = try fromState.model(key.app, key.name)
            // Gather related fields
            let relatedFields = model.fields.pairs.filter { $0.field.isRelation }.map { $0.name }.sorted(by: pythonLess)
            // Generate option removal first
            if !model.uniqueTogether.isEmpty {
                addOperation(key.app, AlterUniqueTogether(name: key.name, uniqueTogether: []))
            }
            for index in model.indexes {
                addOperation(key.app, RemoveIndex(modelName: key.name, name: index.name))
            }
            for constraint in model.constraints {
                addOperation(key.app, RemoveConstraint(modelName: key.name, name: constraint.name))
            }
            // Then remove each related field
            for name in relatedFields {
                addOperation(key.app, RemoveField(modelName: key.name, name: name))
            }
            // Finally, remove the model.
            addOperation(key.app, DeleteModel(name: model.name))
        }
    }
}
