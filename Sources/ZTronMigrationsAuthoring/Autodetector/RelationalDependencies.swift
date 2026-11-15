import ZTronMigrations

// Django: the `dependencies=` lists of the generators of
// django.db.migrations.autodetector.MigrationAutodetector
/// Django's derivation of what a generated operation depends on, read from the relations of the two
/// states. Off by default; `MigrationAuthor.inferringDependencies()` switches it on.
///
/// Django computes each list where it generates the operation. Here the provider is handed the
/// operation and tells the generator apart by what the states say about the operation's model: a
/// model the old state does not have is being created, one the new state does not have is being
/// deleted. The old state it is given has the renames of the run applied.
///
/// Two inputs differ from Django's. A foreign key constraint counts as a relation, like a foreign key
/// field. And the columns a generated column uses are found by scanning its SQL for the column names
/// of the same model, where Django reads the fields its expression object refers to and also makes
/// every relation field added in the run a dependency.
package struct RelationalDependencies: OperationDependencyProvider {
    /// Setting name to `"app.Model"`: which model fills each swappable slot.
    private let swappables: [String: String]

    /// - Parameter swappables: Setting name to `"app.Model"`, as given to `Migrator.swappable(_:_:)`.
    package init(swappables: [String: String] = [:]) {
        self.swappables = swappables
    }

    package func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                              to: ProjectState) -> [OperationDependency] {
        modelDependencies(operation, appLabel, from, to) ?? memberDependencies(operation, appLabel, from, to) ?? []
    }

    private func modelDependencies(_ operation: any MigrationOperation, _ app: String, _ from: ProjectState,
                                   _ to: ProjectState) -> [OperationDependency]? {
        switch operation {
        case let operation as CreateModel: createdModel(operation, app, from, to)
        case let operation as DeleteModel: deletedModel(ModelKey(app, operation.name), from)
        case let operation as RenameModel: renamedModel(ModelKey(app, operation.newName), to)
        case let operation as AlterOrderWithRespectTo: alteredOrder(operation, ModelKey(app, operation.name), from)
        case let operation as AlterUniqueTogether: alteredTogether(ModelKey(app, operation.name), from, to)
        default: nil
        }
    }

    private func memberDependencies(_ operation: any MigrationOperation, _ app: String, _ from: ProjectState,
                                    _ to: ProjectState) -> [OperationDependency]? {
        switch operation {
        case let operation as AddField: addedField(operation, ModelKey(app, operation.modelName), from, to)
        case let operation as RemoveField: removedField(operation.name, ModelKey(app, operation.modelName), from, to)
        case let operation as AlterField: alteredField(operation, ModelKey(app, operation.modelName), to)
        case let operation as AddIndex: spanningDependencies(ModelKey(app, operation.modelName), from, to)
        case let operation as AddConstraint: addedConstraint(operation, ModelKey(app, operation.modelName), from, to)
        case let operation as AlterConstraint: relationDependencies(ModelKey(app, operation.modelName), to)
        default: nil
        }
    }
}

// MARK: - Models

extension RelationalDependencies {
    // Django: the dependencies of CreateModel in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_created_models
    private func createdModel(_ operation: CreateModel, _ app: String, _ from: ProjectState,
                              _ to: ProjectState) -> [OperationDependency] {
        let model = operation.model
        let declared = to.models[ModelKey(app, model.name)] ?? model
        // Depend on the deletion of any possible proxy version of us
        var dependencies = [OperationDependency(app, model.name, nil, .remove)]
        // Depend on all bases
        for base in model.bases {
            let baseKey = resolveRelation(base, app: app, model: model.name)
            dependencies.append(OperationDependency(baseKey.app, baseKey.name, nil, .create))
            // Depend on the removal of base fields if the new model has a field with the same name.
            if let oldBase = from.models[baseKey], let newBase = to.models[baseKey] {
                let removedBaseFields = oldBase.fields.names
                    .filter { !newBase.fields.contains($0) && declared.fields.contains($0) }
                dependencies += removedBaseFields.sorted(by: pythonLess)
                    .map { OperationDependency(baseKey.app, baseKey.name, $0, .remove) }
            }
        }
        // Depend on the other end of the primary key if it's a relation
        if let primaryKeyRelation = model.fields.pairs.last(where: { $0.field.primaryKey && $0.field.isRelation })?.field.relation {
            let target = resolveRelation(primaryKeyRelation.to, app: app, model: model.name)
            dependencies.append(OperationDependency(target.app, target.name, nil, .create))
        }
        return dependencies
    }

    // Django: the dependencies of DeleteModel in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_deleted_models
    private func deletedModel(_ key: ModelKey, _ from: ProjectState) -> [OperationDependency] {
        var dependencies = [OperationDependency]()
        // We're referenced in another field's FK
        for (related, references) in from.relations[key].pairs {
            for name in references.fields.keys {
                dependencies.append(OperationDependency(related.app, related.name, name, .remove))
                dependencies.append(OperationDependency(related.app, related.name, name, .alter))
            }
            for name in references.constraints.keys {
                dependencies.append(OperationDependency(related.app, related.name, name, .removeIndexOrConstraint))
            }
        }
        // Our own related fields
        let relatedFields = (from.models[key]?.fields.pairs ?? []).filter { $0.field.isRelation }.map { $0.name }
        return dependencies + relatedFields.sorted(by: pythonLess).map { OperationDependency(key.app, key.name, $0, .remove) }
    }

    // Django: the dependencies of RenameModel in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_renamed_models
    private func renamedModel(_ key: ModelKey, _ to: ProjectState) -> [OperationDependency] {
        // The model's own relations, then the models that refer to it.
        relationDependencies(key, to) + to.relations[key].pairs.filter { !$0.value.isEmpty }
            .map { OperationDependency($0.key.app, $0.key.name, nil, .create) }
    }

    // Django: the dependencies of AlterOrderWithRespectTo in generate_created_models and in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_altered_order_with_respect_to
    private func alteredOrder(_ operation: AlterOrderWithRespectTo, _ key: ModelKey,
                              _ from: ProjectState) -> [OperationDependency] {
        // Make sure it comes second if we're adding (removal dependency is part of RemoveField)
        let field = operation.orderWithRespectTo.map { [OperationDependency(key.app, key.name, $0, .create)] } ?? []
        return existed(key, from) ? field : field + [OperationDependency(key.app, key.name, nil, .create)]
    }

    // Django: the dependencies of AlterUniqueTogether in generate_created_models and in
    // django.db.migrations.autodetector.MigrationAutodetector._get_altered_foo_together_operations
    private func alteredTogether(_ key: ModelKey, _ from: ProjectState, _ to: ProjectState) -> [OperationDependency] {
        guard let model = to.models[key] else {
            // The model is being deleted.
            return []
        }
        guard existed(key, from) else {
            return createdModelDependencies(key, to)
        }
        return model.uniqueTogether.joined().flatMap { name in
            model.field(named: name)?.relation.map { foreignKeyDependencies($0.to, key, to) } ?? []
        }
    }
}

// MARK: - Fields, indexes and constraints

extension RelationalDependencies {
    // Django: the dependencies of AddField in generate_created_models and in
    // django.db.migrations.autodetector.MigrationAutodetector._generate_added_field
    private func addedField(_ operation: AddField, _ key: ModelKey, _ from: ProjectState,
                            _ to: ProjectState) -> [OperationDependency] {
        let related = operation.field.relation.map { foreignKeyDependencies($0.to, key, to) } ?? []
        guard existed(key, from) else {
            // Depend on our own model being created
            return related + [OperationDependency(key.app, key.name, nil, .create)]
        }
        // Adding a field always depends at least on its removal.
        return [OperationDependency(key.app, key.name, operation.name, .remove)] + related
            + generatedFieldDependencies(operation, key, from, to)
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._get_dependencies_for_generated_field
    /// The fields added to the model in the same run whose column the expression of a generated
    /// column mentions.
    private func generatedFieldDependencies(_ operation: AddField, _ key: ModelKey, _ from: ProjectState,
                                            _ to: ProjectState) -> [OperationDependency] {
        let oldFields = from.models[key]?.fields ?? FieldList()
        let newlyAddedFields = (to.models[key]?.fields.pairs ?? [])
            .filter { !oldFields.contains($0.name) && $0.name != operation.name }
            .sorted { pythonLess($0.name, $1.name) }
        return newlyAddedFields
            .filter { operation.field.generatedExpressionMentions($0.field.column(named: $0.name)) }
            .map { OperationDependency(key.app, key.name, $0.name, .create) }
    }

    // Django: the dependencies of RemoveField in generate_deleted_models and in
    // django.db.migrations.autodetector.MigrationAutodetector._generate_removed_field
    private func removedField(_ name: String, _ key: ModelKey, _ from: ProjectState,
                              _ to: ProjectState) -> [OperationDependency] {
        let indexOrConstraint = OperationDependency(key.app, key.name, name, .removeIndexOrConstraint)
        guard to.models[key] != nil else {
            // The model is being deleted.
            return [indexOrConstraint]
        }
        // Include dependencies such as order_with_respect_to, constraints, and any generated fields
        // that may depend on this field. These are safely ignored if not present.
        return [
            OperationDependency(key.app, key.name, name, .removeOrderWithRespectTo),
            OperationDependency(key.app, key.name, name, .alterFooTogether),
            indexOrConstraint
        ] + generatedFieldDependencies(removing: name, key, from)
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._get_generated_field_dependencies_for_removed_field
    /// The generated columns of the old model whose expression mentions the column of a removed field.
    private func generatedFieldDependencies(removing name: String, _ key: ModelKey,
                                            _ from: ProjectState) -> [OperationDependency] {
        guard let model = from.models[key], let column = model.fields[name]?.column(named: name) else {
            return []
        }
        return model.fields.pairs.filter { $0.name != name && $0.field.generatedExpressionMentions(column) }
            .map { OperationDependency(key.app, key.name, $0.name, .remove) }
    }

    // Django: the dependencies of AlterField in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_altered_fields
    private func alteredField(_ operation: AlterField, _ key: ModelKey, _ to: ProjectState) -> [OperationDependency] {
        // The AlterField in front of a RenameField names the old field; Django gives it no dependency.
        guard to.models[key]?.fields.contains(operation.name) == true, let relation = operation.field.relation else {
            return []
        }
        return foreignKeyDependencies(relation.to, key, to)
    }

    // Django: the dependencies of AddConstraint in generate_created_models and in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_added_constraints
    /// A foreign key constraint of a model that is being created also waits for the model it points at.
    private func addedConstraint(_ operation: AddConstraint, _ key: ModelKey, _ from: ProjectState,
                                 _ to: ProjectState) -> [OperationDependency] {
        let target = operation.constraint.foreignKey.map { foreignKeyDependencies($0.to, key, to) } ?? []
        return existed(key, from) ? relationDependencies(key, to) : createdModelDependencies(key, to) + target
    }

    // Django: the dependencies of AddIndex and AddConstraint in generate_created_models, generate_added_indexes and
    // generate_added_constraints
    private func spanningDependencies(_ key: ModelKey, _ from: ProjectState, _ to: ProjectState) -> [OperationDependency] {
        existed(key, from) ? relationDependencies(key, to) : createdModelDependencies(key, to)
    }
}

// MARK: - Shared

extension RelationalDependencies {
    /// Whether the autodetector takes a model for one that is already there: a model of the old state
    /// whose app has migrations.
    private func existed(_ key: ModelKey, _ from: ProjectState) -> Bool {
        from.models[key] != nil && !from.realApps.contains(key.app)
    }

    // Django: `related_dependencies` in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_created_models
    /// What an index, a constraint or `unique_together` of a model that is being created waits for:
    /// the foreign keys that are added after the model, and the model.
    private func createdModelDependencies(_ key: ModelKey, _ to: ProjectState) -> [OperationDependency] {
        let relatedFields = (to.models[key]?.fields.pairs ?? []).filter { $0.field.isRelation && !$0.field.primaryKey }
        return relatedFields.map { $0.name }.sorted(by: pythonLess).map { OperationDependency(key.app, key.name, $0, .create) }
            + [OperationDependency(key.app, key.name, nil, .create)]
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._get_dependencies_for_model
    /// Returns foreign key dependencies of the given model: of its fields, then of its constraints.
    private func relationDependencies(_ key: ModelKey, _ to: ProjectState) -> [OperationDependency] {
        guard let model = to.models[key] else {
            return []
        }
        let targets = model.fields.pairs.compactMap { $0.field.relation?.to } + model.constraints.compactMap { $0.foreignKey?.to }
        return targets.flatMap { foreignKeyDependencies($0, key, to) }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._get_dependencies_for_foreign_key
    private func foreignKeyDependencies(_ target: String, _ model: ModelKey, _ to: ProjectState) -> [OperationDependency] {
        let key = resolveRelation(target, app: model.app, model: model.name)
        // Account for FKs to swappable models
        if let setting = swappableSetting(key, to) {
            return [.swappable(setting)]
        }
        return [OperationDependency(key.app, key.name, nil, .create)]
    }

    // Django: django.apps.registry.Apps.get_swappable_settings_name
    /// The setting through which a model is reached: one that names it, or the one it declares.
    private func swappableSetting(_ target: ModelKey, _ to: ProjectState) -> String? {
        let naming = swappables.keys.sorted(by: pythonLess).first { setting in
            swappables[setting].map { resolveRelation($0, app: "", model: "") == target } ?? false
        }
        return naming ?? to.renderedModel(target)?.swappable
    }
}
