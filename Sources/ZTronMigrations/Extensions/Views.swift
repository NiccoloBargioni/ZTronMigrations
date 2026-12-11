import SQLite

// Views are created by the fork's `View.create(_:)`, which returns the statement. Like triggers
// they are kept as that text and go through the same state, optimizer and writer as the ported
// operations.

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Creates a view from the statement the fork's `View.create` returns.
///
/// The statement is executed as it is. Nothing is parsed out of the query: the models it selects
/// from are the ones the client declares in `dependsOn`.
package struct CreateView: MigrationOperation, Equatable {
    package var name: String
    /// The `CREATE VIEW` statement.
    package var sql: String
    /// Models the client declares the view selects from. Used for ordering only.
    package var dependsOn: [String]

    package init(name: String, sql: String, dependsOn: [String] = []) {
        self.name = name
        self.sql = sql
        self.dependsOn = dependsOn
    }

    package var category: OperationCategory? {
        .addition
    }

    /// The view as the state keeps it.
    private func view(_ appLabel: String) -> ViewState {
        ViewState(app: appLabel, name: name, sql: sql, dependsOn: dependsOn)
    }

    /// Refuses a view without a name or a statement, and a statement that is about something else.
    package func validate() throws {
        try validateSchemaObject("view", name, sql)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.addView(view(appLabel))
    }

    /// Executes the statement as it is, then makes sure it created the view it was declared as.
    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        try view(appLabel).create(editor)
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try view(appLabel).drop(editor)
    }

    package func describe() -> String {
        "Create view \(name)"
    }

    package var migrationNameFragment: String? {
        name.lowercased()
    }

    /// `true` for every model the client declared the view selects from.
    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        modelReferences(dependsOn, include: name, appLabel)
    }

    /// A view followed by its deletion is nothing. Other operations can be optimized across the view
    /// as long as they leave the view and the models it selects from alone: a trigger on the view
    /// stops it, since SQLite would drop the trigger with the view.
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let delete = operation as? DeleteView, delete.name == name {
            return .replace([])
        }
        return reduceThrough(operation, appLabel, references: [name] + dependsOn)
    }
}

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Drops a view that an earlier migration created.
///
/// It can be undone, because the state still has the statement that created the view, rewritten for
/// the renames since.
package struct DeleteView: MigrationOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package var category: OperationCategory? {
        .removal
    }

    package func validate() throws {
        try validateSchemaObjectName("view", name)
    }

    /// The triggers on the view leave the state with it, as SQLite drops them with the view.
    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeView(appLabel, name)
        state.triggers.removeAll { resolveRelation($0.model, app: $0.app, model: $0.model) == ModelKey(appLabel, name) }
    }

    /// The view as the given state has it.
    private func view(_ appLabel: String, in state: ProjectState) throws -> ViewState {
        guard let view = state.view(appLabel, name) else {
            throw MigrationError.invalid("App '\(appLabel)' has no view named '\(name)'.")
        }
        return view
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        try view(appLabel, in: from).drop(editor)
    }

    /// Creates the view again from the statement the state before the deletion has, and the triggers
    /// on it, which SQLite dropped with it.
    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        try view(appLabel, in: to).create(editor)
        for trigger in to.triggers(on: ModelKey(appLabel, name)) {
            try trigger.create(editor, in: to)
        }
    }

    package func describe() -> String {
        "Delete view \(name)"
    }

    package var migrationNameFragment: String? {
        "delete_\(name.lowercased())"
    }
}

// MARK: - Database

extension ViewState {
    /// Executes the view's statement and checks what it created. A view belongs to no model, so the
    /// routers decide by its app alone.
    fileprivate func create(_ editor: SchemaEditor) throws {
        guard editor.routing.allowMigrate(app: app) else {
            return
        }
        try editor.execute(sql)
        try editor.requireObject("view", name)
    }

    /// Drops the view with the statement the fork builds.
    fileprivate func drop(_ editor: SchemaEditor) throws {
        guard editor.routing.allowMigrate(app: app) else {
            return
        }
        try validateSchemaObjectName("view", name)
        try editor.execute(View(name).drop())
    }
}
