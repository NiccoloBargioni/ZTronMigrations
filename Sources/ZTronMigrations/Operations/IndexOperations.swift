// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: django.db.migrations.operations.models.AddIndex
/// Adds an index to a model.
package struct AddIndex: MigrationOperation, Equatable {
    package var modelName: String
    package var index: Index

    package init(modelName: String, index: Index) {
        self.modelName = modelName
        self.index = index
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AddIndex")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AddIndex")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AddIndex")
    }

    package func describe() -> String {
        "AddIndex"
    }
}

// Django: django.db.migrations.operations.models.RemoveIndex
/// Removes an index from a model.
package struct RemoveIndex: MigrationOperation, Equatable {
    package var modelName: String
    package var name: String

    package init(modelName: String, name: String) {
        self.modelName = modelName
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RemoveIndex")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RemoveIndex")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RemoveIndex")
    }

    package func describe() -> String {
        "RemoveIndex"
    }
}

// Django: django.db.migrations.operations.models.RenameIndex
/// Renames an index, found by its name or by the fields it covers.
package struct RenameIndex: MigrationOperation, Equatable {
    package var modelName: String
    package var newName: String
    /// The current name; exclusive with `oldFields`.
    package var oldName: String?
    /// The fields of an unnamed `index_together` index; exclusive with `oldName`.
    package var oldFields: [String]?

    package init(modelName: String, newName: String, oldName: String? = nil, oldFields: [String]? = nil) {
        self.modelName = modelName
        self.newName = newName
        self.oldName = oldName
        self.oldFields = oldFields
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("RenameIndex")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RenameIndex")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RenameIndex")
    }

    package func describe() -> String {
        "RenameIndex"
    }
}
