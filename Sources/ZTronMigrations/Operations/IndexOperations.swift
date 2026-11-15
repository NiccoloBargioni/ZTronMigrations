// MARK: - IndexOperation

// Django: django.db.migrations.operations.models.IndexOperation
/// What the index and constraint operations share.
///
/// As in Django they keep the base class's answers to the optimizer: they may reference any model
/// and any field, so nothing is moved across them, and they reduce only by the rules each one
/// states. That conservative answer also covers what a foreign key constraint, a check condition
/// or an index expression refers to.
package protocol IndexOperation: MigrationOperation {
    /// The name of the model, as the migration spells it.
    var modelName: String { get }
}

extension IndexOperation {
    // Django: IndexOperation.model_name_lower
    package var modelNameLower: String {
        modelName.lowercased()
    }
}

private extension Index {
    // Django: django.db.models.indexes.Index.__repr__
    /// The index as Django's messages show it: `<Index: fields=['pink']>`.
    var pythonDescription: String {
        var description = "<Index:"
        if !fields.isEmpty {
            description += " fields=\(pythonRepr(fields))"
        }
        if !expressions.isEmpty {
            description += " expressions=(\(expressions.map(\.sql).joined(separator: ", ")))"
        }
        if !name.isEmpty {
            description += " name=\(pythonRepr(name))"
        }
        if let condition {
            description += " condition=\(condition.sql)"
        }
        return description + ">"
    }

    // Django: django.db.models.indexes.Index.__init__, the checks that apply to SQLite
    /// The checks Django performs when an index is constructed.
    func validate() throws {
        if condition != nil, name.isEmpty {
            throw MigrationError.badMigration("An index must be named to use condition.")
        }
        if expressions.isEmpty, fields.isEmpty {
            throw MigrationError.badMigration("At least one field or expression is required to define an index.")
        }
        if !expressions.isEmpty, !fields.isEmpty {
            throw MigrationError.badMigration("Index.fields and expressions are mutually exclusive.")
        }
        if !expressions.isEmpty, name.isEmpty {
            throw MigrationError.badMigration("An index must be named to use expressions.")
        }
    }
}

/// `str(tuple)` in Python, the form Django shows the fields of an unnamed index in.
private func pythonTuple(_ items: [String]) -> String {
    "(" + items.map { pythonRepr($0) }.joined(separator: ", ") + (items.count == 1 ? "," : "") + ")"
}

// MARK: - AddIndex

// Django: django.db.migrations.operations.models.AddIndex
/// Adds an index to a model.
package struct AddIndex: IndexOperation, Equatable {
    package var modelName: String
    package var index: Index

    package init(modelName: String, index: Index) {
        self.modelName = modelName
        self.index = index
    }

    package var category: OperationCategory? {
        .addition
    }

    // Django: AddIndex.__init__
    package func validate() throws {
        try index.validate()
        if index.name.isEmpty {
            throw MigrationError.badMigration(
                "Indexes passed to AddIndex operations require a name argument. " +
                    "\(index.pythonDescription) doesn't have one."
            )
        }
        try OperationFragments.validate(index.expressions + (index.condition.map { [$0] } ?? []), model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addIndex(appLabel, modelNameLower, index)
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AddIndex")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AddIndex")
    }

    // Django: AddIndex.describe
    package func describe() -> String {
        if !index.expressions.isEmpty {
            let expressions = index.expressions.map(\.sql).joined(separator: ", ")
            return "Create index \(index.name) on \(expressions) on model \(modelName)"
        }
        return "Create index \(index.name) on field(s) \(index.fields.joined(separator: ", ")) of model \(modelName)"
    }

    package var migrationNameFragment: String? {
        "\(modelNameLower)_\(index.name.lowercased())"
    }

    // Django: AddIndex.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let remove = operation as? RemoveIndex, index.name == remove.name {
            return .replace([])
        }
        if let rename = operation as? RenameIndex, index.name == rename.oldName {
            var renamed = index
            renamed.name = rename.newName
            return .replace([AddIndex(modelName: modelName, index: renamed)])
        }
        return elidableReduction(operation)
    }
}

// MARK: - RemoveIndex

// Django: django.db.migrations.operations.models.RemoveIndex
/// Removes an index from a model.
package struct RemoveIndex: IndexOperation, Equatable {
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
        try state.removeIndex(appLabel, modelNameLower, name)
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
        "Remove index \(name) from \(modelName)"
    }

    package var migrationNameFragment: String? {
        "remove_\(modelNameLower)_\(name.lowercased())"
    }
}

// MARK: - RenameIndex

// Django: django.db.migrations.operations.models.RenameIndex
/// Renames an index, found by its name or by the fields it covers.
package struct RenameIndex: IndexOperation, Equatable {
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

    /// The old name when the operation has one. Python: `if self.old_name`.
    private var givenOldName: String? {
        oldName.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The old fields when the operation has some. Python: `if self.old_fields`.
    private var givenOldFields: [String]? {
        oldFields.flatMap { $0.isEmpty ? nil : $0 }
    }

    // Django: RenameIndex.new_name_lower
    package var newNameLower: String {
        newName.lowercased()
    }

    package var category: OperationCategory? {
        .alteration
    }

    // Django: RenameIndex.__init__
    package func validate() throws {
        if givenOldName == nil, givenOldFields == nil {
            throw MigrationError.badMigration(
                "RenameIndex requires one of old_name and old_fields arguments to be set."
            )
        }
        if givenOldName != nil, givenOldFields != nil {
            throw MigrationError.badMigration("RenameIndex.old_name and old_fields are mutually exclusive.")
        }
    }

    // Django: RenameIndex.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try validate()
        if let oldFields = givenOldFields {
            try state.addIndex(appLabel, modelNameLower, Index(name: newName, fields: oldFields))
            try state.removeModelOption(appLabel, modelNameLower, \.indexTogether, oldFields)
        } else if let oldName = givenOldName {
            try state.renameIndex(appLabel, modelNameLower, oldName, newName)
        }
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("RenameIndex")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("RenameIndex")
    }

    // Django: RenameIndex.describe
    package func describe() -> String {
        if let oldName = givenOldName {
            return "Rename index \(oldName) on \(modelName) to \(newName)"
        }
        return "Rename unnamed index for \(pythonTuple(oldFields ?? [])) on \(modelName) to \(newName)"
    }

    // Django: RenameIndex.migration_name_fragment
    package var migrationNameFragment: String? {
        if let oldName = givenOldName {
            return "rename_\(oldName.lowercased())_\(newNameLower)"
        }
        return "rename_\(modelNameLower)_\((oldFields ?? []).joined(separator: "_"))_\(newNameLower)"
    }

    // Django: RenameIndex.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let rename = operation as? RenameIndex, modelNameLower == rename.modelNameLower,
           let otherOldName = rename.givenOldName, newNameLower == otherOldName.lowercased() {
            return .replace([RenameIndex(modelName: modelName, newName: rename.newName, oldName: oldName,
                                         oldFields: oldFields)])
        }
        return elidableReduction(operation)
    }
}
