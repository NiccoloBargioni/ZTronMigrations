import XCTest
import SQLite
@testable import ZTronMigrations

private func key(_ app: String, _ name: String) -> MigrationKey {
    MigrationKey(app, name)
}

/// Branches of the loader that Django's own loader tests reach only through its commands.
class MigrationLoaderBehaviourTests: MigrationTestCase {
    private var recorder: MigrationRecorder!

    override func setUpWithError() throws {
        try super.setUpWithError()
        recorder = MigrationRecorder(db, table: "ztron_migrations")
    }

    override func tearDown() {
        recorder = nil
        super.tearDown()
    }

    // MARK: - Loading

    func test_init_canLeaveTheGraphUnbuilt() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic, connection: db, load: false)
        XCTAssertTrue(loader.diskMigrations.isEmpty)
        XCTAssertEqual(0, loader.graph.count)
        XCTAssertEqual([], executed)
        try loader.buildGraph()
        XCTAssertEqual([key("migrations", "0001_initial"), key("migrations", "0002_second")], loader.diskMigrations.keys)
        XCTAssertEqual(2, loader.graph.count)
    }

    func test_init_sharesOneRecorder() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic, connection: db)
        XCTAssertTrue(loader.recorder?.connection === db)
        XCTAssertEqual("ztron_migrations", loader.recorder?.tableName)
        XCTAssertNil(try MigrationLoader(LoaderFixtures.basic, connection: nil).recorder)
        XCTAssertEqual("django_migrations",
                       try MigrationLoader(LoaderFixtures.basic.historyTable("django_migrations"), connection: db)
                           .recorder?.tableName)
        let shared = try MigrationLoader(LoaderFixtures.basic, connection: db, recorder: recorder)
        XCTAssertTrue(shared.recorder === recorder)
        XCTAssertTrue(shared.connection === db)
        XCTAssertEqual("ztron_migrations", shared.migrator.historyTableName)
        XCTAssertFalse(shared.ignoreNoMigrations)
    }

    // Design, performance bound P3: two read statements however many migrations are applied.
    func test_buildGraph_readsTheHistoryWithTwoStatements() throws {
        var migrations = [Migration("0000")]
        for index in 1..<1000 {
            migrations.append(Migration(String(format: "%04d", index)).after(String(format: "%04d", index - 1)))
        }
        try db.transaction {
            for migration in migrations {
                try recorder.recordApplied("big", migration.name)
            }
        }
        resetTrace()
        let loader = try MigrationLoader(Migrator().app("big", migrations), connection: db)
        XCTAssertEqual(2, executed.count)
        XCTAssertEqual(2, readStatements.count)
        XCTAssertEqual(1000, loader.appliedMigrations.count)
        XCTAssertEqual(1000, loader.graph.count)
        XCTAssertEqual([key("big", "0999")], loader.graph.leafNodes())
        // Without a history table there is one statement, and nothing is created.
        let empty = try Connection()
        var statements = 0
        empty.trace { _ in statements += 1 }
        XCTAssertTrue(try MigrationLoader(Migrator().app("big", migrations), connection: empty).appliedMigrations.isEmpty)
        XCTAssertEqual(1, statements)
    }

    func test_load_ordersAppsByRegistrationAndMigrationsByName() throws {
        let migrator = Migrator()
            .app("zebra", Migration("0002_b").after("0001_a"), Migration("0001_a"))
            .unmigrated("legacy")
            .app("apple", Migration("0001_initial"))
            .app("zebra", Migration("0001_Z"))
        let loader = try MigrationLoader(migrator, connection: nil)
        XCTAssertEqual([key("zebra", "0001_Z"), key("zebra", "0001_a"), key("zebra", "0002_b"), key("apple", "0001_initial")],
                       loader.diskMigrations.keys)
        XCTAssertEqual(loader.diskMigrations.keys, loader.graph.nodeKeys)
        XCTAssertEqual(["zebra", "apple"], loader.migratedApps)
        XCTAssertEqual(["legacy"], loader.unmigratedApps)
        XCTAssertTrue(loader.appliedMigrations.isEmpty)
    }

    func test_load_reportsDeclarationMistakes() {
        let migrator = Migrator().app("ztron", Migration("0001_initial"), Migration("0001_initial"))
        assertThrows("Migration ztron.0001_initial is registered more than once.",
                     try MigrationLoader(migrator, connection: db))
    }

    func test_getMigration_findsNodesOfTheGraph() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashed, connection: db)
        XCTAssertEqual("0001_squashed_0002", try loader.getMigration("migrations", "0001_squashed_0002").name)
        // A replaced migration is registered, but it is not in the graph.
        assertThrows("('migrations', '0001_initial')", try loader.getMigration("migrations", "0001_initial"))
        XCTAssertEqual("0001_initial", try loader.getMigrationByPrefix("migrations", "0001_i").name)
    }

    // MARK: - Dependencies

    func test_checkKey_resolvesLatestToTheLeafOfAnApp() throws {
        let migrator = LoaderFixtures.basic.app("shop", Migration("0001_initial").after("migrations", "__latest__"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("migrations", "0002_second")], loader.graph.parents(of: key("shop", "0001_initial")))
    }

    func test_checkKey_ignoresFirstOfTheSameAppAndOfUnmigratedApps() throws {
        let migrator = Migrator()
            .unmigrated("legacy")
            .app("shop",
                 Migration("0001_initial").after("__first__").after("legacy", "__first__").after("legacy", "__latest__")
                    .before("shop", "__first__"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual("Graph: 1 nodes, 0 edges", loader.graph.description)
    }

    func test_checkKey_refusesUnknownAndEmptyApps() throws {
        assertThrows("Dependency on unknown app: missing",
                     try MigrationLoader(Migrator().app("shop", Migration("0001_initial").after("missing", "__first__")),
                                         connection: db))
        let onEmpty = Migrator()
            .app("empty", [Migration]())
            .app("shop", Migration("0001_initial").after("empty", "__first__"))
        assertThrows("Dependency on app with no migrations: empty", try MigrationLoader(onEmpty, connection: db))
        // makemigrations lets a migration depend on an app before that app has migrations.
        let tolerant = try MigrationLoader(onEmpty, connection: db, ignoreNoMigrations: true)
        XCTAssertEqual("Graph: 1 nodes, 0 edges", tolerant.graph.description)
        XCTAssertTrue(tolerant.ignoreNoMigrations)
        XCTAssertEqual(["empty", "shop"], tolerant.migratedApps)
    }

    func test_load_resolvesSwappableDependencies() throws {
        let migrator = Migrator()
            .swappable("USER", "accounts.Person")
            .app("accounts", Migration("0001_initial"), Migration("0002_more").after("0001_initial"))
            .app("shop", Migration("0001_initial").after(swappable: "USER"))
        let loader = try MigrationLoader(migrator, connection: db)
        XCTAssertEqual([key("accounts", "0001_initial")], loader.graph.parents(of: key("shop", "0001_initial")))
        XCTAssertEqual(key("accounts", "__first__"), migrator.swappableDependency("USER"))
        XCTAssertNil(migrator.swappableDependency("OTHER"))
        XCTAssertEqual(key("accounts", "__first__"), migrator.swappable("X", "accounts").swappableDependency("X"))
    }

    func test_buildGraph_reportsADependencyOnAMissingMigration() {
        let migrator = Migrator().app("shop", Migration("0002_more").after("0001_initial"))
        XCTAssertThrowsError(try MigrationLoader(migrator, connection: db)) { error in
            XCTAssertEqual(
                .nodeNotFound("Migration shop.0002_more dependencies reference nonexistent parent node " +
                    "('shop', '0001_initial')", node: key("shop", "0001_initial"), origin: key("shop", "0002_more")),
                error as? MigrationError
            )
        }
        let runBefore = Migrator().app("shop", Migration("0001_initial").before("other", "0001_initial"))
        assertThrows("Migration shop.0001_initial dependencies reference nonexistent child node ('other', '0001_initial')",
                     try MigrationLoader(runBefore, connection: db))
    }

    func test_buildGraph_reportsACircularDependency() {
        let migrator = Migrator()
            .app("a", Migration("0001").after("b", "0001"))
            .app("b", Migration("0001").after("a", "0001"))
        XCTAssertThrowsError(try MigrationLoader(migrator, connection: db)) { error in
            XCTAssertEqual(.circularDependency("a.0001, b.0001"), error as? MigrationError)
        }
    }

    // MARK: - Replacements

    /// 1 <- 2 <- 3, a squash of 1 and 2, and a squash of that squash and 3.
    private var nestedSquashes: Migrator {
        Migrator().app(
            "app",
            Migration("1_auto"),
            Migration("2_auto").after("1_auto"),
            Migration("3_auto").after("2_auto"),
            Migration("1_squashed_2").replacing("1_auto", "2_auto"),
            Migration("1_squashed_3").replacing("1_squashed_2", "3_auto"),
            Migration("4_auto").after("3_auto")
        )
    }

    func test_replacements_nest() throws {
        let loader = try MigrationLoader(nestedSquashes, connection: db)
        XCTAssertEqual([key("app", "1_squashed_2"), key("app", "1_squashed_3")], loader.replacements.keys)
        XCTAssertEqual([key("app", "1_squashed_3"), key("app", "4_auto")], try loader.graph.forwardsPlan(key("app", "4_auto")))
        XCTAssertEqual([key("app", "1_auto"), key("app", "2_auto"), key("app", "3_auto")],
                       loader.resolveReplacedMigrationKeys(try loader.getMigration("app", "1_squashed_3")).sorted())
        XCTAssertTrue(loader.appliedMigrations.isEmpty)
    }

    func test_replacements_markAnInnerSquashAppliedAndTakeTheOuterOneApart() throws {
        try recorder.recordApplied("app", "1_auto")
        try recorder.recordApplied("app", "2_auto")
        let loader = try MigrationLoader(nestedSquashes, connection: db)
        // 1 and 2 are applied, so the squash of them counts as applied, without a time of its own.
        XCTAssertEqual([key("app", "1_auto"), key("app", "2_auto"), key("app", "1_squashed_2")], loader.appliedMigrations.keys)
        XCTAssertEqual(.some(nil), loader.appliedMigrations[key("app", "1_squashed_2")])
        XCTAssertNotNil(loader.appliedMigrations[key("app", "1_auto")] ?? nil)
        // The outer squash is partially applied and leaves the graph.
        XCTAssertEqual([key("app", "1_squashed_2"), key("app", "3_auto"), key("app", "4_auto")],
                       try loader.graph.forwardsPlan(key("app", "4_auto")))
    }

    func test_replacements_useTheOuterSquashOnceEverythingIsApplied() throws {
        for name in ["1_auto", "2_auto", "3_auto"] {
            try recorder.recordApplied("app", name)
        }
        let loader = try MigrationLoader(nestedSquashes, connection: db)
        XCTAssertEqual([key("app", "1_squashed_3"), key("app", "4_auto")], try loader.graph.forwardsPlan(key("app", "4_auto")))
        XCTAssertTrue(loader.appliedMigrations.contains(key("app", "1_squashed_2")))
        XCTAssertTrue(loader.appliedMigrations.contains(key("app", "1_squashed_3")))
    }

    func test_replacements_decideTheStatusOfARecordedSquashFromWhatItReplaces() throws {
        // As in Django: a squash recorded on its own is not applied while what it replaces is not,
        // and one recorded together with everything it replaces loses its own time.
        try recorder.recordApplied("migrations", "0001_squashed_0002")
        let loader = try MigrationLoader(LoaderFixtures.squashed, connection: db)
        XCTAssertFalse(loader.appliedMigrations.contains(key("migrations", "0001_squashed_0002")))
        try recorder.recordApplied("migrations", "0001_initial")
        try recorder.recordApplied("migrations", "0002_second")
        try loader.buildGraph()
        XCTAssertEqual(.some(nil), loader.appliedMigrations[key("migrations", "0001_squashed_0002")])
        XCTAssertEqual([key("migrations", "0001_squashed_0002"), key("migrations", "0001_initial"),
                        key("migrations", "0002_second")], loader.appliedMigrations.keys)
    }

    func test_replacements_reportACycle() {
        let migrator = Migrator().app("app", Migration("b").replacing("a"), Migration("a").replacing("b"))
        XCTAssertThrowsError(try MigrationLoader(migrator, connection: db)) { error in
            XCTAssertEqual(.command("Cyclical squash replacement found, starting at ('app', 'a')"), error as? MigrationError)
        }
        assertThrows("Cyclical squash replacement found, starting at ('app', 'a')",
                     try MigrationLoader(Migrator().app("app", Migration("a").replacing("a")), connection: db))
    }

    func test_replacements_areLeftAloneWhenSwitchedOff() throws {
        let loader = try MigrationLoader(LoaderFixtures.squashed, connection: db, replaceMigrations: false)
        XCTAssertEqual(3, loader.graph.count)
        XCTAssertFalse(loader.replaceMigrations)
        XCTAssertEqual([key("migrations", "0001_squashed_0002")], loader.replacements.keys)
    }

    func test_resolveReplacedMigrationKeys_expandsSharedAndCyclicReplacements() throws {
        // Two squashes replace the same inner squash; and two replace each other.
        let migrator = Migrator().app(
            "app",
            Migration("inner").replacing("1", "2"),
            Migration("left").replacing("inner", "3"),
            Migration("right").replacing("inner", "4"),
            Migration("outer").replacing("left", "right"),
            Migration("ping").replacing("pong"),
            Migration("pong").replacing("ping")
        )
        let loader = try MigrationLoader(migrator, connection: nil, load: false)
        try loader.loadDisk()
        func resolved(_ name: String) -> [String] {
            guard let migration = loader.diskMigrations[key("app", name)] else { return ["missing"] }
            return loader.resolveReplacedMigrationKeys(migration).map(\.name).sorted()
        }
        XCTAssertEqual(["1", "2", "3", "4"], resolved("outer"))
        XCTAssertEqual(["1", "2"], resolved("inner"))
        // Where Python recurses until it fails, the expansion stops at the migration it started from.
        XCTAssertEqual(["ping"], resolved("ping"))
    }

    func test_allReplacedApplied_followsNestedReplacements() throws {
        let loader = try MigrationLoader(nestedSquashes, connection: nil, replaceMigrations: false)
        let inner = key("app", "1_squashed_2")
        let outer = key("app", "1_squashed_3")
        XCTAssertFalse(loader.allReplacedApplied(key("app", "1_auto"), []))
        XCTAssertFalse(loader.allReplacedApplied(inner, [key("app", "1_auto")]))
        XCTAssertTrue(loader.allReplacedApplied(inner, [key("app", "1_auto"), key("app", "2_auto")]))
        XCTAssertFalse(loader.allReplacedApplied(outer, [key("app", "1_auto"), key("app", "2_auto")]))
        XCTAssertTrue(loader.allReplacedApplied(outer, [key("app", "1_auto"), key("app", "2_auto"), key("app", "3_auto")]))
        XCTAssertTrue(loader.allReplacedApplied(outer, [inner, key("app", "3_auto")]))
    }

    func test_allReplacedApplied_endsOnReplacementsThatReferToEachOther() throws {
        let migrator = Migrator().app("app", Migration("ping").replacing("pong"), Migration("pong").replacing("ping"))
        let loader = try MigrationLoader(migrator, connection: nil, replaceMigrations: false)
        XCTAssertFalse(loader.allReplacedApplied(key("app", "ping"), []))
        XCTAssertTrue(loader.allReplacedApplied(key("app", "ping"), [key("app", "pong")]))
    }

    // MARK: - History and state

    func test_checkConsistentHistory_namesTheDatabaseItChecked() throws {
        let other = try Connection()
        let otherRecorder = MigrationRecorder(other, table: "ztron_migrations")
        try otherRecorder.recordApplied("migrations", "0002_second")
        try otherRecorder.recordApplied("unknown", "0001_initial")
        let replica = LoaderFixtures.basic.with { $0.routing.alias = "replica" }
        let loader = try MigrationLoader(replica, connection: db)
        XCTAssertNoThrow(try loader.checkConsistentHistory(db))
        assertThrows("Migration migrations.0002_second is applied before its dependency migrations.0001_initial " +
            "on database 'replica'.", try loader.checkConsistentHistory(other))
        try otherRecorder.recordApplied("migrations", "0001_initial")
        XCTAssertNoThrow(try loader.checkConsistentHistory(other))
    }

    func test_detectConflicts_listsAppsWithSeveralLeaves() throws {
        XCTAssertTrue(try MigrationLoader(LoaderFixtures.basic, connection: db).detectConflicts().isEmpty)
        let migrator = LoaderFixtures.basic
            .app("migrations", Migration("0002_conflicting_second").after("0001_initial"))
            .app("shop", Migration("0001_initial"), Migration("0002_b").after("0001_initial"),
                 Migration("0002_a").after("0001_initial"), Migration("0002_c").after("0001_initial"))
            .app("calm", Migration("0001_initial"))
        let conflicts = try MigrationLoader(migrator, connection: db).detectConflicts()
        XCTAssertEqual(["migrations", "shop"], conflicts.map(\.app))
        XCTAssertEqual([["0002_conflicting_second", "0002_second"], ["0002_a", "0002_b", "0002_c"]], conflicts.map(\.names))
    }

    func test_projectState_stopsBeforeOrAfterTheGivenNodes() throws {
        let loader = try MigrationLoader(LoaderFixtures.basic.unmigrated("legacy"), connection: db)
        XCTAssertEqual(["Author", "Book"], try loader.projectState().orderedModels.map(\.name))
        XCTAssertEqual(["Author", "Tribble"],
                       try loader.projectState(nodes: [key("migrations", "0002_second")], atEnd: false).orderedModels.map(\.name))
        XCTAssertEqual(["legacy"], try loader.projectState().realApps)
    }
}
