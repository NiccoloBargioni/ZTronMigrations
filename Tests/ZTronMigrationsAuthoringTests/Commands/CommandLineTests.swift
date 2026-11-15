import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// The commands as a terminal sees them: arguments in, text and an exit code out.
class CommandLineTests: XCTestCase {
    private var db: Connection!
    private var console: BufferedOutput!

    private let migrator = Migrator().app(
        "notes",
        Migration("0001_initial").runSQL("CREATE TABLE note (id INTEGER PRIMARY KEY)", reverse: "DROP TABLE note"),
        Migration("0002_tags").after("0001_initial").runSQL("CREATE TABLE tag (id INTEGER PRIMARY KEY)",
                                                            reverse: "DROP TABLE tag")
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        db = try Connection()
        console = BufferedOutput()
    }

    @discardableResult
    private func run(_ line: String, _ author: MigrationAuthor? = nil, prompt: ScriptedPrompt = ScriptedPrompt()) -> Int32 {
        let arguments = ["tool"] + line.split(separator: " ").map(String.init)
        return (author ?? migrator.authoring()).runCommandLine(arguments, databases: ["default": db], console: console,
                                                               prompt: prompt)
    }

    private func tables() throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE '%migrations' " +
                       "AND name NOT LIKE 'sqlite_%' ORDER BY name")
            .compactMap { $0[0] as? String }
    }

    func test_migrate_printsAtVerbosityOneByDefault() throws {
        XCTAssertEqual(0, run("migrate"))
        XCTAssertEqual("""
            Operations to perform:
              Apply all migrations: notes
            Running migrations:
              Applying notes.0001_initial... OK
              Applying notes.0002_tags... OK

            """, console.text)
        XCTAssertEqual(["note", "tag"], try tables())
    }

    func test_migrate_takesAnAppATargetAndFlags() throws {
        XCTAssertEqual(0, run("migrate --fake-initial --run-syncdb -v 0"))
        XCTAssertEqual("", console.text)
        XCTAssertEqual(["note", "tag"], try tables())
        XCTAssertEqual(0, run("migrate notes 0001 -v 0"))
        XCTAssertEqual(["note"], try tables())
        XCTAssertEqual(0, run("migrate notes --fake -v 0"))
        XCTAssertEqual(["note"], try tables())
        XCTAssertEqual(0, run("migrate notes zero --fake -v 0"))
        XCTAssertEqual(["note"], try tables())
        // The table is still there, so applying for real fails, as it would under Django.
        XCTAssertEqual(1, run("migrate --fake-initial -v 0"))
    }

    func test_migrate_plansAndChecks() throws {
        XCTAssertEqual(0, run("migrate --plan"))
        XCTAssertEqual("""
            Planned operations:
            notes.0001_initial
                Raw SQL operation -> CREATE TABLE note (id INTEGER PRIMA…
            notes.0002_tags
                Raw SQL operation -> CREATE TABLE tag (id INTEGER PRIMAR…

            """, console.text)
        XCTAssertEqual([], try tables())
        XCTAssertEqual(1, run("migrate --plan --check"))
        console = BufferedOutput()
        XCTAssertEqual(1, run("migrate --check"))
        XCTAssertEqual(1, run("migrate notes 0001 --check"))
        XCTAssertEqual("", console.text)
        run("migrate -v 0")
        XCTAssertEqual(0, run("migrate --check"))
        XCTAssertEqual(0, run("migrate notes --check"))
    }

    func test_migrate_prunes() throws {
        run("migrate -v 0")
        let initialOnly = Migrator().app("notes", Migration("0001_initial")).authoring()
        XCTAssertEqual(0, run("migrate notes --prune", initialOnly))
        XCTAssertEqual("Pruning migrations:\n  Pruning notes.0002_tags OK\n", console.text)
        XCTAssertEqual(1, run("migrate --prune"))
        XCTAssertEqual("CommandError: Migrations can be pruned only when an app is specified.\n", console.errorText)
    }

    func test_showmigrations_printsTheListOrThePlan() throws {
        run("migrate notes 0001 -v 0")
        XCTAssertEqual(0, run("showmigrations"))
        XCTAssertEqual("notes\n [X] 0001_initial\n [ ] 0002_tags\n", console.text)
        console = BufferedOutput()
        XCTAssertEqual(0, run("showmigrations notes --plan -v 2"))
        XCTAssertEqual("[X]  notes.0001_initial\n[ ]  notes.0002_tags ... (notes.0001_initial)\n", console.text)
        XCTAssertEqual(2, run("showmigrations unknown"))
        XCTAssertEqual("No installed app with label 'unknown'.\n", console.errorText)
    }

    func test_sqlmigrate_printsTheStatements() throws {
        XCTAssertEqual(0, run("sqlmigrate notes 0001"))
        XCTAssertEqual("""
            BEGIN;
            --
            -- Raw SQL operation
            --
            CREATE TABLE note (id INTEGER PRIMARY KEY);
            COMMIT;

            """, console.text)
        console = BufferedOutput()
        XCTAssertEqual(0, run("sqlmigrate notes 0001 --backwards"))
        XCTAssertTrue(console.text.contains("DROP TABLE note;"))
        console = BufferedOutput()
        let empty = Migrator().app("notes", Migration("0001_initial")).authoring()
        XCTAssertEqual(0, run("sqlmigrate notes 0001", empty))
        XCTAssertEqual("", console.text)
        XCTAssertEqual("No operations found.\n", console.errorText)
    }

    func test_errors_areReportedLikeManagePy() {
        XCTAssertEqual(1, run("migrate unknown"))
        XCTAssertEqual("CommandError: No installed app with label 'unknown'.\n", console.errorText)
        console = BufferedOutput()
        XCTAssertEqual(1, run("migrate --database replica"))
        XCTAssertEqual("CommandError: The connection 'replica' doesn't exist.\n", console.errorText)
        console = BufferedOutput()
        XCTAssertEqual(2, run("migrate --frobnicate"))
        XCTAssertEqual("migrate: error: unrecognized arguments: --frobnicate\n", console.errorText)
        console = BufferedOutput()
        XCTAssertEqual(2, run(""))
        XCTAssertTrue(console.errorText.hasPrefix("error: a command is required"))
        console = BufferedOutput()
        let broken = Migrator().app("notes", Migration("0001_initial").runSQL("CREATE TABLE")).authoring()
        XCTAssertEqual(1, run("migrate -v 0", broken))
        XCTAssertFalse(console.errorText.isEmpty)
        XCTAssertFalse(console.errorText.hasPrefix("CommandError"))
    }

    func test_help_printsTheGrammar() {
        XCTAssertEqual(0, run("migrate --help"))
        XCTAssertTrue(console.text.hasPrefix("usage: migrate [options] [app_label] [migration_name]"))
    }

    func test_commandLine_usesTheTerminalWhenNoConsoleIsGiven() {
        // Nothing can be asserted about the terminal; an unknown database fails before anything is printed
        // to standard output.
        XCTAssertEqual(1, migrator.authoring().commandLine(["tool", "migrate", "--database", "none", "--no-color"],
                                                           databases: [:]))
    }

    func test_squashmigrations_asksBeforeItWrites() throws {
        let files = MemoryFiles()
        let author = migrator.authoring().writing("notes", to: URL(fileURLWithPath: "/unused"), extending: "Notes")
            .files(files).withoutHeader()
        XCTAssertEqual(0, run("squashmigrations notes 0002", author, prompt: ScriptedPrompt("maybe", "n")))
        XCTAssertEqual([], files.names)
        XCTAssertEqual(0, run("squashmigrations notes 0002", author, prompt: ScriptedPrompt("")))
        XCTAssertEqual(0, run("squashmigrations notes 0002", author, prompt: ScriptedPrompt()))
        XCTAssertEqual([], files.names)
        console = BufferedOutput()
        XCTAssertEqual(0, run("squashmigrations notes 0002 --squashed-name both --no-optimize", author,
                              prompt: ScriptedPrompt("y")))
        XCTAssertEqual(["notes/0001_both.swift", "notes/Migrations.swift"], files.names)
        XCTAssertEqual("""
            Will squash the following migrations:
             - 0001_initial
             - 0002_tags
            (Skipping optimization.)
            Created new squashed migration notes/0001_both.swift
              You should commit this migration but leave the old ones in place;
              the new migration will be used for new installs. Once you are sure
              all instances of the codebase have applied the migrations you squashed,
              you can delete them.

            """, console.text)
        XCTAssertEqual(0, run("squashmigrations notes 0001 0002 --noinput -v 0", author))
        XCTAssertNotNil(files.read("0001_initial_squashed_0002_tags.swift", app: "notes"))
    }

    func test_optimizemigration_checksOrRewrites() throws {
        let files = MemoryFiles()
        let elidable = Migrator().app("notes", Migration("0001_initial")
            .runSQL("CREATE TABLE note (id INTEGER PRIMARY KEY)")
            .runSQL("SELECT 1", elidable: true))
        let author = elidable.authoring().writing("notes", to: URL(fileURLWithPath: "/unused"), extending: "Notes")
            .files(files).withoutHeader()
        XCTAssertEqual(1, run("optimizemigration notes 0001 --check", author))
        XCTAssertEqual("Optimizing from 2 operations to 1 operations.\n", console.text)
        XCTAssertEqual([], files.names)
        console = BufferedOutput()
        XCTAssertEqual(0, run("optimizemigration notes 0001", author))
        XCTAssertEqual("Optimizing from 2 operations to 1 operations.\nOptimized migration notes/0001_initial.swift\n",
                       console.text)
        XCTAssertEqual(["notes/0001_initial.swift", "notes/Migrations.swift"], files.names)
        console = BufferedOutput()
        XCTAssertEqual(0, run("optimizemigration notes 0001", migrator.authoring()))
        XCTAssertEqual("No optimizations possible.\n", console.text)
    }
}
