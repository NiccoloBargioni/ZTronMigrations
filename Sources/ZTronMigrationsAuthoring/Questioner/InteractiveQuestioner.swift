import Foundation
import SQLite
import ZTronMigrations

// Django: django.db.migrations.questioner.InteractiveMigrationQuestioner
/// Asks on a terminal, with Django's prompts and choices.
///
/// Where Django evaluates a Python expression, a one-off default is entered as one SQL literal:
/// a number, `'text'`, `X'blob'`, `NULL`, `TRUE`, `FALSE`, `CURRENT_TIMESTAMP`, `CURRENT_DATE` or
/// `CURRENT_TIME`.
public struct InteractiveQuestioner: MigrationQuestioner {
    private let prompt: any PromptIO
    private let now: @Sendable () -> Date

    /// Creates the questioner.
    ///
    /// - Parameter prompt: The terminal to talk to; standard input and output by default.
    public init(_ prompt: any PromptIO = TerminalPrompt()) {
        self.init(prompt, now: { Date() })
    }

    /// Creates a questioner with a fixed clock, so that `CURRENT_TIMESTAMP` is testable.
    package init(_ prompt: any PromptIO, now: @escaping @Sendable () -> Date) {
        self.prompt = prompt
        self.now = now
    }

    private static let provideDefault =
        "Provide a one-off default now (will be set on all existing rows with a null value for this column)"

    private var cancelled: MigrationError {
        .command("Cancelled.", exitCode: 1)
    }

    private func quit(_ what: String) -> MigrationError {
        .command("Quit: \(what) and run again.", exitCode: 3)
    }

    private func line(_ text: String) {
        prompt.write(text + "\n")
    }

    // Django: InteractiveMigrationQuestioner._boolean_input
    private func booleanInput(_ question: String, default fallback: Bool) -> Bool {
        prompt.write("\(question) ")
        guard var result = prompt.readLine() else {
            return fallback
        }
        if result.isEmpty {
            return fallback
        }
        while result.isEmpty || !"yn".contains(result.prefix(1).lowercased()) {
            prompt.write("Please answer yes or no: ")
            guard let next = prompt.readLine() else {
                return fallback
            }
            result = next
        }
        return result.prefix(1).lowercased() == "y"
    }

    // Django: InteractiveMigrationQuestioner._choice_input
    private func choiceInput(_ question: String, _ choices: [String]) throws -> Int {
        line(question)
        for (index, choice) in choices.enumerated() {
            line(" \(index + 1)) \(choice)")
        }
        prompt.write("Select an option: ")
        while true {
            guard let result = prompt.readLine() else {
                line("\nCancelled.")
                throw cancelled
            }
            if let value = Int(result.trimmingCharacters(in: .whitespaces)), value > 0, value <= choices.count {
                return value
            }
            prompt.write("Please select a valid option: ")
        }
    }

    // Django: InteractiveMigrationQuestioner._ask_default
    private func askDefault() throws -> Binding? {
        line("Please enter the default value as a SQL literal.")
        line("NULL, TRUE, FALSE, CURRENT_TIMESTAMP, CURRENT_DATE and CURRENT_TIME are available.")
        line("Type 'exit' to exit this prompt")
        while true {
            prompt.write(">>> ")
            guard let code = prompt.readLine() else {
                line("\nCancelled.")
                throw cancelled
            }
            if code.isEmpty {
                line("Please enter a value, or 'exit' (without quotes) to exit.")
            } else if code == "exit" {
                throw cancelled
            } else if let literal = SQLLiteral.parse(code, now: now()) {
                return literal
            } else {
                line("Not a SQL literal: \(code)")
            }
        }
    }

    // Django: InteractiveMigrationQuestioner.ask_not_null_addition
    public func askNotNullAddition(_ field: String, model: String) throws -> Binding? {
        let choice = try choiceInput(
            "It is impossible to add a non-nullable field '\(field)' to \(model) without specifying a default. " +
                "This is because the database needs something to populate existing rows.\nPlease select a fix:",
            [Self.provideDefault, "Quit and manually define a default value on the field."]
        )
        if choice == 2 {
            throw quit("define a default value on the field")
        }
        return try askDefault()
    }

    // Django: InteractiveMigrationQuestioner.ask_not_null_alteration
    public func askNotNullAlteration(_ field: String, model: String) throws -> QuestionerDefault {
        let choice = try choiceInput(
            "It is impossible to change a nullable field '\(field)' on \(model) to non-nullable without providing " +
                "a default. This is because the database needs something to populate existing rows.\n" +
                "Please select a fix:",
            [
                Self.provideDefault,
                "Ignore for now. Existing rows that contain NULL values will have to be handled manually, " +
                    "for example with a runSwift or runSQL operation.",
                "Quit and manually define a default value on the field."
            ]
        )
        if choice == 2 {
            return .notProvided
        }
        if choice == 3 {
            throw quit("define a default value on the field")
        }
        return .value(try askDefault())
    }

    // Django: InteractiveMigrationQuestioner.ask_rename
    public func askRename(_ model: String, from old: String, to new: String, kind: String) -> Bool {
        booleanInput("Was \(model).\(old) renamed to \(model).\(new) (a \(kind))? [y/N]", default: false)
    }

    // Django: InteractiveMigrationQuestioner.ask_rename_model
    public func askRenameModel(_ app: String, from old: String, to new: String) -> Bool {
        booleanInput("Was the model \(app).\(old) renamed to \(new)? [y/N]", default: false)
    }

    // Django: InteractiveMigrationQuestioner.ask_merge
    public func askMerge(_ app: String) -> Bool {
        booleanInput(
            "\nMerging will only work if the operations printed above do not conflict\n" +
                "with each other (working on different fields or models)\n" +
                "Should these migration branches be merged? [y/N]",
            default: false
        )
    }

    // Django: InteractiveMigrationQuestioner.ask_unique_callable_default_addition
    public func askUniqueCallableDefaultAddition(_ field: String, model: String) throws {
        let choice = try choiceInput(
            "Callable default on unique field \(model).\(field) will not generate unique values upon migrating.\n" +
                "Please choose how to proceed:\n",
            [
                "Continue making this migration as the first step in writing a manual migration to generate " +
                    "unique values described here: https://docs.djangoproject.com/en/6.1/howto/" +
                    "writing-migrations/#migrations-that-add-unique-fields.",
                "Quit and edit the field's declaration."
            ]
        )
        if choice == 2 {
            throw quit("edit the field's declaration")
        }
    }
}

/// One SQL literal typed at a prompt, as the value to bind.
package enum SQLLiteral {
    /// Parses a literal.
    ///
    /// - Parameters:
    ///   - text: What was typed.
    ///   - now: The time `CURRENT_TIMESTAMP`, `CURRENT_DATE` and `CURRENT_TIME` evaluate to, in UTC.
    /// - Returns: The value (`.some(nil)` for `NULL`), or `nil` when `text` is not one literal.
    package static func parse(_ text: String, now: Date) -> Binding?? {
        var tokens = SQLTokenizer.tokens(text).filter { $0.kind != .whitespace }
        var negative = false
        if let sign = tokens.first, sign.kind == .punctuation, sign.text == "-" || sign.text == "+", tokens.count == 2,
           tokens[1].kind == .number {
            negative = sign.text == "-"
            tokens.removeFirst()
        }
        guard tokens.count == 1, let token = tokens.first else {
            return nil
        }
        switch token.kind {
        case .number:
            return number(token.text, negative: negative)
        case .string:
            return string(token.text)
        case .word:
            return keyword(token.text.uppercased(), now: now)
        default:
            return nil
        }
    }

    private static func number(_ text: String, negative: Bool) -> Binding?? {
        let signed = (negative ? "-" : "") + text
        if let integer = Int64(signed) {
            return .some(integer)
        }
        if text.lowercased().hasPrefix("0x"), let integer = Int64((negative ? "-" : "") + text.dropFirst(2), radix: 16) {
            return .some(integer)
        }
        if let double = Double(signed) {
            return .some(double)
        }
        return nil
    }

    private static func string(_ text: String) -> Binding?? {
        guard text.hasSuffix("'"), text.count >= 2 else {
            return nil
        }
        if text.hasPrefix("'") {
            return .some(String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'"))
        }
        let digits = Array(text.dropFirst(2).dropLast())
        guard digits.count.isMultiple(of: 2) else {
            return nil
        }
        var bytes = [UInt8]()
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(digits[index...index + 1]), radix: 16) else {
                return nil
            }
            bytes.append(byte)
        }
        return .some(Blob(bytes: bytes))
    }

    private static func keyword(_ word: String, now: Date) -> Binding?? {
        switch word {
        case "NULL":
            return .some(nil)
        case "TRUE":
            return .some(Int64(1))
        case "FALSE":
            return .some(Int64(0))
        case "CURRENT_TIMESTAMP":
            return .some(format(now, "yyyy-MM-dd HH:mm:ss"))
        case "CURRENT_DATE":
            return .some(format(now, "yyyy-MM-dd"))
        case "CURRENT_TIME":
            return .some(format(now, "HH:mm:ss"))
        default:
            return nil
        }
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
