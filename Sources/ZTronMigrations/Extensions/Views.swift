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

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("CreateView")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("CreateView")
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
    /// as long as they leave the models it selects from alone.
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        if let delete = operation as? DeleteView, delete.name == name {
            return .replace([])
        }
        return reduceThrough(operation, appLabel, references: dependsOn)
    }
}

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Drops a view that an earlier migration created.
///
/// It can be undone, because the state still has the statement that created the view.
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

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        try state.removeView(appLabel, name)
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("DeleteView")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("DeleteView")
    }

    package func describe() -> String {
        "Delete view \(name)"
    }

    package var migrationNameFragment: String? {
        "delete_\(name.lowercased())"
    }
}
