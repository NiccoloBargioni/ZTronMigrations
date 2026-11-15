// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: django.db.migrations.operations.fields.AddField
/// Adds a field to a model.
package struct AddField: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String
    package var field: Field
    /// `false` when the field's default only backfills existing rows and is then dropped.
    package var preserveDefault: Bool

    package init(modelName: String, name: String, field: Field, preserveDefault: Bool = true) {
        self.modelName = modelName
        self.name = name
        self.field = field
        self.preserveDefault = preserveDefault
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AddField")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AddField")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AddField")
    }

    package func describe() -> String {
        "AddField"
    }
}

// Django: django.db.migrations.operations.fields.RemoveField
/// Removes a field from a model.
package struct RemoveField: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String

    package init(modelName: String, name: String) {
        self.modelName = modelName
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RemoveField")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RemoveField")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RemoveField")
    }

    package func describe() -> String {
        "RemoveField"
    }
}

// Django: django.db.migrations.operations.fields.AlterField
/// Replaces a field's definition: its type, nullability, uniqueness and so on.
package struct AlterField: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String
    package var field: Field
    /// `false` when the field's default only backfills existing rows and is then dropped.
    package var preserveDefault: Bool

    package init(modelName: String, name: String, field: Field, preserveDefault: Bool = true) {
        self.modelName = modelName
        self.name = name
        self.field = field
        self.preserveDefault = preserveDefault
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterField")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterField")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterField")
    }

    package func describe() -> String {
        "AlterField"
    }
}

// Django: django.db.migrations.operations.fields.RenameField
/// Renames a field, and whatever refers to it.
package struct RenameField: MigrationOperation, Equatable {
    package var modelName: String
    package var oldName: String
    package var newName: String

    package init(modelName: String, oldName: String, newName: String) {
        self.modelName = modelName
        self.oldName = oldName
        self.newName = newName
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RenameField")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RenameField")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RenameField")
    }

    package func describe() -> String {
        "RenameField"
    }
}
