import XCTest
import SQLite
import ZTronMigrations

// The examples of Documentation/Index.md, compiled and run with nothing but the public interface
// in scope: this file imports the package the way a client does. An example that changes here
// changes in the guide.

private enum ZTronSchema {
    static let position = SQLite.Expression<Int>("position")
    static let name = SQLite.Expression<String>("name")

    static let tool = Model("Tool")
        .field("name", Field(String.self))
        .field("tab", Field(String.self))
        .primaryKey("name", "tab")
        .table("TOOL")

    static let gallery = Model("Gallery")
        .field("name", Field(String.self))
        .field("position", Field(Int.self))
        .field("tool", Field(String.self))
        .field("tab", Field(String.self))
        .primaryKey("name", "tool", "tab")
        .table("GALLERY")
        .check("gallery_position_gte_0", position >= 0)
        .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"],
                    onUpdate: .cascade, onDelete: .cascade)

    static let initial = Migration("0001_initial")
        .initial()
        .createModel(tool)
        .createModel(gallery)

    static let galleryRating = Migration("0002_gallery_rating")
        .after("0001_initial")
        .addField("Gallery", "rating", Field(Double.self).null())

    static let migrator = Migrator()
        .app("ztron", initial, galleryRating)

    // Writing Migrations: Operations
    static let galleryCleanup = Migration("0003_gallery_cleanup")
        .after("0002_gallery_rating")
        .renameField("Gallery", "position", to: "ordinal")
        .addIndex("Gallery", Index("gallery_tool_ordinal_idx", on: "tool", "ordinal"))
        .removeField("Gallery", "rating")

    // Writing Migrations: Running SQL and Swift
    static let backfill = Migration("0004_backfill")
        .after("0003_gallery_cleanup")
        .runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = 0 WHERE \"ordinal\" IS NULL", reverse: "")
        .runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE \"name\" = ?", [5, "intro"], reverse: "")
        .runSwift(MigrationCode("Backfill.ordinals", Backfill.ordinals), reverse: .noop)

    // Writing Migrations: Triggers and Views
    static let ordinal = SQLite.Expression<Int>("ordinal")
    static let galleries = Table("GALLERY")
    static let forbidEmptyNameSQL = galleries.createTrigger("forbid_empty_name", .before, .insert, when: NEW[name] == "") {
        raise(.abort, "a gallery needs a name")
    }
    static let gallerySummarySQL = View("gallery_summary").create(galleries.select(name, ordinal))

    static let extras = Migration("0005_extras")
        .after("0004_backfill")
        .createTrigger("forbid_empty_name", on: "Gallery", forbidEmptyNameSQL)
        .createView("gallery_summary", gallerySummarySQL, dependsOn: ["Gallery"])
        .separate(database: Operations().runSQL("ALTER TABLE \"GALLERY\" ADD COLUMN \"rating\" REAL",
                                                reverse: "ALTER TABLE \"GALLERY\" DROP COLUMN \"rating\""),
                  state: Operations().addField("Gallery", "rating", Field(Double.self).null()))

    static let everything = Migrator()
        .app("ztron", initial, galleryRating, galleryCleanup, backfill, extras)
}

private enum Backfill {
    static let ordinals: @Sendable (MigrationContext) throws -> Void = { context in
        let gallery = try context.table("Gallery")
        let ordinal: SQLite.Expression<Int> = try context.column("Gallery", "ordinal")
        try context.connection.run(gallery.filter(ordinal < 0).update(ordinal <- 0))
    }
}

final class DocumentationExamplesTests: XCTestCase {
    private func tables(_ db: Connection) throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
            .compactMap { $0[0] as? String }
    }

    // The Interface in One Page
    func test_theInterfaceInOnePage() throws {
        let db = try Connection()
        try ZTronSchema.migrator.validate()
        let steps = try ZTronSchema.migrator.migrate(db)
        XCTAssertEqual(["Apply ztron.0001_initial", "Apply ztron.0002_gallery_rating"], steps.map(\.description))
        XCTAssertEqual(["GALLERY", "TOOL", "ztron_migrations"], try tables(db))
        // The composite foreign key and the check are part of the table.
        try db.run("INSERT INTO \"TOOL\" (\"name\", \"tab\") VALUES ('pen', 'draw')")
        try db.run("INSERT INTO \"GALLERY\" (\"name\", \"position\", \"tool\", \"tab\") VALUES ('intro', 0, 'pen', 'draw')")
        XCTAssertThrowsError(
            try db.run("INSERT INTO \"GALLERY\" (\"name\", \"position\", \"tool\", \"tab\") VALUES ('bad', -1, 'pen', 'draw')")
        )
        XCTAssertEqual([], try ZTronSchema.migrator.migrate(db))
    }

    // Declaring a Schema: Fields, Indexes and Constraints
    func test_fieldsIndexesAndConstraints_declare() throws {
        let position = ZTronSchema.position
        let name = ZTronSchema.name
        let fields: [Field] = [
            Field(String.self),
            Field(Double.self).null(),
            Field(Int.self).default(0),
            Field(sql: "varchar(30)"),
            Field.foreignKey("ztron.Tool").onDelete(.cascade),
            Field(String.self).references("Tool", "name").onUpdate(.cascade).deferrable(nil),
            Field.generated(name.uppercaseString, as: .text(), stored: true)
        ]
        let indexes = [
            Index("gallery_tool_position_idx", on: "tool", "-position"),
            Index("gallery_active_idx", on: "tool").where(position >= 0),
            Index("gallery_lower_name_idx", expressions: name.lowercaseString)
        ]
        let constraints = [
            Constraint.check("gallery_position_gte_0", position >= 0),
            Constraint.unique("gallery_tool_position_uniq", "tool", "position"),
            Constraint.unique("gallery_tool_active_uniq", ["tool"], where: position >= 0),
            Constraint.foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"],
                                  onUpdate: .cascade, onDelete: .cascade)
        ]
        // A model that uses them all is valid, and its table can be created.
        var model = Model("Showcase")
            .field("name", fields[0])
            .field("rating", fields[1])
            .field("position", fields[2])
            .field("code", fields[3])
            .field("tool", Field(String.self))
            .field("tab", Field(String.self))
            .field("shout", fields[6])
        for index in indexes {
            model = model.index(index)
        }
        for constraint in constraints {
            model = model.constraint(constraint)
        }
        let migrator = Migrator().app("ztron", Migration("0001_initial").createModel(ZTronSchema.tool).createModel(model))
        try migrator.validate()
        let db = try Connection()
        try migrator.migrate(db)
        XCTAssertEqual(["TOOL", "ztron_migrations", "ztron_showcase"], try tables(db))
    }

    // Writing Migrations, and Running Migrations: Verbs and Modes
    func test_writingAndRunningMigrations() throws {
        let db = try Connection()
        let migrator = ZTronSchema.everything
        try migrator.validate()
        XCTAssertEqual(5, try migrator.plan(db).count)
        XCTAssertEqual(2, try migrator.migrate(db, "ztron", to: "0002").count)
        try db.run("INSERT INTO \"TOOL\" (\"name\", \"tab\") VALUES ('pen', 'draw')")
        try db.run("INSERT INTO \"GALLERY\" (\"name\", \"position\", \"tool\", \"tab\") VALUES ('intro', 0, 'pen', 'draw')")
        XCTAssertEqual(3, try migrator.migrate(db).count)
        XCTAssertEqual(5, try db.scalar("SELECT \"ordinal\" FROM \"GALLERY\" WHERE \"name\" = 'intro'") as? Int64)
        // The trigger, and the check that followed its column through the rename.
        XCTAssertThrowsError(
            try db.run("INSERT INTO \"GALLERY\" (\"name\", \"ordinal\", \"tool\", \"tab\") VALUES ('', 1, 'pen', 'draw')")
        )
        XCTAssertThrowsError(
            try db.run("INSERT INTO \"GALLERY\" (\"name\", \"ordinal\", \"tool\", \"tab\") VALUES ('x', -1, 'pen', 'draw')")
        )
        XCTAssertEqual(1, try db.scalar("SELECT count(*) FROM \"gallery_summary\"") as? Int64)

        let statuses = try migrator.status(db)
        XCTAssertEqual(5, statuses.count)
        XCTAssertTrue(statuses.allSatisfy { $0.mark == .applied })
        XCTAssertTrue(try migrator.show(db).hasPrefix("ztron\n [X] 0001_initial\n"))
        XCTAssertTrue(try migrator.showPlan(db).hasPrefix("[X]  ztron.0001_initial\n"))
        XCTAssertTrue(try migrator.sql(db, "ztron", "0002").contains("ADD COLUMN \"rating\""))
        XCTAssertTrue(try migrator.sql(db, "ztron", "0002", backwards: true).contains("DROP COLUMN \"rating\""))

        // Back to the start, and forwards again without touching the schema.
        XCTAssertEqual(5, try migrator.migrate(db, "ztron", to: "zero").count)
        XCTAssertEqual(["ztron_migrations"], try tables(db))
        XCTAssertEqual(5, try migrator.fake().migrate(db).count)
        XCTAssertEqual(["ztron_migrations"], try tables(db))
        XCTAssertEqual([], try migrator.prune(db, "ztron"))
    }

    // Running Migrations: Modes
    func test_fakeInitialAndSyncingUnmigrated() throws {
        let db = try Connection()
        try ZTronSchema.migrator.migrate(db, "ztron", to: "0001")
        try db.run("DELETE FROM \"ztron_migrations\"")
        // The tables are there, so the initial migration is recorded instead of run; the second runs.
        XCTAssertEqual(2, try ZTronSchema.migrator.fakeInitial().migrate(db).count)
        XCTAssertEqual(1, try db.scalar("SELECT count(*) FROM pragma_table_info('GALLERY') WHERE name = 'rating'") as? Int64)

        let legacy = Migrator().unmigrated("legacy", Model("Note").field("text", .text()))
        try legacy.syncingUnmigrated().migrate(db)
        XCTAssertTrue(try tables(db).contains("legacy_note"))
    }

    // Running Migrations: Observing and Printing, Several Databases, Errors
    func test_outputObserversRoutersAndErrors() throws {
        final class Recorder: MigrationObserver, @unchecked Sendable {
            var events = [MigrationEvent]()

            func migrator(_ migrator: Migrator, did event: MigrationEvent) {
                events.append(event)
            }
        }
        struct OnlyDefault: MigrationRouter {
            func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
                database == "default"
            }
        }
        let output = BufferedOutput()
        let recorder = Recorder()
        let migrator = ZTronSchema.migrator
            .historyTable("django_migrations")
            .databaseAlias("default")
            .router(OnlyDefault())
            .foreignKeyCheck(.affectedTables)
            .observer(recorder)
            .output(output, verbosity: 1)
        let db = try Connection()
        try migrator.migrate(db)
        XCTAssertEqual("""
            Operations to perform:
              Apply all migrations: ztron
            Running migrations:
              Applying ztron.0001_initial... OK
              Applying ztron.0002_gallery_rating... OK

            """, output.text)
        XCTAssertFalse(recorder.events.isEmpty)
        XCTAssertTrue(try tables(db).contains("django_migrations"))

        let broken = Migrator().app("ztron", Migration("0002_x").after("0001_missing"))
        XCTAssertThrowsError(try broken.validate()) { error in
            guard case MigrationError.nodeNotFound = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertThrowsError(try ZTronSchema.migrator.migrate(db, "nope")) { error in
            XCTAssertEqual(.command("No installed app with label 'nope'."), error as? MigrationError)
        }
    }
}
