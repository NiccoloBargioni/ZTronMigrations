import XCTest
import SQLite
@testable import ZTronMigrations

// EO1 (merged with CO4): renaming a column rewrites every bare word spelled like the old name,
// keywords and type names included. `SQLFragment.renaming` (State/SQLFragment.swift) leaves only a
// word in front of `(` alone. Documentation/Index.md promises that `renameField` renames the column
// in the model's indexes, unique constraints and SQL "as SQLite does in the table". SQLite's RENAME
// COLUMN renames column references only: it keeps `DESC` and the type name of `CAST (... AS TEXT)`.
// The merged CreateModel of the optimizer goes through the same rename, so it builds another table
// than CreateModel + RenameField (Index.md: "so the merged state equals the unmerged one"; design
// section 8.3, Q9: "the two resulting databases have equal schema snapshots").
final class ProofEO1Tests: ModelOperationTestCase {
    private let app = "eo1"

    private func book() -> Model {
        Model("Book").field("id", .auto())
            .field("title", .char(50).default(""))
            .field("desc", .text().default(""))
            .index(Index("book_title_desc", expressions: SQLite.Expression<String>("title").desc))
    }

    private func note() -> Model {
        let cast: SQLite.Expression<String> = SQLite.cast(SQLite.Expression<Int>("n"))
        return Model("Note").field("id", .auto())
            .field("text", .char(20).default(""))
            .field("n", .integer().default(0))
            .field("label", .generated(cast, as: .text()))
    }

    private let renameText = RenameField(modelName: "Note", oldName: "text", newName: "body")

    private func storedSQL(_ name: String) throws -> String {
        try db.scalar("SELECT sql FROM sqlite_master WHERE name = ?", name) as? String ?? "missing"
    }

    func test_EO1_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex() throws {
        let created = try apply(app, [CreateModel(model: book())])
        try db.run("INSERT INTO eo1_book (title, \"desc\") VALUES ('Dune', 'sand')")
        let renamed = try apply(app, [RenameField(modelName: "Book", oldName: "desc", newName: "summary")], to: created)
        let renamedByDatabase = try storedSQL("book_title_desc")
        XCTAssertTrue(renamedByDatabase.contains("DESC"), "EO1: SQLite's own RENAME COLUMN keeps the keyword: \(renamedByDatabase)")
        let declared = book().indexes.first?.expressions.map(\.sql) ?? []
        let inState = renamed.models[ModelKey(app, "book")]?.indexes.first?.expressions.map(\.sql) ?? []
        XCTAssertEqual(declared, inState, "EO1: after renaming the field 'desc' the state's index expression is \(inState)")
        // Any later operation that remakes the table writes the index from the state.
        XCTAssertNoThrow(
            try apply(app, [AlterField(modelName: "Book", name: "title", field: .char(50).default("").null())], to: renamed),
            "EO1: a table remake after the rename fails"
        )
        let descending = try db.prepare("PRAGMA index_xinfo(\"book_title_desc\")")
            .filter { ($0[5] as? Int64) == 1 }.map { $0[3] as? Int64 }
        let remade = try storedSQL("book_title_desc")
        XCTAssertEqual([1], descending, "EO1: after the remake the index is \(remade)")
    }

    func test_EO1_renamingAFieldNamedDescInTheSessionThatCreatesTheModel() {
        let operations: [any MigrationOperation] = [
            CreateModel(model: book()),
            RenameField(modelName: "Book", oldName: "desc", newName: "summary")
        ]
        XCTAssertNoThrow(try apply(app, operations), "EO1: CreateModel then RenameField in one session fails")
    }

    func test_EO1_renamingAFieldNamedTextKeepsTheTypeOfACast() throws {
        let created = try apply(app, [CreateModel(model: note())])
        let renamed = try apply(app, [renameText], to: created)
        let inDatabase = try storedSQL("eo1_note")
        XCTAssertTrue(inDatabase.contains("AS TEXT"), "EO1: SQLite's own RENAME COLUMN keeps the type name: \(inDatabase)")
        let declared = note().fields["label"]?.generated?.expression.sql
        let inState = renamed.models[ModelKey(app, "note")]?.fields["label"]?.generated?.expression.sql
        XCTAssertEqual(declared, inState,
                       "EO1: the state's generated column reads \(inState ?? "nil"), the database's table reads \(inDatabase)")
    }

    // From CO4: the state's wrong SQL reaches the table at the next remake, without any error.
    func test_EO1_aLaterTableRemakeKeepsTheTypeOfACast() throws {
        let created = try apply(app, [CreateModel(model: note())])
        let renamed = try apply(app, [renameText], to: created)
        try apply(app, [AlterField(modelName: "Note", name: "n", field: .integer().default(0).null())], to: renamed)
        let remade = try storedSQL("eo1_note")
        XCTAssertTrue(remade.contains("AS TEXT"),
                      "EO1: the remake after the rename rewrote the cast of a column it never touched: \(remade)")
    }

    // From CO4: the optimizer's merged CreateModel builds the wrong SQL directly.
    func test_EO1_theMergedCreateModelKeepsTheTypeOfACast() throws {
        let optimized = MigrationOptimizer.optimize([CreateModel(model: note()), renameText], app)
        XCTAssertEqual(1, optimized.count, "EO1: the rename was expected to be absorbed into the CreateModel")
        try apply(app, optimized)
        let built = try storedSQL("eo1_note")
        XCTAssertTrue(built.contains("AS TEXT"),
                      "EO1: the merged CreateModel builds another table than CreateModel + RenameField: \(built)")
    }
}
