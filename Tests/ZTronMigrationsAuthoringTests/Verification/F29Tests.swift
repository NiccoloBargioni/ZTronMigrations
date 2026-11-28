import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// F29: `squashmigrations -v 0` asks "Do you wish to proceed?" without saying what it would squash.
///
/// Django 6.1.3, squashmigrations.Command.handle, prints the list when `self.verbosity > 0 or
/// self.interactive`, so the question always follows the migrations it is about. The port prints the
/// list at verbosity 1 and up only.
final class F29Tests: XCTestCase {
    func test_F29_interactiveSquashAtVerbosityZeroListsWhatItWouldSquash() throws {
        let migrator = Migrator().app(
            "notes",
            Migration("0001_initial").runSQL("CREATE TABLE note (id INTEGER PRIMARY KEY)", reverse: "DROP TABLE note"),
            Migration("0002_tags").after("0001_initial").runSQL("CREATE TABLE tag (id INTEGER PRIMARY KEY)",
                                                                reverse: "DROP TABLE tag")
        )
        let files = MemoryFiles()
        let console = BufferedOutput()
        let prompt = ScriptedPrompt("n")
        let author = migrator.authoring()
            .writing("notes", to: URL(fileURLWithPath: "/unused"), extending: "Notes")
            .files(files)
            .withoutHeader()
        let code = author.runCommandLine(["tool", "squashmigrations", "notes", "0002", "-v", "0"],
                                         databases: ["default": try Connection()], console: console, prompt: prompt)
        XCTAssertEqual(0, code, "F29: unexpected exit code; output:\n\(console.text)")
        XCTAssertEqual("Do you wish to proceed? [y/N] ", prompt.output, "F29: the question was not asked")
        XCTAssertEqual([], files.names, "F29: answering 'n' wrote files")
        XCTAssertEqual("""
            Will squash the following migrations:
             - 0001_initial
             - 0002_tags

            """, console.text, "F29: asked whether to squash without listing the migrations")
    }
}
