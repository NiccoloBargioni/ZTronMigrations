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
            guard let open = text.first else { return nil }
            let close: Character = open == "[" ? "]" : open
            let inner = text.dropFirst().dropLast()
            return inner.replacingOccurrences(of: "\(close)\(close)", with: "\(close)").lowercased()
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
package enum SQLTokenizer {
    package static func tokens(_ sql: String) -> [SQLToken] {
        let characters = Array(sql)
        var tokens = [SQLToken]()
        var index = 0
        while index < characters.count {
            let start = index
            let kind = scan(characters, &index)
            tokens.append(SQLToken(kind: kind, text: String(characters[start..<index])))
        }
        return tokens
    }

    private static func scan(_ characters: [Character], _ index: inout Int) -> SQLToken.Kind {
        let character = characters[index]
        let next = index + 1 < characters.count ? characters[index + 1] : nil
        if character.isWhitespace {
            advance(characters, &index) { $0.isWhitespace }
            return .whitespace
        }
        if character == "-", next == "-" {
            advance(characters, &index) { !$0.isNewline }
            return .comment
        }
        if character == "/", next == "*" {
            index += 2
            while index < characters.count {
                if characters[index] == "*", index + 1 < characters.count, characters[index + 1] == "/" {
                    index += 2
                    break
                }
                index += 1
            }
            return .comment
        }
        if character == "'" || ((character == "x" || character == "X") && next == "'") {
            index += character == "'" ? 0 : 1
            quoted(characters, &index, closing: "'")
            return .string
        }
        if character == "\"" || character == "`" {
            quoted(characters, &index, closing: character)
            return .identifier
        }
        if character == "[" {
            advance(characters, &index) { $0 != "]" }
            index = min(index + 1, characters.count)
            return .identifier
        }
        return scanUnquoted(characters, &index, character, next)
    }

    private static func scanUnquoted(_ characters: [Character], _ index: inout Int, _ character: Character,
                                     _ next: Character?) -> SQLToken.Kind {
        if character.isNumber || (character == "." && next?.isNumber == true) {
            index += 1
            while index < characters.count {
                let current = characters[index]
                let exponentSign = (current == "+" || current == "-") && "eE".contains(characters[index - 1])
                guard current.isLetter || current.isNumber || current == "." || exponentSign else { break }
                index += 1
            }
            return .number
        }
        if isWordStart(character) {
            advance(characters, &index) { isWordPart($0) }
            return .word
        }
        if character == "?" {
            index += 1
            advance(characters, &index) { $0.isNumber }
            return .parameter
        }
        if ":@$".contains(character), let next, isWordStart(next) {
            index += 1
            advance(characters, &index) { isWordPart($0) }
            return .parameter
        }
        index += 1
        return .punctuation
    }

    private static func isWordStart(_ character: Character) -> Bool {
        character.isLetter || character == "_"
    }

    private static func isWordPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
    }

    private static func advance(_ characters: [Character], _ index: inout Int, while condition: (Character) -> Bool) {
        while index < characters.count, condition(characters[index]) {
            index += 1
        }
    }

    /// Consumes a quoted run that starts at `index`, where a doubled closing quote is an escape.
    private static func quoted(_ characters: [Character], _ index: inout Int, closing: Character) {
        index += 1
        while index < characters.count {
            if characters[index] == closing {
                if index + 1 < characters.count, characters[index + 1] == closing {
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

/// The number of `?` placeholders `sql` contains outside quotes and comments.
package func sqlPlaceholderCount(_ sql: String) -> Int {
    SQLTokenizer.tokens(sql).filter { $0.kind == .parameter }.count
}

/// `sql` with each placeholder replaced by the literal of its binding, for collected SQL.
///
/// - Returns: `nil` when the number of placeholders differs from the number of bindings or a binding
///   cannot be rendered.
package func inliningSQLParameters(_ sql: String, _ bindings: [Binding?]) -> String? {
    var remaining = bindings[...]
    var result = ""
    for token in SQLTokenizer.tokens(sql) {
        guard token.kind == .parameter else {
            result += token.text
            continue
        }
        guard let binding = remaining.first, let literal = quoteValue(binding) else {
            return nil
        }
        remaining = remaining.dropFirst()
        result += literal
    }
    return remaining.isEmpty ? result : nil
}
