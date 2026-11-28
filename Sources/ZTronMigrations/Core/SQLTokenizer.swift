import Foundation
import SQLite

/// One lexical element of a SQL text.
package struct SQLToken: Equatable, Sendable {
    package enum Kind: Equatable, Sendable {
        case whitespace
        case comment
        /// A bare word: an identifier or a keyword.
        case word
        /// A quoted identifier: `"a"`, `` `a` `` or `[a]`.
        case identifier
        /// A string or blob literal.
        case string
        case number
        /// `?`, `?NNN`, `:name`, `@name` or `$name`.
        case parameter
        case punctuation
    }

    package let kind: Kind

    /// The token as written.
    package let text: String

    /// The name a `word` or `identifier` token stands for, without quotes, in lower case.
    package var name: String? {
        switch kind {
        case .word:
            return text.lowercased()
        case .identifier:
            // By scalar: a quote followed by a combining mark is still a quote for SQLite.
            let scalars = Array(text.unicodeScalars)
            guard let open = scalars.first else { return nil }
            let close: Unicode.Scalar = open == "[" ? "]" : open
            var inner = String.UnicodeScalarView()
            var index = 1
            while index < scalars.count - 1 {
                inner.append(scalars[index])
                // A doubled closing quote stands for one.
                index += scalars[index] == close && index + 1 < scalars.count - 1 && scalars[index + 1] == close ? 2 : 1
            }
            return String(inner).lowercased()
        default:
            return nil
        }
    }
}

/// A small SQL tokenizer.
///
/// It has four users: the scan for identifiers that decides which triggers and views depend on a
/// table, comment stripping and statement splitting for `runSQL`, and placeholder substitution when
/// SQL is collected instead of executed.
///
/// It reads Unicode scalars with SQLite's character classes (tokenize.c): only the ASCII space
/// characters separate tokens, only `0` to `9` start a number, and every character outside ASCII is
/// part of an identifier, whatever Unicode calls it. `col·leccions` is one name, as it is for SQLite.
package enum SQLTokenizer {
    package static func tokens(_ sql: String) -> [SQLToken] {
        let scalars = Array(sql.unicodeScalars)
        var tokens = [SQLToken]()
        var index = 0
        while index < scalars.count {
            let start = index
            let kind = scan(scalars, &index)
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars[start..<index])
            tokens.append(SQLToken(kind: kind, text: String(text)))
        }
        return tokens
    }

    private static func scan(_ scalars: [Unicode.Scalar], _ index: inout Int) -> SQLToken.Kind {
        let scalar = scalars[index]
        let next = index + 1 < scalars.count ? scalars[index + 1] : nil
        if isSpace(scalar) {
            advance(scalars, &index) { isSpace($0) }
            return .whitespace
        }
        if scalar == "-", next == "-" {
            advance(scalars, &index) { !isNewline($0) }
            return .comment
        }
        if scalar == "/", next == "*" {
            index += 2
            while index < scalars.count {
                if scalars[index] == "*", index + 1 < scalars.count, scalars[index + 1] == "/" {
                    index += 2
                    break
                }
                index += 1
            }
            return .comment
        }
        if scalar == "'" || ((scalar == "x" || scalar == "X") && next == "'") {
            index += scalar == "'" ? 0 : 1
            quoted(scalars, &index, closing: "'")
            return .string
        }
        if scalar == "\"" || scalar == "`" {
            quoted(scalars, &index, closing: scalar)
            return .identifier
        }
        if scalar == "[" {
            advance(scalars, &index) { $0 != "]" }
            index = min(index + 1, scalars.count)
            return .identifier
        }
        return scanUnquoted(scalars, &index, scalar, next)
    }

    private static func scanUnquoted(_ scalars: [Unicode.Scalar], _ index: inout Int, _ scalar: Unicode.Scalar,
                                     _ next: Unicode.Scalar?) -> SQLToken.Kind {
        if isDigit(scalar) || (scalar == "." && next.map(isDigit) == true) {
            index += 1
            while index < scalars.count {
                let current = scalars[index]
                let previous = scalars[index - 1]
                let exponentSign = (current == "+" || current == "-") && (previous == "e" || previous == "E")
                guard isWordStart(current) && current != "_" || isDigit(current) || current == "." || exponentSign else {
                    break
                }
                index += 1
            }
            return .number
        }
        if isWordStart(scalar) {
            advance(scalars, &index) { isWordPart($0) }
            return .word
        }
        if scalar == "?" {
            index += 1
            advance(scalars, &index) { isDigit($0) }
            return .parameter
        }
        if scalar == ":" || scalar == "@" || scalar == "$", let next, isWordStart(next) {
            index += 1
            advance(scalars, &index) { isWordPart($0) }
            return .parameter
        }
        index += 1
        return .punctuation
    }

    /// SQLite's `sqlite3Isspace`: the space and the five ASCII control characters from tab to return.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || (0x09...0x0D).contains(scalar.value)
    }

    /// What ends a `--` comment: the line breaks `Character.isNewline` knows, as before.
    private static func isNewline(_ scalar: Unicode.Scalar) -> Bool {
        (0x0A...0x0D).contains(scalar.value) || scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        (0x30...0x39).contains(scalar.value)
    }

    /// A letter of the ASCII alphabet, `_`, or any character outside ASCII: SQLite's `IdChar` without
    /// the digits and `$`.
    private static func isWordStart(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value | 0x20
        return (0x61...0x7A).contains(value) && scalar.value < 0x80 || scalar == "_" || scalar.value >= 0x80
    }

    private static func isWordPart(_ scalar: Unicode.Scalar) -> Bool {
        isWordStart(scalar) || isDigit(scalar) || scalar == "$"
    }

    private static func advance(_ scalars: [Unicode.Scalar], _ index: inout Int, while condition: (Unicode.Scalar) -> Bool) {
        while index < scalars.count, condition(scalars[index]) {
            index += 1
        }
    }

    /// Consumes a quoted run that starts at `index`, where a doubled closing quote is an escape.
    private static func quoted(_ scalars: [Unicode.Scalar], _ index: inout Int, closing: Unicode.Scalar) {
        index += 1
        while index < scalars.count {
            if scalars[index] == closing {
                if index + 1 < scalars.count, scalars[index + 1] == closing {
                    index += 2
                    continue
                }
                index += 1
                return
            }
            index += 1
        }
    }
}

// MARK: - Identifier scan

/// Every name `sql` mentions as an identifier token, in lower case.
///
/// The scan is conservative on purpose: keywords and aliases are included, so a name can be found
/// that is not a reference. It cannot miss a correctly quoted or unquoted identifier.
package func sqlIdentifiers(in sql: String) -> Set<String> {
    Set(SQLTokenizer.tokens(sql).compactMap(\.name))
}

/// `true` when `sql` mentions `name` as an identifier token, ignoring case.
package func sqlMentions(_ sql: String, _ name: String) -> Bool {
    sqlIdentifiers(in: sql).contains(name.lowercased())
}

// MARK: - Scripts

/// `sql` without its comments. A comment between two tokens becomes one space.
package func strippingSQLComments(_ sql: String) -> String {
    var result = ""
    for token in SQLTokenizer.tokens(sql) {
        if token.kind == .comment {
            if let last = result.last, !last.isWhitespace {
                result.append(" ")
            }
        } else {
            result += token.text
        }
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

// Django: django.db.backends.base.operations.BaseDatabaseOperations.prepare_sql_script
/// Splits a script into its statements, without comments.
///
/// A candidate ends at a `;` outside quotes and comments and is accepted when `isComplete` agrees,
/// which is how a `CREATE TRIGGER` body stays one statement.
///
/// - Parameters:
///   - script: One or more statements.
///   - isComplete: Whether a text ends a complete statement; `Connection.isComplete` in production.
/// - Returns: The statements, each with its terminating `;` if the script had one.
package func splitSQLStatements(_ script: String,
                                isComplete: (String) -> Bool = Connection.isComplete) -> [String] {
    var statements = [String]()
    var current = ""
    func flush() {
        let statement = strippingSQLComments(current)
        if !statement.isEmpty, statement != ";" {
            statements.append(statement)
        }
        current = ""
    }
    for token in SQLTokenizer.tokens(script) {
        current += token.text
        if token.kind == .punctuation, token.text == ";", isComplete(current) {
            flush()
        }
    }
    flush()
    return statements
}

/// The number SQLite gives each parameter of a statement, in the order the tokens are met
/// (https://www.sqlite.org/lang_expr.html#varparam): a bare `?` takes one more than the highest
/// number so far, `?NNN` takes NNN, and a name takes the number of its first occurrence.
private struct SQLParameterNumbers {
    private var named = [String: Int]()

    /// The highest number so far, which is how many values the statement expects.
    private(set) var highest = 0

    /// The number of the parameter `token`, or `nil` for `?0` and other numbers SQLite refuses.
    mutating func number(of token: SQLToken) -> Int? {
        let number: Int?
        if token.text == "?" {
            number = highest + 1
        } else if token.text.hasPrefix("?") {
            number = Int(token.text.dropFirst()).flatMap { $0 > 0 ? $0 : nil }
        } else if let known = named[token.text] {
            number = known
        } else {
            number = highest + 1
            named[token.text] = number
        }
        highest = max(highest, number ?? 0)
        return number
    }
}

/// The number of values `sql` expects: its highest parameter number, outside quotes and comments.
package func sqlPlaceholderCount(_ sql: String) -> Int {
    var numbers = SQLParameterNumbers()
    for token in SQLTokenizer.tokens(sql) where token.kind == .parameter {
        _ = numbers.number(of: token)
    }
    return numbers.highest
}

/// `sql` with each parameter replaced by the literal of the value SQLite binds to it, for collected SQL.
///
/// - Returns: `nil` when the statement expects another number of values than `bindings` has, or a
///   binding cannot be rendered.
package func inliningSQLParameters(_ sql: String, _ bindings: [Binding?]) -> String? {
    var numbers = SQLParameterNumbers()
    var result = ""
    for token in SQLTokenizer.tokens(sql) {
        guard token.kind == .parameter else {
            result += token.text
            continue
        }
        guard let number = numbers.number(of: token), number <= bindings.count,
              let literal = quoteValue(bindings[number - 1]) else {
            return nil
        }
        result += literal
    }
    return numbers.highest == bindings.count ? result : nil
}
