import SQLite

// Triggers are a SQLite feature Django does not model. These two operations are the counterpart of
// `django.contrib.postgres.operations`: they go through the same state, optimizer and writer as the
// ported operations.

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Creates a trigger from the statement the fork's `createTrigger` returns.
///
/// The statement is kept as rendered text and executed as it is. Nothing is parsed out of it: the
/// models it touches are the ones the client declares in `dependsOn`.
package struct CreateTrigger: MigrationOperation, Equatable {
    package var name: String
    /// The model the trigger is on, as `"app.Model"` or a bare name of the same app.
    package var model: String
    /// The `CREATE TRIGGER` statement.
    package var sql: String
    /// Models the client declares the body touches. Used for ordering only.
    package var dependsOn: [String]

    package init(name: String, model: String, sql: String, dependsOn: [String] = []) {
        self.name = name
        self.model = model
        self.sql = sql
        self.dependsOn = dependsOn
    }

    package var category: OperationCategory? {
        .addition
    }

    /// The trigger as the state keeps it.
    private func trigger(_ appLabel: String) -> TriggerState {
        TriggerState(app: appLabel, name: name, model: model, sql: sql, dependsOn: dependsOn)
    }

    /// Refuses a trigger without a name or a statement, and a statement that is about something else.
    package func validate() throws {
        try validateSchemaObject("trigger", name, sql)
        if model.isEmpty {
            throw MigrationError.badMigration("The trigger \(pythonRepr(name)) needs the model it is on.")
        }
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addTrigger(trigger(appLabel))
    }

    /// Executes the statement as it is, then makes sure it created the trigger it was declared as.
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        try trigger(appLabel).create(editor, in: to)
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try trigger(appLabel).drop(editor, in: from)
    }

    package func describe() -> String {
        "Create trigger \(name) on model \(modelReferenceName(model))"
    }

    package var migrationNameFragment: String? {
        "\(modelReferenceName(model).lowercased())_\(name.lowercased())"
    }

    /// `true` for the model the trigger is on and for every model the client declared it touches.
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        modelReferences([model] + dependsOn, include: name, appLabel)
    }

    /// A trigger followed by its deletion is nothing. Other operations can be optimized across the
    /// trigger as long as they leave the models it refers to alone.
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let delete = operation as? DeleteTrigger, delete.name == name {
            return .replace([])
        }
        return reduceThrough(operation, appLabel, references: [model] + dependsOn)
    }
}

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Drops a trigger that an earlier migration created.
///
/// It can be undone, because the state still has the statement that created the trigger, rewritten
/// for the renames since.
package struct DeleteTrigger: MigrationOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package var category: OperationCategory? {
        .removal
    }

    package func validate() throws {
        try validateSchemaObjectName("trigger", name)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeTrigger(appLabel, name)
    }

    /// The trigger as the given state has it.
    private func trigger(_ appLabel: String, in state: ProjectState) throws -> TriggerState {
        guard let trigger = state.trigger(appLabel, name) else {
            throw MigrationError.invalid("App '\(appLabel)' has no trigger named '\(name)'.")
        }
        return trigger
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        try trigger(appLabel, in: from).drop(editor, in: from)
    }

    /// Creates the trigger again from the statement the state before the deletion has.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try trigger(appLabel, in: to).create(editor, in: to)
    }

    package func describe() -> String {
        "Delete trigger \(name)"
    }

    package var migrationNameFragment: String? {
        "delete_\(name.lowercased())"
    }
}

// MARK: - Database

extension TriggerState {
    /// Whether the trigger belongs on the editor's database: where the model it is on is migrated.
    /// A trigger on a model the state does not know is decided by the routers alone.
    private func isMigrated(by editor: SchemaEditor, in state: ProjectState) -> Bool {
        guard let model = state.renderedModel(resolveRelation(model, app: app, model: model)) else {
            return editor.routing.allowMigrate(app: app)
        }
        return editor.routing.allowMigrateModel(model)
    }

    /// Executes the trigger's statement and checks what it created.
    func create(_ editor: SchemaEditor, in state: ProjectState) throws {
        guard isMigrated(by: editor, in: state) else {
            return
        }
        try editor.execute(sql)
        try editor.requireObject("trigger", name)
    }

    /// Drops the trigger with the statement the fork builds.
    fileprivate func drop(_ editor: SchemaEditor, in state: ProjectState) throws {
        guard isMigrated(by: editor, in: state) else {
            return
        }
        try validateSchemaObjectName("trigger", name)
        // The table only contributes its database to the statement, and it has none.
        try editor.execute(Table(name).dropTrigger(name))
    }
}
