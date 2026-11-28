import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// CA4: the command line refuses an unambiguous abbreviation of a long option, which Django accepts.
///
/// Django's `CommandParser` is an `argparse.ArgumentParser` created without `allow_abbrev=False`, so
/// `manage.py makemigrations --dry` is `--dry-run`. The port answers "unrecognized arguments: --dry" and
/// exits with 2.
final class ProofCA4Tests: XCTestCase {
    func test_CA4_anUnambiguousPrefixOfALongOptionSelectsThatOption() throws {
        let tool = Model("Tool").field("name", .char(40))
        let migrator = Migrator()
            .app("app", Migration("0001_initial").initial().createModel(tool))
            .models("app", tool.field("stars", .integer().default(0)))
        let files = MemoryFiles()
        let console = BufferedOutput()
        let author = migrator.authoring()
            .writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema")
            .files(files)
            .withoutHeader()
        let code = author.runCommandLine(["tool", "makemigrations", "--dry"], databases: ["default": try Connection()],
                                         console: console, prompt: ScriptedPrompt())
        XCTAssertEqual(0, code, "CA4: 'makemigrations --dry' exited with \(code): \(console.errorText)")
        XCTAssertEqual([], files.names, "CA4: '--dry' did not act as '--dry-run'")
        XCTAssertEqual("""
            Migrations for 'app':
              app/0002_tool_stars.swift
                + Add field stars to tool

            """, console.text, "CA4: unexpected output")
    }
}
