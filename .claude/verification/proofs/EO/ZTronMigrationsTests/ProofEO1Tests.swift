import XCTest
import SQLite
@testable import ZTronMigrations

// EO1: renaming a column rewrites every SQL token spelled like the old name, keywords included.
// `SQLFragment.renaming` (State/SQLFragment.swift) is promised to rename the column "in the model's
// indexes, unique constraints and SQL ... as SQLite does in the table". SQLite's RENAME COLUMN never
// touches keywords; Django refers to fields through expression objects and has no such step.
final class ProofEO1Tests: ModelOperationTestCase {
    private let app = "eo1"

    private func book() -> Model {
        Model("Book").field("id", .auto())
            .field("title", .char(50).default(""))
            .field("desc", .text().default(""))
            .index(Index("book_title_desc", expressions: SQLite.Expression<String>("title").desc))
    }

    func test_EO1_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex() throws {
        let created = try apply(app, [CreateModel(model: book())])
        try db.run("INSERT INTO eo1_book (title, \"desc\") VALUES ('Dune', 'sand')")
        let renamed = try apply(app, [RenameField(modelName: "Book", oldName: "desc", newName: "summary")], to: created)
        let expressions = renamed.models[ModelKey(app, "book")]?.indexes.first?.expressions.map(\.sql) ?? []
        XCTAssertEqual(["\"title\" DESC"], expressions,
                       "EO1: after renaming the field 'desc' the state's index expression is \(expressions)")
        // Any later operation that remakes the table writes the index from the state.
        XCTAssertNoThrow(
            try apply(app, [AlterField(modelName: "Book", name: "title", field: .char(50).default("").null())], to: renamed),
            "EO1: a table remake after the rename fails"
        )
        let indexSQL = try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'book_title_desc'") as? String
        XCTAssertEqual("CREATE INDEX \"book_title_desc\" ON \"eo1_book\" (\"title\" DESC)", indexSQL,
                       "EO1: the index after the remake is \(indexSQL ?? "missing")")
    }

    func test_EO1_renamingAFieldNamedDescInTheSessionThatCreatesTheModel() {
        let operations: [any MigrationOperation] = [
            CreateModel(model: book()),
            RenameField(modelName: "Book", oldName: "desc", newName: "summary")
        ]
        XCTAssertNoThrow(try apply(app, operations), "EO1: CreateModel then RenameField in one session fails")
    }

    func test_EO1_renamingAFieldNamedTextKeepsTheTypeOfACast() throws {
        let cast: SQLite.Expression<String> = SQLite.cast(SQLite.Expression<Int>("n"))
        let model = Model("Note").field("id", .auto())
            .field("text", .char(20).default(""))
            .field("n", .integer().default(0))
            .field("label", .generated(cast, as: .text()))
        let created = try apply(app, [CreateModel(model: model)])
        let renamed = try apply(app, [RenameField(modelName: "Note", oldName: "text", newName: "body")], to: created)
        let inState = renamed.models[ModelKey(app, "note")]?.fields["label"]?.generated?.expression.sql
        let inDatabase = try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'eo1_note'") as? String ?? ""
        XCTAssertEqual("CAST (\"n\" AS TEXT)", inState,
                       "EO1: the state's generated column reads \(inState ?? "nil"), the database's table reads \(inDatabase)")
    }
}
