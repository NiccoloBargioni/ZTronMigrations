import XCTest
import SQLite
@testable import ZTronMigrations

/// An operation that only records its name, for tests of the chain itself.
private struct Marker: MigrationOperation, Equatable {
    var label: String
    var isElidable = false

    var elidable: Bool { isElidable }

    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func describe() -> String { label }
}

class MigrationDeclarationTests: XCTestCase {
    func test_migration_startsEmptyAndAtomic() {
        let migration = Migration("0001_initial")
        XCTAssertEqual("0001_initial", migration.name)
        XCTAssertEqual("", migration.appLabel)
        XCTAssertTrue(migration.atomic)
        XCTAssertNil(migration.initial)
        XCTAssertTrue(migration.operations.list.isEmpty)
        XCTAssertTrue(migration.dependencies.isEmpty)
    }

    func test_migration_chainsItsPlaceInTheHistory() {
        let migration = Migration("0002_x")
            .initial()
            .nonAtomic()
            .after("0001_initial")
            .after("guides", "__first__")
            .after(swappable: "USER")
            .before("guides", "0004_y")
            .replacing("0001_a", "0001_b")
            .replacing("0009_z", in: "old")
        XCTAssertEqual(true, migration.initial)
        XCTAssertEqual(false, migration.initial(false).initial)
        XCTAssertFalse(migration.atomic)
        XCTAssertEqual([.migration(MigrationKey("", "0001_initial")), .migration(MigrationKey("guides", "__first__")),
                        .swappable(setting: "USER")], migration.dependencies)
        XCTAssertEqual([MigrationKey("guides", "0004_y")], migration.runBefore)
        XCTAssertEqual([MigrationKey("", "0001_a"), MigrationKey("", "0001_b"), MigrationKey("old", "0009_z")],
                       migration.replaces)
    }

    func test_bound_resolvesReferencesToItsOwnApp() {
        let migration = Migration("0002_x")
            .after("0001_initial")
            .after("guides", "0001_initial")
            .after(swappable: "USER")
            .before("guides", "0004_y")
            .replacing("0001_a")
            .bound(to: "ztron")
        XCTAssertEqual("ztron", migration.appLabel)
        XCTAssertEqual(MigrationKey("ztron", "0002_x"), migration.key)
        XCTAssertEqual("ztron.0002_x", migration.description)
        XCTAssertEqual([.migration(MigrationKey("ztron", "0001_initial")),
                        .migration(MigrationKey("guides", "0001_initial")), .swappable(setting: "USER")],
                       migration.dependencies)
        XCTAssertEqual([MigrationKey("guides", "0004_y")], migration.runBefore)
        XCTAssertEqual([MigrationKey("ztron", "0001_a")], migration.replaces)
    }

    func test_bound_migrationsReferToTheirOwnAppFromThenOn() {
        let migration = Migration("0003_y").bound(to: "ztron").after("0002_x").replacing("0001_b")
        XCTAssertEqual([.migration(MigrationKey("ztron", "0002_x"))], migration.dependencies)
        XCTAssertEqual([MigrationKey("ztron", "0001_b")], migration.replaces)
    }

    func test_migration_equalityIsOnAppAndName() {
        let first = Migration("0001").bound(to: "a").appending(Marker(label: "x"))
        XCTAssertEqual(first, Migration("0001").bound(to: "a"))
        XCTAssertNotEqual(first, Migration("0001").bound(to: "b"))
        XCTAssertNotEqual(first, Migration("0002").bound(to: "a"))
        XCTAssertEqual(1, Set([first, Migration("0001").bound(to: "a")]).count)
    }

    func test_chain_appendsToMigrationsAndLists() {
        let migration = Migration("0001").appending(Marker(label: "a")).appending(Marker(label: "b"))
        XCTAssertEqual(["a", "b"], migration.operations.list.map { $0.describe() })
        let list = Operations().appending(Marker(label: "c"))
        XCTAssertEqual(["c"], list.operations.list.map { $0.describe() })
        XCTAssertEqual(["c"], migration.with(list).operations.list.map { $0.describe() })
        XCTAssertEqual(["c"], Operations().with(list).list.map { $0.describe() })
    }

    func test_operation_defaultsFollowDjangosBaseClass() {
        let marker = Marker(label: "x")
        XCTAssertTrue(marker.reversible)
        XCTAssertTrue(marker.reducesToSQL)
        XCTAssertEqual(false, marker.atomic)
        XCTAssertNil(marker.category)
        XCTAssertNil(marker.migrationNameFragment)
        XCTAssertTrue(marker.referencesModel("m", "a"))
        XCTAssertTrue(marker.referencesField("m", "f", "a"))
        XCTAssertEqual("? x", marker.formattedDescription())
        XCTAssertEqual("<Marker x>", marker.description)
        XCTAssertNoThrow(try marker.validate())
    }

    func test_operation_reduceGivesWayToElidableNeighbours() {
        let plain = Marker(label: "plain")
        let elidable = Marker(label: "elidable", isElidable: true)
        guard case .blocked = plain.reduce(plain, "a") else { return XCTFail("expected blocked") }
        guard case .replace(let kept) = plain.reduce(elidable, "a") else { return XCTFail("expected replace") }
        XCTAssertEqual(["plain"], kept.map { $0.describe() })
        guard case .replace(let other) = elidable.reduce(plain, "a") else { return XCTFail("expected replace") }
        XCTAssertEqual(["plain"], other.map { $0.describe() })
    }

    func test_operations_compareAcrossTypes() {
        struct Other: MigrationOperation, Equatable {
            func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}
            func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {}
            func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {}
            func describe() -> String { "other" }
        }
        XCTAssertTrue(Marker(label: "a").isEqual(to: Marker(label: "a")))
        XCTAssertFalse(Marker(label: "a").isEqual(to: Marker(label: "b")))
        XCTAssertFalse(Marker(label: "a").isEqual(to: Other()))
        XCTAssertTrue(sameOperations([Marker(label: "a"), Other()], [Marker(label: "a"), Other()]))
        XCTAssertFalse(sameOperations([Marker(label: "a")], [Marker(label: "a"), Other()]))
        XCTAssertFalse(sameOperations([Marker(label: "a")], [Other()]))
    }
}

class MigratorDeclarationTests: XCTestCase {
    private struct DenyGuides: MigrationRouter {
        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            app == "guides" ? false : nil
        }
    }

    private struct AllowOnReplica: MigrationRouter {
        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            database == "replica" || hints["force"] == "yes"
        }
    }

    private final class Recorder: MigrationObserver, MigrationOutput {
        func migrator(_ migrator: Migrator, did event: MigrationEvent) {}
        func write(_ text: String, style: OutputStyle, terminator: String) {}
    }

    func test_app_registersAndBindsMigrations() {
        let migrator = Migrator()
            .app("ztron", Migration("0001_initial"))
            .app("guides", [Migration("0001_initial").after("ztron", "0001_initial")])
            .app("ztron", Migration("0002_x").after("0001_initial"))
        XCTAssertEqual(["ztron", "guides"], migrator.apps.map(\.label))
        XCTAssertEqual([MigrationKey("ztron", "0001_initial"), MigrationKey("ztron", "0002_x")],
                       migrator.app(labelled: "ztron")?.migrations?.map(\.key))
        XCTAssertEqual([.migration(MigrationKey("ztron", "0001_initial"))],
                       migrator.app(labelled: "ztron")?.migrations?.last?.dependencies)
        XCTAssertNil(migrator.app(labelled: "missing"))
    }

    func test_models_declareTheCurrentSchemaOfAMigratedApp() {
        let migrator = Migrator()
            .models("ztron", Model("Tool"), Model("Gallery"))
            .trigger("ztron", "t", on: "Tool", "CREATE TRIGGER t", dependsOn: ["Gallery"])
            .view("ztron", "v", "CREATE VIEW v")
        let app = migrator.app(labelled: "ztron")
        XCTAssertEqual([], app?.migrations?.map(\.name))
        XCTAssertEqual(["ztron", "ztron"], app?.models.map(\.appLabel))
        XCTAssertEqual(["Tool", "Gallery"], app?.models.map(\.name))
        XCTAssertEqual([TriggerState(app: "ztron", name: "t", model: "Tool", sql: "CREATE TRIGGER t",
                                     dependsOn: ["Gallery"])], app?.triggers)
        XCTAssertEqual([ViewState(app: "ztron", name: "v", sql: "CREATE VIEW v")], app?.views)
    }

    func test_unmigrated_registersAnAppWithoutMigrations() {
        let migrator = Migrator().unmigrated("legacy", Model("Old"))
        XCTAssertNil(migrator.app(labelled: "legacy")?.migrations)
        XCTAssertEqual(["legacy"], migrator.app(labelled: "legacy")?.models.map(\.appLabel))
        let migrated = migrator.app("legacy", [Migration]())
        XCTAssertEqual(0, migrated.app(labelled: "legacy")?.migrations?.count)
    }

    func test_environment_chains() {
        let recorder = Recorder()
        let migrator = Migrator()
            .historyTable("django_migrations")
            .databaseAlias("replica")
            .router(DenyGuides())
            .router(AllowOnReplica())
            .swappable("USER", "accounts.Person")
            .foreignKeyCheck(.affectedTables)
            .observer(recorder)
            .output(recorder, verbosity: 2)
        XCTAssertEqual("django_migrations", migrator.historyTableName)
        XCTAssertEqual("ztron_migrations", Migrator().historyTableName)
        XCTAssertEqual("replica", migrator.routing.alias)
        XCTAssertEqual(2, migrator.routing.routers.count)
        XCTAssertEqual(["USER": "accounts.Person"], migrator.routing.swappables)
        XCTAssertEqual(.affectedTables, migrator.foreignKeyCheckScope)
        XCTAssertEqual(.full, Migrator().foreignKeyCheckScope)
        XCTAssertEqual(1, migrator.observers.count)
        XCTAssertNotNil(migrator.output)
        XCTAssertEqual(2, migrator.verbosity)
        XCTAssertEqual(0, Migrator().verbosity)
        XCTAssertEqual(1, Migrator().output(recorder).verbosity)
        XCTAssertLessThan(abs(Migrator().now().timeIntervalSinceNow), 5)
    }

    // §7.1, D1: the typed environment declarations set what their String twins set.
    func test_environment_typedFormsLowerToTheStringForms() {
        XCTAssertEqual(Migrator().historyTable("django_migrations").historyTableName,
                       Migrator().historyTable(Table("django_migrations")).historyTableName)
        let typed = Migrator().swappable("USER", Table("PERSON"), app: "people")
        let string = Migrator().swappable("USER", "people.PERSON")
        XCTAssertEqual(string.routing.swappables, typed.routing.swappables)
        XCTAssertEqual(MigrationKey("people", "__first__"), typed.swappableDependency("USER"))
        XCTAssertEqual(string.swappableDependency("USER"), typed.swappableDependency("USER"))
        let user = Model("User").swappable("USER").with { $0.appLabel = "auth" }
        XCTAssertEqual(string.routing.swapped(user), typed.routing.swapped(user))
        XCTAssertEqual(Model("Person").with { $0.appLabel = "people" }.key,
                       resolveRelation(typed.routing.swappables["USER"] ?? "", app: "", model: ""))
        XCTAssertEqual(["people.PERSON"], typed.typedSwappables)
        XCTAssertEqual([], string.typedSwappables)
        XCTAssertEqual([], typed.issues + Migrator().historyTable(Table("django_migrations")).issues)
    }

    func test_modes_chain() {
        XCTAssertFalse(Migrator().isFake || Migrator().isFakeInitial || Migrator().syncsUnmigratedApps)
        XCTAssertTrue(Migrator().fake().isFake)
        XCTAssertTrue(Migrator().fakeInitial().isFakeInitial)
        XCTAssertTrue(Migrator().syncingUnmigrated().syncsUnmigratedApps)
    }

    func test_routing_asksRoutersInOrder() {
        let routing = Migrator().router(DenyGuides()).router(AllowOnReplica()).routing
        XCTAssertFalse(routing.allowMigrate(app: "guides"))
        XCTAssertFalse(routing.allowMigrate(app: "ztron", model: "tool"))
        XCTAssertTrue(routing.allowMigrate(app: "ztron", hints: ["force": "yes"]))
        XCTAssertTrue(Migrator().databaseAlias("replica").router(AllowOnReplica()).routing.allowMigrate(app: "ztron"))
        XCTAssertTrue(MigrationRouting().allowMigrate(app: "anything"))
    }

    func test_routing_skipsUnmanagedAndSwappedModels() {
        let routing = Migrator().swappable("USER", "accounts.Person").router(DenyGuides()).routing
        func model(_ app: String, _ name: String) -> Model {
            Model(name).with { $0.appLabel = app }
        }
        XCTAssertTrue(routing.allowMigrateModel(model("ztron", "Tool")))
        XCTAssertFalse(routing.allowMigrateModel(model("ztron", "Tool").unmanaged()))
        XCTAssertFalse(routing.allowMigrateModel(model("guides", "Walkthrough")))
        XCTAssertEqual("accounts.Person", routing.swapped(model("auth", "User").swappable("USER")))
        XCTAssertFalse(routing.allowMigrateModel(model("auth", "User").swappable("USER")))
        XCTAssertNil(routing.swapped(model("accounts", "Person").swappable("USER")))
        XCTAssertNil(routing.swapped(model("auth", "User").swappable("OTHER")))
        XCTAssertNil(routing.swapped(model("auth", "User")))
    }

    // Django: Options.swapped takes an empty setting for none.
    func test_routing_takesAnEmptySwappableModelForUnset() {
        let routing = Migrator().swappable("USER", "").routing
        let user = Model("User").swappable("USER").with { $0.appLabel = "auth" }
        XCTAssertNil(routing.swapped(user))
        XCTAssertTrue(routing.allowMigrateModel(user))
    }
}
