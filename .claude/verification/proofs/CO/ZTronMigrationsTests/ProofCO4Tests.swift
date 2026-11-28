import XCTest
import SQLite
@testable import ZTronMigrations

// CO4: `SQLFragment.renaming` says it does "what SQLite does to the SQL of a table when one of its
// columns is renamed", and leaves only a bare word in front of `(` alone. Every other bare word that
// spells the old column name is replaced, so renaming a field called `text` turns the type name of
// `CAST ("x" AS TEXT)` into `"body"`. SQLite's own RENAME COLUMN keeps `AS TEXT`, so the state no
// longer matches the database, and the next table remake writes the wrong SQL back. Design section
// 8.3, Q9, also fails: the merged CreateModel builds another schema than CreateModel + RenameField.
final class ProofCO4Tests: MigrationTestCase {
    private static let x = SQLite.Expression<Int>("x")

    private static var note: Model {
        let label: SQLite.Expression<String> = cast(x)
        return Model("Note")
            .field("x", Field(Int.self))
            .field("text", Field(String.self).null())
            .field("label", Field.generated(label, as: .text(), stored: false))
    }

    private static let initial = Migration("0001_initial").initial().createModel(note)
    private static let rename = Migration("0002_rename").after("0001_initial").renameField("Note", "text", to: "body")

    private func tableSQL() throws -> String {
        try XCTUnwrap(try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'a_note'") as? String)
    }

    func test_CO4_renamingAColumnLeavesACastTypeNameAlone() throws {
        var state = ProjectState()
        for operation in Self.initial.operations.list + Self.rename.operations.list {
            try operation.stateForwards("a", &state)
        }
        let expression = state.models[ModelKey("a", "Note")]?.fields["label"]?.generated?.expression.sql
        XCTAssertEqual("CAST (\"x\" AS TEXT)", expression, "CO4: the rename rewrote the type name of the cast")
    }

    func test_CO4_aLaterTableRemakeKeepsTheCastType() throws {
        let remake = Migration("0003_x_null").after("0002_rename").alterField("Note", "x", Field(Int.self).null())
        try Migrator().app("a", Self.initial, Self.rename).migrate(db)
        XCTAssertTrue(try tableSQL().contains("AS TEXT"), "CO4: SQLite's own RENAME COLUMN keeps the type name")
        try Migrator().app("a", Self.initial, Self.rename, remake).migrate(db)
        let sql = try tableSQL()
        XCTAssertTrue(sql.contains("AS TEXT"), "CO4: the remake after the rename changed the cast of a column it never touched: \(sql)")
    }

    func test_CO4_theMergedCreateModelBuildsTheSameTable() throws {
        let optimized = MigrationOptimizer.optimize(Self.initial.operations.list + Self.rename.operations.list, "a")
        XCTAssertEqual(1, optimized.count, "CO4: the rename was expected to be absorbed into the CreateModel")
        try Migrator().app("a", Migration("0001_initial").initial().with(Operations(optimized))).migrate(db)
        let sql = try tableSQL()
        XCTAssertTrue(sql.contains("AS TEXT"), "CO4: the merged CreateModel builds another table than CreateModel + RenameField: \(sql)")
    }
}
