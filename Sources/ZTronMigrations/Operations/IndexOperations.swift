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

extension Index {
    // Django: django.db.models.indexes.Index.__init__, the checks that apply to SQLite
    /// The checks Django performs when an index is constructed.
    func validate() throws {
        if let issue = issues.first {
            throw MigrationError.badMigration(issue)
        }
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
            // Django shows `repr(index)`. An index that got this far without a name has fields and
            // nothing else, so that is all there is to show.
            throw MigrationError.badMigration(
                "Indexes passed to AddIndex operations require a name argument. " +
                    "<Index: fields=\(pythonRepr(index.fields))> doesn't have one."
            )
        }
        try OperationFragments.validate(index.expressions + (index.condition.map { [$0] } ?? []), model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addIndex(appLabel, modelNameLower, index)
    }

    // Django: AddIndex.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.addIndex(model, index)
        }
    }

    // Django: AddIndex.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let model = try from.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.removeIndex(model, index)
        }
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

    // Django: RemoveIndex.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let model = try from.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.removeIndex(model, try model.index(named: name))
        }
    }

    // Django: RemoveIndex.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let model = try to.model(appLabel, modelName)
        if editor.routing.allowMigrateModel(model) {
            try editor.addIndex(model, try model.index(named: name))
        }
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

    /// What the index to rename is found by.
    private enum Source {
        case name(String)
        case fields([String])
    }

    // Django: RenameIndex.__init__
    /// What the operation finds its index by. Exactly one of the old name and the old fields has to
    /// be given; Django's constructor refuses anything else with these messages.
    private func source() throws -> Source {
        switch (givenOldName, givenOldFields) {
        case (let oldName?, nil):
            return .name(oldName)
        case (nil, let oldFields?):
            return .fields(oldFields)
        case (nil, nil):
            throw MigrationError.badMigration(
                "RenameIndex requires one of old_name and old_fields arguments to be set."
            )
        default:
            throw MigrationError.badMigration("RenameIndex.old_name and old_fields are mutually exclusive.")
        }
    }

    // Django: RenameIndex.__init__
    package func validate() throws {
        _ = try source()
    }

    // Django: RenameIndex.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        switch try source() {
        case .fields(let oldFields):
            try state.addIndex(appLabel, modelNameLower, Index(name: newName, fields: oldFields))
            try state.removeModelOption(appLabel, modelNameLower, \.indexTogether, oldFields)
        case .name(let oldName):
            try state.renameIndex(appLabel, modelNameLower, oldName, newName)
        }
    }

    // Django: RenameIndex.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let source = try self.source()
        let model = try to.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(model) else {
            return
        }
        let fromModel = try from.model(appLabel, modelName)
        let oldIndex: Index
        switch source {
        case .fields(let oldFields):
            let columns = try oldFields.map { try fromModel.editorField(named: $0).column(named: $0) }
            let matching = try editor.constraintNames(fromModel, columns: columns, unique: false, index: true)
            guard let matchingName = matching.first, matching.count == 1 else {
                throw MigrationError.invalid(
                    "Found wrong number (\(matching.count)) of indexes for " +
                        "\(fromModel.tableName)(\(columns.joined(separator: ", ")))."
                )
            }
            oldIndex = Index(name: matchingName, fields: oldFields)
        case .name(let oldName):
            oldIndex = try fromModel.index(named: oldName)
        }
        // Don't alter when the index name is not changed.
        if oldIndex.name == newName {
            return
        }
        try editor.renameIndex(model, oldIndex, try model.index(named: newName))
    }

    // Django: RenameIndex.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        guard case .name(let oldName) = try source() else {
            // Backward operation with unnamed index is a no-op.
            return
        }
        try RenameIndex(modelName: modelName, newName: oldName, oldName: newName)
            .databaseForwards(appLabel, editor, from: from, to: to)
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
