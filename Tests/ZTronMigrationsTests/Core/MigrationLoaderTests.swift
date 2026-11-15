import XCTest
import SQLite
@testable import ZTronMigrations

// Ports LoaderTests of django/tests/migrations/test_loader.py under the names in the comments. The
// fixtures of Django's test are directories of modules; here they are the migrators of
// `LoaderFixtures`, with the same names, dependencies and replacements.
//
// The 28 tests of that file are classified as follows.
//
// Ported here: test_load, test_plan_handles_repeated_migrations, test_load_unmigrated_dependency,
//   test_run_before, test_first, test_name_match, test_marked_as_migrated, test_marked_as_unmigrated,
//   test_loading_squashed, test_loading_squashed_complex, test_loading_squashed_complex_multi_apps,
//   test_loading_squashed_complex_multi_apps_partially_applied, test_loading_squashed_erroneous,
//   test_check_consistent_history, test_check_consistent_history_squashed,
//   test_loading_squashed_ref_squashed, test_loading_order_does_not_create_circular_dependency.
// Ported in MigrationRecorderTests: RecorderTests.test_apply, RecorderTests.test_has_table_cached.
// DEVIATION-V2 (migrations are registered, so nothing can be skipped silently): test_ignore_files,
//   whose counterpart is MigratorValidationTests.test_validate_refusesNamesDjangoWouldSkip.
// PYTHON (the import system): test_load_import_error, test_load_module_file, test_load_empty_dir,
//   test_explicit_missing_module, test_loading_namespace_package,
//   test_loading_package_without__file__, PycLoaderTests.test_valid, PycLoaderTests.test_invalid.

private func key(_ app: String, _ name: String) -> MigrationKey {
    MigrationKey(app, name)
}

class MigrationLoaderTests: MigrationTestCase {
    private var recorder: MigrationRecorder!

    override func setUpWithError() throws {
        try super.setUpWithError()
        recorder = MigrationRecorder(db, table: "ztron_migrations")
    }

    override func tearDown() {
        recorder = nil
        super.tearDown()
    }

    /// The migrations still to apply to reach `target`.
    private func pending(_ loader: MigrationLoader, _ target: MigrationKey) throws -> Set<MigrationKey> {
        Set(try loader.graph.forwardsPlan(target)).subtracting(loader.appliedMigrations.keys)
    }

    // test_load
    func test_load_buildsThePlanAndTheState() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic.unmigrated("basic"), connection: db)
        XCTAssertEqual([key("migrations", "0001_initial"), key("migrations", "0002_second")],
                       try loader.graph.forwardsPlan(key("migrations", "0002_second")))
        let state = try loader.projectState(nodes: [key("migrations", "0002_second")])
        XCTAssertEqual(2, state.models.count)
        XCTAssertEqual(["id", "name", "slug", "age", "rating"], try state.model("migrations", "author").fields.names)
        XCTAssertEqual(["id", "author"], try state.model("migrations", "book").fields.names)
        // Unmigrated apps are included too.
        XCTAssertTrue(state.realApps.contains("basic"))
    }

    // test_plan_handles_repeated_migrations
    func test_generatePlan_doesNotReaddMigrationsAlreadyInThePlan() throws {
        let migrator = LoaderFixtures.basic
            .app("migrations2", Migration("0001_initial").after("migrations", "0002_second"))
        let loader = try MigrationLoader(migrator, connection: db)
        let nodes = [key("migrations", "0002_second"), key("migrations2", "0001_initial")]
        XCTAssertEqual([key("migrations", "0001_initial"), key("migrations", "0002_second"), key("migrations2", "0001_initial")],
                       try loader.graph.generatePlan(nodes, atEnd: true))
    }

    // test_load_unmigrated_dependency
    func test_load_followsADependencyOnTheFirstMigrationOfAnotherApp() throws {
        let migrator = Migrator()
            .app("contenttypes", Migration("0001_initial").creating("ContentType", "id"))
            .app("auth", Migration("0001_initial").after("contenttypes", "__first__").creating("User", "id"))
            .app("migrations", Migration("0001_initial").after("auth", "__first__").creating("Book", "id", "user"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("contenttypes", "0001_initial"), key("auth", "0001_initial"), key("migrations", "0001_initial")],
                       try loader.graph.forwardsPlan(key("migrations", "0001_initial")))
        let state = try loader.projectState(nodes: [key("migrations", "0001_initial")])
        XCTAssertEqual(1, state.modelKeys.filter { $0.app == "migrations" }.count)
        XCTAssertEqual(["id", "user"], try state.model("migrations", "book").fields.names)
    }

    // test_run_before
    func test_load_usesRunBefore() throws {
        let migrator = Migrator().app(
            "migrations",
            Migration("0001_initial"),
            Migration("0002_second").after("0001_initial"),
            Migration("0003_third").after("0001_initial").before("migrations", "0002_second")
        )
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("migrations", "0001_initial"), key("migrations", "0003_third"), key("migrations", "0002_second")],
                       try loader.graph.forwardsPlan(key("migrations", "0002_second")))
    }

    // test_first
    func test_load_resolvesFirstToTheRootOfAnApp() throws {
        let migrator = Migrator()
            .app("migrations",
                 Migration("thefirst"),
                 Migration("second").after("thefirst").after("migrations2", "0002_second"))
            .app("migrations2",
                 Migration("0001_initial").after("migrations", "__first__"),
                 Migration("0002_second").after("0001_initial"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("migrations", "thefirst"), key("migrations2", "0001_initial"),
                        key("migrations2", "0002_second"), key("migrations", "second")],
                       try loader.graph.forwardsPlan(key("migrations", "second")))
    }

    // test_name_match
    func test_getMigrationByPrefix_matchesAUniquePrefix() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic, connection: db)
        XCTAssertEqual("0001_initial", try loader.getMigrationByPrefix("migrations", "0001").name)
        assertThrows("There is more than one migration for 'migrations' with the prefix '0'",
                     try loader.getMigrationByPrefix("migrations", "0"))
        assertThrows("There is no migration for 'migrations' with the prefix 'blarg'",
                     try loader.getMigrationByPrefix("migrations", "blarg"))
        XCTAssertThrowsError(try loader.getMigrationByPrefix("migrations", "0")) { error in
            guard case .ambiguity? = error as? MigrationError else { return XCTFail("expected ambiguity, got \(error)") }
        }
        // The prefix is matched within the app only.
        assertThrows("There is no migration for 'other' with the prefix '0001'",
                     try loader.getMigrationByPrefix("other", "0001"))
    }

    // test_marked_as_migrated
    func test_load_marksAnAppWithMigrationsAsMigrated() throws {
        let loader = try MigrationLoader(Migrator().app("migrated_app", Migration("0001_initial")), connection: db)
        XCTAssertEqual(["migrated_app"], loader.migratedApps)
        XCTAssertEqual([], loader.unmigratedApps)
    }

    // test_marked_as_unmigrated
    func test_load_marksAnAppWithoutMigrationsAsUnmigrated() throws {
        let loader = try MigrationLoader(Migrator().unmigrated("migrated_app"), connection: db)
        XCTAssertEqual([], loader.migratedApps)
        XCTAssertEqual(["migrated_app"], loader.unmigratedApps)
        XCTAssertTrue(loader.diskMigrations.isEmpty)
    }

    // test_loading_squashed
    func test_load_usesASquashedMigrationUntilAReplacedOneIsApplied() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashed, connection: db)
        // With nothing applied there is just the one node.
        XCTAssertEqual([key("migrations", "0001_squashed_0002")], loader.graph.nodeKeys)
        // Fake-apply one migration and the old two are used.
        try recorder.recordApplied("migrations", "0001_initial")
        try loader.buildGraph()
        XCTAssertEqual([key("migrations", "0001_initial"), key("migrations", "0002_second")], loader.graph.nodeKeys)
    }

    // test_loading_squashed_complex
    func test_load_handlesAComplexSetOfSquashedMigrations() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashedComplex(), connection: db)
        let target = key("migrations", "7_auto")
        // Empty database: the squashed migration is used.
        XCTAssertEqual(5, try pending(loader, target).count)
        // Starting at 1 or 2 uses the squashed migration too.
        // Starting at 3 to 5 cannot use it. Starting at 5 to 7 is past the squashed migrations.
        for (name, expected) in [("1_auto", 4), ("2_auto", 3), ("3_auto", 4), ("4_auto", 3), ("5_auto", 2),
                                 ("6_auto", 1), ("7_auto", 0)] {
            try recorder.recordApplied("migrations", name)
            try loader.buildGraph()
            XCTAssertEqual(expected, try pending(loader, target).count, "after \(name)")
        }
    }

    // test_loading_squashed_complex_multi_apps
    func test_load_handlesSquashedMigrationsAcrossApps() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashedMultiApps(), connection: db)
        XCTAssertEqual([key("app1", "1_auto"), key("app2", "1_squashed_2"), key("app1", "2_squashed_3"), key("app1", "4_auto")],
                       try loader.graph.forwardsPlan(key("app1", "4_auto")))
    }

    // test_loading_squashed_complex_multi_apps_partially_applied
    func test_load_handlesPartiallyAppliedSquashedMigrationsAcrossApps() throws {
        try recorder.recordApplied("app1", "1_auto")
        try recorder.recordApplied("app1", "2_auto")
        let loader = try MigrationLoader(LoaderFixtures.squashedMultiApps(), connection: db)
        XCTAssertEqual([key("app2", "1_squashed_2"), key("app1", "3_auto"), key("app1", "4_auto")],
                       try pending(loader, key("app1", "4_auto")))
    }

    // test_loading_squashed_erroneous
    func test_load_explainsASquashThatCannotReplaceWhatWasRemoved() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashedComplex(erroneous: true), connection: db)
        let target = key("migrations", "7_auto")
        // Empty database: the squashed migration is used.
        XCTAssertEqual(5, try pending(loader, target).count)
        // Starting at 1 or 2 uses the squashed migration too.
        try recorder.recordApplied("migrations", "1_auto")
        try loader.buildGraph()
        XCTAssertEqual(4, try pending(loader, target).count)
        try recorder.recordApplied("migrations", "2_auto")
        try loader.buildGraph()
        XCTAssertEqual(3, try pending(loader, target).count)
        // Starting at 3 or 4, nonexistent migrations would be needed.
        let message = "Migration migrations.6_auto depends on nonexistent node ('migrations', '5_auto'). Django tried " +
            "to replace migration migrations.5_auto with any of [migrations.3_squashed_5] but wasn't able to because " +
            "some of the replaced migrations are already applied."
        try recorder.recordApplied("migrations", "3_auto")
        assertThrows(message, try loader.buildGraph())
        try recorder.recordApplied("migrations", "4_auto")
        XCTAssertThrowsError(try loader.buildGraph()) { error in
            XCTAssertEqual(.nodeNotFound(message, node: key("migrations", "5_auto")), error as? MigrationError)
        }
        // Starting at 5 to 7 is past the squashed migrations.
        for (name, expected) in [("5_auto", 2), ("6_auto", 1), ("7_auto", 0)] {
            try recorder.recordApplied("migrations", name)
            try loader.buildGraph()
            XCTAssertEqual(expected, try pending(loader, target).count, "after \(name)")
        }
    }

    // test_check_consistent_history
    func test_checkConsistentHistory_reportsAMigrationAppliedBeforeItsDependency() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic, connection: nil)
        XCTAssertNoThrow(try loader.checkConsistentHistory(db))
        try recorder.recordApplied("migrations", "0002_second")
        XCTAssertThrowsError(try loader.checkConsistentHistory(db)) { error in
            XCTAssertEqual(
                .inconsistentHistory("Migration migrations.0002_second is applied before its dependency " +
                    "migrations.0001_initial on database 'default'."),
                error as? MigrationError
            )
        }
    }

    // test_check_consistent_history_squashed
    func test_checkConsistentHistory_ignoresUnappliedSquashesWhoseReplacedMigrationsAreApplied() throws {
        let migrator = LoaderFixtures.squashed.app("migrations", Migration("0003_third").after("0002_second"))
        let loader = try MigrationLoader(migrator, connection: nil)
        try recorder.recordApplied("migrations", "0001_initial")
        try recorder.recordApplied("migrations", "0002_second")
        XCTAssertNoThrow(try loader.checkConsistentHistory(db))
        try recorder.recordApplied("migrations", "0003_third")
        XCTAssertNoThrow(try loader.checkConsistentHistory(db))
    }

    // test_loading_squashed_ref_squashed
    //
    // app_1       1 --> 2 ---------------------*--> 3        *--> 4
    //              \                          /             /
    //               *-------------------*----/--> 2_sq_3 --*
    //                \                 /    /
    // =============== \ ============= / == / ======================
    // app_2            *--> 1_sq_2 --*    /
    //                   \                /
    //                    *--> 1 --> 2 --*
    //
    // where 2_sq_3 replaces 2 and 3 in app_1, and 1_sq_2 replaces 1 and 2 in app_2.
    func test_load_handlesANewMigrationThatRefersToASquashedOne() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashedMultiApps(referencingSquashed: true), connection: db)
        let target = key("app1", "4_auto")
        // With nothing applied both migrations are squashed.
        XCTAssertEqual([key("app1", "1_auto"), key("app2", "1_squashed_2"), key("app1", "2_squashed_3"), target],
                       try pending(loader, target))
        // Migrating to a replaced migration is not possible while migrations are replaced.
        assertThrows("Node ('app1', '3_auto') not a valid node", try loader.graph.forwardsPlan(key("app1", "3_auto")))
        // It is when they are not.
        loader.replaceMigrations = false
        try loader.buildGraph()
        XCTAssertEqual([key("app1", "1_auto"), key("app2", "1_auto"), key("app2", "2_auto"), key("app1", "2_auto"),
                        key("app1", "3_auto")], try pending(loader, key("app1", "3_auto")))
        loader.replaceMigrations = true
        // Fake-apply a few from app1: its squashed migration is taken apart.
        try recorder.recordApplied("app1", "1_auto")
        try recorder.recordApplied("app1", "2_auto")
        try loader.buildGraph()
        XCTAssertEqual([key("app2", "1_squashed_2"), key("app1", "3_auto"), target], try pending(loader, target))
        // Fake-apply one from app2: its squashed migration is taken apart too.
        try recorder.recordApplied("app2", "1_auto")
        try loader.buildGraph()
        XCTAssertEqual([key("app2", "2_auto"), key("app1", "3_auto"), target], try pending(loader, target))
    }

    // test_loading_order_does_not_create_circular_dependency
    //
    // app1  0001_squashed_initial  replaces app1.0001_initial
    //       0002_squashed_initial  replaces app1.0001_initial,
    //                              depends on app1.0001_squashed_initial and app2.0001_squashed_initial
    // app2  0001_squashed_initial  replaces app2.0001_initial
    //
    // Replacing in the order 0002, 0001 would create a cycle; the order of the names does not.
    func test_load_replacesInAnOrderThatCreatesNoCircularDependency() throws {
        let migrator = Migrator()
            .app("app1",
                 Migration("0002_squashed_initial").initial()
                    .after("0001_squashed_initial").after("app2", "0001_squashed_initial").replacing("0001_initial"),
                 Migration("0001_squashed_initial").initial().replacing("0001_initial"),
                 Migration("0001_initial").initial())
            .app("app2",
                 Migration("0001_squashed_initial").initial().replacing("0001_initial"),
                 Migration("0001_initial").initial().after("app1", "0001_initial"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("app1", "0001_squashed_initial"), key("app2", "0001_squashed_initial"),
                        key("app1", "0002_squashed_initial")],
                       try loader.graph.forwardsPlan(key("app1", "0002_squashed_initial")))
    }
}
