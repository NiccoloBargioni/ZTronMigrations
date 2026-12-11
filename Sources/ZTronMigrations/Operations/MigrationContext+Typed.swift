import SQLite

// The accessors of migration code with the model named by a plain `Table` and a field by its column.
// They run inside a migration, so they throw like the String accessors, which they call, instead of
// recording issues. They take the names the model and the field have at that point of the history:
// the values a migration uses are literals local to its file, never the current schema's.

extension MigrationContext {
    /// The table of the model a plain `Table` names, under the name the table has at this point of the
    /// history.
    ///
    ///     let gallery = try context.table(galleries)   // try context.table("GALLERY")
    ///
    /// - Parameters:
    ///   - table: The table whose name is the model's, as it is at this point of the history.
    ///   - app: The model's app, or `nil` for the migration's app.
    /// - Returns: The table, for use with the SQLite.swift query API.
    /// - Throws: `MigrationError.invalid` for a table with a database, an alias or a clause, a name with
    ///   a `.`, an `app:` that is empty or has a `.`, and when the state has no such model.
    public func table(_ table: Table, app: String? = nil) throws -> Table {
        try self.table(reference(table, app: app).reference)
    }

    /// A typed column of the model a plain `Table` names.
    ///
    ///     let ordinal = try context.column(galleries, SQLite.Expression<Int>("ordinal"))
    ///
    /// The column names the field, bare or qualified by the table, as it is at this point of the
    /// history. It returns the field's column under the name it has there.
    ///
    /// - Parameters:
    ///   - table: The table whose name is the model's.
    ///   - column: The column whose name is the field's, which gives the type to read it as.
    ///   - app: The model's app, or `nil` for the migration's app.
    /// - Returns: The column expression.
    /// - Throws: `MigrationError.invalid` for what `table(_:app:)` refuses and for a column that is not
    ///   bare or qualified by the table, `QueryError.noSuchColumn` for an unknown field,
    ///   `MigrationError.typeMismatch` when the type's SQLite affinity differs from the column's.
    public func column<V: Value>(_ table: Table, _ column: SQLite.Expression<V>,
                                 app: String? = nil) throws -> SQLite.Expression<V> {
        let (reference, field) = try names(table, column, app: app)
        return try self.column(reference, field, as: V.self)
    }

    /// A typed column that may hold `NULL`, of the model a plain `Table` names.
    ///
    ///     let rating = try context.column(galleries, SQLite.Expression<Double?>("rating"))
    ///
    /// - Parameters:
    ///   - table: The table whose name is the model's.
    ///   - column: The column whose name is the field's, which gives the type to read it as.
    ///   - app: The model's app, or `nil` for the migration's app.
    /// - Returns: The column expression.
    /// - Throws: What `column(_:_:app:)` for a column that holds no `NULL` throws.
    public func column<V: Value>(_ table: Table, _ column: SQLite.Expression<V?>,
                                 app: String? = nil) throws -> SQLite.Expression<V?> {
        let (reference, field) = try names(table, column, app: app)
        return try self.column(reference, field, as: V?.self)
    }

    /// Executes a statement built by the fork through the schema editor.
    ///
    ///     try context.execute(gallery.filter(ordinal < 0).update(ordinal <- 0))
    ///
    /// Running the statement on `connection` traps on a value it cannot bind and on a number of values
    /// other than its placeholders', and runs a placeholder without a value as `NULL`. The editor throws
    /// for all three.
    ///
    /// - Parameter statement: An insert, an update, a delete or a select.
    /// - Throws: `MigrationError.binding` when placeholders and values do not match, or a value cannot
    ///   be bound.
    public func execute(_ statement: any TriggerStatement) throws {
        let expression = statement.expression
        try execute(expression.template, expression.bindings)
    }

    /// The reference to the model a plain `Table` names, and its name.
    private func reference(_ table: Table, app: String?) throws -> (reference: String, name: String) {
        var issues = [String]()
        guard let reference = ForkName.reference(table, app: app, issues: &issues),
              let name = ForkName.table(table) else {
            throw MigrationError.invalid(issues.first ?? DeclarationIssue.notPlain(table, naming: "model"))
        }
        return (reference, name)
    }

    /// The reference to the model and the name of the field a column of its table names.
    private func names(_ table: Table, _ column: any Expressible, app: String?) throws -> (String, String) {
        let (reference, name) = try reference(table, app: app)
        guard let field = ForkName.column(column, of: name) else {
            throw MigrationError.invalid(DeclarationIssue.notAColumn(column, of: "model \(name)", table: name))
        }
        return (reference, field)
    }
}
