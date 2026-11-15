import XCTest
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

class CommandLineParserTests: XCTestCase {
    private func parse(_ line: String) throws -> ParsedCommand {
        try CommandLineParser.parse(line.split(separator: " ").map(String.init))
    }

    private func assertUsageError(_ message: String, _ line: String, file: StaticString = #filePath,
                                  line lineNumber: UInt = #line) {
        XCTAssertThrowsError(try parse(line), file: file, line: lineNumber) { error in
            XCTAssertEqual(MigrationError.command(message, exitCode: 2), error as? MigrationError, file: file,
                           line: lineNumber)
        }
    }

    func test_migrate_takesItsPositionalsAndFlags() throws {
        let command = try parse("migrate ztron 0003 --fake --fake-initial --plan --run-syncdb --check --prune " +
                                "--noinput --database replica")
        XCTAssertEqual("migrate", command.name)
        XCTAssertEqual(["ztron", "0003"], command.positionals)
        XCTAssertEqual(["fake", "fake-initial", "plan", "run-syncdb", "check", "prune", "no-input"], command.switches)
        XCTAssertEqual(["database": "replica"], command.values)
        XCTAssertTrue(command.has("fake"))
        XCTAssertFalse(try parse("migrate").has("fake"))
        XCTAssertEqual([], try parse("migrate").positionals)
        XCTAssertEqual(["no-input"], try parse("migrate --no-input").switches)
    }

    func test_verbosity_defaultsToOneAndAcceptsEverySpelling() throws {
        XCTAssertEqual(1, try parse("migrate").verbosity)
        XCTAssertEqual(0, try parse("migrate -v 0").verbosity)
        XCTAssertEqual(2, try parse("migrate -v2").verbosity)
        XCTAssertEqual(3, try parse("migrate --verbosity 3").verbosity)
        XCTAssertEqual(2, try parse("migrate --verbosity=2").verbosity)
        assertUsageError("migrate: error: argument -v/--verbosity: invalid choice: '7' (choose from 0, 1, 2, 3)",
                         "migrate -v 7")
        assertUsageError("migrate: error: argument -v: expected one argument", "migrate -v")
    }

    func test_commonSwitches_areAcceptedEverywhere() throws {
        for name in CommandLineParser.commands {
            let command = try parse("\(name) --help")
            XCTAssertTrue(command.has("help"), name)
            XCTAssertTrue(try parse("\(name) -h").has("help"), name)
        }
        XCTAssertEqual(["no-color", "force-color", "traceback"],
                       try parse("showmigrations --no-color --force-color --traceback").switches)
    }

    func test_showmigrations_takesAnyNumberOfApps() throws {
        XCTAssertEqual(["a", "b", "c"], try parse("showmigrations a b c").positionals)
        XCTAssertEqual(["list"], try parse("showmigrations -l").switches)
        XCTAssertEqual(["list"], try parse("showmigrations --list").switches)
        XCTAssertEqual(["plan"], try parse("showmigrations -p").switches)
        XCTAssertEqual(["database": "x"], try parse("showmigrations --database=x").values)
    }

    func test_sqlmigrate_needsBothPositionals() throws {
        let command = try parse("sqlmigrate ztron 0002 --backwards")
        XCTAssertEqual(["ztron", "0002"], command.positionals)
        XCTAssertTrue(command.has("backwards"))
        assertUsageError("sqlmigrate: error: the following arguments are required: app_label, migration_name",
                         "sqlmigrate")
        assertUsageError("sqlmigrate: error: the following arguments are required: migration_name", "sqlmigrate ztron")
        assertUsageError("sqlmigrate: error: unrecognized arguments: extra more", "sqlmigrate ztron 0002 extra more")
    }

    func test_makemigrations_takesItsFlags() throws {
        let command = try parse("makemigrations ztron guides --dry-run --merge --empty --no-input -n add_rating " +
                                "--no-header --check --scriptable --update")
        XCTAssertEqual(["ztron", "guides"], command.positionals)
        XCTAssertEqual(["dry-run", "merge", "empty", "no-input", "no-header", "check", "scriptable", "update"],
                       command.switches)
        XCTAssertEqual("add_rating", command.values["name"])
        XCTAssertEqual("x", try parse("makemigrations --name x").values["name"])
        XCTAssertEqual("x", try parse("makemigrations -nx").values["name"])
    }

    func test_squashmigrations_takesTwoOrThreePositionals() throws {
        XCTAssertEqual(["ztron", "0005"], try parse("squashmigrations ztron 0005").positionals)
        let command = try parse("squashmigrations ztron 0002 0005 --no-optimize --noinput --squashed-name s --no-header")
        XCTAssertEqual(["ztron", "0002", "0005"], command.positionals)
        XCTAssertEqual(["no-optimize", "no-input", "no-header"], command.switches)
        XCTAssertEqual("s", command.values["squashed-name"])
        assertUsageError("squashmigrations: error: the following arguments are required: app_label, migration_name",
                         "squashmigrations")
        assertUsageError("squashmigrations: error: the following arguments are required: migration_name",
                         "squashmigrations ztron")
        assertUsageError("squashmigrations: error: unrecognized arguments: x", "squashmigrations a b c x")
    }

    func test_optimizemigration_takesCheck() throws {
        let command = try parse("optimizemigration ztron 0003 --check")
        XCTAssertEqual(["ztron", "0003"], command.positionals)
        XCTAssertTrue(command.has("check"))
        assertUsageError("optimizemigration: error: unrecognized arguments: --name", "optimizemigration ztron 0003 --name x")
    }

    func test_parse_refusesWhatDoesNotFit() {
        assertUsageError("error: a command is required: migrate, showmigrations, sqlmigrate, makemigrations, " +
                         "squashmigrations, optimizemigration", "")
        assertUsageError("error: Unknown command: 'runserver'", "runserver")
        assertUsageError("migrate: error: unrecognized arguments: --frobnicate", "migrate --frobnicate")
        assertUsageError("migrate: error: unrecognized arguments: -x", "migrate -x")
        assertUsageError("migrate: error: unrecognized arguments: c", "migrate a b c")
        assertUsageError("migrate: error: argument --database: expected one argument", "migrate --database")
        assertUsageError("migrate: error: argument --fake: ignored explicit argument '1'", "migrate --fake=1")
        assertUsageError("showmigrations: error: unrecognized arguments: --fake", "showmigrations --fake")
    }

    func test_parse_takesEverythingAfterADoubleDashAsPositional() throws {
        XCTAssertEqual(["--fake", "-"], try parse("showmigrations -- --fake -").positionals)
        XCTAssertEqual(["-"], try parse("showmigrations -").positionals)
    }

    func test_help_skipsThePositionalCheck() throws {
        XCTAssertTrue(try parse("sqlmigrate --help").has("help"))
    }

    func test_help_listsArgumentsAndOptions() {
        let help = CommandLineParser.help("squashmigrations")
        XCTAssertTrue(help.hasPrefix(
            "usage: squashmigrations [options] app_label [start_migration_name] migration_name\n\noptions:\n"
        ))
        XCTAssertTrue(help.contains("  --no-optimize\n"))
        XCTAssertTrue(help.contains("  --squashed-name SQUASHED-NAME\n"))
        XCTAssertTrue(help.contains("  --verbosity VERBOSITY\n"))
        XCTAssertTrue(CommandLineParser.help("migrate").contains("usage: migrate [options] [app_label] [migration_name]"))
        XCTAssertEqual("Commands: migrate, showmigrations, sqlmigrate, makemigrations, squashmigrations, " +
                       "optimizemigration\n", CommandLineParser.help("nonsense"))
    }
}
