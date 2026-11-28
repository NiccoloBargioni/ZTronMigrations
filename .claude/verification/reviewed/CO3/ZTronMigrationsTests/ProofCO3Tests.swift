import XCTest
import SQLite
@testable import ZTronMigrations

// CO3: `.onDelete(_:)`, `.onUpdate(_:)`, `.deferrable(_:)` and `.unconstrained()` write through
// `relation?`, so on a field that is not yet a foreign key they do nothing, and `.references(...)`
// called afterwards creates the relation without them. Documentation/Index.md says modifiers "chain
// on either form", lists these as "the foreign key's clauses" with no order, and promises that
// every declaration mistake is reported as a `MigrationError`. Either is correct: the clause is kept,
// or `validate()` reports the declaration. Here the table is built without the clause, silently.
final class ProofCO3Tests: MigrationTestCase {
    private static let tool = Model("Tool").field("name", Field(String.self).unique())

    /// The foreign keys of the gallery table as `PRAGMA foreign_key_list` gives them, or `nil` when
    /// `validate()` reports the declaration.
    private func galleryForeignKeys(_ field: Field) throws -> [[Binding?]]? {
        let migrator = Migrator().app(
            "a",
            Migration("0001_initial").initial().createModel(Self.tool).createModel(Model("Gallery").field("tool", field))
        )
        do {
            try migrator.validate()
        } catch is MigrationError {
            return nil
        }
        try migrator.migrate(db)
        return try db.prepare("PRAGMA foreign_key_list(\"a_gallery\")").map { $0 }
    }

    private func gallerySQL() -> String {
        ((try? db.scalar("SELECT sql FROM sqlite_master WHERE name = 'a_gallery'")) as? String) ?? "missing"
    }

    func test_CO3_onDeleteWrittenBeforeReferencesIsKept() throws {
        guard let keys = try galleryForeignKeys(Field(String.self).onDelete(.cascade).references("Tool", "name")) else {
            return
        }
        // Columns of foreign_key_list: id, seq, table, from, to, on_update, on_delete, match.
        XCTAssertEqual(["CASCADE"], keys.map { $0[6] as? String },
                       "CO3: the ON DELETE action written before references(...) was dropped: \(gallerySQL())")
    }

    func test_CO3_unconstrainedWrittenBeforeReferencesIsKept() throws {
        guard let keys = try galleryForeignKeys(Field(String.self).unconstrained().references("Tool", "name")) else {
            return
        }
        XCTAssertTrue(keys.isEmpty, "CO3: unconstrained() written before references(...) was dropped: \(gallerySQL())")
    }
}
