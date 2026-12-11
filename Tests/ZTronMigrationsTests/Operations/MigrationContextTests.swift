import XCTest
import SQLite
@testable import ZTronMigrations

class MigrationContextTests: MigrationTestCase {
    private var state: ProjectState {
        let tool = Model("Tool")
            .field("id", .auto())
            .field("name", Field(String.self))
            .with { $0.appLabel = "ztron" }
        let gallery = Model("Gallery")
            .field("name", Field(String.self))
            .field("position", Field(Int.self).column("pos"))
            .field("rating", Field(Double.self).null())
            .field("visible", .boolean())
            .field("created", .dateTime())
            .field("tool", .foreignKey("Tool"))
            .field("label", Field(String.self).references("Tool", "name"))
            .primaryKey("name", "tool")
            .table("GALLERY")
            .with { $0.appLabel = "ztron" }
        let step = Model("Step").field("title", .char(30)).with { $0.appLabel = "guides" }
        let person = Model("Person").field("id", .auto()).with { $0.appLabel = "accounts" }
        return ProjectState(models: [tool, gallery, step], realApps: ["accounts"], realModels: [person])
    }

    private func context(_ app: String = "ztron") -> MigrationContext {
        MigrationContext(appLabel: app, state: state, editor: SchemaEditor(connection: db))
    }

    private func tableName(_ table: Table) -> String {
        SQLFragment(table.select(SQLite.Expression<Int>(literal: "1"))).sql
    }

    func test_init_exposesTheEditorsConnection() {
        let context = context()
        XCTAssertTrue(context.connection === db)
        XCTAssertEqual("ztron", context.appLabel)
        XCTAssertEqual(state, context.state)
        XCTAssertTrue(context.editor.connection === db)
    }

    func test_table_usesTheHistoricalTableName() throws {
        XCTAssertEqual("SELECT 1 FROM \"GALLERY\"", tableName(try context().table("Gallery")))
        XCTAssertEqual("SELECT 1 FROM \"ztron_tool\"", tableName(try context().table("tool")))
        XCTAssertEqual("SELECT 1 FROM \"guides_step\"", tableName(try context().table("guides.Step")))
        XCTAssertEqual("SELECT 1 FROM \"guides_step\"", tableName(try context("guides").table("Step")))
    }

    func test_table_findsTheModelsOfAppsWithoutMigrations() throws {
        XCTAssertEqual("SELECT 1 FROM \"accounts_person\"", tableName(try context().table("accounts.Person")))
    }

    func test_table_reportsAMissingModel() {
        assertThrows("No installed app with label 'ztron' has a model named 'Missing'.", try context().table("Missing"))
        assertThrows("No installed app with label 'guides' has a model named 'Gallery'.",
                     try context().table("guides.Gallery"))
    }

    func test_column_isTypedAndNamedAfterTheColumn() throws {
        let name: SQLite.Expression<String> = try context().column("Gallery", "name")
        XCTAssertEqual("\"name\"", name.template)
        let position: SQLite.Expression<Int> = try context().column("Gallery", "position")
        XCTAssertEqual("\"pos\"", position.template)
        XCTAssertEqual("\"pos\"", try context().column("Gallery", "position", as: Int64.self).template)
        let rating: SQLite.Expression<Double?> = try context().column("Gallery", "rating")
        XCTAssertEqual("\"rating\"", rating.template)
        XCTAssertEqual("\"rating\"", try context().column("Gallery", "rating", as: Double?.self).template)
    }

    func test_column_readsTheImplicitKey() throws {
        let key: SQLite.Expression<Int64> = try context("guides").column("Step", "id")
        XCTAssertEqual("\"id\"", key.template)
    }

    func test_column_reportsAnUnknownField() {
        XCTAssertThrowsError(try context().column("Gallery", "missing", as: String.self)) { error in
            guard case .noSuchColumn(let name, let columns)? = error as? QueryError else {
                return XCTFail("expected QueryError.noSuchColumn, got \(error)")
            }
            XCTAssertEqual("missing", name)
            XCTAssertEqual(["name", "position", "rating", "visible", "created", "tool", "label"], columns)
        }
    }

    func test_column_doesNotTakeTheCompositeKeyForAColumn() {
        XCTAssertThrowsError(try context().column("Gallery", "pk", as: String.self)) { error in
            guard case .noSuchColumn? = error as? QueryError else {
                return XCTFail("expected QueryError.noSuchColumn, got \(error)")
            }
        }
    }

    func test_column_refusesATypeOfAnotherAffinity() {
        assertThrows("ztron.Gallery.name is declared 'TEXT' (TEXT affinity) and cannot be read as INTEGER " +
                     "(INTEGER affinity).", try context().column("Gallery", "name", as: Int.self))
        XCTAssertThrowsError(try context().column("Gallery", "position", as: String?.self)) { error in
            XCTAssertEqual(.typeMismatch("ztron.Gallery.position is declared 'INTEGER' (INTEGER affinity) and " +
                                         "cannot be read as TEXT (TEXT affinity)."), error as? MigrationError)
        }
    }

    func test_column_letsNumericColumnsBeReadAsAnything() throws {
        XCTAssertEqual("\"visible\"", try context().column("Gallery", "visible", as: Bool.self).template)
        XCTAssertEqual("\"created\"", try context().column("Gallery", "created", as: String.self).template)
        XCTAssertEqual("\"created\"", try context().column("Gallery", "created", as: Date.self).template)
    }

    func test_column_ofAForeignKeyTakesTheTypeOfItsTarget() throws {
        XCTAssertEqual("\"tool\"", try context().column("Gallery", "tool", as: Int64.self).template)
        assertThrows("ztron.Gallery.tool is declared 'integer' (INTEGER affinity) and cannot be read as TEXT " +
                     "(TEXT affinity).", try context().column("Gallery", "tool", as: String.self))
        XCTAssertEqual("\"label\"", try context().column("Gallery", "label", as: String.self).template)
    }

    func test_column_reportsARelationThatCannotBeResolved() {
        let orphan = Model("Orphan").field("id", .auto()).field("parent", .foreignKey("Missing"))
            .with { $0.appLabel = "ztron" }
        let context = MigrationContext(appLabel: "ztron", state: ProjectState(models: [orphan]),
                                       editor: SchemaEditor(connection: db))
        assertThrows("Related model 'Missing' cannot be resolved", try context.column("Orphan", "parent", as: Int.self))
    }

    func test_execute_runsAStatementWithItsBindings() throws {
        try db.execute("CREATE TABLE t (a INTEGER, b TEXT)")
        try context().execute("INSERT INTO t VALUES (?, ?)", [5, "x"])
        try context().execute("INSERT INTO t VALUES (6, 'y')")
        XCTAssertEqual([["5", "'x'"], ["6", "'y'"]], try rows("t"))
    }

    // MARK: - Typed accessors (§6.4)

    func test_table_takesTheHistoricalNameOfAModel() throws {
        XCTAssertEqual("SELECT 1 FROM \"GALLERY\"", tableName(try context().table(Table("GALLERY"))))
        XCTAssertEqual("SELECT 1 FROM \"GALLERY\"", tableName(try context().table(Table("Gallery"), app: "ztron")))
        XCTAssertEqual("SELECT 1 FROM \"ztron_tool\"", tableName(try context().table(Table("Tool"))))
        XCTAssertEqual("SELECT 1 FROM \"guides_step\"", tableName(try context().table(Table("Step"), app: "guides")))
        XCTAssertEqual("SELECT 1 FROM \"accounts_person\"", tableName(try context().table(Table("Person"), app: "accounts")))
    }

    func test_column_takesTheHistoricalNameOfAField() throws {
        let galleries = Table("GALLERY")
        XCTAssertEqual("\"pos\"", try context().column(galleries, SQLite.Expression<Int>("position")).template)
        XCTAssertEqual("\"pos\"", try context().column(galleries, galleries[SQLite.Expression<Int>("position")]).template)
        XCTAssertEqual("\"pos\"", try context().column(galleries, SQLite.Expression<Int>("position"), app: "ztron").template)
        let rating = try context().column(galleries, SQLite.Expression<Double?>("rating"))
        XCTAssertEqual("\"rating\"", rating.template)
        XCTAssertEqual("\"rating\"", try context().column(galleries, galleries[SQLite.Expression<Double?>("rating")]).template)
        XCTAssertEqual("\"title\"", try context().column(Table("Step"), SQLite.Expression<String>("title"), app: "guides").template)
    }

    func test_typedAccessors_reportWhatTheyCannotName() {
        let galleries = Table("GALLERY"), title = SQLite.Expression<String>("name")
        let alias = "'SELECT * FROM \"GALLERY\" AS \"g\"' does not name a model: a model is named by a plain Table(name), " +
            "without a database, an alias or a clause."
        let dotted = "The model name 'ztron.GALLERY' contains '.', which a reference reads as 'app.Model'."
        let label = "'' is not an app label: a label is not empty and contains no '.'."
        for (message, table, app) in [(alias, galleries.alias("g"), nil), (dotted, Table("ztron.GALLERY"), nil),
                                      (label, galleries, "")] as [(String, Table, String?)] {
            XCTAssertThrowsError(try context().table(table, app: app)) { error in
                XCTAssertEqual(.invalid(message), error as? MigrationError)
            }
            assertThrows(message, try context().column(table, title, app: app))
            assertThrows(message, try context().column(table, SQLite.Expression<Double?>("rating"), app: app))
        }
        assertThrows("No installed app with label 'ztron' has a model named 'Missing'.", try context().table(Table("Missing")))

        let notAField = " does not name a field of model GALLERY: a field is named by its column, SQLite.Expression<V>(name), " +
            "bare or qualified by 'GALLERY'."
        XCTAssertThrowsError(try context().column(galleries, title.lowercaseString)) { error in
            XCTAssertEqual(.invalid("'lower(\"name\")'" + notAField), error as? MigrationError)
        }
        assertThrows("'\"TOOL\".\"name\"'" + notAField, try context().column(galleries, Table("TOOL")[title]))
        assertThrows("'\"TOOL\".\"rating\"'" + notAField,
                     try context().column(galleries, Table("TOOL")[SQLite.Expression<Double?>("rating")]))
        XCTAssertThrowsError(try context().column(galleries, SQLite.Expression<Int>("pos"))) { error in
            guard case .noSuchColumn(let name, _)? = error as? QueryError else {
                return XCTFail("expected QueryError.noSuchColumn, got \(error)")
            }
            XCTAssertEqual("pos", name)
        }
        assertThrows("ztron.Gallery.name is declared 'TEXT' (TEXT affinity) and cannot be read as INTEGER " +
                     "(INTEGER affinity).", try context().column(galleries, SQLite.Expression<Int>("name")))
    }

    func test_execute_refusesWhatTheConnectionWouldTrapOnOrBindAsNull() throws {
        struct Point: Binding {}
        try db.execute("CREATE TABLE t (a INTEGER, b TEXT)")
        let table = Table("t"), a = SQLite.Expression<Int?>("a"), b = SQLite.Expression<String?>("b")
        try context().execute(table.insert(a <- 5, b <- "x"))
        try context().execute(table.insert(a <- 6, b <- nil))
        XCTAssertEqual([["5", "'x'"], ["6", "NULL"]], try rows("t"))

        let cases: [(any TriggerStatement, String)] = [
            (Delete("DELETE FROM \"t\" WHERE a = ? OR a = ?", [5]), "2 values expected, 1 passed to: DELETE FROM \"t\" WHERE a = ? OR a = ?"),
            (Delete("DELETE FROM \"t\" WHERE b IS ?", []), "1 values expected, 0 passed to: DELETE FROM \"t\" WHERE b IS ?"),
            (Insert("INSERT INTO \"t\" (\"b\") VALUES (?)", [Point()]),
             "A value of a type SQLite cannot bind was passed to: INSERT INTO \"t\" (\"b\") VALUES (?)")
        ]
        for (statement, message) in cases {
            XCTAssertThrowsError(try context().execute(statement)) { error in
                XCTAssertEqual(.binding(message), error as? MigrationError)
            }
        }
        XCTAssertEqual([["5", "'x'"], ["6", "NULL"]], try rows("t"))
    }

    func test_affinity_followsSQLitesFiveRules() {
        let expected: [(String, SQLiteAffinity)] = [
            ("INTEGER", .integer), ("bigint", .integer), ("smallint unsigned", .integer), ("varchar(30)", .text),
            ("TEXT", .text), ("clob", .text), ("BLOB", .blob), ("", .blob), ("REAL", .real), ("float", .real),
            ("DOUBLE PRECISION", .real), ("bool", .numeric), ("datetime", .numeric), ("decimal", .numeric),
            ("charint", .integer)
        ]
        for (datatype, affinity) in expected {
            XCTAssertEqual(affinity, SQLiteAffinity(datatype), datatype)
        }
    }

    func test_code_comparesByName() {
        let first = MigrationCode("Backfill.one") { _ in }
        XCTAssertEqual(first, MigrationCode("Backfill.one") { _ in })
        XCTAssertNotEqual(first, MigrationCode("Backfill.two") { _ in })
        let anonymous = MigrationCode(anonymous: { _ in })
        XCTAssertNotEqual(anonymous, anonymous)
        XCTAssertNotEqual(first, anonymous)
        XCTAssertEqual(.noop, MigrationCode.noop)
    }

    func test_noop_doesNothing() throws {
        let context = context()
        resetTrace()
        try MigrationCode.noop.body(context)
        XCTAssertTrue(executed.isEmpty)
    }
}
