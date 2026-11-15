// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Creates a trigger from the statement the fork's `createTrigger` returns.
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

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("CreateTrigger")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("CreateTrigger")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("CreateTrigger")
    }

    package func describe() -> String {
        "CreateTrigger"
    }
}

// Django: none; the counterpart of django.contrib.postgres.operations for SQLite
/// Drops a trigger.
package struct DeleteTrigger: MigrationOperation, Equatable {
    package var name: String

    package init(name: String) {
        self.name = name
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("DeleteTrigger")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("DeleteTrigger")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("DeleteTrigger")
    }

    package func describe() -> String {
        "DeleteTrigger"
    }
}
