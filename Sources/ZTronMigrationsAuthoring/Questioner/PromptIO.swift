import Foundation

/// The terminal an interactive questioner talks to: the boundary that lets a test script a conversation.
public protocol PromptIO: Sendable {
    /// Shows text without ending the line.
    ///
    /// - Parameter text: The text to show.
    func write(_ text: String)

    /// Reads one line, without its line ending.
    ///
    /// - Returns: The line, or `nil` at the end of input.
    func readLine() -> String?
}

/// Standard output and standard input.
public struct TerminalPrompt: PromptIO {
    /// Creates a prompt on the process's terminal.
    public init() {}

    public func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    public func readLine() -> String? {
        Swift.readLine(strippingNewline: true)
    }
}
