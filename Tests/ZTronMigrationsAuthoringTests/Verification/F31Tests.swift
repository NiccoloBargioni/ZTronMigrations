import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// F31: the command line exits with 2 for an unknown command and for no command at all.
///
/// Index.md says "The exit code is Django's". Django 6.1.3, ManagementUtility.fetch_command, writes
/// "Unknown command: 'frobnicate'" and "Type '<program> help' for usage." to standard error and exits
/// with 1; ManagementUtility.execute treats a missing command as `help`, prints the list of commands and
/// exits with 0. The port answers both with an argparse-style usage error and exit code 2.
final class F31Tests: XCTestCase {
    func test_F31_unknownAndMissingCommandsExitLikeManagePy() {
        let author = Migrator().authoring()
        let unknown = BufferedOutput()
        let unknownCode = author.runCommandLine(["tool", "frobnicate"], databases: [:], console: unknown,
                                                prompt: ScriptedPrompt())
        XCTAssertEqual(1, unknownCode, "F31: an unknown command exited with \(unknownCode): \(unknown.errorText)")
        XCTAssertTrue(unknown.errorText.hasPrefix("Unknown command: 'frobnicate'"),
                      "F31: an unknown command was reported as: \(unknown.errorText)")
        let missing = BufferedOutput()
        let missingCode = author.runCommandLine(["tool"], databases: [:], console: missing, prompt: ScriptedPrompt())
        XCTAssertEqual(0, missingCode, "F31: no command exited with \(missingCode): \(missing.errorText)")
    }
}
