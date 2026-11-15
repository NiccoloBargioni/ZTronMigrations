import Foundation

extension Migrator {
    /// Writes text to the migrator's output when its verbosity is at least `level`.
    ///
    /// - Parameters:
    ///   - text: The text, without its line ending.
    ///   - style: What the text is.
    ///   - terminator: What follows the text; empty while a line is still being built.
    ///   - level: The verbosity from which the text is shown. Django's commands print most of their
    ///     output from 1 and some regardless of verbosity, which is 0 here.
    func write(_ text: String, _ style: OutputStyle = .plain, terminator: String = "\n", at level: Int = 1) {
        guard verbosity >= level, let output else {
            return
        }
        output.write(text, style: style, terminator: terminator)
    }

    /// Hands an event to every observer, in the order they were added.
    func notify(_ event: MigrationEvent) {
        for observer in observers {
            observer.migrator(self, did: event)
        }
    }

    // Django: django.apps.registry.Apps.get_app_config, as the commands use it to validate a label
    /// Throws Django's `LookupError` text as a command error when no app has the label.
    func requireApp(_ label: String) throws {
        guard app(labelled: label) != nil else {
            throw MigrationError.command("No installed app with label '\(label)'.")
        }
    }

    // Django: django.core.management.commands.migrate.Command.describe_operation
    /// One line of `migrate --plan` for an operation.
    ///
    /// - Returns: The line, and `true` when the operation cannot be undone in that direction.
    static func describeOperation(_ operation: any MigrationOperation, backwards: Bool) -> (text: String, isError: Bool) {
        var prefix = ""
        var isError = false
        var action: String?
        if let operation = operation as? RunSwift {
            // Django shows the function's docstring; the name of the code is what there is here.
            action = (backwards ? operation.reverseCode : operation.code).map { $0.reference ?? "" }
        } else if let operation = operation as? RunSQL {
            action = (backwards ? operation.reverseSQL : operation.sql).map(Self.text)
        } else {
            action = ""
            if backwards {
                prefix = "Undo "
            }
        }
        if let known = action {
            action = known.replacingOccurrences(of: "\n", with: "")
        } else if backwards {
            action = "IRREVERSIBLE"
            isError = true
        }
        var suffix = action ?? ""
        if !suffix.isEmpty {
            suffix = " -> " + suffix
        }
        return (prefix + operation.describe() + truncated(suffix, to: 40), isError)
    }

    /// The SQL of a script as one text.
    private static func text(_ script: SQLScript) -> String {
        switch script {
        case .script(let text):
            text
        case .statements(let statements):
            statements.map(\.sql).joined(separator: " ")
        }
    }

    // Django: django.utils.text.Truncator.chars
    /// `text` cut to `length` characters, the last of which is an ellipsis when something was cut.
    static func truncated(_ text: String, to length: Int) -> String {
        text.count > length ? text.prefix(length - 1) + "…" : text
    }

    /// `yyyy-MM-dd HH:mm:ss` in UTC, the form `showmigrations` prints an applied time in.
    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// Measures what `migrate` prints after a step at verbosity 2 and above, with the migrator's clock.
final class Stopwatch {
    private let now: @Sendable () -> Date
    private var started: Date

    init(_ now: @escaping @Sendable () -> Date) {
        self.now = now
        self.started = now()
    }

    func start() {
        started = now()
    }

    /// ` (0.123s)`, the time since `start()`.
    var elapsed: String {
        String(format: " (%.3fs)", now().timeIntervalSince(started))
    }
}
