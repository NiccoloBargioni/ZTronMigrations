import SQLite

/// A SQL fragment captured from a type-safe expression: a template with `?` placeholders, and the
/// values that fill them.
///
/// The two are kept apart, as the fork keeps them: it fills each placeholder with the next value only
/// when it renders a statement, and traps on a placeholder with no value left. Equality and hashing
/// are on the rendered SQL.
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
    /// is what SQLite does to the SQL of a table when one of its columns is renamed.
    ///
    /// A token spelled like the column is left alone where it cannot be the column: a bare word in
    /// front of `(` is a function, a bare SQLite keyword is the keyword (`DESC`, `END`), what follows
    /// `AS` is the type of a `CAST`, what follows `COLLATE` is a collation, and what stands in front of
    /// a `.` is a table. A column that has the name of a keyword is found when it is quoted, as the
    /// fragments the DSL builds quote every column.
    package func renaming(_ old: String, to new: String) -> SQLFragment {
        let folded = old.lowercased()
        let tokens = SQLTokenizer.tokens(template)
        let significant = tokens.indices.filter { tokens[$0].kind != .whitespace && tokens[$0].kind != .comment }
        var texts = tokens.map(\.text)
        for (position, index) in significant.enumerated() where tokens[index].name == folded {
            let isBare = tokens[index].kind == .word
            let next = position + 1 < significant.count ? tokens[significant[position + 1]] : nil
            // The words in front of the token, nearest first, up to the first token that is not a bare word.
            let wordsBefore = significant[..<position].reversed().prefix { tokens[$0].kind == .word }
                .map { tokens[$0].text.lowercased() }
            let isFunction = isBare && next?.text == "("
            let isKeyword = isBare && sqliteKeywords.contains(folded)
            let isTypeName = wordsBefore.contains("as")
            let isCollation = wordsBefore.first == "collate"
            let isQualifier = next?.text == "."
            if !isFunction, !isKeyword, !isTypeName, !isCollation, !isQualifier {
                texts[index] = quoteName(new)
            }
        }
        return SQLFragment(sql: texts.joined(), bindings)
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

/// The keywords of SQLite 3.54, in lower case (https://www.sqlite.org/lang_keywords.html, the list
/// `sqlite3_keyword_name` gives). A bare word spelled like one is read as the keyword wherever the
/// grammar allows it.
let sqliteKeywords: Set<String> = [
    "abort", "action", "add", "after", "all", "alter", "always", "analyze", "and", "as", "asc", "attach",
    "autoincrement", "before", "begin", "between", "by", "cascade", "case", "cast", "check", "collate", "column",
    "commit", "conflict", "constraint", "create", "cross", "current", "current_date", "current_time",
    "current_timestamp", "database", "default", "deferrable", "deferred", "delete", "desc", "detach", "distinct",
    "do", "drop", "each", "else", "end", "escape", "except", "exclude", "exclusive", "exists", "explain", "fail",
    "filter", "first", "following", "for", "foreign", "from", "full", "generated", "glob", "group", "groups",
    "having", "if", "ignore", "immediate", "in", "index", "indexed", "initially", "inner", "insert", "instead",
    "intersect", "into", "is", "isnull", "join", "key", "last", "left", "like", "limit", "match", "materialized",
    "natural", "no", "not", "nothing", "notnull", "null", "nulls", "of", "offset", "on", "or", "order", "others",
    "outer", "over", "partition", "plan", "pragma", "preceding", "primary", "query", "raise", "range", "recursive",
    "references", "regexp", "reindex", "release", "rename", "replace", "restrict", "returning", "right", "rollback",
    "row", "rows", "savepoint", "select", "set", "table", "temp", "temporary", "then", "ties", "to", "transaction",
    "trigger", "unbounded", "union", "unique", "update", "using", "vacuum", "values", "view", "virtual", "when",
    "where", "window", "with", "without"
]
