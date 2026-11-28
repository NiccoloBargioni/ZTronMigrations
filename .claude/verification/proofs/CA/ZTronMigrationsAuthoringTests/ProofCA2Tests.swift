import XCTest

/// CA2: the authoring examples of Documentation/Index.md and README.md do not compile as written.
///
/// Index.md promises "A five-line executable gives the project Django's commands"; the executable calls
/// `exit`, which neither `SQLite` nor `ZTronMigrationsAuthoring` brings into scope. README's authoring
/// example declares its models with `ZTronSchema.tool`, a member README's `ZTronSchema` does not have.
/// Each example is type-checked by the system compiler against the modules this test bundle was linked
/// with; what an example leaves to the reader (a path, an author, a database, a directory) is declared in
/// a second file.
final class ProofCA2Tests: XCTestCase {
    func test_CA2_commandLineExecutableOfIndexCompiles() throws {
        let blocks = try swiftBlocks(of: "Documentation/Index.md")
        let executable = try XCTUnwrap(blocks.first { $0.contains("author.commandLine(") },
                                       "CA2: Index.md has no command line example")
        let errors = try typecheck(executable, context: """
            import ZTronMigrations
            import ZTronMigrationsAuthoring

            @MainActor let path = ":memory:"
            @MainActor let author = Migrator().authoring()
            """)
        XCTAssertEqual("", errors, "CA2: the command line executable of Index.md does not compile:\n\(errors)")
    }

    func test_CA2_authoringExampleOfReadmeCompiles() throws {
        let blocks = try swiftBlocks(of: "README.md")
        let schema = try XCTUnwrap(blocks.first { $0.contains("enum ZTronSchema") }, "CA2: README declares no schema")
        let authoring = try XCTUnwrap(blocks.first { $0.contains("import ZTronMigrationsAuthoring") },
                                      "CA2: README has no authoring example")
        let errors = try typecheck(schema + "\n" + authoring, context: """
            import Foundation
            import SQLite

            @MainActor let db = try! Connection()
            @MainActor let migrationsDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            """)
        XCTAssertEqual("", errors, "CA2: the authoring example of README.md does not compile:\n\(errors)")
    }

    /// The fenced Swift blocks of a document of the repository, in order.
    private func swiftBlocks(of document: String) throws -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(document), encoding: .utf8)
        var blocks = [String]()
        var current: [Substring]?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if current == nil, line == "```swift" {
                current = []
            } else if let lines = current, line == "```" {
                blocks.append(lines.joined(separator: "\n"))
                current = nil
            } else {
                current?.append(line)
            }
        }
        return blocks
    }

    /// The compiler's diagnostics for `main` as `main.swift` next to `context`, or "" when both compile.
    private func typecheck(_ main: String, context: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProofCA2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mainFile = directory.appendingPathComponent("main.swift")
        let contextFile = directory.appendingPathComponent("Context.swift")
        try main.write(to: mainFile, atomically: true, encoding: .utf8)
        try context.write(to: contextFile, atomically: true, encoding: .utf8)
        // The test bundle sits next to the modules it was linked with.
        let modules = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().path
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck", "-swift-version", "6", "-I", modules, mainFile.path, contextFile.path]
        let diagnostics = Pipe()
        compiler.standardError = diagnostics
        compiler.standardOutput = diagnostics
        try compiler.run()
        let data = diagnostics.fileHandleForReading.readDataToEndOfFile()
        compiler.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return compiler.terminationStatus == 0 ? "" : text.isEmpty ? "exit \(compiler.terminationStatus)" : text
    }
}
