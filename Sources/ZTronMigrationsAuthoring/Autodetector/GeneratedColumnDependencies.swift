import ZTronMigrations

// Django: django.db.migrations.autodetector.MigrationAutodetector._get_dependencies_for_generated_field and
// _get_generated_field_dependencies_for_removed_field
/// The order a generated column forces on the columns of its own table: it is added after the
/// columns its expression uses, and removed before them.
///
/// A declaration cannot state this, because declarations are about models, so the autodetector
/// always derives it, from the SQL of the expression. With `inferringDependencies()` it is
/// `RelationalDependencies` that gives these answers, in the place Django's lists have them.
package struct GeneratedColumnDependencies: OperationDependencyProvider {
    package init() {}

    package func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                              to: ProjectState) -> [OperationDependency] {
        switch operation {
        case let operation as AddField:
            let key = ModelKey(appLabel, operation.modelName)
            // The fields of a model that is being created are part of its `CreateModel`.
            return from.models[key] == nil ? [] : Self.added(operation, key, from, to)
        case let operation as RemoveField:
            let key = ModelKey(appLabel, operation.modelName)
            return to.models[key] == nil ? [] : Self.removed(operation.name, key, from)
        default:
            return []
        }
    }

    /// The fields added to the model in the same run whose column the expression of a generated
    /// column mentions.
    static func added(_ operation: AddField, _ key: ModelKey, _ from: ProjectState,
                      _ to: ProjectState) -> [OperationDependency] {
        let oldFields = from.models[key]?.fields ?? FieldList()
        let newlyAddedFields = (to.models[key]?.fields.pairs ?? [])
            .filter { !oldFields.contains($0.name) && $0.name != operation.name }
            .sorted { pythonLess($0.name, $1.name) }
        return newlyAddedFields
            .filter { operation.field.generatedExpressionMentions($0.field.column(named: $0.name)) }
            .map { OperationDependency(key.app, key.name, $0.name, .create) }
    }

    /// The generated columns of the old model whose expression mentions the column of a removed field.
    static func removed(_ name: String, _ key: ModelKey, _ from: ProjectState) -> [OperationDependency] {
        guard let model = from.models[key], let column = model.fields[name]?.column(named: name) else {
            return []
        }
        return model.fields.pairs.filter { $0.name != name && $0.field.generatedExpressionMentions(column) }
            .map { OperationDependency(key.app, key.name, $0.name, .remove) }
    }
}

// Django: the first dependencies of DeleteModel in
// django.db.migrations.autodetector.MigrationAutodetector.generate_deleted_models
/// The order a deleted model forces on the foreign keys that point at it: they are removed, or
/// altered to point elsewhere, before the model is deleted.
///
/// The other order applies as well, which is why the rehearsal lets it through, but it cannot be
/// unapplied: undoing the `RemoveField` first adds a foreign key to a model that is not back yet.
/// Like the order of a generated column this is always derived, from the relations of the old state.
package struct DeletedModelDependencies: OperationDependencyProvider {
    package init() {}

    package func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                              to: ProjectState) -> [OperationDependency] {
        guard let operation = operation as? DeleteModel else {
            return []
        }
        var dependencies = [OperationDependency]()
        // We're referenced in another field's FK
        for (related, references) in from.relations[ModelKey(appLabel, operation.name)].pairs {
            for name in references.fields.keys {
                dependencies.append(OperationDependency(related.app, related.name, name, .remove))
                dependencies.append(OperationDependency(related.app, related.name, name, .alter))
            }
            for name in references.constraints.keys {
                dependencies.append(OperationDependency(related.app, related.name, name, .removeIndexOrConstraint))
            }
        }
        return dependencies
    }
}
