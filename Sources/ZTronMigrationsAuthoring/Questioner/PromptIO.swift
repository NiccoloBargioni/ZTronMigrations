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
    private let input: FileHandle
    private let output: FileHandle

    /// Creates a prompt on the process's terminal.
    public init() {
        self.init(input: .standardInput, output: .standardOutput)
    }

    /// Creates a prompt on two file handles, so that a test can stand in for the terminal.
    package init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
    }

    public func write(_ text: String) {
        output.write(Data(text.utf8))
    }

    /// Reads up to the next line feed, one byte at a time, so that nothing beyond the line is consumed.
    public func readLine() -> String? {
        var bytes = [UInt8]()
        while let byte = (try? input.read(upToCount: 1))?.first {
            if byte == 0x0A {
                if bytes.last == 0x0D {
                    bytes.removeLast()
                }
                return Self.text(bytes)
            }
            bytes.append(byte)
        }
        return bytes.isEmpty ? nil : Self.text(bytes)
    }

    /// The bytes of a line as text. A line that is not UTF-8 reads as an empty one, which every
    /// prompt answers by asking again or by taking its default.
    private static func text(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8) ?? ""
    }
}
