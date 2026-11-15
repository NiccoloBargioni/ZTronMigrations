// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: django.db.migrations.operations.models.CreateModel
/// Creates a model's table.
package struct CreateModel: MigrationOperation, Equatable {
    /// The model: its name, fields, options and bases. Its app label is set when the operation runs.
    package var model: Model

    package init(model: Model) {
        self.model = model
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("CreateModel")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("CreateModel")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("CreateModel")
    }

    package func describe() -> String {
        "CreateModel"
    }
}

// Django: django.db.migrations.operations.models.DeleteModel
/// Drops a model's table.
package struct DeleteModel: MigrationOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("DeleteModel")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("DeleteModel")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("DeleteModel")
    }

    package func describe() -> String {
        "DeleteModel"
    }
}

// Django: django.db.migrations.operations.models.RenameModel
/// Renames a model, its table, and whatever refers to it.
package struct RenameModel: MigrationOperation, Equatable {
    package var oldName: String
    package var newName: String

    package init(oldName: String, newName: String) {
        self.oldName = oldName
        self.newName = newName
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RenameModel")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RenameModel")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RenameModel")
    }

    package func describe() -> String {
        "RenameModel"
    }
}
