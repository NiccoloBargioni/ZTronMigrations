import SQLite

/// A SQL fragment captured from a type-safe expression: a template with `?` placeholders, and the
/// values that fill them.
///
/// The two are kept apart because the fork renders unbound statements with a compiler that treats
/// every `?` in a template as a placeholder. Equality and hashing are on the rendered SQL.
package struct SQLFragment: Hashable, Sendable, Expressible, CustomStringConvertible {
    /// The SQL text, with one `?` per binding.
    package let template: String

    /// The values of the placeholders, in order.
    package let bindings: [Binding?]

    /// Captures an expression built with the SQLite.swift DSL.
    package init(_ expressible: Expressible) {
        let expression = expressible.expression
        self.template = expression.template
        self.bindings = expression.bindings
    }

    /// Creates a fragment from its parts.
    ///
    /// The label keeps it apart from `init(_:)`, which would take a bare string as a bound text value.
    package init(sql template: String, _ bindings: [Binding?] = []) {
        self.template = template
        self.bindings = bindings
    }

    package var expression: SQLite.Expression<Void> {
        SQLite.Expression<Void>(template, bindings)
    }

    /// `true` when the template has exactly one `?` per binding and every binding can be rendered.
    package var isValid: Bool {
        template.filter { $0 == "?" }.count == bindings.count && bindings.allSatisfy { quoteValue($0) != nil }
    }

    /// The fragment with its bindings inlined as literals. A placeholder without a binding stays a `?`.
    package var sql: String {
        var remaining = bindings[...]
        var result = ""
        for character in template {
            if character == "?", let binding = remaining.first {
                remaining = remaining.dropFirst()
                result += quoteValue(binding) ?? "?"
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// The fragment with the identifier tokens that name the column `old` naming `new` instead, which
    /// is what SQLite does to the SQL of a table when one of its columns is renamed. A bare word in
    /// front of `(` is a function, and is left alone.
    package func renaming(_ old: String, to new: String) -> SQLFragment {
        let folded = old.lowercased()
        let tokens = SQLTokenizer.tokens(template)
        let renamed = tokens.enumerated().map { index, token -> String in
            guard token.name == folded else {
                return token.text
            }
            let next = tokens[(index + 1)...].first { $0.kind != .whitespace && $0.kind != .comment }
            return token.kind == .word && next?.text == "(" ? token.text : quoteName(new)
        }
        return SQLFragment(sql: renamed.joined(), bindings)
    }

    package var description: String {
        sql
    }

    package static func == (lhs: SQLFragment, rhs: SQLFragment) -> Bool {
        lhs.sql == rhs.sql
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(sql)
    }
}

/// `true` when two bound values render to the same SQL literal.
package func sameLiteral(_ lhs: Binding?, _ rhs: Binding?) -> Bool {
    quoteValue(lhs) == quoteValue(rhs)
}
