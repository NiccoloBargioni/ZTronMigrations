import SQLite

// Django: django.db.backends.sqlite3.introspection.DatabaseIntrospection
/// Reads the schema a database really has, with raw pragmas and `sqlite_master`.
///
/// It exposes only what the framework uses Django's SQLite introspection for: the names of tables and
/// columns, the constraints and indexes of a table, and the triggers and views with their statements.
/// Identifiers are quoted by the library before they enter a pragma.
package struct Introspection {
    // Django: the dictionaries returned by DatabaseIntrospection.get_constraints
    /// A constraint or an index of a table.
    package struct ConstraintInfo: Equatable, Sendable {
        /// The name; SQLite's unnamed constraints get `__unnamed_constraint_N__`, the primary key
        /// `__primary__` and foreign keys `fk_N`, as in Django.
        package var name: String

        /// The constrained columns. `nil` stands for an expression of an index.
        package var columns: [String?]

        package var primaryKey = false
        package var unique = false
        package var check = false
        package var index = false

        /// The table a foreign key refers to.
        package var referencedTable: String?

        /// The column a foreign key refers to.
        package var referencedColumn: String?

        /// `true` for a foreign key.
        package var foreignKey: Bool {
            referencedTable != nil
        }
    }

    /// A trigger or a view, with the statement that created it.
    package struct SchemaObject: Equatable, Sendable {
        /// `trigger` or `view`.
        package var type: String

        package var name: String

        /// The table or view a trigger is on; for a view, its own name.
        package var table: String

        /// The `CREATE` statement as SQLite stores it.
        package var sql: String

        /// `trigger t` or `view v`, for messages.
        package var label: String {
            "\(type) \(name)"
        }
    }

    package let connection: Connection

    package init(_ connection: Connection) {
        self.connection = connection
    }

    /// A text column of a pragma or of `sqlite_master`. SQLite does not report `NULL` for the columns
    /// read with it; one that is not text reads as empty.
    static func text(_ value: Binding?) -> String {
        value as? String ?? ""
    }

    /// An integer column of a pragma. One that is not an integer reads as zero.
    static func integer(_ value: Binding?) -> Int {
        Int(value as? Int64 ?? 0)
    }

    /// Runs a statement and returns its rows. Stepping errors are thrown, never trapped.
    private func rows(_ sql: String, _ bindings: [Binding?] = []) throws -> [[Binding?]] {
        let statement = try connection.prepare(sql, bindings)
        var rows = [[Binding?]]()
        while let row = try statement.failableNext() {
            rows.append(row)
        }
        return rows
    }
}

// MARK: - Tables and columns

extension Introspection {
    // Django: DatabaseIntrospection.get_table_list and BaseDatabaseIntrospection.table_names
    /// The names of the tables, sorted. SQLite's own `sqlite_sequence` is left out.
    ///
    /// SQLite ignores the case of table names, so callers compare the names case-insensitively,
    /// or ask `hasTable(_:)`.
    ///
    /// - Parameter includeViews: Whether views are listed as well.
    package func tableNames(includeViews: Bool = false) throws -> [String] {
        try rows("SELECT name, type FROM sqlite_master WHERE type IN ('table', 'view') " +
                 "AND NOT name = 'sqlite_sequence' ORDER BY name").compactMap { row in
            includeViews || row[1] as? String == "table" ? row[0] as? String : nil
        }
    }

    /// Whether a table of this name exists, ignoring case as SQLite does.
    package func hasTable(_ name: String) throws -> Bool {
        let folded = name.lowercased()
        return try tableNames().contains { $0.lowercased() == folded }
    }

    // Django: DatabaseIntrospection.get_table_description
    /// The names of a table's columns in table order, generated columns included.
    ///
    /// - Throws: `MigrationError.invalid` when there is no such table.
    package func columnNames(table: String) throws -> [String] {
        let info = try rows("PRAGMA table_xinfo(\(quoteName(table)))")
        guard !info.isEmpty else {
            throw MigrationError.invalid("Table \(table) does not exist (empty pragma).")
        }
        // hidden: 0 is a normal column, 2 a virtual and 3 a stored generated column.
        return info.compactMap { row in
            [0, 2, 3].contains(row[6] as? Int64) ? row[1] as? String : nil
        }
    }

    // Django: DatabaseIntrospection.get_primary_key_columns
    /// The columns of a table's primary key, in table order.
    package func primaryKeyColumns(table: String) throws -> [String] {
        try rows("PRAGMA table_info(\(quoteName(table)))").compactMap { row in
            row[5] as? Int64 == 0 ? nil : row[1] as? String
        }
    }

    // Django: DatabaseIntrospection.get_relations, without folding the rows by column
    /// The rows of `PRAGMA foreign_key_list`: the key's id, the referenced table, and the pairs of
    /// referencing and referenced columns in key order. A referenced column is `nil` when the key
    /// refers to the parent's primary key without naming it.
    package func foreignKeys(table: String) throws -> [(id: Int, table: String, from: String, to: String?)] {
        try rows("PRAGMA foreign_key_list(\(quoteName(table)))").map { row in
            (Self.integer(row[0]), Self.text(row[2]), Self.text(row[3]), row[4] as? String)
        }
    }

    /// Every table with the statement that created it, sorted by name.
    package func tableDefinitions() throws -> [(name: String, sql: String)] {
        try rows("SELECT name, sql FROM sqlite_master WHERE type = 'table' ORDER BY name").map { row in
            (Self.text(row[0]), Self.text(row[1]))
        }
    }
}

// MARK: - Triggers and views

extension Introspection {
    /// Every trigger and view in the order they were created.
    package func triggersAndViews() throws -> [SchemaObject] {
        try rows("SELECT type, name, tbl_name, sql FROM sqlite_master WHERE type IN ('trigger', 'view') " +
                 "ORDER BY rowid").map { row in
            SchemaObject(type: Self.text(row[0]), name: Self.text(row[1]), table: Self.text(row[2]), sql: Self.text(row[3]))
        }
    }

    /// Whether the database has an object of this kind and name.
    ///
    /// - Parameters:
    ///   - type: `table`, `index`, `trigger` or `view`, as `sqlite_master` spells it.
    ///   - name: The object's name. Case is ignored, as SQLite does.
    package func objectExists(type: String, name: String) throws -> Bool {
        try !rows("SELECT 1 FROM sqlite_master WHERE type = ? AND name = ? COLLATE NOCASE", [type, name]).isEmpty
    }
}

// MARK: - Constraints

extension Introspection {
    // Django: DatabaseIntrospection.get_constraints
    /// The constraints and indexes of a table: unique and check constraints found in its
    /// `CREATE TABLE` statement, its indexes, its primary key and its foreign keys, in that order.
    package func constraints(table: String) throws -> [ConstraintInfo] {
        var constraints = [ConstraintInfo]()
        func set(_ constraint: ConstraintInfo) {
            if let index = constraints.firstIndex(where: { $0.name == constraint.name }) {
                constraints[index] = constraint
            } else {
                constraints.append(constraint)
            }
        }
        // Find inline unique and check constraints. A view has no table statement.
        let schema = try rows("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ? COLLATE NOCASE", [table])
        if let sql = schema.first?[0] as? String {
            let columns = Set(try columnNames(table: table))
            Self.parseTableConstraints(sql, columns: columns).forEach(set)
        }
        try indexes(table: table).forEach(set)
        let primaryKey = try primaryKeyColumns(table: table)
        if !primaryKey.isEmpty {
            // SQLite gives the primary key no name, so one is invented, as Django does.
            set(ConstraintInfo(name: "__primary__", columns: primaryKey, primaryKey: true))
        }
        // Django keys relations by column, so a column carries one foreign key at most.
        var relations = [(from: String, table: String, to: String?)]()
        for key in try foreignKeys(table: table) {
            if let index = relations.firstIndex(where: { $0.from == key.from }) {
                relations[index] = (key.from, key.table, key.to)
            } else {
                relations.append((key.from, key.table, key.to))
            }
        }
        for (index, relation) in relations.enumerated() {
            set(ConstraintInfo(name: "fk_\(index)", columns: [relation.from], referencedTable: relation.table,
                               referencedColumn: relation.to))
        }
        return constraints
    }

    /// The indexes created with `CREATE INDEX`. The automatic index of an inline constraint has no
    /// statement and is left to the constraint parser, as in Django.
    private func indexes(table: String) throws -> [ConstraintInfo] {
        var result = [ConstraintInfo]()
        for row in try rows("PRAGMA index_list(\(quoteName(table)))") {
            let name = Self.text(row[1])
            let sql = try rows("SELECT sql FROM sqlite_master WHERE type = 'index' AND name = ?", [name])
            guard sql.first?[0] is String else {
                continue
            }
            let columns = try rows("PRAGMA index_info(\(quoteName(name)))").map { $0[2] as? String }
            result.append(ConstraintInfo(name: name, columns: columns, unique: Self.integer(row[2]) == 1, index: true))
        }
        return result
    }

    // Django: BaseDatabaseSchemaEditor._constraint_names
    /// The names of the constraints that match every given condition.
    ///
    /// - Parameters:
    ///   - table: The table to look at.
    ///   - columns: When given, the exact columns of the constraint, in order.
    ///   - unique: When given, whether the constraint is unique.
    ///   - primaryKey: When given, whether the constraint is the primary key.
    ///   - index: When given, whether the constraint is an index.
    ///   - foreignKey: When given, the constraint must be a foreign key.
    ///   - check: When given, whether the constraint is a check.
    ///   - exclude: Names that are never returned.
    package func constraintNames(table: String, columns: [String]? = nil, unique: Bool? = nil, primaryKey: Bool? = nil,
                                 index: Bool? = nil, foreignKey: Bool? = nil, check: Bool? = nil,
                                 exclude: Set<String> = []) throws -> [String] {
        try constraints(table: table).filter { constraint in
            (columns.map { $0 == constraint.columns } ?? true) &&
                (unique.map { $0 == constraint.unique } ?? true) &&
                (primaryKey.map { $0 == constraint.primaryKey } ?? true) &&
                (index.map { $0 == constraint.index } ?? true) &&
                (check.map { $0 == constraint.check } ?? true) &&
                (foreignKey == nil || constraint.foreignKey) &&
                !exclude.contains(constraint.name)
        }.map(\.name)
    }
}

// MARK: - Parsing CREATE TABLE

extension Introspection {
    /// A token of a `CREATE TABLE` statement, reduced to what the constraint parser distinguishes.
    private enum Part: Equatable {
        case open, close, comma
        /// A bare word or a quoted identifier, without quotes.
        case name(String, quoted: Bool)
        case other

        init(_ token: SQLToken) {
            switch (token.kind, token.text) {
            case (.punctuation, "("):
                self = .open
            case (.punctuation, ")"):
                self = .close
            case (.punctuation, ","):
                self = .comma
            case (.word, _):
                self = .name(token.text, quoted: false)
            case (.identifier, _):
                self = .name(Self.unquoted(token.text), quoted: true)
            default:
                self = .other
            }
        }

        private static func unquoted(_ text: String) -> String {
            let close = text.hasPrefix("[") ? "]" : String(text.prefix(1))
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: close + close, with: close)
        }

        /// The name, when the token is one.
        var name: String? {
            if case .name(let name, _) = self {
                return name
            }
            return nil
        }

        /// `true` for the unquoted keyword, in any case.
        func isKeyword(_ keyword: String) -> Bool {
            if case .name(let name, false) = self {
                return name.uppercased() == keyword
            }
            return false
        }
    }

    // Django: DatabaseIntrospection._parse_table_constraints
    /// The unique and check constraints written into a `CREATE TABLE` statement.
    static func parseTableConstraints(_ sql: String, columns: Set<String>) -> [ConstraintInfo] {
        let tokens = SQLTokenizer.tokens(sql).filter { $0.kind != .whitespace && $0.kind != .comment }
        var parts = ArraySlice(tokens.map(Part.init))
        // Go to the columns and constraints definition.
        guard let start = parts.firstIndex(of: .open) else {
            return []
        }
        parts = parts[(start + 1)...]
        var constraints = [ConstraintInfo]()
        var unnamed = 0
        func add(_ name: String?, _ constraint: ConstraintInfo?) {
            guard var constraint else {
                return
            }
            if let name {
                constraint.name = name
            } else {
                unnamed += 1
                constraint.name = "__unnamed_constraint_\(unnamed)__"
            }
            constraints.removeAll { $0.name == constraint.name }
            constraints.append(constraint)
        }
        while !parts.isEmpty {
            var definition = Definition(columns: columns)
            let end = definition.read(&parts)
            add(definition.constraintName, definition.uniqueConstraint)
            add(definition.constraintName, definition.checkConstraint)
            if end == .close {
                break
            }
        }
        return constraints
    }

    // Django: DatabaseIntrospection._parse_column_or_constraint_definition
    /// The parser of one column or constraint definition, and the constraints it found.
    private struct Definition {
        /// The columns of the table, which decide what counts as a column inside a check.
        let columns: Set<String>

        /// `nil` until the first token tells a constraint from a column.
        var isConstraint: Bool?
        var fieldName: String?
        var constraintName: String?
        var uniqueColumns = [String]()
        var checkColumns = [String]()

        /// `true` while the tokens after a `UNIQUE` or `CHECK` keyword are being read.
        var (readingUnique, readingCheck) = (false, false)

        /// The depth of parentheses now, and where `UNIQUE` and `CHECK` were seen.
        var (depth, uniqueDepth, checkDepth) = (0, 0, 0)

        init(columns: Set<String>) {
            self.columns = columns
        }

        var uniqueConstraint: ConstraintInfo? {
            uniqueColumns.isEmpty ? nil : ConstraintInfo(name: "", columns: uniqueColumns, unique: true)
        }

        var checkConstraint: ConstraintInfo? {
            checkColumns.isEmpty ? nil : ConstraintInfo(name: "", columns: checkColumns, check: true)
        }

        /// Consumes the tokens of one definition and returns the token that ended it.
        mutating func read(_ parts: inout ArraySlice<Part>) -> Part? {
            var end: Part?
            while let part = parts.popFirst() {
                end = part
                if ends(with: part) {
                    break
                }
                // Detect a column or a constraint definition by its first token.
                if isConstraint == nil {
                    isConstraint = part.isKeyword("CONSTRAINT")
                    if isConstraint == true {
                        continue
                    }
                }
                if !readUnique(part) {
                    readCheck(part)
                }
            }
            return end
        }

        /// Tracks parentheses. `true` for the token that ends the definition: a comma outside
        /// parentheses, or the parenthesis that closes the table.
        private mutating func ends(with part: Part) -> Bool {
            if part == .open {
                depth += 1
            } else if part == .close {
                depth -= 1
                return depth < 0
            }
            return depth == 0 && part == .comma
        }

        /// Reads the name and the `UNIQUE` part of the definition. `true` when the token is used up.
        private mutating func readUnique(_ part: Part) -> Bool {
            guard isConstraint == true else {
                // The field name is the first token.
                fieldName = fieldName ?? part.name
                if part.isKeyword("UNIQUE"), let fieldName {
                    uniqueColumns = [fieldName]
                }
                return false
            }
            // The constraint name is the second token.
            constraintName = constraintName ?? part.name
            // Constraint columns follow the UNIQUE keyword.
            if part.isKeyword("UNIQUE") {
                readingUnique = true
                uniqueDepth = depth
            } else if readingUnique {
                if uniqueDepth == depth {
                    // Stop once the columns are read.
                    readingUnique = uniqueColumns.isEmpty
                    return true
                }
                part.name.map { uniqueColumns.append($0) }
            }
            return false
        }

        /// Reads the columns a `CHECK` mentions.
        private mutating func readCheck(_ part: Part) {
            if part.isKeyword("CHECK") {
                readingCheck = true
                checkDepth = depth
            } else if readingCheck {
                if checkDepth == depth {
                    // Stop once the columns are read.
                    readingCheck = checkColumns.isEmpty
                } else if let name = part.name, columns.contains(name) {
                    checkColumns.append(name)
                }
            }
        }
    }
}
