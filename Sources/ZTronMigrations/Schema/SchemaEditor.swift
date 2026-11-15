import SQLite

// Placeholder: replaced by the schema editor work package. Only what the foundations call is here.
/// Executes schema changes on one connection. Django: `DatabaseSchemaEditor`.
package final class SchemaEditor {
    package let connection: Connection

    package init(connection: Connection) {
        self.connection = connection
    }

    /// Executes one statement.
    package func execute(_ sql: String, _ bindings: [Binding?]? = nil) throws {
        try connection.run(sql, bindings ?? [])
    }
}
