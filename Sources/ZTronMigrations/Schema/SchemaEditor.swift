import SQLite

// Django: django.db.backends.base.schema.BaseDatabaseSchemaEditor and
// django.db.backends.sqlite3.schema.DatabaseSchemaEditor
/// Emits the statements that change a schema: tables, columns, indexes and constraints.
///
/// It is Django's base schema editor and its SQLite editor in one class, working on `Model` values
/// where Django works on rendered model classes. Every statement is built by the fork's builders and
/// reaches the database through `execute(_:_:)`. An editor serves one session, which
/// `Connection.schemaEditor(...)` opens and closes.
package final class SchemaEditor {
    /// The connection the editor works on.
    package let connection: Connection

    /// Which models may be migrated on this database.
    package let routing: MigrationRouting

    /// `true` when statements are collected instead of executed. Django: `collect_sql`.
    package let collectSQL: Bool

    /// The statements collected so far, each terminated by `;`. Django: `collected_sql`.
    package var collectedSQL = [String]()

    /// `true` when the whole session is one transaction. Django: `atomic_migration`.
    package let atomicMigration: Bool

    /// How much of the database the session checks for foreign key violations before it ends.
    package let foreignKeyCheck: ForeignKeyCheck

    /// The SQLite version that decides version-dependent behaviour. Tests pass one to force either path.
    package let version: SQLiteVersion

    // Django: BaseDatabaseSchemaEditor.deferred_sql
    /// Statements that run when the session ends, or as soon as a table has been remade.
    var deferredSQL = [DeferredStatement]()

    // Django: BaseDatabaseSchemaEditor.collected_table_renames
    /// While collecting: the new name of a renamed table, mapped to the name it still has in the database.
    var collectedTableRenames = [String: String]()

    /// The tables the session created, remade, altered or dropped, in lower case.
    var affectedTables = Set<String>()

    /// `true` once an operation ran statements the editor knows nothing about.
    var ranArbitrarySQL = false

    /// The oldest SQLite the editor's statements run on: 3.35 is the first with `DROP COLUMN`.
    static let minimumVersion = SQLiteVersion(major: 3, minor: 35)

    /// The name of the editor's savepoints. SQLite nests savepoints of one name.
    private static let savepoint = "ztron_schema_editor"

    /// What `open()` started and `close(_:)` or `rollback(_:)` ends.
    private enum Scope {
        case transaction, savepoint
    }

    /// Creates an editor. Use `Connection.schemaEditor(...)` unless a test needs to force a version.
    ///
    /// - Parameters:
    ///   - connection: The connection to change.
    ///   - routing: Which models may be migrated on this database.
    ///   - atomic: Whether the session is one transaction.
    ///   - collectSQL: Whether statements are collected instead of executed.
    ///   - foreignKeyCheck: How much of the database is checked for foreign key violations.
    ///   - version: The SQLite version to assume. `nil` asks the connection.
    package init(connection: Connection, routing: MigrationRouting = MigrationRouting(), atomic: Bool = true,
                 collectSQL: Bool = false, foreignKeyCheck: ForeignKeyCheck = .full, version: SQLiteVersion? = nil) {
        self.connection = connection
        self.routing = routing
        self.atomicMigration = atomic
        self.collectSQL = collectSQL
        self.foreignKeyCheck = foreignKeyCheck
        self.version = version ?? connection.sqliteVersion
    }

    /// Reads the schema the database really has.
    package var introspection: Introspection {
        Introspection(connection)
    }
}

extension Connection {
    // Django: `with connection.schema_editor(atomic=..., collect_sql=...) as editor:`
    /// Runs `block` with a schema editor, inside one session.
    ///
    /// The session switches foreign key enforcement and `legacy_alter_table` off, runs the block in a
    /// transaction when `atomic`, checks foreign keys, executes the deferred statements, calls
    /// `beforeCommit`, commits, and puts both pragmas back. Any error rolls the transaction back and
    /// is rethrown as it is.
    ///
    /// - Parameters:
    ///   - routing: Which models may be migrated on this database.
    ///   - atomic: Whether the session is one transaction: `BEGIN`, or `SAVEPOINT` inside an open one.
    ///   - collectSQL: Whether statements are collected instead of executed.
    ///   - foreignKeyCheck: How much of the database is checked for foreign key violations.
    ///   - beforeCommit: Called after the deferred statements, still inside the transaction.
    ///   - block: The schema changes.
    /// - Returns: What `block` returns.
    /// - Throws: `MigrationError.notSupported` when foreign keys cannot be switched off because a
    ///   transaction is open, `MigrationError.integrity` when the changes leave a row that violates a
    ///   foreign key, and whatever `block` throws.
    package func schemaEditor<T>(routing: MigrationRouting = MigrationRouting(), atomic: Bool = true,
                                 collectSQL: Bool = false, foreignKeyCheck: ForeignKeyCheck = .full,
                                 beforeCommit: (() throws -> Void)? = nil,
                                 _ block: (SchemaEditor) throws -> T) throws -> T {
        try SchemaEditor(connection: self, routing: routing, atomic: atomic, collectSQL: collectSQL,
                         foreignKeyCheck: foreignKeyCheck).run(beforeCommit: beforeCommit, block)
    }
}

// MARK: - Session

extension SchemaEditor {
    // Django: DatabaseSchemaEditor.__enter__ and __exit__, BaseDatabaseSchemaEditor.__enter__ and __exit__
    /// Runs one session. See `Connection.schemaEditor(...)`.
    package func run<T>(beforeCommit: (() throws -> Void)? = nil, _ block: (SchemaEditor) throws -> T) throws -> T {
        guard version >= Self.minimumVersion else {
            throw MigrationError.notSupported(
                "SQLite 3.35 or later is required (found \(version.major).\(version.minor).\(version.point))."
            )
        }
        let foreignKeys = connection.foreignKeys
        let legacyAlterTable = connection.legacyAlterTable
        // Some SQLite schema alterations need foreign key constraints to be disabled. The pragma is a
        // no-op inside a transaction, so its value is read back.
        connection.foreignKeys = false
        guard !connection.foreignKeys else {
            throw MigrationError.notSupported(
                "SQLite schema editor cannot be used while foreign key constraint checks are enabled. " +
                    "Make sure to disable them before entering a transaction.atomic() context because " +
                    "SQLite does not support disabling them in the middle of a multi-statement transaction."
            )
        }
        // With the flag on, renaming a table does not rewrite the references to it.
        connection.legacyAlterTable = false
        defer {
            connection.legacyAlterTable = legacyAlterTable
            connection.foreignKeys = foreignKeys
        }
        deferredSQL = []
        let scope = try atomicMigration && !collectSQL ? open() : nil
        do {
            let result = try block(self)
            try checkForeignKeys()
            try executeDeferredSQL()
            try beforeCommit?()
            if let scope {
                try close(scope)
            }
            return result
        } catch {
            if let scope {
                rollback(scope)
            }
            throw error
        }
    }

    // Django: django.db.transaction.atomic, as Migration.apply uses it
    /// Runs `body` in a transaction of its own: `BEGIN`, or `SAVEPOINT` inside an open one.
    ///
    /// The statements are issued here rather than through `Connection.transaction`, whose error path
    /// throws the error of its own `ROLLBACK` when SQLite has already ended the transaction.
    package func atomically<T>(_ body: () throws -> T) throws -> T {
        guard !collectSQL else {
            return try body()
        }
        let scope = try open()
        do {
            let result = try body()
            try close(scope)
            return result
        } catch {
            rollback(scope)
            throw error
        }
    }

    private func open() throws -> Scope {
        if connection.isInTransaction {
            try connection.execute("SAVEPOINT \(Self.savepoint)")
            return .savepoint
        }
        try connection.execute("BEGIN")
        return .transaction
    }

    private func close(_ scope: Scope) throws {
        try connection.execute(scope == .transaction ? "COMMIT" : "RELEASE SAVEPOINT \(Self.savepoint)")
    }

    /// Undoes the scope. Its own failure is ignored: SQLite may have rolled back already, and the
    /// error that led here is the one to report.
    private func rollback(_ scope: Scope) {
        switch scope {
        case .transaction:
            try? connection.execute("ROLLBACK")
        case .savepoint:
            try? connection.execute("ROLLBACK TO SAVEPOINT \(Self.savepoint)")
            try? connection.execute("RELEASE SAVEPOINT \(Self.savepoint)")
        }
    }

    /// Executes every pending deferred statement and empties the list.
    func executeDeferredSQL() throws {
        let statements = deferredSQL
        deferredSQL = []
        for statement in statements {
            try execute(statement.sql())
        }
    }
}

// MARK: - Executing

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor.execute
    /// Executes one statement, or collects it. This is the only way a statement reaches the database.
    ///
    /// It never traps: the number of bindings is compared with the number of parameters the prepared
    /// statement expects, and a value SQLite.swift cannot bind is refused.
    ///
    /// - Parameters:
    ///   - sql: One statement, with `?` placeholders.
    ///   - bindings: One value per placeholder. `nil` means the statement has none.
    /// - Throws: `MigrationError.binding` when placeholders and bindings do not match.
    package func execute(_ sql: String, _ bindings: [Binding?]? = nil) throws {
        let values = bindings ?? []
        guard values.allSatisfy({ quoteValue($0) != nil }) else {
            throw MigrationError.binding("A value of a type SQLite cannot bind was passed to: \(sql)")
        }
        if collectSQL {
            guard let inlined = bindings == nil ? sql : inliningSQLParameters(sql, values) else {
                throw MigrationError.binding(
                    "\(sqlPlaceholderCount(sql)) values expected, \(values.count) passed to: \(sql)"
                )
            }
            let trimmed = inlined.reversed().drop { $0.isWhitespace }
            collectedSQL.append(inlined + (trimmed.first == ";" ? "" : ";"))
            return
        }
        let statement = try connection.prepare(sql)
        guard statement.parameterCount == values.count else {
            throw MigrationError.binding("\(statement.parameterCount) values expected, \(values.count) passed to: \(sql)")
        }
        try statement.run(values)
    }

    /// Tells the session that statements ran which the editor did not build, so that the foreign key
    /// check covers the whole database whatever its scope. `runSQL` and `runSwift` call it.
    package func noteArbitrarySQL() {
        ranArbitrarySQL = true
    }

    /// Records a table the session created, remade, altered or dropped.
    func noteAffected(_ table: String) {
        affectedTables.insert(table.lowercased())
    }

    /// The name under which the database knows a table: its old name while a rename is only collected.
    func existingTableName(_ table: String) -> String {
        collectSQL ? collectedTableRenames[table] ?? table : table
    }

    /// Refuses a name or a type with a `?`. The fork reads a `?` inside a quoted name as text, but a type
    /// is written unquoted, and the package keeps one rule for both: a `?` in a schema statement is
    /// only ever a placeholder.
    static func requireRenderable(_ name: String) throws {
        if name.contains("?") {
            throw MigrationError.badMigration(
                "The name or type \(pythonRepr(name)) contains '?', which cannot be written into a schema statement."
            )
        }
    }

    /// Refuses a fragment whose placeholders and bindings do not match.
    static func requireRenderable(_ fragment: SQLFragment) throws {
        if !fragment.isValid {
            throw MigrationError.badMigration(
                "The SQL fragment \(pythonRepr(fragment.template)) must contain exactly one '?' per bound value, " +
                    "and only as a placeholder."
            )
        }
    }
}

// MARK: - Columns named by SQL

extension SchemaEditor {
    // Django: the FieldError ("Cannot resolve keyword ... into field") of an expression that names a missing field
    /// Refuses SQL that names a column the table does not have.
    ///
    /// SQLite reads a double-quoted name that matches no column as a string, so a check that names
    /// a column which was removed would be accepted and never fail. The fragments the DSL builds
    /// quote every column, which is what this goes by.
    ///
    /// - Parameters:
    ///   - fragment: The SQL of a check, of an index or of a generated column.
    ///   - fields: The fields of the table that is being written.
    ///   - model: The model, for the message.
    ///   - what: What the fragment belongs to, for the message.
    /// - Throws: `MigrationError.invalid` naming the column and what mentions it.
    func requireColumns(of fragment: SQLFragment, in fields: FieldList, of model: Model, _ what: String) throws {
        let columns = fields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) }
        let known = Set(columns.map { $0.lowercased() })
        let tokens = SQLTokenizer.tokens(fragment.template).filter { $0.kind != .whitespace && $0.kind != .comment }
        for (index, token) in tokens.enumerated() where token.kind == .identifier {
            guard let name = token.name, !known.contains(name) else {
                continue
            }
            // The qualifier of `"table"."column"` and the name of a collation are not columns.
            let isQualifier = index + 1 < tokens.count && tokens[index + 1].text == "."
            let isCollation = index > 0 && tokens[index - 1].name == "collate"
            if isQualifier || isCollation {
                continue
            }
            throw MigrationError.invalid(
                "Cannot resolve \(token.text) in \(what) of \(model.label): the table has no such column. " +
                    "Choices are: \(columns.joined(separator: ", "))."
            )
        }
    }
}

// MARK: - Foreign key check

extension SchemaEditor {
    // Django: django.db.backends.sqlite3.base.DatabaseWrapper.check_constraints
    /// Throws for the first row that violates a foreign key, within the scope of the session.
    func checkForeignKeys() throws {
        var violation: ForeignKeyViolation?
        if foreignKeyCheck == .full || ranArbitrarySQL {
            violation = try connection.foreignKeyViolations().first
        } else {
            for table in try tablesToCheck() where violation == nil {
                violation = try connection.foreignKeyViolations(table: table).first
            }
        }
        if let violation {
            throw MigrationError.integrity(try describe(violation))
        }
    }

    /// The affected tables that still exist, and every table whose statement mentions one of them.
    /// The mention is found by a scan for identifiers, so the list can only be too long.
    private func tablesToCheck() throws -> [String] {
        guard !affectedTables.isEmpty else {
            return []
        }
        return try introspection.tableDefinitions().filter { table in
            affectedTables.contains(table.name.lowercased()) ||
                !sqlIdentifiers(in: table.sql).isDisjoint(with: affectedTables)
        }.map(\.name)
    }

    // Django: the message django.db.backends.sqlite3.base.DatabaseWrapper.check_constraints raises
    /// Django's message for a violation. A key of several columns lists them, where Django names one.
    private func describe(_ violation: ForeignKeyViolation) throws -> String {
        let table = violation.table
        let key = try introspection.foreignKeys(table: table).filter { $0.id == violation.foreignKeyIndex }
        let columns = key.map(\.from)
        var referenced = key.compactMap(\.to)
        if referenced.count != columns.count {
            referenced = try introspection.primaryKeyColumns(table: violation.referencedTable)
        }
        let place = "\(table).\(columns.joined(separator: ", "))"
        let target = "\(violation.referencedTable).\(referenced.joined(separator: ", "))"
        let primaryKey = try introspection.primaryKeyColumns(table: table).first.map(quoteName) ?? "rowid"
        let selected = ([primaryKey] + columns.map(quoteName)).joined(separator: ", ")
        // A WITHOUT ROWID table reports no row id, so its row cannot be read back.
        let row = try violation.rowId.flatMap { rowId in
            try connection.prepare("SELECT \(selected) FROM \(quoteName(table)) WHERE rowid = ?", [rowId]).failableNext()
        }
        guard let row, !columns.isEmpty else {
            return "A row in table \(pythonRepr(table)) has an invalid foreign key: \(place) contains a value " +
                "that does not have a corresponding value in \(target)."
        }
        let values = row.dropFirst().map(Self.pythonString).joined(separator: ", ")
        return "The row in table \(pythonRepr(table)) with primary key '\(Self.pythonString(row[0]))' has " +
            "an invalid foreign key: \(place) contains a value '\(values)' that does not have a corresponding " +
            "value in \(target)."
    }

    /// `str(value)` in Python, for the values of a message.
    static func pythonString(_ value: Binding?) -> String {
        switch value {
        case .none:
            return "None"
        case let string as String:
            return string
        case let blob as Blob:
            return pythonBytes(blob.bytes)
        case .some(let value):
            return "\(value)"
        }
    }

    /// `repr(bytes)` in Python: printable ASCII as it is, everything else as an escape.
    private static func pythonBytes(_ bytes: [UInt8]) -> String {
        let (single, double) = (UInt8(ascii: "'"), UInt8(ascii: "\""))
        let quote = bytes.contains(single) && !bytes.contains(double) ? double : single
        let escapes: [UInt8: String] = [9: "\\t", 10: "\\n", 13: "\\r", UInt8(ascii: "\\"): "\\\\"]
        let body = bytes.map { byte -> String in
            if let escape = escapes[byte] {
                return escape
            }
            if byte == quote {
                return "\\" + String(UnicodeScalar(byte))
            }
            if (0x20...0x7E).contains(byte) {
                return String(UnicodeScalar(byte))
            }
            return "\\x" + (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }
        return "b" + String(UnicodeScalar(quote)) + body.joined() + String(UnicodeScalar(quote))
    }
}
