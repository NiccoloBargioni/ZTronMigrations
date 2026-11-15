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
        throw pendingOperation("CreateModel")
    }

    // Django: django.db.migrations.operations.models.CreateModel.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("CreateModel")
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
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeModel(appLabel, nameLower)
    }

    // Django: django.db.migrations.operations.models.DeleteModel.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("DeleteModel")
    }

    // Django: django.db.migrations.operations.models.DeleteModel.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("DeleteModel")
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
        throw pendingOperation("RenameModel")
    }

    // Django: django.db.migrations.operations.models.RenameModel.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RenameModel")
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
            return .replace([RenameModel(oldName: oldName, newName: rename.newName)])
        }
        // Skip `ModelOperation.reduce` as we want to run `references_model` against the new name.
        if case .replace(let operations) = elidableReduction(operation) {
            return .replace(operations)
        }
        return operation.referencesModel(newName, appLabel) ? .blocked : .optimizeThrough
    }
}
