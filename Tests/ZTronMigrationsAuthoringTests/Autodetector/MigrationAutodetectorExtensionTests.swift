import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// The phases of the autodetector that Django does not have: triggers and views (design 4.11). What
/// changed is dropped in front of an app's operations and created behind them.
class MigrationAutodetectorExtensionTests: AutodetectorTestCase {
    private func trigger(_ name: String, on model: String = "Author", _ sql: String = "CREATE TRIGGER ...",
                         app: String = "testapp", dependsOn: [String] = []) -> TriggerState {
        TriggerState(app: app, name: name, model: model, sql: sql, dependsOn: dependsOn)
    }

    private func view(_ name: String, _ sql: String = "CREATE VIEW ...", app: String = "testapp",
                      dependsOn: [String] = []) -> ViewState {
        ViewState(app: app, name: name, sql: sql, dependsOn: dependsOn)
    }

    private func state(_ models: [Model], triggers: [TriggerState] = [], views: [ViewState] = []) -> ProjectState {
        var state = makeProjectState(models)
        state.triggers = triggers
        state.views = views
        return state
    }

    private func detect(_ before: ProjectState, _ after: ProjectState, infersDependencies: Bool = false,
                        convertApps: Set<String> = []) throws -> Changes {
        try MigrationAutodetector(from: before, to: after, questioner: ScriptedQuestioner(),
                                  infersDependencies: infersDependencies).detectChanges(convertApps: convertApps)
    }

    func test_newViewsAndTriggers_areCreatedBehindEverythingElse() throws {
        let before = state([Fixture.authorEmpty])
        let after = state([Fixture.authorName], triggers: [trigger("author_audit"), trigger("author_stamp")],
                          views: [view("author_names"), view("author_count")])
        let changes = try detect(before, after)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "CreateView", "CreateView", "CreateTrigger", "CreateTrigger"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), CreateView(name: "author_names", sql: "CREATE VIEW ..."))
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as CreateView).name, "author_count")
        XCTAssertEqual(try operation(changes, "testapp", 0, 3),
                       CreateTrigger(name: "author_audit", model: "Author", sql: "CREATE TRIGGER ..."))
        XCTAssertEqual((try operation(changes, "testapp", 0, 4) as CreateTrigger).name, "author_stamp")
    }

    func test_deletedTriggersAndViews_areDroppedInFrontOfEverythingElse() throws {
        let before = state([Fixture.authorName], triggers: [trigger("author_audit"), trigger("author_stamp")],
                           views: [view("author_names"), view("author_count")])
        let after = state([Fixture.authorEmpty, Fixture.publisher])
        let changes = try detect(before, after)
        assertNumberMigrations(changes, "testapp", 1)
        // What was declared last is dropped first, triggers before views, all of it before the new table.
        assertOperationTypes(changes, "testapp", 0,
                             ["DeleteTrigger", "DeleteTrigger", "DeleteView", "DeleteView", "CreateModel", "RemoveField"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), DeleteTrigger(name: "author_stamp"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), DeleteTrigger(name: "author_audit"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 2), DeleteView(name: "author_count"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 3), DeleteView(name: "author_names"))
    }

    func test_changedDefinitions_areDroppedFirstAndCreatedLast() throws {
        let before = state([Fixture.authorName], triggers: [trigger("author_audit"), trigger("author_stamp")],
                           views: [view("author_names"), view("author_count")])
        let after = state(
            [Fixture.authorNameLonger],
            triggers: [trigger("author_audit", "CREATE TRIGGER other ..."), trigger("author_stamp")],
            views: [view("author_names"), view("author_count", "CREATE VIEW other ...")]
        )
        let changes = try detect(before, after)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteTrigger", "DeleteView", "AlterField", "CreateView", "CreateTrigger"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), DeleteTrigger(name: "author_audit"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), DeleteView(name: "author_count"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 3), CreateView(name: "author_count", sql: "CREATE VIEW other ..."))
        XCTAssertEqual(try operation(changes, "testapp", 0, 4),
                       CreateTrigger(name: "author_audit", model: "Author", sql: "CREATE TRIGGER other ..."))
    }

    func test_unchangedDefinitions_areLeftAlone() throws {
        let before = state([Fixture.authorName], triggers: [trigger("author_audit")], views: [view("author_names")])
        // What a trigger or a view is declared to depend on only orders operations, and the model of a
        // trigger can be spelled with or without its app.
        let after = state([Fixture.authorName],
                          triggers: [trigger("author_audit", on: "testapp.author", dependsOn: ["Publisher"])],
                          views: [view("author_names", dependsOn: ["Author"])])
        XCTAssertEqual(try detect(before, after).count, 0)
    }

    func test_triggerMovedToAnotherModel_isRecreated() throws {
        let models = [Fixture.authorName, Fixture.publisher]
        let before = state(models, triggers: [trigger("audit", on: "Author")])
        let after = state(models, triggers: [trigger("audit", on: "Publisher")])
        let changes = try detect(before, after)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteTrigger", "CreateTrigger"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as CreateTrigger).model, "Publisher")
    }

    func test_extensionsOfAnAppWithoutMigrations_countOnlyWhenTheAppIsConverted() throws {
        var before = state([], triggers: [trigger("old_audit")], views: [view("old_names")])
        before.realApps = ["testapp"]
        let after = state([Fixture.authorName], triggers: [trigger("author_audit")], views: [view("author_names")])
        XCTAssertEqual(try detect(before, after).count, 0)

        let changes = try detect(before, after, convertApps: ["testapp"])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateView", "CreateTrigger"])
    }

    func test_createdExtensions_stayLastWhenTheSortMovesOperations() throws {
        // With Django's derivation the AddField waits for the CreateModel. A view that waits for
        // nothing would come out of the sort ahead of it.
        let before = state([Fixture.authorEmpty], views: [view("author_names")])
        let after = state([Fixture.authorWithPublisher, Fixture.publisher],
                          views: [view("author_names", "CREATE VIEW with publisher ...")])
        let changes = try detect(before, after, infersDependencies: true)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteView", "CreateModel", "AddField", "AddField", "CreateView"])
    }

    func test_dependsOn_ofAnotherAppBecomesAMigrationDependency() throws {
        let reports = [view("author_report", app: "reports", dependsOn: ["testapp.Author", "otherapp.Pony"])]
        // The author is created in the same run, the pony is there already.
        let changes = try detect(state([Fixture.otherPony]), state([Fixture.authorEmpty, Fixture.otherPony], views: reports))
        assertNumberMigrations(changes, "reports", 1)
        assertOperationTypes(changes, "reports", 0, ["CreateView"])
        assertMigrationDependencies(changes, "reports", 0, [("testapp", "auto_1"), ("otherapp", "__first__")])
        XCTAssertEqual(changes["reports"]?.first?.initial, true)
        assertNumberMigrations(changes, "testapp", 1)
        assertMigrationDependencies(changes, "testapp", 0, [])
    }
}
