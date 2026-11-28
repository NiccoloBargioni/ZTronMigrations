import Foundation
import SQLite
import ZTronMigrations

// Django: django.db.migrations.serializer
/// Turns declaration values back into the Swift source that declares them, in the chained form a
/// client would write by hand.
package enum SwiftSource {
    // MARK: - Literals

    /// A Swift string literal.
    package static func string(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "\0": result += "\\0"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    result += "\\u{\(String(scalar.value, radix: 16))}"
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }

    /// A list of string literals without brackets: `"a", "b"`.
    package static func strings(_ values: [String]) -> String {
        values.map(string).joined(separator: ", ")
    }

    /// An array of string literals: `["a", "b"]`.
    package static func array(_ values: [String]) -> String {
        "[" + strings(values) + "]"
    }

    /// A bound value as a Swift expression of type `Binding?`.
    package static func binding(_ value: Binding?) throws -> String {
        guard let value else { return "nil" }
        switch value {
        case let bool as Bool:
            return bool ? "true" : "false"
        case let integer as Int64:
            return String(integer)
        case let integer as Int:
            return String(integer)
        case let double as Double:
            return self.double(double)
        case let text as String:
            return string(text)
        case let blob as Blob:
            return "Blob(bytes: [\(blob.bytes.map { String($0) }.joined(separator: ", "))])"
        default:
            throw MigrationError.invalid("Cannot serialize: \(value)")
        }
    }

    /// A `Double` as Swift source. `String(describing:)` gives `inf`, `-inf` and `nan` for the values
    /// that are not finite, which are not Swift.
    package static func double(_ value: Double) -> String {
        if value.isNaN {
            return "Double.nan"
        }
        if value.isInfinite {
            return value < 0 ? "-Double.infinity" : "Double.infinity"
        }
        return String(describing: value)
    }

    /// A fragment as an expression of the fork: `SQLite.Expression<Bool>("(\"position\" >= ?)", [0])`.
    package static func expression(_ fragment: SQLFragment, as type: String = "Bool") throws -> String {
        let bindings = try fragment.bindings.map(binding).joined(separator: ", ")
        return "SQLite.Expression<\(type)>(\(string(fragment.template)), [\(bindings)])"
    }

    /// A referential action: `.cascade`.
    package static func action(_ action: TableBuilder.Dependency) -> String {
        switch action {
        case .noAction: ".noAction"
        case .restrict: ".restrict"
        case .setNull: ".setNull"
        case .setDefault: ".setDefault"
        case .cascade: ".cascade"
        }
    }

    /// When a foreign key is checked: `.initiallyDeferred`, or `nil`.
    package static func deferrable(_ mode: Deferrable?) -> String {
        switch mode {
        case .initiallyDeferred?: ".initiallyDeferred"
        case .initiallyImmediate?: ".initiallyImmediate"
        case nil: "nil"
        }
    }

    /// An option value: a literal, or an array literal of them.
    package static func option(_ value: OptionValue) -> String {
        switch value {
        case .string(let text): string(text)
        case .integer(let integer): String(integer)
        case .double(let double): double.isFinite ? String(describing: double) : ".double(\(self.double(double)))"
        case .bool(let bool): bool ? "true" : "false"
        case .list(let values): "[" + values.map(option).joined(separator: ", ") + "]"
        }
    }

    // MARK: - Indexes and constraints

    /// `Index("name", on: "a", "-b").where(...)`.
    package static func index(_ index: Index) throws -> String {
        var source = "Index(\(string(index.name))"
        if index.expressions.isEmpty {
            source += index.fields.isEmpty ? ", on: [])" : ", on: \(strings(index.fields)))"
        } else {
            source += ", expressions: \(try index.expressions.map { try expression($0, as: "Void") }.joined(separator: ", ")))"
        }
        if let condition = index.condition {
            source += ".where(\(try expression(condition)))"
        }
        return source
    }

    /// `.check("name", ...)`, `.unique("name", "a", "b")` or `.foreignKey("name", ...)`: the form that
    /// follows `Model` as a chained call and `Constraint` as a static member.
    package static func constraint(_ constraint: Constraint) throws -> String {
        let name = string(constraint.name)
        switch constraint.kind {
        case .check(let condition):
            return ".check(\(name), \(try expression(condition)))"
        case .unique(let fields, let expressions, let condition):
            let predicate = try condition.map { ", where: \(try expression($0))" } ?? ""
            if !expressions.isEmpty {
                let list = try expressions.map { try expression($0, as: "Void") }.joined(separator: ", ")
                return ".unique(\(name), expressions: [\(list)]\(predicate))"
            }
            return condition == nil && !fields.isEmpty
                ? ".unique(\(name), \(strings(fields)))"
                : ".unique(\(name), \(array(fields))\(predicate))"
        case .foreignKey(let key):
            var source = ".foreignKey(\(name), \(array(key.fields)), references: \(string(key.to)), \(array(key.toFields))"
            source += key.onUpdate.map { ", onUpdate: \(action($0))" } ?? ""
            source += key.onDelete.map { ", onDelete: \(action($0))" } ?? ""
            source += key.deferrable.map { ", deferrable: \(deferrable($0))" } ?? ""
            return source + ")"
        }
    }

    /// `true` when a model can declare the constraint with its own shorthand (`.check`, `.unique`,
    /// `.foreignKey`) rather than through `.constraint(...)`.
    package static func hasModelShorthand(_ constraint: Constraint) -> Bool {
        if case .unique(let fields, let expressions, let condition) = constraint.kind {
            return expressions.isEmpty && condition == nil && !fields.isEmpty
        }
        return true
    }
}
