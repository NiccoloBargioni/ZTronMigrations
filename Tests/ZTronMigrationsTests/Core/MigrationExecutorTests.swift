import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3: tests/migrations/test_executor.py. Not ported: test_custom_user and
// test_detect_soft_applied_add_field_manytomanyfield (ORM: swappable auth user, many-to-many),
// test_migrate_skips_schema_creation (PYTHON: mocks the recorder; covered by the statement counts in
// MigratePerformanceTests).
class MigrationExecutorTests: MigrationTestCase {
    private func executor(_ migrator: Migrator = Library.migrator) throws -> MigrationExecutor {
        try MigrationExecutor(migrator, connection: db)
    }

    private func describe(_ plan: MigrationExecutor.Plan) -> [String] {
        plan.map { ($0.backwards ? "-" : "+") + $0.migration.key.description }
    }

    /// Records migrations as applied without running them.
    private func record(_ keys: MigrationKey...) throws {
        let recorder = MigrationRecorder(db, table: "ztron_migrations")
        try recorder.ensureSchema()
        for key in keys {
            try recorder.recordApplied(key.app, key.name)
        }
    }

    private func target(_ app: String, _ name: String) -> MigrationTarget {
        .migration(MigrationKey(app, name))
    }

    // MARK: - Plans

    // Django: ExecutorTests.test_run (the plan part)
    func test_migrationPlan_goesForwardsThenBackwards() throws {
        XCTAssertEqual(["+migrations.0001_initial", "+migrations.0002_second"],
                       describe(try executor().migrationPlan([target("migrations", "0002_second")])))
        try Library.migrator.migrate(db)
        XCTAssertEqual(["-migrations.0002_second", "-migrations.0001_initial"],
                       describe(try executor().migrationPlan([.zero(app: "migrations")])))
        XCTAssertEqual([], describe(try executor().migrationPlan([target("migrations", "0002_second")])))
        XCTAssertEqual(["+migrations.0001_initial", "+migrations.0002_second"],
                       describe(try executor().migrationPlan([target("migrations", "0002_second")], cleanStart: true)))
    }

    // Django: ExecutorUnitTests.test_minimize_rollbacks
    func test_migrationPlan_rollsBackOnlyTheTargetsOwnChildren() throws {
        let migrator = Migrator()
            .app("a", Migration("1"), Migration("2").after("1"))
            .app("b", Migration("1").after("a", "1"))
        try record(MigrationKey("a", "1"), MigrationKey("b", "1"), MigrationKey("a", "2"))
        XCTAssertEqual(["-a.2"], describe(try executor(migrator).migrationPlan([target("a", "1")])))
    }

    // Django: ExecutorUnitTests.test_minimize_rollbacks_branchy
    func test_migrationPlan_rollsBackEveryBranchAboveTheTarget() throws {
        let migrator = Migrator()
            .app("a", Migration("1"), Migration("2").after("1"), Migration("3").after("1"),
                 Migration("4").after("2").after("3"))
            .app("b", Migration("1").after("a", "1"), Migration("2").after("1").after("a", "2"))
        try record(MigrationKey("a", "1"), MigrationKey("b", "1"), MigrationKey("a", "2"), MigrationKey("b", "2"),
                   MigrationKey("a", "3"), MigrationKey("a", "4"))
        XCTAssertEqual(["-b.2", "-a.4", "-a.2", "-a.3"], describe(try executor(migrator).migrationPlan([target("a", "1")])))
    }

    // Django: ExecutorUnitTests.test_backwards_nothing_to_do
    func test_migrationPlan_doesNothingWhenTheTargetIsSatisfied() throws {
        let migrator = Migrator()
            .app("a", Migration("1"), Migration("2").after("1"))
            .app("b", Migration("1").after("a", "1"))
            .app("c", Migration("1").after("a", "1"))
        try record(MigrationKey("a", "1"), MigrationKey("b", "1"))
        XCTAssertEqual([], describe(try executor(migrator).migrationPlan([target("a", "1")])))
    }

    func test_migrationPlan_reportsAnUnknownTarget() throws {
        XCTAssertThrowsError(try executor().migrationPlan([target("migrations", "0009_missing")])) { error in
            XCTAssertEqual("Node ('migrations', '0009_missing') not a valid node", "\(error)")
        }
    }

    // MARK: - Running

    // Django: ExecutorTests.test_empty_plan
    func test_migrate_withAnEmptyPlanTouchesNothing() throws {
        let executor = try executor()
        let plan = try executor.migrationPlan([target("migrations", "0002_second")])
        XCTAssertEqual(2, plan.count)
        // Fake-apply all migrations.
        try executor.migrate([target("migrations", "0002_second")], fake: true)
        // Rebuild the graph to reflect the new DB state.
        try executor.loader.buildGraph()
        XCTAssertEqual([], describe(try executor.migrationPlan([target("migrations", "0002_second")])))
        // The resulting state should include applied migrations.
        let state = try executor.migrate([target("migrations", "0002_second")])
        XCTAssertNotNil(state.models[ModelKey("migrations", "book")])
        XCTAssertNotNil(state.models[ModelKey("migrations", "author")])
        XCTAssertNil(state.models[ModelKey("migrations", "tribble")])
        XCTAssertEqual([], try schemaTables())
    }

    func test_migrate_withAnEmptyPlanAndNoHistoryTableCreatesNone() throws {
        let state = try executor().migrate([], plan: [])
        XCTAssertTrue(state.models.isEmpty)
        XCTAssertEqual([], try tableNames())
    }

    // Django: ExecutorTests.test_mixed_plan_not_supported
    func test_migrate_refusesAPlanThatGoesBothWays() throws {
        let executor = try executor()
        let plan: MigrationExecutor.Plan = [
            (try executor.loader.getMigration("migrations", "0001_initial"), false),
            (try executor.loader.getMigration("migrations", "0002_second"), true)
        ]
        assertThrows(
            "Migration plans with both forwards and backwards migrations are not supported. Please split your " +
                "migration process into separate plans of only forwards OR backwards migrations.",
            try executor.migrate([], plan: plan)
        )
    }

    // Django: ExecutorTests.test_soft_apply
    func test_detectSoftApplied_looksForTheTablesOfAnInitialMigration() throws {
        let executor = try executor()
        let initial = try executor.loader.getMigration("migrations", "0001_initial")
        let second = try executor.loader.getMigration("migrations", "0002_second")
        XCTAssertFalse(try executor.detectSoftApplied(nil, initial).applied)
        try Library.migrator.migrate(db, "migrations", to: "0001")
        XCTAssertTrue(try executor.detectSoftApplied(nil, initial).applied)
        XCTAssertTrue(try executor.detectSoftApplied(ProjectState(), initial).applied)
        // Not the first migration of its app, and not marked initial.
        XCTAssertFalse(try executor.detectSoftApplied(nil, second).applied)
        XCTAssertFalse(try executor.detectSoftApplied(nil, initial.initial(false)).applied)
        // Marked initial explicitly, it is judged by its tables and columns, which are not all there.
        XCTAssertFalse(try executor.detectSoftApplied(nil, second.initial()).applied)
    }

    func test_detectSoftApplied_needsEveryAddedColumn() throws {
        try db.execute("CREATE TABLE \"migrations_author\" (\"id\" integer PRIMARY KEY)")
        try db.execute("CREATE TABLE \"migrations_tribble\" (\"id\" integer PRIMARY KEY, \"fluffy\" bool)")
        let executor = try executor()
        let initial = try executor.loader.getMigration("migrations", "0001_initial")
        // The `bool` column that AddField creates is missing.
        XCTAssertFalse(try executor.detectSoftApplied(nil, initial).applied)
        try db.execute("ALTER TABLE \"migrations_tribble\" ADD COLUMN \"BOOL\" bool")
        XCTAssertTrue(try executor.detectSoftApplied(nil, initial).applied)
    }

    func test_detectSoftApplied_skipsModelsWithoutATableHere() throws {
        struct NoTribbles: MigrationRouter {
            func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
                model == "tribble" ? false : nil
            }
        }
        try db.execute("CREATE TABLE \"migrations_author\" (\"id\" integer PRIMARY KEY)")
        let routed = try executor(Library.migrator.router(NoTribbles()))
        let initial = try routed.loader.getMigration("migrations", "0001_initial")
        XCTAssertTrue(try routed.detectSoftApplied(nil, initial).applied)
        // A migration that only creates unmanaged models finds nothing to go by.
        let unmanaged = Migrator().app("migrations", Migration("0001_initial").initial().createModel(Model("View").unmanaged()))
        let other = try executor(unmanaged)
        XCTAssertFalse(try other.detectSoftApplied(nil, other.loader.getMigration("migrations", "0001_initial")).applied)
    }

    // Django: the swapped-model lookup of detect_soft_applied (ExecutorTests.test_custom_user)
    func test_detectSoftApplied_looksForTheTableOfTheModelThatStandsIn() throws {
        let user = Model("User").field("id", .auto()).swappable("AUTH_USER_MODEL")
        let migrator = Migrator()
            .app("migrations", Migration("0001_initial").initial().createModel(user))
            .models("people", Model("Person").field("id", .auto()))
            .swappable("AUTH_USER_MODEL", "people.Person")
        let swapped = try executor(migrator)
        let initial = try swapped.loader.getMigration("migrations", "0001_initial")
        XCTAssertFalse(try swapped.detectSoftApplied(nil, initial).applied)
        try db.execute("CREATE TABLE \"people_person\" (\"id\" integer PRIMARY KEY)")
        XCTAssertTrue(try swapped.detectSoftApplied(nil, initial).applied)
        // A setting that names a model nobody declared cannot be looked for.
        let lost = try executor(migrator.swappable("AUTH_USER_MODEL", "people.Nobody"))
        XCTAssertThrowsError(try lost.detectSoftApplied(nil, initial)) { error in
            XCTAssertEqual(.invalid("No installed app with label 'people' has a model named 'nobody'."),
                           error as? MigrationError)
        }
    }

    func test_migrateAllBackwards_skipsAStepThatIsNotInTheFullPlan() throws {
        try Library.migrator.migrate(db)
        let executor = try executor()
        let stray = Migration("0009_stray").bound(to: "migrations").deleteModel("Author")
        // Nothing is unapplied, and the state is the one the full plan leads to.
        let state = try executor.migrateAllBackwards([(stray, true)], executor.migrationPlan([target("migrations", "0002_second")],
                                                                                           cleanStart: true), fake: false)
        XCTAssertNotNil(state.models[ModelKey("migrations", "author")])
        XCTAssertEqual(["migrations_author", "migrations_book"], try schemaTables())
    }

    // Django: ExecutorTests.test_process_callback
    func test_progress_reportsEveryStep() throws {
        var events = [String]()
        let executor = try MigrationExecutor(Library.migrator, connection: db) { event in
            switch event {
            case .renderStart: events.append("render_start")
            case .renderSuccess: events.append("render_success")
            case .applyStart(let migration, let fake): events.append("apply_start \(migration) \(fake)")
            case .applySuccess(let migration, let fake): events.append("apply_success \(migration) \(fake)")
            case .unapplyStart(let migration, let fake): events.append("unapply_start \(migration) \(fake)")
            case .unapplySuccess(let migration, let fake): events.append("unapply_success \(migration) \(fake)")
            }
        }
        try executor.migrate([target("migrations", "0001_initial")])
        try executor.loader.buildGraph()
        try executor.migrate([.zero(app: "migrations")])
        XCTAssertEqual([
            "render_start", "render_success",
            "apply_start migrations.0001_initial false", "apply_success migrations.0001_initial false",
            "render_start", "render_success",
            "unapply_start migrations.0001_initial false", "unapply_success migrations.0001_initial false"
        ], events)
    }

    // Django: ExecutorTests.test_unrelated_applied_migrations_mutate_state
    func test_migrateBackwards_keepsUnrelatedAppliedMigrationsInTheState() throws {
        let migrator = Library.migrator
            .app("other", Migration("0001_initial").createModel(Model("Thing").field("id", .auto())))
        try migrator.migrate(db)
        let executor = try executor(migrator)
        let state = try executor.migrate([target("migrations", "0001_initial")])
        XCTAssertNotNil(state.models[ModelKey("other", "thing")])
        XCTAssertNotNil(state.models[ModelKey("migrations", "tribble")])
        XCTAssertNil(state.models[ModelKey("migrations", "book")])
    }

    // Django: ExecutorTests.test_apply_all_replaced_marks_replacement_as_applied
    func test_recordMigration_recordsWhatASquashReplaces() throws {
        let squashed = Migration("0001_squashed_0002_second").replacing("0001_initial", "0002_second")
        let executor = try executor(Migrator().app("migrations", squashed))
        try executor.recorder.ensureSchema()
        try executor.recordMigration(MigrationKey("migrations", "0001_squashed_0002_second"))
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second", "migrations.0001_squashed_0002_second"],
                       try history())
        try executor.recordMigration(MigrationKey("migrations", "0001_squashed_0002_second"), forward: false)
        XCTAssertEqual([], try history())
    }

    // Django: ExecutorTests.test_migrate_marks_replacement_applied_even_if_it_did_nothing,
    // test_migrate_marks_replacement_unapplied
    func test_checkReplacements_marksASquashWhoseReplacedMigrationsAreApplied() throws {
        try record(MigrationKey("migrations", "0001_initial"), MigrationKey("migrations", "0002_second"))
        let squashed = Migration("0001_squashed_0002_second").replacing("0001_initial", "0002_second")
        let executor = try executor(Migrator().app("migrations", squashed))
        try executor.migrate([target("migrations", "0001_squashed_0002_second")])
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second", "migrations.0001_squashed_0002_second"],
                       try history())
        try executor.loader.buildGraph()
        try executor.migrate([.zero(app: "migrations")], fake: true)
        XCTAssertEqual([], try history())
    }

    // Django: ExecutorTests.test_migrations_applied_and_recorded_atomically
    func test_applyMigration_recordsInsideTheMigrationsTransaction() throws {
        let failing = Migration("0001_initial").createModel(Library.tribble).runSwift { _ in
            throw MigrationError.invalid("abort the migration")
        }
        let executor = try executor(Migrator().app("migrations", failing))
        try executor.recorder.ensureSchema()
        assertThrows("abort the migration",
                     try executor.applyMigration(ProjectState(), executor.loader.getMigration("migrations", "0001_initial")))
        // The migration isn't recorded as applied since it failed, and its table is gone with it.
        XCTAssertEqual([], try history())
        XCTAssertEqual([], try schemaTables())
    }

    // Django: ExecutorTests.test_non_atomic_migration
    func test_applyMigration_keepsWhatANonAtomicMigrationDidBeforeItFailed() throws {
        let failing = Migration("0001_initial").nonAtomic().createModel(Library.tribble).runSwift { _ in
            throw MigrationError.invalid("abort the migration")
        }
        let migrator = Migrator().app("migrations", failing)
        assertThrows("abort the migration", try migrator.migrate(db))
        XCTAssertEqual(["migrations_tribble"], try schemaTables())
        XCTAssertEqual([], try history())
    }

    // Django: ExecutorTests.test_atomic_operation_in_non_atomic_migration
    func test_applyMigration_rollsBackAnAtomicOperationOfANonAtomicMigration() throws {
        let failing = Migration("0001_initial").nonAtomic().createModel(Library.tribble).runSwift(atomic: true) { context in
            try context.execute("INSERT INTO \"migrations_tribble\" (\"fluffy\") VALUES (1)")
            throw MigrationError.invalid("abort the operation")
        }
        assertThrows("abort the operation", try Migrator().app("migrations", failing).migrate(db))
        XCTAssertEqual(["migrations_tribble"], try schemaTables())
        XCTAssertEqual([], try rows("migrations_tribble"))
    }
}
