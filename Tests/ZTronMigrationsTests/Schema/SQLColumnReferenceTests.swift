import XCTest
import SQLite
@testable import ZTronMigrations

/// The SQL a model carries (checks, the conditions and expressions of indexes, generated columns)
/// names columns. These tests are about what happens to it when a column is renamed or removed.
///
/// Django's expressions name fields, so a stale one fails with `FieldError` when the table is next
/// written. Here a stale fragment would be accepted by SQLite, which reads a double-quoted name
/// that matches no column as a string; the editor refuses it instead.
class SQLColumnReferenceTests: MigrationTestCase {
    private let position = SQLite.Expression<Int>("position")

    private var gallery: Model {
        Model("Gallery").field("name", .char(40)).field("position", .integer().indexed())
    }

    private func tableSQL(_ table: String = "ztron_gallery") throws -> String {
        try XCTUnwrap(try db.scalar("SELECT sql FROM sqlite_master WHERE name = ?", table) as? String)
    }

    private func assertRefuses(_ message: String, _ migrator: Migrator, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try migrator.migrate(db), file: file, line: line) { error in
            XCTAssertEqual(.invalid(message), error as? MigrationError, file: file, line: line)
        }
    }

    func test_renameField_keepsTheCheckEnforcedAcrossALaterRemake() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(gallery.check("gallery_position_gte_0", position >= 0)),
            Migration("0002_rename").after("0001_initial").renameField("Gallery", "position", to: "ordinal"),
            // A wider column is a table remake, which writes the check from the state.
            Migration("0003_remake").after("0002_rename").alterField("Gallery", "name", .char(80))
        )
        try migrator.migrate(db)
        let renamed = try tableSQL()
        XCTAssertTrue(renamed.contains("CONSTRAINT \"gallery_position_gte_0\" CHECK (\"ordinal\" >= 0)"), renamed)
        XCTAssertNoThrow(try db.run("INSERT INTO ztron_gallery (name, ordinal) VALUES ('a', 0)"))
        XCTAssertThrowsError(try db.run("INSERT INTO ztron_gallery (name, ordinal) VALUES ('b', -1)"))
        // Backwards the column, and the check with it, get their old name back.
        try migrator.migrate(db, "ztron", to: "0001")
        let restored = try tableSQL()
        XCTAssertTrue(restored.contains("CHECK (\"position\" >= 0)"), restored)
        XCTAssertThrowsError(try db.run("INSERT INTO ztron_gallery (name, position) VALUES ('b', -1)"))
    }

    func test_renameField_keepsPartialAndExpressionIndexesInStep() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(
                gallery
                    .index(Index("gallery_active_idx", on: "name").where(position >= 0))
                    .index(Index("gallery_shifted_idx", expressions: position + 5))
                    .index(Index("gallery_position_desc_idx", on: "-position"))
                    .unique("gallery_name_position_uniq", "name", "position")
            ),
            Migration("0002_rename").after("0001_initial").renameField("Gallery", "position", to: "ordinal"),
            Migration("0003_remake").after("0002_rename").alterField("Gallery", "name", .char(80))
        )
        try migrator.migrate(db)
        let indexes = try db.prepare("SELECT sql FROM sqlite_master WHERE type = 'index' AND sql IS NOT NULL ORDER BY name")
            .compactMap { $0[0] as? String }
        XCTAssertTrue(indexes.contains("CREATE INDEX \"gallery_active_idx\" ON \"ztron_gallery\" (\"name\") WHERE (\"ordinal\" >= 0)"),
                      "\(indexes)")
        XCTAssertTrue(indexes.contains("CREATE INDEX \"gallery_shifted_idx\" ON \"ztron_gallery\" ((\"ordinal\" + 5))"), "\(indexes)")
        XCTAssertTrue(indexes.contains("CREATE INDEX \"gallery_position_desc_idx\" ON \"ztron_gallery\" (\"ordinal\" DESC)"),
                      "\(indexes)")
        let table = try tableSQL()
        XCTAssertTrue(table.contains("UNIQUE (\"name\", \"ordinal\")"), table)
    }

    func test_alterField_toAnotherColumnTakesTheCheckAlong() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(gallery.check("gallery_position_gte_0", position >= 0)),
            Migration("0002_column").after("0001_initial").alterField("Gallery", "position", .integer().indexed().column("place"))
        )
        try migrator.migrate(db)
        let table = try tableSQL()
        XCTAssertTrue(table.contains("CHECK (\"place\" >= 0)"), table)
        XCTAssertThrowsError(try db.run("INSERT INTO ztron_gallery (name, place) VALUES ('b', -1)"))
    }

    func test_removeField_refusesAColumnThatACheckStillNames() throws {
        let initial = Migration("0001_initial").initial().createModel(gallery.check("gallery_position_gte_0", position >= 0))
        let removal = Migration("0002_remove").after("0001_initial").removeField("Gallery", "position")
        try Migrator().app("ztron", initial).migrate(db)
        assertRefuses(
            "Cannot resolve \"position\" in the check constraint 'gallery_position_gte_0' of ztron.Gallery: the table has " +
                "no such column. Choices are: id, name.",
            Migrator().app("ztron", initial, removal)
        )
        XCTAssertEqual(["id", "name", "position"], try columnNames("ztron_gallery"))
        // Taking the constraint away first is what a migration has to do, and what makemigrations writes.
        let bracketed = Migration("0002_remove").after("0001_initial")
            .removeConstraint("Gallery", "gallery_position_gte_0")
            .removeField("Gallery", "position")
        try Migrator().app("ztron", initial, bracketed).migrate(db)
        XCTAssertEqual(["id", "name"], try columnNames("ztron_gallery"))
    }

    func test_removeField_refusesAColumnThatAnIndexOrAGeneratedColumnStillNames() throws {
        let removal = Migration("0002_remove").after("0001_initial").removeField("Gallery", "position")
        let indexed = Migration("0001_initial").initial()
            .createModel(gallery.index(Index("gallery_active_idx", on: "name").where(position >= 0)))
        try Migrator().app("ztron", indexed).migrate(db)
        assertRefuses(
            "Cannot resolve \"position\" in the index 'gallery_active_idx' of ztron.Gallery: the table has no such column. " +
                "Choices are: id, name.",
            Migrator().app("ztron", indexed, removal)
        )

        let unique = Migration("0001_initial").initial().createModel(
            Model("Slot").field("name", .char(40)).field("position", .integer().indexed())
                .constraint(.unique("slot_active_uniq", ["name"], where: position > 1))
        )
        try Migrator().app("slots", unique).migrate(db)
        assertRefuses(
            "Cannot resolve \"position\" in the unique constraint 'slot_active_uniq' of slots.Slot: the table has no " +
                "such column. Choices are: id, name.",
            Migrator().app("slots", unique, Migration("0002_remove").after("0001_initial").removeField("Slot", "position"))
        )

        let generated = Migration("0001_initial").initial().createModel(
            Model("Other").field("position", .integer().indexed()).field("double", .generated(position * 2, as: .integer()))
        )
        try Migrator().app("extras", generated).migrate(db)
        assertRefuses(
            "Cannot resolve \"position\" in the generated column 'double' of extras.Other: the table has no such column. " +
                "Choices are: id, double.",
            Migrator().app("extras", generated, Migration("0002_remove").after("0001_initial").removeField("Other", "position"))
        )
    }

    func test_requireColumns_knowsQualifiersAndCollations() throws {
        let model = gallery.with { $0.appLabel = "ztron" }
        try db.schemaEditor { editor in
            let fine = SQLFragment(sql: "\"ztron_gallery\".\"position\" > ? AND \"name\" = ? COLLATE \"CUSTOM\" AND length(name) > 0",
                                   [0, "x"])
            XCTAssertNoThrow(try editor.requireColumns(of: fine, in: model.effectiveFields, of: model, "the test"))
            // Whatever the case of the name, as SQLite sees it.
            XCTAssertNoThrow(try editor.requireColumns(of: SQLFragment(sql: "[POSITION] > 0 AND `Name` != ''"),
                                                       in: model.effectiveFields, of: model, "the test"))
            XCTAssertThrowsError(try editor.requireColumns(of: SQLFragment(sql: "\"ztron_gallery\".\"rank\" > 0"),
                                                           in: model.effectiveFields, of: model, "the test")) { error in
                XCTAssertEqual(.invalid("Cannot resolve \"rank\" in the test of ztron.Gallery: the table has no such column. " +
                                        "Choices are: id, name, position."), error as? MigrationError)
            }
        }
    }
}
