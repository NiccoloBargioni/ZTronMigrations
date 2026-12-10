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
        // manage.py: no command is `help` and exits with 0; an unknown command exits with 1.
        XCTAssertEqual(0, run(""))
        XCTAssertEqual("", console.errorText)
        XCTAssertTrue(console.text.hasPrefix("Commands: migrate, "))
        console = BufferedOutput()
        XCTAssertEqual(1, run("frobnicate"))
        XCTAssertTrue(console.errorText.hasPrefix("Unknown command: 'frobnicate'\nType '"))
        console = BufferedOutput()
        let broken = Migrator().app("notes", Migration("0001_initial").runSQL("CREATE TABLE")).authoring()
        XCTAssertEqual(1, run("migrate -v 0", broken))
        XCTAssertFalse(console.errorText.isEmpty)
        XCTAssertFalse(console.errorText.hasPrefix("CommandError"))
    }

    // §7.3, D7: the command line prints the issue of a typed dependency and exits with 1.
    func test_commandLine_printsTheIssueOfATypedDependency() throws {
        let typed = migrator.authoring().depending("notes", Table("Note"), on: "notes", Table("Tag"))
        for line in ["migrate -v 0", "showmigrations", "sqlmigrate notes 0001", "makemigrations --dry-run"] {
            console = BufferedOutput()
            XCTAssertEqual(1, run(line, typed), line)
            XCTAssertEqual("MigrationError: No installed app with label 'notes' has a model named 'note'.\n", console.errorText,
                           line)
        }
        XCTAssertEqual([], try tables())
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

    // MARK: - makemigrations

    private let tool = Model("Tool").field("name", .char(40))

    /// An author whose models gained a `stars` column since the only migration.
    private func author(stars: Field, _ files: MemoryFiles) -> MigrationAuthor {
        Migrator().app("ztron", Migration("0001_initial").initial().createModel(tool))
            .models("ztron", Model("Tool").field("name", .char(40)).field("stars", stars))
            .authoring().writing("ztron", to: URL(fileURLWithPath: "/unused"), extending: "ZTronSchema")
            .files(files).withoutHeader()
    }

    private let described = "Migrations for 'ztron':\n  ztron/0002_tool_stars.swift\n    + Add field stars to tool\n"

    func test_makemigrations_writesChecksAndDryRuns() throws {
        let files = MemoryFiles()
        let author = author(stars: .integer().default(0), files)
        XCTAssertEqual(1, run("makemigrations --check --no-input", author))
        XCTAssertEqual(described, console.text)
        XCTAssertEqual(0, run("makemigrations --dry-run --no-input", author))
        XCTAssertEqual([], files.names)
        XCTAssertEqual(0, run("makemigrations ztron --no-input -n add_stars -v 0", author))
        XCTAssertEqual(["ztron/0002_add_stars.swift", "ztron/Migrations.swift"], files.names)
        XCTAssertEqual(described + described, console.text)
        // The header is left out only when asked.
        XCTAssertFalse(try XCTUnwrap(files.read("0002_add_stars.swift", app: "ztron")).hasPrefix("// Generated by"))
        let withHeader = Migrator().models("ztron", tool).authoring()
            .writing("ztron", to: URL(fileURLWithPath: "/unused"), extending: "ZTronSchema").files(files)
        XCTAssertEqual(0, run("makemigrations -v 0", withHeader))
        XCTAssertTrue(try XCTUnwrap(files.read("0001_initial.swift", app: "ztron")).hasPrefix("// Generated by"))
        XCTAssertEqual(0, run("makemigrations -v 0 --no-header", withHeader))
        XCTAssertFalse(try XCTUnwrap(files.read("0001_initial.swift", app: "ztron")).hasPrefix("// Generated by"))
    }

    func test_makemigrations_checkPassesWhenNothingChanged() throws {
        let unchanged = Migrator().app("ztron", Migration("0001_initial").initial().createModel(tool))
            .models("ztron", tool).authoring()
        XCTAssertEqual(0, run("makemigrations --check", unchanged))
        XCTAssertEqual("No changes detected\n", console.text)
        XCTAssertEqual(0, run("makemigrations --merge", unchanged))
        XCTAssertEqual("No changes detected\nNo conflicts detected to merge.\n", console.text)
    }

    func test_makemigrations_scriptablePrintsOnlyThePaths() throws {
        let files = MemoryFiles()
        XCTAssertEqual(0, run("makemigrations --scriptable --no-input", author(stars: .integer().default(0), files)))
        XCTAssertEqual("ztron/0002_tool_stars.swift\n", console.text)
        XCTAssertEqual(described, console.errorText)
        // Questions go where the log goes.
        console = BufferedOutput()
        let prompt = ScriptedPrompt("1", "7")
        XCTAssertEqual(0, run("makemigrations --scriptable", author(stars: .integer(), files), prompt: prompt))
        XCTAssertEqual("", prompt.output)
        XCTAssertTrue(console.errorText.contains("Select an option: "), console.errorText)
        XCTAssertEqual("ztron/0002_tool_stars.swift\n", console.text)
    }

    func test_makemigrations_endsLikeDjangoWhenAColumnNeedsADefault() throws {
        let files = MemoryFiles()
        let author = author(stars: .integer(), files)
        XCTAssertEqual(3, run("makemigrations --no-input", author))
        XCTAssertEqual("Field 'stars' on model 'tool' not migrated: it is impossible to add a non-nullable field without " +
                       "specifying a default.\n", console.text)
        console = BufferedOutput()
        XCTAssertEqual(3, run("makemigrations --no-input -v 0", author))
        // Told to quit, or to leave the prompt, the questioner that asks says nothing more.
        XCTAssertEqual(3, run("makemigrations", author, prompt: ScriptedPrompt("2")))
        XCTAssertEqual(1, run("makemigrations", author, prompt: ScriptedPrompt("1", "exit")))
        XCTAssertEqual("", console.text)
        XCTAssertEqual("", console.errorText)
        XCTAssertEqual([], files.names)
        // With an answer, the migration is written.
        XCTAssertEqual(0, run("makemigrations -v 0", author, prompt: ScriptedPrompt("1", "7")))
        XCTAssertEqual(["ztron/0002_tool_stars.swift", "ztron/Migrations.swift"], files.names)
    }

    func test_makemigrations_reportsMistakes() {
        let author = author(stars: .integer().default(0), MemoryFiles())
        XCTAssertEqual(2, run("makemigrations nope", author))
        XCTAssertEqual("No installed app with label 'nope'.\n", console.errorText)
        console = BufferedOutput()
        XCTAssertEqual(1, run("makemigrations --empty", author))
        XCTAssertEqual("CommandError: You must supply at least one app label when using --empty.\n", console.errorText)
        console = BufferedOutput()
        XCTAssertEqual(1, run("makemigrations --update -n not-a-name", author))
        XCTAssertEqual("CommandError: The migration name must be a valid identifier.\n", console.errorText)
    }

    func test_makemigrations_emptyAndUpdate() throws {
        let files = MemoryFiles()
        let author = author(stars: .integer().default(0), files)
        XCTAssertEqual(0, run("makemigrations ztron --empty -n backfill -v 0", author))
        XCTAssertEqual(["ztron/0002_backfill.swift", "ztron/Migrations.swift"], files.names)
        XCTAssertEqual(0, run("makemigrations --update --no-input", author))
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0001_initial_updated.swift
                + Create model Tool
            Deleted ztron/0001_initial.swift

            """, console.text)
    }

    // Django: MigrateTests.test_migrate_with_unmigrated_changes... the hint of `migrate`
    func test_migrate_hintsAtChangesWithoutAMigration() throws {
        let author = author(stars: .integer().default(0), MemoryFiles())
        run("migrate -v 0", author)
        XCTAssertEqual(0, run("migrate", author))
        XCTAssertEqual("""
            Operations to perform:
              Apply all migrations: ztron
            Running migrations:
              No migrations to apply.
              Your models in app(s): 'ztron' have changes that are not yet reflected in a migration, and so won't be applied.
              Run 'makemigrations' to make new migrations, and then re-run 'migrate' to apply them.

            """, console.text)
    }
}
