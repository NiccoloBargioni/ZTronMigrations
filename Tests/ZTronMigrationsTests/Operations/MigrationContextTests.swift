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
