// The storage of these operations is fixed; what they do is filled in by the operations work package.

// Django: django.db.migrations.operations.models.AlterModelTable
/// Renames a model's table.
package struct AlterModelTable: MigrationOperation, Equatable {
    package var name: String
    /// The new table name; `nil` goes back to `<app>_<model>`.
    package var table: String?

    package init(name: String, table: String?) {
        self.name = name
        self.table = table
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterModelTable")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterModelTable")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterModelTable")
    }

    package func describe() -> String {
        "AlterModelTable"
    }
}

// Django: django.db.migrations.operations.models.AlterModelTableComment
/// Changes the comment on a model's table. Kept in state only: SQLite has no comments.
package struct AlterModelTableComment: MigrationOperation, Equatable {
    package var name: String
    package var tableComment: String?

    package init(name: String, tableComment: String?) {
        self.name = name
        self.tableComment = tableComment
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterModelTableComment")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterModelTableComment")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterModelTableComment")
    }

    package func describe() -> String {
        "AlterModelTableComment"
    }
}

// Django: django.db.migrations.operations.models.AlterUniqueTogether
/// Changes the sets of fields that are unique together.
package struct AlterUniqueTogether: MigrationOperation, Equatable {
    package var name: String
    /// The new sets; empty removes them all.
    package var uniqueTogether: [[String]]

    package init(name: String, uniqueTogether: [[String]]) {
        self.name = name
        self.uniqueTogether = uniqueTogether
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterUniqueTogether")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterUniqueTogether")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterUniqueTogether")
    }

    package func describe() -> String {
        "AlterUniqueTogether"
    }
}

// Django: django.db.migrations.operations.models.AlterIndexTogether
/// Changes the sets of fields that are indexed together. Kept for historical migrations.
package struct AlterIndexTogether: MigrationOperation, Equatable {
    package var name: String
    /// The new sets; empty removes them all.
    package var indexTogether: [[String]]

    package init(name: String, indexTogether: [[String]]) {
        self.name = name
        self.indexTogether = indexTogether
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterIndexTogether")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterIndexTogether")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterIndexTogether")
    }

    package func describe() -> String {
        "AlterIndexTogether"
    }
}

// Django: django.db.migrations.operations.models.AlterOrderWithRespectTo
/// Adds or removes the `_order` column that orders rows with respect to a foreign key.
package struct AlterOrderWithRespectTo: MigrationOperation, Equatable {
    package var name: String
    package var orderWithRespectTo: String?

    package init(name: String, orderWithRespectTo: String?) {
        self.name = name
        self.orderWithRespectTo = orderWithRespectTo
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterOrderWithRespectTo")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterOrderWithRespectTo")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterOrderWithRespectTo")
    }

    package func describe() -> String {
        "AlterOrderWithRespectTo"
    }
}

// Django: django.db.migrations.operations.models.AlterModelOptions
/// Replaces the options that have no schema effect, and `managed`.
package struct AlterModelOptions: MigrationOperation, Equatable {
    package var name: String
    /// Option name to value; `managed` takes a boolean.
    package var options: [String: OptionValue]

    package init(name: String, options: [String: OptionValue]) {
        self.name = name
        self.options = options
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw pendingOperation("AlterModelOptions")
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw pendingOperation("AlterModelOptions")
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw pendingOperation("AlterModelOptions")
    }

    package func describe() -> String {
        "AlterModelOptions"
    }
}
