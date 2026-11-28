import XCTest
import SQLite
@testable import ZTronMigrations

// CO3: `.onDelete(_:)`, `.onUpdate(_:)`, `.deferrable(_:)` and `.unconstrained()` write through
// `relation?`, so on a field that is not yet a foreign key they do nothing, and `.references(...)`
// called afterwards creates the relation without them. Documentation/Index.md lists them as "the
// foreign key's clauses" with no order, and promises that every declaration mistake is reported as a
// `MigrationError`; here nothing is reported and the table is built without the declared clause.
final class ProofCO3Tests: MigrationTestCase {
    private static let tool = Model("Tool").field("name", Field(String.self).unique())

    private func gallerySQL(_ field: Field) throws -> String {
        let migrator = Migrator().app(
            "a",
            Migration("0001_initial").initial().createModel(Self.tool).createModel(Model("Gallery").field("tool", field))
        )
        try migrator.validate()
        try migrator.migrate(db)
        return try XCTUnwrap(try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'a_gallery'") as? String)
    }

    func test_CO3_onDeleteWrittenBeforeReferencesIsKept() throws {
        let sql = try gallerySQL(Field(String.self).onDelete(.cascade).references("Tool", "name"))
        XCTAssertTrue(sql.contains("ON DELETE CASCADE"), "CO3: the ON DELETE action written before references(...) was dropped: \(sql)")
    }

    func test_CO3_unconstrainedWrittenBeforeReferencesIsKept() throws {
        let sql = try gallerySQL(Field(String.self).unconstrained().references("Tool", "name"))
        XCTAssertFalse(sql.contains("REFERENCES"), "CO3: unconstrained() written before references(...) was dropped: \(sql)")
    }
}
