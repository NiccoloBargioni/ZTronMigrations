// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: django.db.migrations.operations.models.AddConstraint
/// Adds a constraint to a model.
package struct AddConstraint: MigrationOperation, Equatable {
    package var modelName: String
    package var constraint: Constraint

    package init(modelName: String, constraint: Constraint) {
        self.modelName = modelName
        self.constraint = constraint
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AddConstraint")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AddConstraint")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AddConstraint")
    }

    package func describe() -> String {
        "AddConstraint"
    }
}

// Django: django.db.migrations.operations.models.RemoveConstraint
/// Removes a constraint from a model.
package struct RemoveConstraint: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String

    package init(modelName: String, name: String) {
        self.modelName = modelName
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RemoveConstraint")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RemoveConstraint")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RemoveConstraint")
    }

    package func describe() -> String {
        "RemoveConstraint"
    }
}

// Django: django.db.migrations.operations.models.AlterConstraint
/// Replaces a constraint in state without touching the database.
package struct AlterConstraint: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String
    package var constraint: Constraint

    package init(modelName: String, name: String, constraint: Constraint) {
        self.modelName = modelName
        self.name = name
        self.constraint = constraint
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterConstraint")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterConstraint")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterConstraint")
    }

    package func describe() -> String {
        "AlterConstraint"
    }
}
