// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Creates a view from the statement the fork's `View.create` returns.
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

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("CreateView")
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
        "CreateView"
    }
}

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Drops a view.
package struct DeleteView: MigrationOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("DeleteView")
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
        "DeleteView"
    }
}
