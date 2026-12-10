// MARK: - FieldOperation

// Django: django.db.migrations.operations.fields.FieldOperation
/// What the four field operations share: the model and the field they are about, and the answers
/// to the optimizer's questions that follow from them.
package protocol FieldOperation: MigrationOperation {
    /// The name of the model, as the migration spells it.
    var modelName: String { get }

    /// The name of the field the operation is about. For a rename it is the old name, as in Django.
    var name: String { get }

    /// The field the operation carries; `nil` for a removal and for a rename.
    var carriedField: Field? { get }
}

extension FieldOperation {
    // Django: FieldOperation.model_name_lower
    package var modelNameLower: String {
        modelName.lowercased()
    }

    // Django: FieldOperation.name_lower
    package var nameLower: String {
        name.lowercased()
    }

    // Django: FieldOperation.is_same_model_operation
    package func isSameModelOperation(_ operation: any FieldOperation) -> Bool {
        modelNameLower == operation.modelNameLower
    }

    // Django: FieldOperation.is_same_field_operation
    package func isSameFieldOperation(_ operation: any FieldOperation) -> Bool {
        isSameModelOperation(operation) && nameLower == operation.nameLower
    }

    // Django: FieldOperation.references_model
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        let nameLower = name.lowercased()
        if nameLower == modelNameLower {
            return true
        }
        if let field = carriedField {
            return fieldReferences(ModelKey(appLabel, modelNameLower), field, ModelKey(appLabel, nameLower))
        }
        return false
    }

    // Django: FieldOperation.references_field
    package func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool {
        let otherModelNameLower = modelName.lowercased()
        // Check if this operation locally references the field.
        if otherModelNameLower == modelNameLower {
            if name == self.name {
                return true
            }
            if let field = carriedField, field.referencesLocally(name) {
                return true
            }
        }
        // Check if this operation remotely references the field.
        guard let field = carriedField else {
            return false
        }
        return fieldReferences(ModelKey(appLabel, modelNameLower), field, ModelKey(appLabel, otherModelNameLower), name)
    }

    // Django: FieldOperation.reduce
    /// The rule the field operations fall back to: an elidable neighbour gives way, and otherwise the
    /// optimizer may look past this operation unless the other one refers to its field.
    package func fieldReduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        let reduction = elidableReduction(operation)
        guard case .blocked = reduction else {
            return reduction
        }
        // A generated column reads columns of its model, and which fields those are cannot be told
        // here, so no operation on a field of that model changes places with it.
        if carriedField?.generated != nil, let other = operation as? any FieldOperation, isSameModelOperation(other) {
            return .blocked
        }
        return operation.referencesField(modelName, name, appLabel) ? .blocked : .optimizeThrough
    }
}

extension Model {
    // Django: `model._meta.get_field(name)` on a rendered model
    /// The field called `name` as the schema editor sees it, the implicit `id` and `_order` included.
    func editorField(named name: String) throws -> Field {
        guard let field = effectiveFields[name] else {
            throw MigrationError.invalid("\(self.name) has no field named '\(name)'")
        }
        return field
    }
}

extension Field {
    // Django: the `from_fields` and `_get_expr_references` tests of FieldOperation.references_field
    /// Whether the field refers to a field of its own model by name.
    ///
    /// A foreign key's `from_fields` is `["self"]` in Django, which the first test reproduces. The
    /// expression of a generated column is stored as SQL that names columns, so a generated column
    /// counts as referring to every field. The members of a composite primary key count as well,
    /// where Django looks at neither `field_names` nor anything else: "if in doubt, return True".
    func referencesLocally(_ name: String) -> Bool {
        if relation != nil, name == "self" {
            return true
        }
        if compositeFields?.contains(name) == true {
            return true
        }
        // The expression names columns, and `name` is a field: one that lives in a column of another
        // name (`column(_:)`) would not be found. Without the model there is no telling, so a
        // generated column counts as referring to every field of its model: "if in doubt, return True".
        return generated != nil
    }

    /// The SQL fragments the field carries: the expression of a generated column and its `DEFAULT`.
    var fragments: [SQLFragment] {
        [generated?.expression, dbDefault?.fragment].compactMap { $0 }
    }
}

/// The check registration runs on the SQL fragments an operation carries: one `?` per bound value,
/// and only as a placeholder. The fork traps on a placeholder with no value left. It reads a `?`
/// inside quotes, a string literal or a comment as text, but `SQLFragment.isValid` counts every `?`,
/// because the fork's trigger builder joins its pieces before it renders them, where a count per piece
/// that skipped quotes would be wrong.
enum OperationFragments {
    static func validate(_ fragments: [SQLFragment], model: String) throws {
        for fragment in fragments where !fragment.isValid {
            throw MigrationError.badMigration(
                "The SQL fragment \(pythonRepr(fragment.template)) of model \(model) must contain exactly one " +
                    "'?' per bound value, and only as a placeholder."
            )
        }
    }
}

// MARK: - AddField

// Django: django.db.migrations.operations.fields.AddField
/// Adds a field to a model.
package struct AddField: FieldOperation, Equatable {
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

    package var carriedField: Field? {
        field
    }

    package var category: OperationCategory? {
        .addition
    }

    package func validate() throws {
        if let issue = field.issues.first {
            throw MigrationError.badMigration(issue)
        }
        try OperationFragments.validate(field.fragments, model: modelName)
        try field.requireReferences(name, model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addField(appLabel, modelNameLower, name, field, preserveDefault: preserveDefault)
    }

    // Django: AddField.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let toModel = try to.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(toModel) else {
            return
        }
        let fromModel = try from.model(appLabel, modelName)
        var field = try toModel.editorField(named: name)
        if !preserveDefault {
            // The state has dropped the one-off default; the database still needs it to backfill.
            field.defaultValue = self.field.defaultValue
        }
        try editor.addField(fromModel, name, field, in: to)
    }

    // Django: AddField.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let fromModel = try from.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(fromModel) else {
            return
        }
        try editor.removeField(fromModel, name, in: from)
    }

    package func describe() -> String {
        "Add field \(name) to \(modelName)"
    }

    package var migrationNameFragment: String? {
        "\(modelNameLower)_\(nameLower)"
    }

    // Django: AddField.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let other = operation as? any FieldOperation, isSameFieldOperation(other) {
            if let alter = other as? AlterField {
                return .replace([AddField(modelName: modelName, name: alter.name, field: alter.field,
                                          preserveDefault: preserveDefault)])
            }
            if other is RemoveField {
                return .replace([])
            }
            if let rename = other as? RenameField {
                return .replace([AddField(modelName: modelName, name: rename.newName, field: field,
                                          preserveDefault: preserveDefault)])
            }
        }
        return fieldReduce(operation, appLabel)
    }
}

// MARK: - RemoveField

// Django: django.db.migrations.operations.fields.RemoveField
/// Removes a field from a model.
package struct RemoveField: FieldOperation, Equatable {
    package var modelName: String
    package var name: String

    package init(modelName: String, name: String) {
        self.modelName = modelName
        self.name = name
    }

    package var carriedField: Field? {
        nil
    }

    package var category: OperationCategory? {
        .removal
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeField(appLabel, modelNameLower, name)
    }

    // Django: RemoveField.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let fromModel = try from.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(fromModel) else {
            return
        }
        try editor.removeField(fromModel, name, in: from)
    }

    // Django: RemoveField.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        let toModel = try to.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(toModel) else {
            return
        }
        let fromModel = try from.model(appLabel, modelName)
        try editor.addField(fromModel, name, try toModel.editorField(named: name), in: to)
    }

    package func describe() -> String {
        "Remove field \(name) from \(modelName)"
    }

    package var migrationNameFragment: String? {
        "remove_\(modelNameLower)_\(nameLower)"
    }

    // Django: RemoveField.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let delete = operation as? DeleteModel, delete.name.lowercased() == modelNameLower {
            return .replace([operation])
        }
        return fieldReduce(operation, appLabel)
    }
}

// MARK: - AlterField

// Django: django.db.migrations.operations.fields.AlterField
/// Replaces a field's definition: its type, nullability, uniqueness and so on.
package struct AlterField: FieldOperation, Equatable {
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

    package var carriedField: Field? {
        field
    }

    package var category: OperationCategory? {
        .alteration
    }

    package func validate() throws {
        if let issue = field.issues.first {
            throw MigrationError.badMigration(issue)
        }
        try OperationFragments.validate(field.fragments, model: modelName)
        try field.requireReferences(name, model: modelName)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.alterField(appLabel, modelNameLower, name, field, preserveDefault: preserveDefault)
    }

    // Django: AlterField.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let toModel = try to.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(toModel) else {
            return
        }
        let fromModel = try from.model(appLabel, modelName)
        let fromField = try fromModel.editorField(named: name)
        var toField = try toModel.editorField(named: name)
        if !preserveDefault {
            // The state has dropped the one-off default; the database still needs it to backfill.
            toField.defaultValue = field.defaultValue
        }
        try editor.alterField(fromModel, name, from: fromField, to: toField, in: to, before: from)
    }

    // Django: AlterField.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try databaseForwards(appLabel, editor, from: from, to: to)
    }

    package func describe() -> String {
        "Alter field \(name) on \(modelName)"
    }

    package var migrationNameFragment: String? {
        "alter_\(modelNameLower)_\(nameLower)"
    }

    // Django: AlterField.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let other = operation as? any FieldOperation, isSameFieldOperation(other) {
            if other is AlterField || other is RemoveField {
                return .replace([operation])
            }
            if let rename = other as? RenameField, field.dbColumn == nil {
                return .replace([
                    operation,
                    AlterField(modelName: modelName, name: rename.newName, field: field,
                               preserveDefault: preserveDefault)
                ])
            }
        }
        return fieldReduce(operation, appLabel)
    }
}

// MARK: - RenameField

// Django: django.db.migrations.operations.fields.RenameField
/// Renames a field, and whatever refers to it.
package struct RenameField: FieldOperation, Equatable {
    package var modelName: String
    package var oldName: String
    package var newName: String

    package init(modelName: String, oldName: String, newName: String) {
        self.modelName = modelName
        self.oldName = oldName
        self.newName = newName
    }

    /// The old name: Django's `RenameField` hands it to `FieldOperation` as the field's name.
    package var name: String {
        oldName
    }

    package var carriedField: Field? {
        nil
    }

    // Django: RenameField.old_name_lower
    package var oldNameLower: String {
        oldName.lowercased()
    }

    // Django: RenameField.new_name_lower
    package var newNameLower: String {
        newName.lowercased()
    }

    package var category: OperationCategory? {
        .alteration
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.renameField(appLabel, modelNameLower, oldName, newName)
    }

    // Django: RenameField.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let toModel = try to.model(appLabel, modelName)
        guard editor.routing.allowMigrateModel(toModel) else {
            return
        }
        let fromModel = try from.model(appLabel, modelName)
        try editor.alterField(fromModel, oldName, from: try fromModel.editorField(named: oldName),
                              to: try toModel.editorField(named: newName), newName: newName, in: to, before: from)
    }

    // Django: RenameField.database_backwards
    /// The rename the other way round: the field called `newName` in `from` becomes the one called
    /// `oldName` in `to`.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try RenameField(modelName: modelName, oldName: newName, newName: oldName)
            .databaseForwards(appLabel, editor, from: from, to: to)
    }

    package func describe() -> String {
        "Rename field \(oldName) on \(modelName) to \(newName)"
    }

    package var migrationNameFragment: String? {
        "rename_\(oldNameLower)_\(modelNameLower)_\(newNameLower)"
    }

    // Django: RenameField.references_field
    package func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool {
        referencesModel(modelName, appLabel) &&
            (name.lowercased() == oldNameLower || name.lowercased() == newNameLower)
    }

    // Django: RenameField.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let rename = operation as? RenameField, isSameModelOperation(rename), newNameLower == rename.oldNameLower {
            return .replace([RenameField(modelName: modelName, oldName: oldName, newName: rename.newName)])
        }
        // Skip `FieldOperation.reduce` as we want to run `references_field` against the old and the
        // new name.
        let reduction = elidableReduction(operation)
        guard case .blocked = reduction else {
            return reduction
        }
        let referenced = operation.referencesField(modelName, oldName, appLabel) ||
            operation.referencesField(modelName, newName, appLabel)
        return referenced ? .blocked : .optimizeThrough
    }
}
