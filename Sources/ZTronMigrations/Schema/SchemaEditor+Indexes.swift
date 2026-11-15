import Foundation
import SQLite

// MARK: - Index names

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor._create_index_name
    /// A unique name for an index or a unique constraint: the table name, the column names, and a
    /// digest with a suffix.
    ///
    /// The name is Django's bit for bit, so a database migrated by Django and one migrated by this
    /// package have identical object names.
    static func createIndexName(_ tableName: String, _ columnNames: [String], suffix: String = "") -> String {
        let table = splitIdentifier(tableName).name
        var hashSuffix = namesDigest([table] + columnNames, length: 8) + suffix
        // SQLite has no limit on the length of a name; Django then uses 200.
        let maxLength = 200
        let columns = columnNames.joined(separator: "_")
        // If everything fits into the maximum length, use that name.
        let name = "\(table)_\(columns)_\(hashSuffix)"
        if name.unicodeScalars.count <= maxLength {
            return name
        }
        // Shorten a long suffix.
        if hashSuffix.unicodeScalars.count * 3 > maxLength {
            hashSuffix = prefix(hashSuffix, maxLength / 3)
        }
        let otherLength = (maxLength - hashSuffix.unicodeScalars.count) / 2 - 1
        let shortened = "\(prefix(table, otherLength))_\(prefix(columns, otherLength))_\(hashSuffix)"
        // Prepend D if needed to prevent the name from starting with an underscore or a number.
        guard let first = shortened.unicodeScalars.first, first == "_" || isDigit(first) else {
            return shortened
        }
        return "D" + String(String.UnicodeScalarView(shortened.unicodeScalars.dropLast()))
    }

    /// `string[:length]` in Python, which counts code points.
    private static func prefix(_ string: String, _ length: Int) -> String {
        String(String.UnicodeScalarView(string.unicodeScalars.prefix(max(length, 0))))
    }

    /// `str.isdigit()` in Python for one character.
    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.numericType == .decimal || scalar.properties.numericType == .digit
    }

    // Django: django.db.backends.utils.split_identifier
    /// Splits an identifier that may carry a namespace, as in `"USER"."TABLE"`.
    static func splitIdentifier(_ identifier: String) -> (namespace: String, name: String) {
        let parts = identifier.components(separatedBy: "\".\"")
        let (namespace, name) = parts.count == 2 ? (parts[0], parts[1]) : ("", identifier)
        let quote = CharacterSet(charactersIn: "\"")
        return (namespace.trimmingCharacters(in: quote), name.trimmingCharacters(in: quote))
    }
}

// MARK: - Index statements

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor._field_indexes_sql
    /// The index of a field declared with `indexed()`. Its name is generated from table and column.
    func fieldIndexStatement(_ table: String, _ column: String) -> DeferredStatement {
        DeferredStatement(table: table, name: .generated(suffix: ""), columns: [column])
    }

    // Django: django.db.models.indexes.Index.create_sql
    /// The statement that creates a declared index.
    func indexStatement(_ model: Model, _ index: Index, in fields: FieldList) throws -> DeferredStatement {
        let orders = index.fieldsOrders
        for fragment in index.expressions + (index.condition.map { [$0] } ?? []) {
            try requireColumns(of: fragment, in: fields, of: model, "the index \(pythonRepr(index.name))")
        }
        return DeferredStatement(
            table: model.tableName,
            name: .fixed(index.name),
            columns: try orders.map { try columnName($0.name, in: fields, of: model) },
            descending: orders.map(\.descending),
            expressions: index.expressions,
            condition: index.condition
        )
    }

    // Django: BaseDatabaseSchemaEditor._create_unique_sql
    /// The statement that creates a unique index: for `unique_together` when `name` is `nil`, for a
    /// unique constraint with a condition or expressions otherwise.
    func uniqueStatement(_ model: Model, _ names: [String], in fields: FieldList, name: String? = nil,
                         expressions: [SQLFragment] = [], condition: SQLFragment? = nil) throws -> DeferredStatement {
        for fragment in expressions + (condition.map { [$0] } ?? []) {
            try requireColumns(of: fragment, in: fields, of: model, "the unique constraint \(pythonRepr(name ?? ""))")
        }
        return DeferredStatement(
            table: model.tableName,
            name: name.map { .fixed($0) } ?? .generated(suffix: "_uniq"),
            columns: try names.map { try columnName($0, in: fields, of: model) },
            expressions: expressions,
            condition: condition,
            unique: true
        )
    }
}

// MARK: - Indexes

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor.add_index
    /// Creates an index of a model.
    package func addIndex(_ model: Model, _ index: Index) throws {
        try execute(indexStatement(model, index, in: model.effectiveFields).sql())
    }

    // Django: BaseDatabaseSchemaEditor.remove_index and _delete_index_sql
    /// Drops an index of a model.
    package func removeIndex(_ model: Model, _ index: Index) throws {
        // Remove all deferred statements referencing the deleted index.
        deferredSQL.removeAll { $0.referencesIndex(model.tableName, index.name) }
        try dropIndex(model.tableName, index.name)
    }

    // Django: BaseDatabaseSchemaEditor.rename_index
    /// Renames an index. SQLite cannot rename one, so it is dropped and created again.
    package func renameIndex(_ model: Model, _ old: Index, _ new: Index) throws {
        try removeIndex(model, old)
        try addIndex(model, new)
    }

    private func dropIndex(_ table: String, _ name: String) throws {
        try Self.requireRenderable(table)
        try Self.requireRenderable(name)
        try execute(Table(table).dropIndex(named: name))
    }

    // Django: BaseDatabaseSchemaEditor.alter_unique_together
    /// Deals with a model changing its `unique_together`.
    ///
    /// - Parameters:
    ///   - model: The model after the change.
    ///   - old: The sets of fields that were unique together.
    ///   - new: The sets of fields that are unique together now.
    package func alterUniqueTogether(_ model: Model, _ old: [[String]], _ new: [[String]]) throws {
        // Deleted uniques
        for names in Self.difference(old, new) {
            try deleteComposedIndex(model, names, unique: true)
        }
        // Created uniques
        for names in Self.difference(new, old) {
            try execute(uniqueStatement(model, names, in: model.effectiveFields).sql())
        }
    }

    // Django: BaseDatabaseSchemaEditor.alter_index_together
    /// Deals with a model changing its `index_together`.
    ///
    /// - Parameters:
    ///   - model: The model after the change.
    ///   - old: The sets of fields that were indexed together.
    ///   - new: The sets of fields that are indexed together now.
    package func alterIndexTogether(_ model: Model, _ old: [[String]], _ new: [[String]]) throws {
        // Deleted indexes
        for names in Self.difference(old, new) {
            try deleteComposedIndex(model, names, unique: false)
        }
        // Created indexes
        for names in Self.difference(new, old) {
            let fields = model.effectiveFields
            let columns = try names.map { try columnName($0, in: fields, of: model) }
            try execute(DeferredStatement(table: model.tableName, name: .generated(suffix: "_idx"), columns: columns).sql())
        }
    }

    /// The elements of `lhs` that `rhs` lacks, once each, in the order of `lhs`. Django subtracts
    /// Python sets, whose order is not defined.
    private static func difference(_ lhs: [[String]], _ rhs: [[String]]) -> [[String]] {
        var result = [[String]]()
        for element in lhs where !rhs.contains(element) && !result.contains(element) {
            result.append(element)
        }
        return result
    }

    // Django: BaseDatabaseSchemaEditor._delete_composed_index
    /// Drops the index behind a `unique_together` or `index_together` entry.
    private func deleteComposedIndex(_ model: Model, _ names: [String], unique: Bool) throws {
        let table = model.tableName
        let fields = model.effectiveFields
        let columns = try names.map { try columnName($0, in: fields, of: model) }
        // The constraint may still be deferred. This happens when CreateModel with unique_together is
        // followed by AlterUniqueTogether in the same migration. index_together is not affected,
        // because its indexes are created immediately.
        if unique, let pending = deferredSQL.firstIndex(where: { statement in
            statement.referencesTable(table) && statement.columns == columns &&
                columns.allSatisfy { statement.referencesColumn(table, $0) }
        }) {
            deferredSQL.remove(at: pending)
            return
        }
        // Look the index up by its columns, ignoring the names of declared indexes and constraints.
        let declared = Set(model.constraints.map(\.name) + model.indexes.map(\.name))
        var found = try constraintNames(model, columns: columns, unique: unique, primaryKey: unique ? false : nil,
                                        index: unique ? nil : true, exclude: declared)
        if unique, found.contains(Self.createIndexName(table, columns, suffix: "_uniq")) {
            // Several constraints may cover the same fields: prefer the one named like a unique_together.
            found = [Self.createIndexName(table, columns, suffix: "_uniq")]
        }
        guard found.count == 1 else {
            throw MigrationError.invalid(
                "Found wrong number (\(found.count)) of constraints for \(table)(\(columns.joined(separator: ", ")))"
            )
        }
        try dropIndex(table, found[0])
    }

    // Django: BaseDatabaseSchemaEditor._constraint_names
    /// The names of the constraints and indexes of a model's table that match every given condition.
    ///
    /// While SQL is only collected, a table that an earlier statement renamed is looked up under the
    /// name it still has.
    package func constraintNames(_ model: Model, columns: [String]? = nil, unique: Bool? = nil,
                                 primaryKey: Bool? = nil, index: Bool? = nil, foreignKey: Bool? = nil,
                                 check: Bool? = nil, exclude: Set<String> = []) throws -> [String] {
        try introspection.constraintNames(table: existingTableName(model.tableName), columns: columns, unique: unique,
                                          primaryKey: primaryKey, index: index, foreignKey: foreignKey, check: check,
                                          exclude: exclude)
    }
}
