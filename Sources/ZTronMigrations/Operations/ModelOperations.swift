// Django: django.db.migrations.operations.models.ModelOperation
/// An operation on one model.
package protocol ModelOperation: MigrationOperation {
    /// The name of the model the operation is about. For a rename it is the old name.
    var name: String { get }

    // Django: django.db.migrations.operations.models.ModelOperation.can_reduce_through
    /// Whether the optimizer may look past `operation` when it tries to merge this operation with a
    /// later one.
    func canReduceThrough(_ operation: any MigrationOperation, _ appLabel: String) -> Bool
}

extension ModelOperation {
    // Django: django.db.migrations.operations.models.ModelOperation.name_lower
    /// The model's name in lower case, which is how models are compared.
    package var nameLower: String {
        name.lowercased()
    }

    // Django: django.db.migrations.operations.models.ModelOperation.references_model
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        name.lowercased() == nameLower
    }

    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        modelReduction(operation, appLabel)
    }

    package func canReduceThrough(_ operation: any MigrationOperation, _ appLabel: String) -> Bool {
        !operation.referencesModel(name, appLabel)
    }

    // Django: django.db.migrations.operations.models.ModelOperation.reduce
    /// The rule a model operation falls back to: give way to an elidable neighbour, and otherwise let
    /// the optimizer through when `operation` has nothing to do with this model.
    package func modelReduction(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if case .replace(let operations) = elidableReduction(operation) {
            return .replace(operations)
        }
        return canReduceThrough(operation, appLabel) ? .optimizeThrough : .blocked
    }
}

// Django: django.db.migrations.operations.models.CreateModel
/// Creates a model's table.
package struct CreateModel: ModelOperation, Equatable {
    /// The model: its name, fields, options and bases. Its app label is set when the operation runs.
    package var model: Model

    package init(model: Model) {
        self.model = model
    }

    package var name: String {
        model.name
    }

    package var category: OperationCategory? {
        .addition
    }

    // Django: django.db.migrations.operations.models.CreateModel.__init__
    /// Reports duplicate fields and bases, and whatever else is wrong with the model's declaration.
    package func validate() throws {
        try model.validate()
    }

    // Django: django.db.migrations.operations.models.CreateModel.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        state.addModel(model.with { $0.appLabel = appLabel })
    }

    // Django: django.db.migrations.operations.models.CreateModel.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try to.model(appLabel, name)
        guard editor.routing.allowMigrateModel(model) else {
            return
        }
        try editor.createModel(model, in: to)
        // While the `index_together` option has been deprecated some historical migrations might
        // still have references to them, and the schema editor leaves these indexes to the operation.
        if !model.indexTogether.isEmpty {
            try editor.alterIndexTogether(model, [], model.indexTogether)
        }
    }

    // Django: django.db.migrations.operations.models.CreateModel.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let model = try from.model(appLabel, name)
        if editor.routing.allowMigrateModel(model) {
            try editor.deleteModel(model)
        }
    }

    // Django: django.db.migrations.operations.models.CreateModel.describe
    package func describe() -> String {
        "Create model \(name)"
    }

    // Django: django.db.migrations.operations.models.CreateModel.migration_name_fragment
    package var migrationNameFragment: String? {
        nameLower
    }

    // Django: django.db.migrations.operations.models.CreateModel.references_model
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        let reference = ModelKey(appLabel, name)
        if reference.name == nameLower {
            return true
        }
        // Check we didn't inherit from the model.
        if model.bases.contains(where: { resolveRelation($0, app: appLabel, model: self.name) == reference }) {
            return true
        }
        // Check we have no foreign keys with it, as fields or as constraints.
        return model.references(reference, app: appLabel)
    }
}

// Django: django.db.migrations.operations.models.DeleteModel
/// Drops a model's table.
package struct DeleteModel: ModelOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package var category: OperationCategory? {
        .removal
    }

    // Django: django.db.migrations.operations.models.DeleteModel.state_forwards
    /// The triggers on the model leave the state with it, as SQLite drops them with the table.
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        let key = ModelKey(appLabel, nameLower)
        state.triggers.removeAll { resolveRelation($0.model, app: $0.app, model: $0.model) == key }
        try state.removeModel(appLabel, nameLower)
    }

    // Django: django.db.migrations.operations.models.DeleteModel.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try from.model(appLabel, name)
        if editor.routing.allowMigrateModel(model) {
            try editor.deleteModel(model)
        }
    }

    // Django: django.db.migrations.operations.models.DeleteModel.database_backwards
    /// Creates the table again the way `CreateModel` does, so the `index_together` indexes come back
    /// with it. Django creates the table alone and loses them.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try CreateModel(model: to.model(appLabel, name)).databaseForwards(appLabel, editor, from: from, to: to)
        // SQLite dropped the table's triggers with it; they come back from the statements the state has.
        for trigger in to.triggers(on: ModelKey(appLabel, name)) {
            try trigger.create(editor, in: to)
        }
    }

    // Django: django.db.migrations.operations.models.DeleteModel.references_model
    /// Always `true`: the deleted model could be referencing the given model through its fields.
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        true
    }

    // Django: django.db.migrations.operations.models.DeleteModel.describe
    package func describe() -> String {
        "Delete model \(name)"
    }

    // Django: django.db.migrations.operations.models.DeleteModel.migration_name_fragment
    package var migrationNameFragment: String? {
        "delete_\(nameLower)"
    }
}

// Django: django.db.migrations.operations.models.RenameModel
/// Renames a model, its table, and whatever refers to it.
package struct RenameModel: ModelOperation, Equatable {
    package var oldName: String
    package var newName: String

    package init(oldName: String, newName: String) {
        self.oldName = oldName
        self.newName = newName
    }

    package var name: String {
        oldName
    }

    package var oldNameLower: String {
        oldName.lowercased()
    }

    package var newNameLower: String {
        newName.lowercased()
    }

    package var category: OperationCategory? {
        .alteration
    }

    // Django: django.db.migrations.operations.models.RenameModel.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.renameModel(appLabel, oldName, newName)
    }

    // Django: django.db.migrations.operations.models.RenameModel.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let newModel = try to.model(appLabel, newName)
        guard editor.routing.allowMigrateModel(newModel) else {
            return
        }
        let oldModel = try from.model(appLabel, oldName)
        // Move the main table.
        try editor.alterDbTable(newModel, oldModel.tableName, newModel.tableName)
        // Alter the fields pointing to us. Nothing points anywhere else when the table kept its name,
        // which is when Django's schema editor finds no field to alter.
        guard oldModel.tableName != newModel.tableName else {
            return
        }
        for (referrer, references) in from.relations[oldModel.key].pairs where !references.isEmpty {
            // A model that refers to itself has the new name by now.
            let relatedKey = referrer == oldModel.key ? newModel.key : referrer
            let model = try to.model(relatedKey.app, relatedKey.name)
            // On SQLite, altering a foreign key is building its table anew. The table is built once,
            // from the model of the new state, whatever the number of fields and foreign key
            // constraints that point to us: that keeps the columns in their order, as Django does by
            // altering each field into the very field the new model holds. The table of a model that
            // is not migrated here is not ours to build.
            if editor.routing.allowMigrateModel(model) {
                try editor.remakeTable(model, in: to)
            }
        }
    }

    // Django: django.db.migrations.operations.models.RenameModel.database_backwards
    /// The same rename with the names swapped, where Django swaps them in place and back.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try RenameModel(oldName: newName, newName: oldName).databaseForwards(appLabel, editor, from: from, to: to)
    }

    // Django: django.db.migrations.operations.models.RenameModel.references_model
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        name.lowercased() == oldNameLower || name.lowercased() == newNameLower
    }

    // Django: django.db.migrations.operations.models.RenameModel.describe
    package func describe() -> String {
        "Rename model \(oldName) to \(newName)"
    }

    // Django: django.db.migrations.operations.models.RenameModel.migration_name_fragment
    package var migrationNameFragment: String? {
        "rename_\(oldNameLower)_\(newNameLower)"
    }

    // Django: django.db.migrations.operations.models.RenameModel.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let rename = operation as? RenameModel, newNameLower == rename.oldNameLower {
            // A rename and the rename back are nothing at all. Django merges them into a rename of
            // the model to its own name, for which its `ProjectState.rename_model` deletes the model.
            return .replace(oldNameLower == rename.newNameLower ? [] : [RenameModel(oldName: oldName, newName: rename.newName)])
        }
        // Skip `ModelOperation.reduce` as we want to run `references_model` against the new name.
        if case .replace(let operations) = elidableReduction(operation) {
            return .replace(operations)
        }
        return operation.referencesModel(newName, appLabel) ? .blocked : .optimizeThrough
    }
}
