import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3: the `showmigrations` and `sqlmigrate` tests of
// tests/migrations/test_commands.py.
class ShowVerbTests: MigrationTestCase {
    // Django: test_commands.MigrateTests.test_showmigrations_list
    func test_show_listsMigrationsWithTheirMarks() throws {
        XCTAssertEqual("migrations\n [ ] 0001_initial\n [ ] 0002_second\n", try Library.migrator.show(db))
        try Library.migrator.migrate(db, "migrations", to: "0001")
        XCTAssertEqual("migrations\n [X] 0001_initial\n [ ] 0002_second\n", try Library.migrator.show(db, "migrations"))
    }

    func test_show_printsWhenAMigrationWasAppliedIfVerbose() throws {
        let migrator = Library.fixedClock(Library.migrator)
        try migrator.migrate(db, "migrations", to: "0001")
        XCTAssertEqual("migrations\n [X] 0001_initial (applied at 2026-11-07 12:00:00)\n [ ] 0002_second\n",
                       try migrator.output(BufferedOutput(), verbosity: 2).show(db))
    }

    // Django: test_commands.MigrateTests.test_showmigrations_no_migrations, test_showmigrations_unmigrated_app
    func test_show_saysWhenAnAppHasNoMigrations() throws {
        XCTAssertEqual("empty\n (no migrations)\n", try Migrator().app("empty", [Migration]()).show(db))
        XCTAssertEqual("legacy\n (no migrations)\n", try Migrator().unmigrated("legacy").show(db, "legacy"))
        XCTAssertEqual("", try Migrator().unmigrated("legacy").show(db))
    }

    func test_show_sortsAppsAndKeepsTheOrderOfTheNamedOnes() throws {
        let migrator = Migrator()
            .app("zeta", Migration("0001_initial"))
            .app("alpha", Migration("0001_initial"))
        XCTAssertEqual("alpha\n [ ] 0001_initial\nzeta\n [ ] 0001_initial\n", try migrator.show(db))
        XCTAssertEqual("zeta\n [ ] 0001_initial\nalpha\n [ ] 0001_initial\n", try migrator.show(db, "zeta", "alpha"))
    }

    // Django: test_commands.MigrateTests.test_showmigrations_list_squashed
    func test_show_marksSquashedMigrations() throws {
        let squashed = Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second")
            .createModel(Library.author.field("rating", .integer().default(0)))
            .createModel(Library.book)
        let migrator = Library.migrator.app("migrations", squashed)
        XCTAssertEqual("migrations\n [ ] 0001_squashed_0002_second (2 squashed migrations)\n", try migrator.show(db))

        // Apply the two replaced migrations without the squash knowing: it is soft applied.
        try Library.migrator.migrate(db)
        XCTAssertEqual(
            "migrations\n [-] 0001_squashed_0002_second (2 squashed migrations) Run 'migrate' to finish recording.\n",
            try migrator.show(db)
        )
        XCTAssertEqual([.softApplied], try migrator.status(db).map(\.mark))

        // The next migrate records it.
        XCTAssertEqual([], try migrator.migrate(db))
        XCTAssertEqual("migrations\n [X] 0001_squashed_0002_second (2 squashed migrations)\n", try migrator.show(db))
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second", "migrations.0001_squashed_0002_second"],
                       try history())
    }

    func test_show_refusesUnknownApps() {
        XCTAssertThrowsError(try Library.migrator.show(db, "unknown", "migrations", "other")) { error in
            XCTAssertEqual(
                MigrationError.command("No installed app with label 'unknown'.\nNo installed app with label 'other'.",
                                       exitCode: 2),
                error as? MigrationError
            )
        }
        XCTAssertThrowsError(try Library.migrator.showPlan(db, "unknown"))
    }

    func test_status_reportsEveryMigration() throws {
        let migrator = Library.fixedClock(Library.migrator)
        try migrator.migrate(db, "migrations", to: "0001")
        let statuses = try migrator.status(db)
        XCTAssertEqual([MigrationKey("migrations", "0001_initial"), MigrationKey("migrations", "0002_second")],
                       statuses.map(\.key))
        XCTAssertEqual([.applied, .pending], statuses.map(\.mark))
        XCTAssertEqual([Library.noon, nil], statuses.map(\.appliedAt))
        XCTAssertEqual([0, 0], statuses.map(\.replacedCount))
    }

    // Django: test_commands.MigrateTests.test_showmigrations_plan
    func test_showPlan_listsMigrationsInTheOrderTheyApply() throws {
        let migrator = Migrator()
            .app("migrations", Library.initial, Library.second)
            .app("guides", Migration("0001_initial").after("migrations", "0001_initial"))
        XCTAssertEqual("[ ]  migrations.0001_initial\n[ ]  guides.0001_initial\n[ ]  migrations.0002_second\n",
                       try migrator.showPlan(db))
        XCTAssertEqual("[ ]  migrations.0001_initial\n[ ]  guides.0001_initial\n", try migrator.showPlan(db, "guides"))

        try migrator.migrate(db, "migrations", to: "0001")
        XCTAssertEqual(
            "[X]  migrations.0001_initial\n[ ]  guides.0001_initial ... (migrations.0001_initial)\n" +
                "[ ]  migrations.0002_second ... (migrations.0001_initial)\n",
            try migrator.output(BufferedOutput(), verbosity: 2).showPlan(db)
        )
    }

    // Django: test_commands.MigrateTests.test_showmigrations_plan_no_migrations
    func test_showPlan_saysWhenThereIsNothing() throws {
        XCTAssertEqual("(no migrations)\n", try Migrator().app("empty", [Migration]()).showPlan(db))
    }
}

class SQLVerbTests: MigrationTestCase {
    // Django: test_commands.MigrateTests.test_sqlmigrate_forwards
    func test_sql_showsTheStatementsOfAMigration() throws {
        var lines = try Library.migrator.sql(db, "migrations", "0001").components(separatedBy: "\n")
        XCTAssertEqual("BEGIN;", lines.first)
        XCTAssertEqual("COMMIT;", lines.last)
        lines = Array(lines.dropFirst().dropLast())
        XCTAssertEqual(["--", "-- Create model Author", "--"], Array(lines.prefix(3)))
        XCTAssertTrue(lines[3].hasPrefix("CREATE TABLE \"migrations_author\""))
        var position = try XCTUnwrap(lines.dropFirst(3).firstIndex(of: "--"))
        XCTAssertEqual(["--", "-- Create model Tribble", "--"], Array(lines[position..<position + 3]))
        XCTAssertTrue(lines[position + 3].hasPrefix("CREATE TABLE \"migrations_tribble\""))
        position = try XCTUnwrap(lines.dropFirst(position + 3).firstIndex(of: "--"))
        XCTAssertEqual(["--", "-- Add field bool to tribble", "--"], Array(lines[position..<position + 3]))
        position = try XCTUnwrap(lines.dropFirst(position + 3).firstIndex(of: "--"))
        XCTAssertEqual(["--", "-- Alter unique_together for author (1 constraint(s))", "--"],
                       Array(lines[position..<position + 3]))
        XCTAssertTrue(lines[position + 3].hasPrefix("CREATE UNIQUE INDEX"))
        XCTAssertTrue(lines.filter { !$0.hasPrefix("--") }.allSatisfy { $0.hasSuffix(";") })
        // Nothing ran.
        XCTAssertEqual([], try tableNames())
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_backwards
    func test_sql_showsTheStatementsThatUnapplyAMigration() throws {
        try Library.migrator.migrate(db, "migrations", to: "0001")
        let before = try schemaSnapshot()
        let lines = try Library.migrator.sql(db, "migrations", "0001", backwards: true).components(separatedBy: "\n")
        XCTAssertEqual("BEGIN;", lines.first)
        XCTAssertEqual("COMMIT;", lines.last)
        let comments = lines.filter { $0.hasPrefix("-- ") }
        XCTAssertEqual([
            "-- Alter unique_together for author (1 constraint(s))", "-- Add field bool to tribble",
            "-- Create model Tribble", "-- Create model Author"
        ], comments)
        XCTAssertTrue(lines.contains { $0.hasPrefix("DROP TABLE \"migrations_author\"") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("DROP TABLE \"migrations_tribble\"") })
        XCTAssertEqual(before, try schemaSnapshot())
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_for_non_atomic_migration
    func test_sql_leavesOutTheTransactionForANonAtomicMigration() throws {
        let migrator = Migrator().app("migrations", Migration("0001_initial").nonAtomic().createModel(Library.tribble))
        let text = try migrator.sql(db, "migrations", "0001")
        XCTAssertFalse(text.contains("BEGIN;"))
        XCTAssertFalse(text.contains("COMMIT;"))
        XCTAssertTrue(text.hasPrefix("--\n-- Create model Tribble\n--\nCREATE TABLE"))
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_noop, test_sqlmigrate_unrepresentable
    func test_sql_marksOperationsThatDoNothingOrCannotBeShown() throws {
        let migrator = Migrator().app("migrations", Migration("0001_initial")
            .runSQL("")
            .runSwift(MigrationCode("Backfill.nothing") { _ in }))
        XCTAssertEqual("""
            BEGIN;
            --
            -- Raw SQL operation
            --
            -- (no-op)
            --
            -- Raw Swift operation
            --
            -- THIS OPERATION CANNOT BE WRITTEN AS SQL
            COMMIT;
            """, try migrator.sql(db, "migrations", "0001"))
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_no_operations
    func test_sql_saysWhenAMigrationHasNoOperations() throws {
        let output = BufferedOutput()
        let migrator = Migrator().app("migrations", Migration("0001_initial")).output(output)
        XCTAssertEqual("", try migrator.sql(db, "migrations", "0001_initial"))
        XCTAssertEqual("No operations found.\n", output.errorText)
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_ambiguous_prefix_squashed_migrations and neighbours
    func test_sql_refusesWhatItCannotFind() {
        assertThrows("No installed app with label 'unknown'.", try Library.migrator.sql(db, "unknown", "0001"))
        assertThrows("App 'legacy' does not have migrations",
                     try Library.migrator.unmigrated("legacy").sql(db, "legacy", "0001"))
        assertThrows("More than one migration matches '000' in app 'migrations'. Please be more specific.",
                     try Library.migrator.sql(db, "migrations", "000"))
        assertThrows("Cannot find a migration matching '9' from app 'migrations'. Is it in INSTALLED_APPS?",
                     try Library.migrator.sql(db, "migrations", "9"))
    }

    // Django: test_commands.MigrateTests.test_sqlmigrate_replaced_migration
    func test_sql_showsAReplacedMigrationToo() throws {
        let squashed = Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second")
            .createModel(Library.author)
            .createModel(Library.book.field("title", .char(100)))
        let text = try Library.migrator.app("migrations", squashed).sql(db, "migrations", "0001_initial")
        XCTAssertTrue(text.contains("-- Create model Author"))
        XCTAssertTrue(text.contains("-- Create model Tribble"))
    }
}
