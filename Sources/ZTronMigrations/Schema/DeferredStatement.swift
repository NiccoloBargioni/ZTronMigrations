import SQLite

// Django: django.db.backends.ddl_references.Statement, with its Table, Columns, IndexName and
// Expressions parts
/// A `CREATE INDEX` statement kept as a description until it runs.
///
/// On SQLite every statement Django defers creates an index: the index of a field, a model's
/// indexes, `unique_together`, and unique constraints with a condition or expressions. Keeping the
/// table, the columns and the name apart is what lets the editor drop a pending statement when its
/// table or column goes away, and rewrite it when they are renamed. The name of an index that
/// Django derives from the table and the columns is computed only when the statement is rendered.
package struct DeferredStatement: Equatable, Sendable {
    /// Where the name of the index comes from.
    package enum Name: Equatable, Sendable {
        /// A name the model declares.
        case fixed(String)

        /// Django: `IndexName`. `<table>_<columns>_<digest><suffix>`, from the table and columns the
        /// statement has when it is rendered.
        case generated(suffix: String)
    }

    /// The table the index is on.
    package var table: String

    package var name: Name

    /// The indexed columns. Empty for an index on expressions.
    package var columns: [String]

    /// Whether each column is descending. Django: `col_suffixes`.
    package var descending: [Bool]

    /// The indexed expressions, when there are no columns.
    package var expressions: [SQLFragment]

    /// The predicate of a partial index.
    package var condition: SQLFragment?

    /// `true` for `CREATE UNIQUE INDEX`.
    package var unique: Bool

    package init(table: String, name: Name, columns: [String] = [], descending: [Bool] = [],
                 expressions: [SQLFragment] = [], condition: SQLFragment? = nil, unique: Bool = false) {
        self.table = table
        self.name = name
        self.columns = columns
        self.descending = descending
        self.expressions = expressions
        self.condition = condition
        self.unique = unique
    }

    /// The name of the index, generated now if the model does not declare one.
    package var indexName: String {
        switch name {
        case .fixed(let name):
            name
        case .generated(let suffix):
            SchemaEditor.createIndexName(table, columns, suffix: suffix)
        }
    }

    // Django: Statement.references_table
    package func referencesTable(_ table: String) -> Bool {
        self.table == table
    }

    // Django: Statement.references_column
    /// Whether the statement indexes the column. For an index on expressions the answer is
    /// conservative: yes when the column's name occurs in an expression as an identifier.
    package func referencesColumn(_ table: String, _ column: String) -> Bool {
        guard self.table == table else {
            return false
        }
        return columns.contains(column) || expressions.contains { sqlMentions($0.template, column) }
    }

    // Django: Statement.references_index
    package func referencesIndex(_ table: String, _ index: String) -> Bool {
        self.table == table && indexName == index
    }

    // Django: Statement.rename_table_references
    package mutating func renameTableReferences(_ old: String, _ new: String) {
        if table == old {
            table = new
        }
    }

    // Django: Statement.rename_column_references
    package mutating func renameColumnReferences(_ table: String, _ old: String, _ new: String) {
        guard self.table == table else {
            return
        }
        columns = columns.map { $0 == old ? new : $0 }
        expressions = expressions.map { Self.renaming(old, to: new, in: $0) }
    }

    /// Rewrites the identifier tokens of a fragment that name `old`.
    private static func renaming(_ old: String, to new: String, in fragment: SQLFragment) -> SQLFragment {
        let folded = old.lowercased()
        let template = SQLTokenizer.tokens(fragment.template).map { token in
            token.name == folded ? quoteName(new) : token.text
        }.joined()
        return SQLFragment(sql: template, fragment.bindings)
    }

    // Django: Statement.__str__
    /// The statement, built by the fork's index builder.
    ///
    /// - Throws: `MigrationError.badMigration` for a name or fragment the builder cannot render.
    package func sql() throws -> String {
        let name = indexName
        for identifier in [table, name] + columns {
            try SchemaEditor.requireRenderable(identifier)
        }
        for fragment in expressions + (condition.map { [$0] } ?? []) {
            try SchemaEditor.requireRenderable(fragment)
        }
        var targets = [Expressible]()
        if columns.isEmpty {
            targets = expressions
        } else {
            for (index, columnName) in columns.enumerated() {
                let isDescending = index < descending.count && descending[index]
                targets.append(isDescending ? column(columnName).desc : column(columnName))
            }
        }
        return Table(table).createIndex(named: name, on: targets, unique: unique, where: condition)
    }
}
