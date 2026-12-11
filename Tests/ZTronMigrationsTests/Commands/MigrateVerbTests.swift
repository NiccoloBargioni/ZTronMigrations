import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3: tests/migrations/test_executor.py and the `migrate` tests of
// tests/migrations/test_commands.py. Tests about Python's import system, `--settings`, colours and
// the system check framework have no counterpart here (PYTHON).
class MigrateVerbTests: MigrationTestCase {
    private let all = ["migrations.0001_initial", "migrations.0002_second"]

    // Django: test_executor.ExecutorTests.test_run, test_commands.MigrateTests.test_migrate
    func test_migrate_appliesEveryMigrationAndRecordsIt() throws {
        let steps = try Library.migrator.migrate(db)
        XCTAssertEqual(["Apply migrations.0001_initial", "Apply migrations.0002_second"], steps.map(\.description))
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())
        XCTAssertEqual(["id", "name", "slug", "age", "rating"], try columnNames("migrations_author"))
        XCTAssertEqual(all, try history())
    }

    func test_migrate_doesNothingWhenUpToDate() throws {
        try Library.migrator.migrate(db)
        let snapshot = try schemaSnapshot()
        XCTAssertEqual([], try Library.migrator.migrate(db))
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual(all, try history())
    }

    // Django: test_commands.MigrateTests.test_migrate (targets), test_executor.ExecutorTests.test_run
    func test_migrate_stopsAtATargetAndGoesBack() throws {
        XCTAssertEqual(["Apply migrations.0001_initial"],
                       try Library.migrator.migrate(db, "migrations", to: "0001").map(\.description))
        XCTAssertEqual(["migrations_author", "migrations_tribble"], try schemaTables())
        XCTAssertEqual(["id", "fluffy", "bool"], try columnNames("migrations_tribble"))

        XCTAssertEqual(["Apply migrations.0002_second"],
                       try Library.migrator.migrate(db, "migrations").map(\.description))
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())

        XCTAssertEqual(["Unapply migrations.0002_second"],
                       try Library.migrator.migrate(db, "migrations", to: "0001_initial").map(\.description))
        XCTAssertEqual(["migrations_author", "migrations_tribble"], try schemaTables())
        XCTAssertEqual(["id", "name", "slug", "age", "silly_field"], try columnNames("migrations_author"))
        XCTAssertEqual(["migrations.0001_initial"], try history())

        XCTAssertEqual(["Unapply migrations.0001_initial"],
                       try Library.migrator.migrate(db, "migrations", to: "zero").map(\.description))
        XCTAssertEqual([], try schemaTables())
        XCTAssertEqual([], try history())
    }

    func test_migrate_unappliesEverythingInReverseOrder() throws {
        try Library.migrator.migrate(db)
        XCTAssertEqual(["Unapply migrations.0002_second", "Unapply migrations.0001_initial"],
                       try Library.migrator.migrate(db, "migrations", to: "zero").map(\.description))
        XCTAssertEqual([], try schemaTables())
    }

    // Django: test_commands.MigrateTests.test_app_without_migrations, test_migrate_with_system_checks...
    func test_migrate_refusesUnknownAppsAndTargets() {
        assertThrows("No installed app with label 'unknown'.", try Library.migrator.migrate(db, "unknown"))
        assertThrows("App 'legacy' does not have migrations.",
                     try Library.migrator.unmigrated("legacy").migrate(db, "legacy"))
        assertThrows("Cannot find a migration matching 'nonexistent' from app 'migrations'.",
                     try Library.migrator.migrate(db, "migrations", to: "nonexistent"))
        assertThrows("More than one migration matches '000' in app 'migrations'. Please be more specific.",
                     try Library.migrator.migrate(db, "migrations", to: "000"))
    }

    // §7.3, D7: each of the nine verbs throws a typed declaration's issue before it touches the database.
    func test_verbs_reportAnIssueBeforeTouchingTheDatabase() throws {
        let migrator = Library.migrator.historyTable(Table("django_migrations").alias("h"))
        let message = "'SELECT * FROM \"django_migrations\" AS \"h\"' does not name a history table: a history table " +
            "is named by a plain Table(name), without a database, an alias or a clause."
        assertThrows(message, try migrator.migrate(db))
        assertThrows(message, try migrator.migrate(db, "migrations", to: "0001"))
        assertThrows(message, try migrator.plan(db))
        assertThrows(message, try migrator.plan(db, "migrations", to: "0001"))
        assertThrows(message, try migrator.prune(db, "migrations"))
        assertThrows(message, try migrator.status(db))
        assertThrows(message, try migrator.show(db))
        assertThrows(message, try migrator.showPlan(db))
        assertThrows(message, try migrator.sql(db, "migrations", "0001"))
        XCTAssertEqual(0, try db.scalar("SELECT count(*) FROM sqlite_master") as? Int64)
    }

    // §7.1: the typed history table is the String one's.
    func test_migrate_recordsInATypedHistoryTable() throws {
        try Library.migrator.historyTable(Table("django_migrations")).migrate(db)
        XCTAssertEqual(all, try history("django_migrations"))
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables(excluding: "django_migrations"))
    }

    // Django: test_commands.MigrateTests.test_migrate_conflict_exit
    func test_migrate_refusesConflictingLeaves() {
        let conflicting = Library.migrator.app("migrations", Migration("0002_conflicting_second").after("0001_initial"))
        assertThrows(
            "Conflicting migrations detected; multiple leaf nodes in the migration graph: " +
                "(0002_conflicting_second, 0002_second in migrations).\nTo fix them run 'makemigrations --merge'",
            try conflicting.migrate(db)
        )
    }

    // Django: test_commands.MigrateTests.test_migrate_inconsistent_history
    func test_migrate_refusesAnInconsistentHistory() throws {
        try Library.migrator.migrate(db)
        try db.run("DELETE FROM ztron_migrations WHERE name = '0001_initial'")
        assertThrows(
            "Migration migrations.0002_second is applied before its dependency migrations.0001_initial on " +
                "database 'default'.",
            try Library.migrator.migrate(db)
        )
    }

    // Django: test_commands.MigrateTests.test_migrate_fake_initial, test_executor soft-applied tests
    func test_fake_recordsWithoutTouchingTheSchema() throws {
        let steps = try Library.migrator.fake().migrate(db)
        XCTAssertEqual(2, steps.count)
        XCTAssertEqual([], try schemaTables())
        XCTAssertEqual(all, try history())
        // Unapplying with fake leaves the (absent) tables alone too.
        try Library.migrator.fake().migrate(db, "migrations", to: "zero")
        XCTAssertEqual([], try history())
    }

    func test_fakeInitial_recordsAnInitialMigrationWhoseTablesExist() throws {
        try Library.migrator.migrate(db, "migrations", to: "0001")
        try db.run("DELETE FROM ztron_migrations")
        // Without fake-initial the tables are created again, and SQLite refuses.
        XCTAssertThrowsError(try Library.migrator.migrate(db, "migrations", to: "0001"))
        XCTAssertEqual([], try history())
        let steps = try Library.migrator.fakeInitial().migrate(db)
        XCTAssertEqual(2, steps.count)
        XCTAssertEqual(all, try history())
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())
    }

    func test_fakeInitial_runsAMigrationWhoseTablesAreMissing() throws {
        try Library.migrator.fakeInitial().migrate(db)
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())
    }

    // Django: test_commands.MigrateTests.test_migrate_plan
    func test_plan_returnsTheStepsWithoutRunningThem() throws {
        let output = BufferedOutput()
        let steps = try Library.migrator.output(output, verbosity: 0).plan(db)
        XCTAssertEqual(["Apply migrations.0001_initial", "Apply migrations.0002_second"], steps.map(\.description))
        XCTAssertEqual([], try tableNames())
        XCTAssertEqual("""
            Planned operations:
            migrations.0001_initial
                Create model Author
                Create model Tribble
                Add field bool to tribble
                Alter unique_together for author (1 constraint(s))
            migrations.0002_second
                Delete model Tribble
                Remove field silly_field from Author
                Add field rating to Author
                Create model Book

            """, output.text)
    }

    func test_plan_describesBackwardsAndEmptyPlans() throws {
        try Library.migrator.migrate(db)
        let empty = BufferedOutput()
        XCTAssertEqual([], try Library.migrator.output(empty, verbosity: 0).plan(db))
        XCTAssertEqual("Planned operations:\n  No planned migration operations.\n", empty.text)

        let backwards = BufferedOutput()
        let steps = try Library.migrator.output(backwards, verbosity: 0).plan(db, "migrations", to: "0001")
        XCTAssertEqual(["Unapply migrations.0002_second"], steps.map(\.description))
        XCTAssertEqual("""
            Planned operations:
            migrations.0002_second
                Undo Delete model Tribble
                Undo Remove field silly_field from Author
                Undo Add field rating to Author
                Undo Create model Book

            """, backwards.text)
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())
    }

    // Django: test_commands.MigrateTests.test_migrate_plan, the RunPython and RunSQL lines
    func test_plan_describesCodeAndSQL() throws {
        let backfill = MigrationCode("Backfill.names") { _ in }
        let migrator = Migrator().app(
            "migrations",
            Migration("0001_initial")
                .runSwift(backfill, reverse: .noop)
                .runSwift(backfill)
                .runSwift { _ in }
                .runSQL("CREATE TABLE note (id INTEGER PRIMARY KEY)", reverse: "DROP TABLE note")
                .runSQL("INSERT INTO note (id)\nVALUES (?)", [1])
        )
        let forwards = BufferedOutput()
        _ = try migrator.output(forwards, verbosity: 0).plan(db)
        XCTAssertEqual("""
            Planned operations:
            migrations.0001_initial
                Raw Swift operation -> Backfill.names
                Raw Swift operation -> Backfill.names
                Raw Swift operation
                Raw SQL operation -> CREATE TABLE note (id INTEGER PRIMA…
                Raw SQL operation -> INSERT INTO note (id)VALUES (?)

            """, forwards.text)

        try migrator.migrate(db)
        let backwards = BufferedOutput()
        _ = try migrator.output(backwards, verbosity: 0).plan(db, "migrations", to: "zero")
        XCTAssertEqual("""
            Planned operations:
            migrations.0001_initial
                Raw Swift operation -> MigrationCode.noop
                Raw Swift operation -> IRREVERSIBLE
                Raw Swift operation -> IRREVERSIBLE
                Raw SQL operation -> DROP TABLE note
                Raw SQL operation -> IRREVERSIBLE

            """, backwards.text)
    }

    // Django: test_commands.MigrateTests.test_migrate (output at verbosity 1 and 2)
    func test_output_printsWhatDjangoPrints() throws {
        let output = BufferedOutput()
        try Library.migrator.output(output).migrate(db)
        XCTAssertEqual("""
            Operations to perform:
              Apply all migrations: migrations
            Running migrations:
              Applying migrations.0001_initial... OK
              Applying migrations.0002_second... OK

            """, output.text)

        let again = BufferedOutput()
        try Library.migrator.output(again).migrate(db)
        XCTAssertEqual("""
            Operations to perform:
              Apply all migrations: migrations
            Running migrations:
              No migrations to apply.

            """, again.text)
    }

    func test_output_namesTheTargetAndTimesTheStepsWhenVerbose() throws {
        let output = BufferedOutput()
        try Library.fixedClock(Library.migrator).output(output, verbosity: 2).migrate(db, "migrations", to: "0001")
        XCTAssertEqual("""
            Operations to perform:
              Target specific migration: 0001_initial, from migrations
            Running pre-migrate handlers for application migrations
            Running migrations:
              Applying migrations.0001_initial... OK (0.000s)
            Running post-migrate handlers for application migrations

            """, output.text)

        let back = BufferedOutput()
        try Library.fixedClock(Library.migrator).output(back, verbosity: 2).migrate(db, "migrations", to: "zero")
        XCTAssertEqual("""
            Operations to perform:
              Unapply all migrations: migrations
            Running pre-migrate handlers for application migrations
            Running migrations:
              Rendering model states... DONE (0.000s)
              Unapplying migrations.0001_initial... OK (0.000s)
            Running post-migrate handlers for application migrations

            """, back.text)
    }

    func test_output_marksFakedSteps() throws {
        let output = BufferedOutput()
        try Library.migrator.fake().output(output).migrate(db, "migrations", to: "0001")
        XCTAssertTrue(output.text.hasSuffix("  Applying migrations.0001_initial... FAKED\n"))
    }

    func test_observer_seesThePlanAndEveryStepInOrder() throws {
        let recorder = EventRecorder()
        let steps = try Library.migrator.observer(recorder).migrate(db)
        XCTAssertEqual([
            .willMigrate(app: "migrations", plan: steps),
            .started(steps[0], fake: false), .finished(steps[0], fake: false),
            .started(steps[1], fake: false), .finished(steps[1], fake: false),
            .didMigrate(app: "migrations", plan: steps)
        ], recorder.events)

        let back = EventRecorder()
        let undone = try Library.migrator.observer(back).migrate(db, "migrations", to: "0001")
        XCTAssertEqual([
            .willMigrate(app: "migrations", plan: undone), .renderingStates, .renderedStates,
            .started(undone[0], fake: false), .finished(undone[0], fake: false),
            .didMigrate(app: "migrations", plan: undone)
        ], back.events)
    }

    // Django: test_commands.MigrateTests.test_prune_*
    func test_prune_removesRowsOfMigrationsThatAreNoLongerRegistered() throws {
        try Library.migrator.migrate(db)
        let output = BufferedOutput()
        let onlyInitial = Migrator().app("migrations", Library.initial)
        XCTAssertEqual([MigrationKey("migrations", "0002_second")],
                       try onlyInitial.output(output).prune(db, "migrations"))
        XCTAssertEqual("Pruning migrations:\n  Pruning migrations.0002_second OK\n", output.text)
        XCTAssertEqual(["migrations.0001_initial"], try history())

        let nothing = BufferedOutput()
        XCTAssertEqual([], try onlyInitial.output(nothing).prune(db, "migrations"))
        XCTAssertEqual("Pruning migrations:\n  No migrations to prune.\n", nothing.text)
        assertThrows("No installed app with label 'unknown'.", try onlyInitial.prune(db, "unknown"))
    }

    // Django: test_commands.MigrateTests.test_migrate_partially_applied_squashed_migration
    func test_migrate_toAPartiallyAppliedSquashGoesToTheLastMigrationItReplaces() throws {
        try Library.migrator.migrate(db, "migrations", to: "0001_initial")
        let squashed = Library.migrator.app("migrations", Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second")
            .createModel(Library.author))
        let steps = try squashed.migrate(db, "migrations", to: "0001_squashed_0002_second")
        XCTAssertEqual(["Apply migrations.0002_second"], steps.map(\.description))
        XCTAssertTrue(try history().contains("migrations.0002_second"))
    }

    // Django: test_commands.MigrateTests.test_prune_respect_app_label, squashed variant
    func test_prune_prunesNothingWhileASquashStillListsThePrunedMigrations() throws {
        try Library.migrator.migrate(db)
        let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second")
            .createModel(Library.author))
        XCTAssertEqual([], try squashed.prune(db, "migrations"))
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history())
    }
}
