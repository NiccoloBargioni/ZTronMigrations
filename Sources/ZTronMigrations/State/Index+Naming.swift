import Foundation

extension Index {
    // Django: django.db.models.indexes.Index.suffix
    /// The suffix of a generated index name.
    package static let nameSuffix = "idx"

    // Django: django.db.models.indexes.Index.max_name_length
    /// The longest name `setName(with:suffix:)` generates.
    package static let maxNameLength = 30

    // Django: django.db.models.indexes.Index.set_name_with_model
    /// Gives the index a generated name that is unique for its table and columns.
    ///
    /// The name has three parts: the table name (11 characters), the first column name (7 characters),
    /// and a digest of the table, the columns and their order followed by the suffix. Each part is cut
    /// to its size, so that the whole fits `maxNameLength`.
    ///
    /// - Parameters:
    ///   - model: The model the index belongs to. Its table and the columns of its fields go into the name.
    ///   - suffix: The end of the name. Django's index subclasses have suffixes of their own.
    /// - Throws: `MigrationError.invalid` when the index has no fields, names a field the model does
    ///   not have, or the suffix makes the name longer than `maxNameLength`.
    package mutating func setName(with model: Model, suffix: String = Index.nameSuffix) throws {
        let tableName = splitIdentifier(model.tableName).name
        let fields = model.effectiveFields
        let columnNames = try fieldsOrders.map { order -> String in
            guard let field = fields[order.name] else {
                throw MigrationError.invalid("\(model.name) has no field named '\(order.name)'")
            }
            return field.column(named: order.name)
        }
        guard let firstColumn = columnNames.first else {
            throw MigrationError.invalid("An index must be named to use expressions.")
        }
        let columnNamesWithOrder = zip(columnNames, fieldsOrders).map { column, order in
            order.descending ? "-\(column)" : column
        }
        // The length of the parts of the name is based on the default max length of 30 characters.
        let hashData = [tableName] + columnNamesWithOrder + [suffix]
        var name = "\(prefix(tableName, 11))_\(prefix(firstColumn, 7))_\(namesDigest(hashData, length: 6))_\(suffix)"
        guard name.unicodeScalars.count <= Index.maxNameLength else {
            throw MigrationError.invalid(
                "Index too long for multiple database support. Is self.suffix longer than 3 characters?"
            )
        }
        if let first = name.unicodeScalars.first, first == "_" || isPythonDigit(first) {
            name = "D" + String(name.unicodeScalars.dropFirst())
        }
        self.name = name
    }
}

/// Python: `text[:length]`, which counts code points.
private func prefix(_ text: String, _ length: Int) -> String {
    String(text.unicodeScalars.prefix(length))
}

/// Python: `str.isdigit()` for one character.
private func isPythonDigit(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.numericType == .decimal || scalar.properties.numericType == .digit
}

// Django: django.db.backends.utils.split_identifier
/// Splits a SQL identifier into its namespace and its name, without their quotes.
package func splitIdentifier(_ identifier: String) -> (namespace: String, name: String) {
    let quotes = CharacterSet(charactersIn: "\"")
    let parts = identifier.components(separatedBy: "\".\"")
    guard parts.count == 2 else {
        return ("", identifier.trimmingCharacters(in: quotes))
    }
    return (parts[0].trimmingCharacters(in: quotes), parts[1].trimmingCharacters(in: quotes))
}
