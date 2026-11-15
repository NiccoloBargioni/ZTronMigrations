import SQLite

/// An index of a model.
///
///     Index("gallery_tool_position_idx", on: "tool", "-position")
///     Index("gallery_active_idx", on: "tool").where(position >= 0)
///     Index("gallery_lower_name_idx", expressions: name.lowercaseString)
public struct Index: Equatable, Sendable {
    /// The name of the index. Empty until `setName(with:)` ran for an index derived from columns.
    package var name: String

    /// Field names; a leading `-` means descending, as in Django.
    package var fields: [String]

    /// Indexed expressions. Mutually exclusive with `fields`.
    package var expressions: [SQLFragment]

    /// The predicate of a partial index.
    package var condition: SQLFragment?

    package init(name: String, fields: [String] = [], expressions: [SQLFragment] = [], condition: SQLFragment? = nil) {
        self.name = name
        self.fields = fields
        self.expressions = expressions
        self.condition = condition
    }

    /// An index on fields.
    ///
    /// - Parameters:
    ///   - name: The name of the index.
    ///   - fields: The indexed fields. Prefix a name with `-` for descending order.
    public init(_ name: String, on fields: String...) {
        self.init(name: name, fields: fields)
    }

    /// An index on fields.
    ///
    /// - Parameters:
    ///   - name: The name of the index.
    ///   - fields: The indexed fields. Prefix a name with `-` for descending order.
    public init(_ name: String, on fields: [String]) {
        self.init(name: name, fields: fields)
    }

    /// An index on expressions.
    ///
    /// - Parameters:
    ///   - name: The name of the index.
    ///   - expressions: The indexed expressions, written with the SQLite.swift DSL.
    public init(_ name: String, expressions: Expressible...) {
        self.init(name: name, expressions: expressions.map { SQLFragment($0) })
    }

    /// Makes the index partial.
    ///
    /// - Parameter condition: The rows the index covers.
    /// - Returns: A copy of the index.
    public func `where`(_ condition: Expressible) -> Index {
        var copy = self
        copy.condition = SQLFragment(condition)
        return copy
    }

    // Django: django.db.models.indexes.Index.fields_orders
    /// The fields without their `-` prefix, each with `true` when it is descending.
    package var fieldsOrders: [(name: String, descending: Bool)] {
        fields.map { field in
            field.hasPrefix("-") ? (String(field.dropFirst()), true) : (field, false)
        }
    }

    /// The field names without their `-` prefix.
    package var fieldNames: [String] {
        fieldsOrders.map(\.name)
    }
}
