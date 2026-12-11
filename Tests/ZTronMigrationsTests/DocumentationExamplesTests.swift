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

private enum Defaults {
    static let one: @Sendable () -> Binding? = { 1 }
    static let now: @Sendable () -> Date = { Date(timeIntervalSince1970: 0) }
}

// The typed examples of Documentation/Index.md. In the guide each migration declares its values
// `private` in its own file; here they share this enum.
private enum TypedSchema {
    static let tool = Table("TOOL"), gallery = Table("GALLERY"), visualMedia = Table("VISUAL_MEDIA")
    static let name = SQLite.Expression<String>("name"), toolName = SQLite.Expression<String>("tool")
    static let tab = SQLite.Expression<String>("tab"), rating = SQLite.Expression<Double?>("rating")
    static let position = SQLite.Expression<Int>("position"), ordinal = SQLite.Expression<Int>("ordinal")
    static let pos = SQLite.Expression<Int>("POS")

    // Writing Migrations: Operations
    static let galleryCleanup = Migration("0003_gallery_cleanup")
        .after("0002_gallery_rating")
        .renameField(gallery, position, to: ordinal)
        .addIndex(gallery, Index("gallery_tool_ordinal_idx", on: toolName, ordinal))
        .removeField(gallery, rating)

    // Writing Migrations: Running SQL and Swift
    static let backfill = Migration("0004_backfill")
        .after("0003_gallery_cleanup")
        .runSQL(statements: gallery.filter(name == "intro").update(ordinal <- 5), reverse: [])
        .runSwift(MigrationCode("TypedBackfill.ordinals", TypedBackfill.ordinals), reverse: .noop)

    // Writing Migrations: Triggers and Views
    static let extras = Migration("0005_extras")
        .after("0004_backfill")
        .createTrigger("forbid_empty_name", on: gallery, .before, .insert, when: NEW[name] == "") {
            raise(.abort, "a gallery needs a name")
        }
        .createView(View("gallery_summary"), as: gallery.select(name, ordinal), dependsOn: [gallery])

    // The String calls of Triggers and Views, with SQL written by hand.
    static let forbidEmptyNameSQL = """
        CREATE TRIGGER "forbid_empty_name" BEFORE INSERT ON "GALLERY" WHEN ("NEW"."name" = '')
        BEGIN SELECT RAISE(ABORT, 'a gallery needs a name'); END
        """
    static let gallerySummarySQL = "CREATE VIEW \"gallery_summary\" AS SELECT \"name\", \"ordinal\" FROM \"GALLERY\""

    static let handWrittenExtras = Migration("0005_extras")
        .after("0004_backfill")
        .createTrigger("forbid_empty_name", on: "Gallery", forbidEmptyNameSQL)
        .createView("gallery_summary", gallerySummarySQL, dependsOn: ["Gallery"])
}

private enum TypedBackfill {
    static let ordinals: @Sendable (MigrationContext) throws -> Void = { context in
        let gallery = try context.table(Table("GALLERY"))
        let ordinal = try context.column(Table("GALLERY"), SQLite.Expression<Int>("ordinal"))
        try context.execute(gallery.filter(ordinal < 0).update(ordinal <- 0))
    }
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

    // §3.y and §4.y: the String shapes compile next to the typed overloads and build the String values.
    func test_stringShapes_keepTheirOverloads() {
        let model = "Tool", field: String? = "name", none: String? = nil, collation = "NOCASE", column = "POS"
        XCTAssertEqual(Field.foreignKey("Tool"), Field.foreignKey(model))
        XCTAssertEqual(Field.foreignKey("Tool", "name"), Field.foreignKey(model, field))
        XCTAssertEqual(Field.foreignKey("Tool"), Field.foreignKey(model, none))
        XCTAssertEqual(Field.oneToOne("Tool"), Field.oneToOne("Tool", nil))
        XCTAssertEqual(Field(String.self).references("Tool", "name"), Field(String.self).references(model, field))
        XCTAssertEqual(Field(String.self).collate("NOCASE"), Field(String.self).collate(collation))
        XCTAssertEqual(Field(Int.self).column("POS"), Field(Int.self).column(column))
        XCTAssertEqual(Model("G").field("tool", Field.foreignKey("Tool")), Model("G").field("tool", .foreignKey("Tool")))
        XCTAssertEqual(Field(Int.self).default("Defaults.one", Defaults.one), Field(Int.self).default("Defaults.one") { 1 })
        XCTAssertEqual(Field.generated(ZTronSchema.name.uppercaseString, as: .char(30)),
                       Field.generated(ZTronSchema.name.uppercaseString, as: .char(30), stored: false))
        XCTAssertNotEqual(Field(Int.self).column("POS"), Field(Int.self).column("pos"))

        let names = ["tool", "tab"], noNames: [String] = []
        XCTAssertEqual(Index("name", on: noNames), Index("name", on: []))
        XCTAssertEqual(Index("i", on: "tool", "tab"), Index("i", on: names))
        XCTAssertNotEqual(Index("i", on: "tool"), Index("i", on: names))
        let empty = Model("G")
        XCTAssertEqual(empty.unique("u"), empty.constraint(.unique("u", [])))
        XCTAssertNotEqual(empty, empty.primaryKey())
        XCTAssertNotEqual(empty, empty.uniqueTogether())
        XCTAssertNotEqual(empty, empty.indexTogether())
        XCTAssertEqual(empty, empty.inheriting())
        XCTAssertEqual(empty.foreignKey("fk0", [], references: "T", []), empty.constraint(.foreignKey("fk0", [], references: "T", [])))
        XCTAssertEqual(empty.constraint(.unique("n", [])), empty.constraint(.unique("n", noNames)))
        XCTAssertEqual(empty.constraint(.unique("n", names)), empty.constraint(.unique("n", "tool", "tab")))
        XCTAssertEqual(empty.uniqueTogether("tool", "tab"), empty.uniqueTogether("tool", "tab").uniqueTogether("tool", "tab"))
        XCTAssertEqual(empty.orderWithRespectTo("parent"), empty.orderWithRespectTo("parent"))
        XCTAssertEqual(empty.table("GALLERY"), empty.table("GALLERY"))
    }

    // §6.8: the String shapes of runSQL, triggers and views compile next to the typed overloads and build
    // the String values, and the guide's String trigger and view equal the typed calls of the same SQL.
    func test_stringShapes_ofSQLTriggersAndViewsKeepTheirOverloads() {
        let sql = "DELETE FROM t", none: String? = nil, values: [Binding?] = [], model = "Gallery", view = "gallery_summary"
        func operations(_ chain: Operations) -> [any MigrationOperation] {
            chain.list
        }
        XCTAssertTrue(sameOperations(operations(Operations().runSQL(sql, reverse: none)),
                                     [RunSQL(sql: .script("DELETE FROM t"))]))
        XCTAssertTrue(sameOperations(operations(Operations().runSQL(sql, values, reverse: "")),
                                     [RunSQL(sql: .statements([SQLStatement("DELETE FROM t")]), reverseSQL: .noop)]))
        XCTAssertTrue(sameOperations(operations(Operations().runSQL("")), operations(Operations().runSQL())))
        XCTAssertTrue(sameOperations(operations(Operations().deleteView(view)), [DeleteView(name: "gallery_summary")]))
        XCTAssertTrue(sameOperations(operations(Operations().createView(view, ZTronSchema.gallerySummarySQL, dependsOn: [model])),
                                     operations(Operations().createView(View("gallery_summary"),
                                                                        as: ZTronSchema.galleries.select(ZTronSchema.name,
                                                                                                        ZTronSchema.ordinal),
                                                                        dependsOn: [Table(model)]))))
        XCTAssertTrue(sameOperations(
            operations(Operations().createTrigger("forbid_empty_name", on: "GALLERY", ZTronSchema.forbidEmptyNameSQL)),
            operations(Operations().createTrigger("forbid_empty_name", on: ZTronSchema.galleries, .before, .insert,
                                                  when: NEW[ZTronSchema.name] == "") {
                raise(.abort, "a gallery needs a name")
            })))
        let string = Migrator().trigger("ztron", "forbid_empty_name", on: model, ZTronSchema.forbidEmptyNameSQL)
            .view("ztron", view, ZTronSchema.gallerySummarySQL, dependsOn: [model])
        XCTAssertEqual(["Gallery"], string.apps[0].triggers.map(\.model))
        XCTAssertEqual(["gallery_summary"], string.apps[0].views.map(\.name))
    }

    // Declaring a Schema: the typed forms of Fields, Models, Indexes and Constraints build the values of
    // the String forms the guide names.
    func test_typedDeclarations_buildTheStringValues() {
        let (tool, gallery, visualMedia) = (TypedSchema.tool, TypedSchema.gallery, TypedSchema.visualMedia)
        let (name, toolName, tab, rating) = (TypedSchema.name, TypedSchema.toolName, TypedSchema.tab, TypedSchema.rating)
        let position = TypedSchema.position
        // Fields
        XCTAssertEqual(Field.foreignKey("ztron.TOOL", "name").onDelete(.cascade),
                       Field.foreignKey(tool, name, app: "ztron").onDelete(.cascade))
        XCTAssertEqual(Field.foreignKey("TOOL"), Field.foreignKey(tool))
        XCTAssertEqual(Field.foreignKey("TOOL", "name"), Field.foreignKey(tool, tool[name]))
        XCTAssertEqual(Field.foreignKey("self"), Field.foreignKey(Table("self")))
        XCTAssertEqual(Field.oneToOne("TOOL"), Field.oneToOne(tool))
        XCTAssertEqual(Field.oneToOne("TOOL", "name"), Field.oneToOne(tool, name))
        XCTAssertEqual(Field(String.self).references("TOOL"), Field(String.self).references(tool))
        XCTAssertEqual(Field(String.self).references("TOOL", "name"), Field(String.self).references(tool, name))
        XCTAssertEqual(Field.generated(name.uppercaseString, as: Field(String.self), stored: true),
                       Field.generated(name.uppercaseString, stored: true))
        XCTAssertEqual(Field.generated(rating * 2, as: Field(Double.self)).null(), Field.generated(rating * 2))
        XCTAssertEqual(Field(Int.self).column("POS"), Field(Int.self).column(TypedSchema.pos))
        XCTAssertEqual(Field(String.self).collate("NOCASE"), Field(String.self).collate(.nocase))
        XCTAssertEqual(Field(String.self).collate("my_coll"), Field(String.self).collate(.custom("my_coll")))
        XCTAssertEqual(Field(Date.self).default("Defaults.now", Defaults.now), Field(Date.self).default("Defaults.now", Defaults.now))
        // Models
        XCTAssertEqual(Model("GALLERY").table("GALLERY")
                        .field("name", Field(String.self)).field("tool", Field(String.self)).field("tab", Field(String.self))
                        .field("rating", .float().null())
                        .primaryKey("name", "tool", "tab")
                        .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "TOOL", ["name", "tab"], onDelete: .cascade),
                       Model(gallery)
                        .field(name)
                        .field(toolName)
                        .field(tab)
                        .field(rating, .float().null())
                        .primaryKey(name, toolName, tab)
                        .foreignKey("gallery_tool_fk", [toolName, tab], references: tool, [name, tab], onDelete: .cascade))
        XCTAssertEqual(Model("VisualMedia").table("VISUAL_MEDIA"), Model("VisualMedia").table(visualMedia))
        XCTAssertEqual(Model("G").field("name", .char(30)), Model("G").field(name, .char(30)))
        XCTAssertEqual(Model("G").field("rating", Field(Double.self).null()), Model("G").field(rating))
        XCTAssertEqual(Model("G").orderWithRespectTo("parent"), Model("G").orderWithRespectTo(SQLite.Expression<String?>("parent")))
        XCTAssertEqual(Model("G").inheriting("core.BASE"), Model("G").inheriting(Table("BASE"), app: "core"))
        XCTAssertNotEqual(Model("G").field("rating", .float().null()), Model("G").field(rating))
        // Indexes and Constraints
        XCTAssertEqual(Index("gallery_tool_tab_idx", on: "tool", "tab"), Index("gallery_tool_tab_idx", on: toolName, tab))
        XCTAssertEqual(Constraint.unique("gallery_name_uniq", ["name"], where: position >= 0),
                       Constraint.unique("gallery_name_uniq", name, where: position >= 0))
        XCTAssertEqual(Constraint.foreignKey("gallery_tool_fk", ["tool", "tab"], references: "TOOL", ["name", "tab"],
                                             onUpdate: .cascade, onDelete: .cascade),
                       Constraint.foreignKey("gallery_tool_fk", [toolName, tab], references: tool, [tool[name], tab],
                                             onUpdate: .cascade, onDelete: .cascade))
    }

    // Declaring a Schema: what the first verb reports, and an empty table name.
    func test_declarations_reportWhatTheGuideSaysAndTakeAnEmptyTable() throws {
        func firstError(_ model: Model) -> MigrationError? {
            do {
                try Migrator().app("ztron", Migration("0001_initial").createModel(model)).validate()
                return nil
            } catch {
                return error as? MigrationError
            }
        }
        XCTAssertEqual(.badMigration("The field of column 'POS' is declared 'TEXT' (TEXT affinity) and cannot be read as " +
                                        "INTEGER (INTEGER affinity)."),
                       firstError(Model("Tool").field("name", Field(String.self).column(TypedSchema.pos))))
        XCTAssertEqual(.badMigration("The SQL of constraint 'c' is the bound value 'position >= 0', not an expression: a Swift " +
                                        "value passed as SQL is bound, not parsed. Write it with the SQLite.swift DSL."),
                       firstError(Model("Tool").field("position", Field(Int.self)).check("c", "position >= 0")))
        XCTAssertEqual(.badMigration("'SELECT * FROM \"TOOL\" AS \"t\"' does not name a model: a model is named by a plain " +
                                        "Table(name), without a database, an alias or a clause."),
                       firstError(Model("Gallery").field("tool", .foreignKey(TypedSchema.tool.alias("t")))))

        let db = try Connection()
        try Migrator().app("ztron", Migration("0001_initial").createModel(Model("Note").field("text", .text()).table("")))
            .migrate(db)
        XCTAssertEqual(["ztron_migrations", "ztron_note"], try tables(db))
    }

    // Writing Migrations: the typed migrations append the operations of their String twins, and run as the
    // String history does.
    func test_typedMigrations_runAsTheStringOnes() throws {
        let (gallery, name, ordinal) = (TypedSchema.gallery, TypedSchema.name, TypedSchema.ordinal)
        XCTAssertTrue(sameOperations(TypedSchema.galleryCleanup.operations.list,
                                     Operations().renameField("GALLERY", "position", to: "ordinal")
                                        .addIndex("GALLERY", Index("gallery_tool_ordinal_idx", on: "tool", "ordinal"))
                                        .removeField("GALLERY", "rating").list))
        XCTAssertTrue(sameOperations(Operations().runSQL(statements: gallery.filter(name == "intro").update(ordinal <- 5),
                                                         reverse: []).list,
                                     Operations().runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE (\"name\" = ?)",
                                                         [5, "intro"], reverse: "").list))
        XCTAssertTrue(sameOperations(Operations().renameModel(gallery, to: Table("PICTURE")).list,
                                     Operations().renameModel("GALLERY", to: "PICTURE").alterModelTable("PICTURE", to: "PICTURE").list))
        XCTAssertTrue(sameOperations(Operations().alterModelTable("VisualMedia", to: TypedSchema.visualMedia).list,
                                     Operations().alterModelTable("VisualMedia", to: "VISUAL_MEDIA").list))
        XCTAssertTrue(sameOperations(Operations().addField(gallery, TypedSchema.rating).list,
                                     Operations().addField("GALLERY", "rating", Field(Double.self).null()).list))
        XCTAssertTrue(sameOperations(Operations().deleteView(View("gallery_summary")).list,
                                     Operations().deleteView("gallery_summary").list))

        for extras in [TypedSchema.extras, TypedSchema.handWrittenExtras] {
            let migrator = Migrator().app("ztron", ZTronSchema.initial, ZTronSchema.galleryRating, TypedSchema.galleryCleanup,
                                          TypedSchema.backfill, extras)
            try migrator.validate()
            let db = try Connection()
            XCTAssertEqual(2, try migrator.migrate(db, "ztron", to: "0002").count)
            try db.run("INSERT INTO \"TOOL\" (\"name\", \"tab\") VALUES ('pen', 'draw')")
            try db.run("INSERT INTO \"GALLERY\" (\"name\", \"position\", \"tool\", \"tab\") VALUES ('intro', 0, 'pen', 'draw')")
            XCTAssertEqual(3, try migrator.migrate(db).count)
            XCTAssertEqual(5, try db.scalar("SELECT \"ordinal\" FROM \"GALLERY\" WHERE \"name\" = 'intro'") as? Int64)
            XCTAssertThrowsError(
                try db.run("INSERT INTO \"GALLERY\" (\"name\", \"ordinal\", \"tool\", \"tab\") VALUES ('', 1, 'pen', 'draw')")
            )
            XCTAssertEqual(1, try db.scalar("SELECT count(*) FROM \"gallery_summary\"") as? Int64)
            XCTAssertEqual(5, try migrator.migrate(db, "ztron", to: "zero").count)
            XCTAssertEqual(["ztron_migrations"], try tables(db))
        }
    }

    // Running Migrations: the typed declarations of The Migrator and Several Databases.
    func test_typedMigratorDeclarations() throws {
        let (gallery, name, position) = (TypedSchema.gallery, TypedSchema.name, TypedSchema.position)
        let migrator = ZTronSchema.migrator
            .historyTable(Table("django_migrations"))
            .trigger("ztron", "forbid_empty_name", on: gallery, .before, .insert, when: NEW[name] == "") {
                raise(.abort, "a gallery needs a name")
            }
            .view("ztron", View("gallery_summary"), gallery.select(name, position), dependsOn: [gallery])
            .swappable("AUTH_USER_MODEL", Table("Tool"), app: "ztron")
        try migrator.validate()
        let db = try Connection()
        XCTAssertEqual(2, try migrator.migrate(db).count)
        XCTAssertTrue(try tables(db).contains("django_migrations"))

        let missing = ZTronSchema.migrator.swappable("AUTH_USER_MODEL", Table("Person"), app: "people")
        XCTAssertThrowsError(try missing.validate()) { error in
            XCTAssertEqual(.badMigration("No installed app with label 'people' has a model named 'person'."), error as? MigrationError)
        }

        // An empty model swaps no model out: the swappable model is migrated.
        let swappable = Migrator().app("ztron", Migration("0001_initial").createModel(Model("Note").field("text", .text())
            .swappable("NOTE_MODEL"))).swappable("NOTE_MODEL", "")
        let other = try Connection()
        try swappable.migrate(other)
        XCTAssertEqual(["ztron_migrations", "ztron_note"], try tables(other))
    }
}
