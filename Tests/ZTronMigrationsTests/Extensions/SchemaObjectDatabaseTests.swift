import XCTest
import SQLite
@testable import ZTronMigrations

private let type = SQLite.Expression<String>("type")
private let mediaName = SQLite.Expression<String>("name")
private let image = SQLite.Expression<String>("image")

/// A database with the two tables of the fork plan's trigger example, and the state that describes them.
class LabelTestCase: MigrationTestCase {
    let app = "ztron"
    let media = Table("VISUAL_MEDIA")
    let label = Table("LABEL")

    /// The statement the fork builds for the plan's example trigger.
    var triggerSQL: String {
        label.createTrigger(
            "forbid_label_on_video", .before, .insert,
            when: media.filter(media[type] == "video" && media[mediaName] == NEW[image]).exists
        ) {
            raise(.abort, "cannot attach a label to a video")
        }
    }

    var viewSQL: String {
        View("video_names").create(media.select(mediaName).filter(type == "video"))
    }

    var models: [Model] {
        [
            Model("VisualMedia").field("name", Field(String.self).primaryKey()).field("type", Field(String.self))
                .table("VISUAL_MEDIA").with { $0.appLabel = app },
            Model("Label").field("id", .auto()).field("image", Field(String.self))
                .table("LABEL").with { $0.appLabel = app }
        ]
    }

    var state: ProjectState {
        ProjectState(models: models)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try db.execute("""
            CREATE TABLE "VISUAL_MEDIA" ("name" TEXT PRIMARY KEY NOT NULL, "type" TEXT NOT NULL);
            CREATE TABLE "LABEL" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "image" TEXT NOT NULL);
            INSERT INTO "VISUAL_MEDIA" VALUES ('clip', 'video'), ('photo', 'image');
            """)
    }

    /// The names of the objects of one kind in `sqlite_master`.
    func objects(_ type: String) throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = ? ORDER BY name", type).compactMap { $0[0] as? String }
    }

    func insertLabel(on image: String) throws {
        try db.run("INSERT INTO \"LABEL\" (\"image\") VALUES (?)", image)
    }

    /// Runs `body` in one editor session.
    func session<T>(routing: MigrationRouting = MigrationRouting(), collectSQL: Bool = false,
                    _ body: (SchemaEditor) throws -> T) throws -> T {
        try db.schemaEditor(routing: routing, collectSQL: collectSQL, body)
    }
}

class TriggerDatabaseTests: LabelTestCase {
    private var create: CreateTrigger {
        CreateTrigger(name: "forbid_label_on_video", model: "Label", sql: triggerSQL, dependsOn: ["VisualMedia"])
    }

    /// The states before and after `create`.
    private func states() throws -> (before: ProjectState, after: ProjectState) {
        var after = state
        try create.stateForwards(app, &after)
        return (state, after)
    }

    func test_triggerSQL_isTheStatementOfThePlan() {
        XCTAssertEqual(
            "CREATE TRIGGER \"forbid_label_on_video\" BEFORE INSERT ON \"LABEL\" FOR EACH ROW WHEN EXISTS (SELECT * " +
                "FROM \"VISUAL_MEDIA\" WHERE ((\"VISUAL_MEDIA\".\"type\" = 'video') AND (\"VISUAL_MEDIA\".\"name\" = " +
                "\"NEW\".\"image\"))) BEGIN SELECT RAISE(ABORT, 'cannot attach a label to a video'); END",
            triggerSQL
        )
        XCTAssertNoThrow(try create.validate())
    }

    func test_createTrigger_createsATriggerThatFires() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        XCTAssertEqual(["forbid_label_on_video"], try objects("trigger"))
        try insertLabel(on: "photo")
        XCTAssertThrowsError(try insertLabel(on: "clip")) { error in
            XCTAssertTrue("\(error)".contains("cannot attach a label to a video"), "\(error)")
        }
        XCTAssertEqual(1, try rows("LABEL").count)
    }

    func test_createTrigger_backwardsDropsTheTrigger() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        try session { try create.databaseBackwards(app, $0, from: after, to: before) }
        XCTAssertEqual([], try objects("trigger"))
        XCTAssertNoThrow(try insertLabel(on: "clip"))
    }

    func test_createTrigger_refusesAStatementThatCreatesSomethingElse() throws {
        let wrong = CreateTrigger(name: "expected", model: "Label", sql: triggerSQL)
        assertThrows("The statement of trigger 'expected' ran, but the database has no trigger of that name.",
                     try session { try wrong.databaseForwards(app, $0, from: state, to: state) })
        XCTAssertEqual([], try objects("trigger"), "the session rolled the stray trigger back")
    }

    func test_createTrigger_isCollectedAsItIs() throws {
        let (before, after) = try states()
        let collected = try session(collectSQL: true) { editor in
            try create.databaseForwards(app, editor, from: before, to: after)
            try create.databaseBackwards(app, editor, from: after, to: before)
            return editor.collectedSQL
        }
        XCTAssertEqual([triggerSQL + ";", "DROP TRIGGER \"forbid_label_on_video\";"], collected)
        XCTAssertEqual([], try objects("trigger"))
    }

    func test_createTrigger_isSkippedWhereItsModelIsNotMigrated() throws {
        let (before, after) = try states()
        let nothing = MigrationRouting(routers: [MigrateNothingRouter()])
        try session(routing: nothing) { try create.databaseForwards(app, $0, from: before, to: after) }
        XCTAssertEqual([], try objects("trigger"))

        let unmanaged = ProjectState(models: models.map { $0.unmanaged() })
        try session { try create.databaseForwards(app, $0, from: unmanaged, to: unmanaged) }
        XCTAssertEqual([], try objects("trigger"))

        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        try session(routing: nothing) { try create.databaseBackwards(app, $0, from: after, to: before) }
        XCTAssertEqual(["forbid_label_on_video"], try objects("trigger"))
    }

    func test_createTrigger_onAModelTheStateDoesNotKnowIsLeftToTheRouters() throws {
        let empty = ProjectState()
        try session(routing: MigrationRouting(routers: [MigrateNothingRouter()])) {
            try create.databaseForwards(app, $0, from: empty, to: empty)
        }
        XCTAssertEqual([], try objects("trigger"))
        try session { try create.databaseForwards(app, $0, from: empty, to: empty) }
        XCTAssertEqual(["forbid_label_on_video"], try objects("trigger"))
    }

    func test_createTrigger_backwardsRefusesANameTheBuilderCannotRender() {
        let odd = CreateTrigger(name: "odd?", model: "Label", sql: "CREATE TRIGGER \"odd?\"")
        assertThrows("The trigger name 'odd?' contains '?', which cannot be written into a schema statement.",
                     try session { try odd.databaseBackwards(app, $0, from: state, to: state) })
    }

    func test_deleteTrigger_dropsAndRecreatesTheTrigger() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        let delete = DeleteTrigger(name: "forbid_label_on_video")
        var deleted = after
        try delete.stateForwards(app, &deleted)

        try session { try delete.databaseForwards(app, $0, from: after, to: deleted) }
        XCTAssertEqual([], try objects("trigger"))
        try session { try delete.databaseBackwards(app, $0, from: deleted, to: after) }
        XCTAssertEqual(["forbid_label_on_video"], try objects("trigger"))
        XCTAssertThrowsError(try insertLabel(on: "clip"))
    }

    func test_deleteTrigger_needsTheTriggerInTheState() {
        let delete = DeleteTrigger(name: "missing")
        assertThrows("App 'ztron' has no trigger named 'missing'.",
                     try session { try delete.databaseForwards(app, $0, from: state, to: state) })
        assertThrows("App 'ztron' has no trigger named 'missing'.",
                     try session { try delete.databaseBackwards(app, $0, from: state, to: state) })
    }

    func test_deleteTrigger_isCollected() throws {
        let (_, after) = try states()
        let delete = DeleteTrigger(name: "forbid_label_on_video")
        let collected = try session(collectSQL: true) { editor in
            try delete.databaseForwards(app, editor, from: after, to: state)
            try delete.databaseBackwards(app, editor, from: state, to: after)
            return editor.collectedSQL
        }
        XCTAssertEqual(["DROP TRIGGER \"forbid_label_on_video\";", triggerSQL + ";"], collected)
    }

    func test_migration_appliesAndUnappliesTriggers() throws {
        let migration = Migration("0002_triggers").createTrigger("forbid_label_on_video", on: "Label", triggerSQL)
            .bound(to: app)
        let after = try session { try migration.apply(state, $0) }
        XCTAssertEqual(["forbid_label_on_video"], after.triggers.map(\.name))
        XCTAssertEqual(["forbid_label_on_video"], try objects("trigger"))
        let before = try session { try migration.unapply(state, $0) }
        XCTAssertEqual(state, before)
        XCTAssertEqual([], try objects("trigger"))
    }
}

class ViewDatabaseTests: LabelTestCase {
    private var create: CreateView {
        CreateView(name: "video_names", sql: viewSQL, dependsOn: ["VisualMedia"])
    }

    private func states() throws -> (before: ProjectState, after: ProjectState) {
        var after = state
        try create.stateForwards(app, &after)
        return (state, after)
    }

    func test_viewSQL_isWhatTheForkBuilds() {
        XCTAssertEqual("CREATE VIEW \"video_names\" AS SELECT \"name\" FROM \"VISUAL_MEDIA\" WHERE (\"type\" = 'video')",
                       viewSQL)
        XCTAssertNoThrow(try create.validate())
    }

    func test_createView_createsAViewThatSelects() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        XCTAssertEqual(["video_names"], try objects("view"))
        XCTAssertEqual([["'clip'"]], try rows("video_names", orderBy: "name"))
    }

    func test_createView_backwardsDropsTheView() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        try session { try create.databaseBackwards(app, $0, from: after, to: before) }
        XCTAssertEqual([], try objects("view"))
    }

    func test_createView_refusesAStatementThatCreatesSomethingElse() throws {
        let wrong = CreateView(name: "expected", sql: viewSQL)
        assertThrows("The statement of view 'expected' ran, but the database has no view of that name.",
                     try session { try wrong.databaseForwards(app, $0, from: state, to: state) })
        XCTAssertEqual([], try objects("view"), "the session rolled the stray view back")
    }

    func test_createView_isCollectedAsItIs() throws {
        let (before, after) = try states()
        let collected = try session(collectSQL: true) { editor in
            try create.databaseForwards(app, editor, from: before, to: after)
            try create.databaseBackwards(app, editor, from: after, to: before)
            return editor.collectedSQL
        }
        XCTAssertEqual([viewSQL + ";", "DROP VIEW \"video_names\";"], collected)
        XCTAssertEqual([], try objects("view"))
    }

    func test_createView_isSkippedWhereItsAppIsNotMigrated() throws {
        let (before, after) = try states()
        let nothing = MigrationRouting(routers: [MigrateNothingRouter()])
        try session(routing: nothing) { try create.databaseForwards(app, $0, from: before, to: after) }
        XCTAssertEqual([], try objects("view"))
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        try session(routing: nothing) { try create.databaseBackwards(app, $0, from: after, to: before) }
        XCTAssertEqual(["video_names"], try objects("view"))
    }

    func test_createView_backwardsRefusesANameTheBuilderCannotRender() {
        let odd = CreateView(name: "odd?", sql: "CREATE VIEW \"odd?\" AS SELECT 1")
        assertThrows("The view name 'odd?' contains '?', which cannot be written into a schema statement.",
                     try session { try odd.databaseBackwards(app, $0, from: state, to: state) })
    }

    func test_deleteView_dropsAndRecreatesTheView() throws {
        let (before, after) = try states()
        try session { try create.databaseForwards(app, $0, from: before, to: after) }
        let delete = DeleteView(name: "video_names")
        var deleted = after
        try delete.stateForwards(app, &deleted)

        try session { try delete.databaseForwards(app, $0, from: after, to: deleted) }
        XCTAssertEqual([], try objects("view"))
        try session { try delete.databaseBackwards(app, $0, from: deleted, to: after) }
        XCTAssertEqual(["video_names"], try objects("view"))
    }

    // SQLite drops the triggers on a view with it, so the state forgets them, and validate(), which looks
    // up the model of every trigger of the state (§10, question 14), passes; unapplying recreates them.
    func test_deleteView_takesTheTriggersOnTheViewAlong() throws {
        let titles = View("titles"), title = SQLite.Expression<String>("title"), galleries = Table("GALLERY")
        let migrator = Migrator().app(
            app,
            Migration("0001_initial").initial()
                .createModel(Model("Gallery").table("GALLERY").field("id", .auto()).field("title", Field(String.self)))
                .createView(titles, as: galleries.select(title), dependsOn: [galleries])
                .createTrigger("insert_title", on: titles, insteadOf: .insert) { galleries.insert(title <- NEW[title]) },
            Migration("0002_drop").after("0001_initial").deleteView(titles)
        )
        XCTAssertNoThrow(try migrator.validate())
        _ = try migrator.migrate(db)
        XCTAssertEqual([], try objects("trigger") + objects("view"))
        _ = try migrator.migrate(db, app, to: "0001_initial")
        XCTAssertEqual(["insert_title"], try objects("trigger"))
        XCTAssertEqual(["titles"], try objects("view"))
        _ = try migrator.migrate(db, app, to: "zero")
        XCTAssertEqual([], try objects("trigger") + objects("view"))
    }

    func test_deleteView_needsTheViewInTheState() {
        let delete = DeleteView(name: "missing")
        assertThrows("App 'ztron' has no view named 'missing'.",
                     try session { try delete.databaseForwards(app, $0, from: state, to: state) })
        assertThrows("App 'ztron' has no view named 'missing'.",
                     try session { try delete.databaseBackwards(app, $0, from: state, to: state) })
    }

    func test_migration_appliesAndUnappliesViews() throws {
        let migration = Migration("0003_views").createView("video_names", viewSQL).bound(to: app)
        let after = try session { try migration.apply(state, $0) }
        XCTAssertEqual(["video_names"], after.views.map(\.name))
        XCTAssertEqual(["video_names"], try objects("view"))
        _ = try session { try migration.unapply(state, $0) }
        XCTAssertEqual([], try objects("view"))
    }
}

/// §6.2: a typed trigger and view migrate, fire and unapply as their String twins do.
class TypedSchemaObjectDatabaseTests: MigrationTestCase {
    func test_typedTriggerAndView_migrateFireAndUnapply() throws {
        let galleries = Table("GALLERY"), title = SQLite.Expression<String>("title")
        let titles = View("gallery_titles")
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("Gallery").table("GALLERY").field("id", .auto()).field("title", Field(String.self))),
            Migration("0002_objects").after("0001_initial")
                .createTrigger("forbid_empty_title", on: galleries, .before, .insert, when: NEW[title] == "") {
                    raise(.abort, "a gallery needs a title")
                }
                .createView(titles, as: galleries.select(title), dependsOn: [galleries])
        )
        XCTAssertNoThrow(try migrator.validate())
        _ = try migrator.migrate(db)
        XCTAssertThrowsError(try db.run(galleries.insert(title <- ""))) { error in
            XCTAssertTrue("\(error)".contains("a gallery needs a title"), "\(error)")
        }
        try db.run(galleries.insert(title <- "Welcome"))
        XCTAssertEqual(["Welcome"], try db.prepare(titles.select(title)).map { $0[title] })

        _ = try migrator.migrate(db, "ztron", to: "0001_initial")
        let objects = try db.prepare("SELECT name FROM sqlite_master WHERE type IN ('trigger', 'view')").map { $0[0] }
        XCTAssertTrue(objects.isEmpty, "\(objects)")
    }
}
