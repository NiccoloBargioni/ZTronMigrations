// Django: django.db.migrations.operations.models.ModelOptionOperation
/// An operation that changes one option of a model.
package protocol ModelOptionOperation: ModelOperation {}

extension ModelOptionOperation {
    package var category: OperationCategory? {
        .alteration
    }

    // Django: django.db.migrations.operations.models.ModelOptionOperation.reduce
    /// An option operation gives way to a later one of its own kind on the same model, and to the
    /// deletion of the model.
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if (operation as? Self)?.nameLower == nameLower || (operation as? DeleteModel)?.nameLower == nameLower {
            return .replace([operation])
        }
        return modelReduction(operation, appLabel)
    }
}

// Django: django.db.migrations.operations.models.AlterTogetherOptionOperation
/// An operation that replaces `unique_together` or `index_together`.
package protocol AlterTogetherOptionOperation: ModelOptionOperation {
    /// Django's name of the option, for descriptions.
    static var optionName: String { get }

    /// Where the option is kept on a model.
    static var option: WritableKeyPath<Model, [[String]]> { get }

    /// The sets of fields as the operation was given them.
    var sets: [[String]] { get }

    /// Has the schema editor replace the indexes behind the option. Django finds the editor's method
    /// by the option's name: `getattr(schema_editor, "alter_%s" % self.option_name)`.
    func alterTogether(_ editor: SchemaEditor, _ model: Model, from old: [[String]], to new: [[String]]) throws
}

extension AlterTogetherOptionOperation {
    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.__init__, which keeps
    // `set(normalize_together(option_value))`
    /// The sets of fields without duplicates, in the order they were first given.
    package var optionValue: [[String]] {
        sets.reduce(into: [[String]]()) { unique, fields in
            if !unique.contains(fields) {
                unique.append(fields)
            }
        }
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        let value = optionValue
        try state.alterModel(appLabel, nameLower) { $0[keyPath: Self.option] = value }
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.references_field
    package func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool {
        referencesModel(modelName, appLabel) && (optionValue.isEmpty || optionValue.contains { $0.contains(name) })
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.describe
    package func describe() -> String {
        "Alter \(Self.optionName) for \(name) (\(optionValue.count) constraint(s))"
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.migration_name_fragment
    package var migrationNameFragment: String? {
        "alter_\(nameLower)_\(Self.optionName)"
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.can_reduce_through
    /// The two together operations do not touch each other's option, so each lets the optimizer past
    /// the other.
    package func canReduceThrough(_ operation: any MigrationOperation, _ appLabel: String) -> Bool {
        !operation.referencesModel(name, appLabel) ||
            (operation is any AlterTogetherOptionOperation && !(operation is Self))
    }

    /// Value equality: the same model and the same sets, in any order.
    package func hasSameValue(as other: Self) -> Bool {
        name == other.name && Set(sets) == Set(other.sets)
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let newModel = try to.model(appLabel, name)
        if editor.routing.allowMigrateModel(newModel) {
            let oldModel = try from.model(appLabel, name)
            try alterTogether(editor, newModel, from: oldModel[keyPath: Self.option], to: newModel[keyPath: Self.option])
        }
    }

    // Django: django.db.migrations.operations.models.AlterTogetherOptionOperation.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try databaseForwards(appLabel, editor, from: from, to: to)
    }
}

// Django: django.db.migrations.operations.models.AlterModelTable
/// Renames a model's table.
package struct AlterModelTable: ModelOptionOperation, Equatable {
    package var name: String
    /// The new table name; `nil` goes back to `<app>_<model>`.
    package var table: String?

    package init(name: String, table: String?) {
        self.name = name
        self.table = table
    }

    // Django: django.db.migrations.operations.models.AlterModelTable.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        if let model = state.models[ModelKey(appLabel, nameLower)] {
            // The triggers and views follow the table, as SQLite makes the stored ones do.
            state.renameTableInSchemaObjects(model.tableName, to: model.with { $0.dbTable = table }.tableName)
        }
        try state.alterModel(appLabel, nameLower) { $0.dbTable = table }
    }

    // Django: django.db.migrations.operations.models.AlterModelTable.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let newModel = try to.model(appLabel, name)
        if editor.routing.allowMigrateModel(newModel) {
            let oldModel = try from.model(appLabel, name)
            try editor.alterDbTable(newModel, oldModel.tableName, newModel.tableName)
        }
    }

    // Django: django.db.migrations.operations.models.AlterModelTable.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try databaseForwards(appLabel, editor, from: from, to: to)
    }

    // Django: django.db.migrations.operations.models.AlterModelTable.describe
    package func describe() -> String {
        "Rename table for \(name) to \(table ?? "(default)")"
    }

    // Django: django.db.migrations.operations.models.AlterModelTable.migration_name_fragment
    package var migrationNameFragment: String? {
        "alter_\(nameLower)_table"
    }
}

// Django: django.db.migrations.operations.models.AlterModelTableComment
/// Changes the comment on a model's table. Kept in state only: SQLite has no comments.
package struct AlterModelTableComment: ModelOptionOperation, Equatable {
    package var name: String
    package var tableComment: String?

    package init(name: String, tableComment: String?) {
        self.name = name
        self.tableComment = tableComment
    }

    // Django: django.db.migrations.operations.models.AlterModelTableComment.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.alterModel(appLabel, nameLower) { $0.dbTableComment = tableComment }
    }

    // Django: django.db.migrations.operations.models.AlterModelTableComment.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let newModel = try to.model(appLabel, name)
        if editor.routing.allowMigrateModel(newModel) {
            let oldModel = try from.model(appLabel, name)
            try editor.alterDbTableComment(newModel, oldModel.dbTableComment, newModel.dbTableComment)
        }
    }

    // Django: django.db.migrations.operations.models.AlterModelTableComment.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try databaseForwards(appLabel, editor, from: from, to: to)
    }

    // Django: django.db.migrations.operations.models.AlterModelTableComment.describe
    package func describe() -> String {
        "Alter \(name) table comment"
    }

    // Django: django.db.migrations.operations.models.AlterModelTableComment.migration_name_fragment
    package var migrationNameFragment: String? {
        "alter_\(nameLower)_table_comment"
    }
}

// Django: django.db.migrations.operations.models.AlterUniqueTogether
/// Changes the sets of fields that are unique together.
package struct AlterUniqueTogether: AlterTogetherOptionOperation, Equatable {
    package var name: String
    /// The new sets; empty removes them all.
    package var uniqueTogether: [[String]]

    package init(name: String, uniqueTogether: [[String]]) {
        self.name = name
        self.uniqueTogether = uniqueTogether
    }

    package static let optionName = "unique_together"

    package static var option: WritableKeyPath<Model, [[String]]> {
        \.uniqueTogether
    }

    package var sets: [[String]] {
        uniqueTogether
    }

    package static func == (lhs: AlterUniqueTogether, rhs: AlterUniqueTogether) -> Bool {
        lhs.hasSameValue(as: rhs)
    }

    package func alterTogether(_ editor: SchemaEditor, _ model: Model, from old: [[String]],
                               to new: [[String]]) throws {
        try editor.alterUniqueTogether(model, old, new)
    }
}

// Django: django.db.migrations.operations.models.AlterIndexTogether
/// Changes the sets of fields that are indexed together. Kept for historical migrations.
package struct AlterIndexTogether: AlterTogetherOptionOperation, Equatable {
    package var name: String
    /// The new sets; empty removes them all.
    package var indexTogether: [[String]]

    package init(name: String, indexTogether: [[String]]) {
        self.name = name
        self.indexTogether = indexTogether
    }

    package static let optionName = "index_together"

    package static var option: WritableKeyPath<Model, [[String]]> {
        \.indexTogether
    }

    package var sets: [[String]] {
        indexTogether
    }

    package static func == (lhs: AlterIndexTogether, rhs: AlterIndexTogether) -> Bool {
        lhs.hasSameValue(as: rhs)
    }

    package func alterTogether(_ editor: SchemaEditor, _ model: Model, from old: [[String]],
                               to new: [[String]]) throws {
        try editor.alterIndexTogether(model, old, new)
    }
}

// Django: django.db.migrations.operations.models.AlterOrderWithRespectTo
/// Adds or removes the `_order` column that orders rows with respect to a foreign key.
package struct AlterOrderWithRespectTo: ModelOptionOperation, Equatable {
    package var name: String
    package var orderWithRespectTo: String?

    package init(name: String, orderWithRespectTo: String?) {
        self.name = name
        self.orderWithRespectTo = orderWithRespectTo
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.alterModel(appLabel, nameLower) { $0.orderWithRespectTo = orderWithRespectTo }
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.database_forwards
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        let toModel = try to.model(appLabel, name)
        guard editor.routing.allowMigrateModel(toModel) else {
            return
        }
        let fromModel = try from.model(appLabel, name)
        if fromModel.orderWithRespectTo != nil, toModel.orderWithRespectTo == nil {
            // Remove a field if we need to.
            try editor.removeField(fromModel, "_order", in: from)
        } else if toModel.orderWithRespectTo != nil, fromModel.orderWithRespectTo == nil,
                  var field = toModel.effectiveFields["_order"] {
            // Add a field if we need to (altering the column is untouched as it's likely a rename).
            if !field.hasDefault {
                field.defaultValue = .value(Int64(0))
            }
            try editor.addField(fromModel, "_order", field, in: to)
        }
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.database_backwards
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try databaseForwards(appLabel, editor, from: from, to: to)
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.references_field
    package func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool {
        referencesModel(modelName, appLabel) && (orderWithRespectTo == nil || name == orderWithRespectTo)
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.describe
    /// Python prints a missing value as `None`, and so does this.
    package func describe() -> String {
        "Set order_with_respect_to on \(name) to \(orderWithRespectTo ?? "None")"
    }

    // Django: django.db.migrations.operations.models.AlterOrderWithRespectTo.migration_name_fragment
    package var migrationNameFragment: String? {
        "alter_\(nameLower)_order_with_respect_to"
    }
}

// Django: django.db.migrations.operations.models.AlterModelOptions
/// Replaces the options that have no schema effect, and `managed`.
package struct AlterModelOptions: ModelOptionOperation, Equatable {
    package var name: String
    /// Option name to value; `managed` takes a boolean.
    package var options: [String: OptionValue]

    package init(name: String, options: [String: OptionValue]) {
        self.name = name
        self.options = options
    }

    // Django: django.db.migrations.operations.models.AlterModelOptions.state_forwards
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.alterModelOptions(appLabel, nameLower, options, optionKeys: ProjectState.alterOptionKeys)
    }

    // Django: django.db.migrations.operations.models.AlterModelOptions.database_forwards
    /// Does nothing: these options are not part of the schema.
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {}

    // Django: django.db.migrations.operations.models.AlterModelOptions.database_backwards
    /// Does nothing: these options are not part of the schema.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {}

    // Django: django.db.migrations.operations.models.AlterModelOptions.describe
    package func describe() -> String {
        "Change Meta options on \(name)"
    }

    // Django: django.db.migrations.operations.models.AlterModelOptions.migration_name_fragment
    package var migrationNameFragment: String? {
        "alter_\(nameLower)_options"
    }
}
