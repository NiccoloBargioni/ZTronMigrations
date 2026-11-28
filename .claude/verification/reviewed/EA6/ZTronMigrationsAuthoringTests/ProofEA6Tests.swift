import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA6: the writer writes a Double with String(describing:), so an infinite or NaN default is written as
// `inf`, `-inf` or `nan`, which is not a Swift expression: the written migration does not compile.
// Django's FloatSerializer writes float("inf"). The written file is type-checked by the system compiler
// against the modules this test bundle was linked with, so any Swift spelling of the three values passes.
final class ProofEA6Tests: XCTestCase {
    func test_EA6_nonFiniteDefaultsAreWrittenAsSwift() throws {
        let files = MemoryFiles()
        let reading = Model("Reading").field("id", .auto())
            .field("high", .float().default(Double.infinity))
            .field("low", .float().default(-Double.infinity))
            .field("unknown", .float().default(Double.nan))
        let written = try Migrator().models("lab", reading).authoring()
            .writing("lab", to: URL(fileURLWithPath: "/unused"), extending: "Lab")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader().makeMigrations()
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "lab"), "EA6: written \(written), files \(files.names)")
        XCTAssertEqual(3, source.components(separatedBy: ".default(").count - 1, "EA6: a default is missing:\n\(source)")
        let errors = try typecheck(source, context: "enum Lab {}\n")
        XCTAssertEqual("", errors, "EA6: the written migration does not compile:\n\(errors)\nThe migration:\n\(source)")
    }

    /// The compiler's diagnostics for `migration` next to `context`, or "" when both compile.
    private func typecheck(_ migration: String, context: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProofEA6-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let migrationFile = directory.appendingPathComponent("0001_initial.swift")
        let contextFile = directory.appendingPathComponent("Context.swift")
        try migration.write(to: migrationFile, atomically: true, encoding: .utf8)
        try context.write(to: contextFile, atomically: true, encoding: .utf8)
        // The test bundle sits next to the modules it was linked with.
        let modules = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck", "-swift-version", "6", "-I", modules.path,
                              "-I", modules.appendingPathComponent("Modules").path, migrationFile.path, contextFile.path]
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
