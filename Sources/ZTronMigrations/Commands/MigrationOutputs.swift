import Foundation

/// Prints to the terminal: errors to standard error, the rest to standard output, with ANSI colours
/// when the stream is a terminal.
public struct ConsoleOutput: MigrationOutput {
    private let coloured: Bool?

    /// Creates an output for the terminal.
    ///
    /// - Parameter coloured: `true` forces colours (Django: `--force-color`), `false` switches them off
    ///   (`--no-color`), `nil` uses them when the stream is a terminal.
    public init(coloured: Bool? = nil) {
        self.coloured = coloured
    }

    public func write(_ text: String, style: OutputStyle, terminator: String) {
        let handle = style == .error ? FileHandle.standardError : FileHandle.standardOutput
        let isTerminal = isatty(handle.fileDescriptor) != 0
        let rendered = (coloured ?? isTerminal) ? Self.colour(text, style) : text
        handle.write(Data((rendered + terminator).utf8))
    }

    /// Wraps `text` in the escape codes of Django's default palette for the style.
    package static func colour(_ text: String, _ style: OutputStyle) -> String {
        let codes: String
        switch style {
        case .plain:
            return text
        case .heading:
            codes = "36;1"
        case .label:
            codes = "1"
        case .success:
            codes = "32;1"
        case .warning:
            codes = "33;1"
        case .notice:
            codes = "31"
        case .error:
            codes = "31;1"
        }
        return "\u{1B}[\(codes)m\(text)\u{1B}[0m"
    }
}

/// Collects output in memory, for a test or a view.
public final class BufferedOutput: MigrationOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var standard = ""
    private var errors = ""

    /// Creates an empty buffer.
    public init() {}

    public func write(_ text: String, style: OutputStyle, terminator: String) {
        lock.lock()
        defer { lock.unlock() }
        if style == .error {
            errors += text + terminator
        } else {
            standard += text + terminator
        }
    }

    /// Everything written so far, except errors.
    public var text: String {
        lock.lock()
        defer { lock.unlock() }
        return standard
    }

    /// Everything written so far with the `error` style.
    public var errorText: String {
        lock.lock()
        defer { lock.unlock() }
        return errors
    }
}
