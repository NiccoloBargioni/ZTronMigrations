extension Constraint {
    /// What registration checks about a constraint an operation carries: its SQL fragments, and for
    /// a foreign key that both sides name the same number of columns, because the fork's builder
    /// traps on a mismatch.
    func validate(model: String) throws {
        if let issue = issues.first {
            throw MigrationError.badMigration(issue)
        }
        try OperationFragments.validate(fragments, model: model)
        if let foreignKey, foreignKey.fields.count != foreignKey.toFields.count || foreignKey.fields.isEmpty {
            throw MigrationError.badMigration(
                "The foreign key constraint \(pythonRepr(name)) of model \(model) names " +
                    "\(foreignKey.fields.count) column(s) and references \(foreignKey.toFields.count); " +
                    "both sides need the same number, and at least one."
            )
        }
    }
}

// MARK: - AddConstraint

// Django: django.db.migrations.operations.models.AddConstraint
/// Adds a constraint to a model.
package struct AddConstraint: IndexOperation, Equatable {
    package var modelName: String
    package var constraint: Constraint

    package init(modelName: String, constraint: Constraint) {
        self.modelName = modelName
        self.constraint = constraint
    }

    package var category: OperationCategory? {
        .addition
    }

    package func validate() throws {
        try constraint.validate(model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addConstraint(appLabel, modelNameLower, constraint)
    }

    // Django: AddConstraint.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.addConstraint(model, constraint, in: to)
        }
    }

    // Django: AddConstraint.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.removeConstraint(model, constraint, in: to)
        }
    }

    package func describe() -> String {
        "Create constraint \(constraint.name) on model \(modelName)"
    }

    package var migrationNameFragment: String? {
        "\(modelNameLower)_\(constraint.name.lowercased())"
    }

    // Django: AddConstraint.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let remove = operation as? RemoveConstraint, modelNameLower == remove.modelNameLower,
           constraint.name == remove.name {
            return .replace([])
        }
        if let alter = operation as? AlterConstraint, modelNameLower == alter.modelNameLower,
           constraint.name == alter.name {
            return .replace([AddConstraint(modelName: modelName, constraint: alter.constraint)])
        }
        return elidableReduction(operation)
    }
}

// MARK: - RemoveConstraint

// Django: django.db.migrations.operations.models.RemoveConstraint
/// Removes a constraint from a model.
package struct RemoveConstraint: IndexOperation, Equatable {
    package var modelName: String
    package var name: String

    package init(modelName: String, name: String) {
        self.modelName = modelName
        self.name = name
    }

    package var category: OperationCategory? {
        .removal
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeConstraint(appLabel, modelNameLower, name)
    }

    // Django: RemoveConstraint.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            let constraint = try from.model(appLabel, modelName).constraint(named: name)
            try editor.removeConstraint(model, constraint, in: to)
        }
    }

    // Django: RemoveConstraint.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.addConstraint(model, try model.constraint(named: name), in: to)
        }
    }

    package func describe() -> String {
        "Remove constraint \(name) from model \(modelName)"
    }

    package var migrationNameFragment: String? {
        "remove_\(modelNameLower)_\(name.lowercased())"
    }
}

// MARK: - AlterConstraint

// Django: django.db.migrations.operations.models.AlterConstraint
/// Replaces a constraint in state without touching the database.
///
/// As in Django it is for changes to attributes that are not part of the schema. The built-in
/// constraints have none here, so the operation exists for hand-written migrations and for parity.
package struct AlterConstraint: IndexOperation, Equatable {
    package var modelName: String
    package var name: String
    package var constraint: Constraint

    package init(modelName: String, name: String, constraint: Constraint) {
        self.modelName = modelName
        self.name = name
        self.constraint = constraint
    }

    package var category: OperationCategory? {
        .alteration
    }

    package func validate() throws {
        try constraint.validate(model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.alterConstraint(appLabel, modelNameLower, name, constraint)
    }

    // Django: AlterConstraint.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {}

    // Django: AlterConstraint.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {}

    package func describe() -> String {
        "Alter constraint \(name) on \(modelName)"
    }

    package var migrationNameFragment: String? {
        "alter_\(modelNameLower)_\(constraint.name.lowercased())"
    }

    // Django: AlterConstraint.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let alter = operation as? AlterConstraint, modelNameLower == alter.modelNameLower, name == alter.name {
            return .replace([operation])
        }
        if let remove = operation as? RemoveConstraint, modelNameLower == remove.modelNameLower, name == remove.name {
            return .replace([operation])
        }
        return elidableReduction(operation)
    }
}
