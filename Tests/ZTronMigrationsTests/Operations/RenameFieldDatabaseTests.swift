import XCTest
import SQLite
@testable import ZTronMigrations

// The database side of RenameField. See FieldOperationsDatabaseTests.swift for the list of the Django
// tests these files port.

private typealias Fixtures = FieldOperationFixtures

class RenameFieldDatabaseTests: FieldOperationTestCase {
    private let operation = RenameField(modelName: "Pony", oldName: "pink", newName: "blue")

    func test_renameField_renamesTheColumnAndBack() throws {
        // Django: test_rename_field
        let state = Fixtures.state("test_rnfl", Fixtures.pony())
        let newState = try forwards(operation, "test_rnfl", state)
        try createTables(state)
        let before = try schemaSnapshot()
        try db.run("INSERT INTO test_rnfl_pony (pink, weight) VALUES (9, 4.0)")
        resetTrace()
        XCTAssertTrue(try columnNames("test_rnfl_pony").contains("pink"))
        XCTAssertFalse(try columnNames("test_rnfl_pony").contains("blue"))
        try apply(operation, "test_rnfl", from: state, to: newState)
        XCTAssertEqual(["ALTER TABLE \"test_rnfl_pony\" RENAME COLUMN \"pink\" TO \"blue\""], changes)
        XCTAssertTrue(try columnNames("test_rnfl_pony").contains("blue"))
        XCTAssertFalse(try columnNames("test_rnfl_pony").contains("pink"))
        XCTAssertEqual("9", try value("blue", of: "test_rnfl_pony"))
        // Reversal.
        try unapply(operation, "test_rnfl", from: newState, to: state)
        XCTAssertTrue(try columnNames("test_rnfl_pony").contains("pink"))
        XCTAssertFalse(try columnNames("test_rnfl_pony").contains("blue"))
        XCTAssertEqual("9", try value("pink", of: "test_rnfl_pony"))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_renameField_renamesAColumnOtherTablesReferTo() throws {
        // The database side of Django's test_rename_referenced_field_state_forward.
        let app = "test_rfrf"
        let model = Model("Model").field("id", .auto()).field("field", .integer().unique())
        let other = Model("Other").field("id", .auto())
            .field("fk", .foreignKey("Model", "field").onDelete(.cascade))
        let rename = RenameField(modelName: "Model", oldName: "field", newName: "renamed")
        let state = Fixtures.state(app, model, other)
        let newState = try forwards(rename, app, state)
        XCTAssertEqual("renamed", try newState.model(app, "other").fields["fk"]?.relation?.toField)
        try createTables(state)
        let before = try schemaSnapshot()
        XCTAssertEqual(["fk -> test_rfrf_model.field"], try foreignKeys("test_rfrf_other"))
        try apply(rename, app, from: state, to: newState)
        XCTAssertEqual(["fk -> test_rfrf_model.renamed"], try foreignKeys("test_rfrf_other"))
        // Reversal.
        try unapply(rename, app, from: newState, to: state)
        XCTAssertEqual(["fk -> test_rfrf_model.field"], try foreignKeys("test_rfrf_other"))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_renameField_carriesUniqueTogetherOver() throws {
        // Django: test_rename_field_unique_together
        let state = Fixtures.state("test_rnflut", Fixtures.pony().uniqueTogether("pink", "weight"))
        let newState = try forwards(operation, "test_rnflut", state)
        try createTables(state)
        try apply(operation, "test_rnflut", from: state, to: newState)
        XCTAssertTrue(try columnNames("test_rnflut_pony").contains("blue"))
        XCTAssertFalse(try columnNames("test_rnflut_pony").contains("pink"))
        // The unique constraint has been ported over.
        try db.run("INSERT INTO test_rnflut_pony (blue, weight) VALUES (1, 1)")
        XCTAssertThrowsError(try db.run("INSERT INTO test_rnflut_pony (blue, weight) VALUES (1, 1)"))
        try db.run("DELETE FROM test_rnflut_pony")
        // Reversal.
        try unapply(operation, "test_rnflut", from: newState, to: state)
        XCTAssertTrue(try columnNames("test_rnflut_pony").contains("pink"))
        XCTAssertFalse(try columnNames("test_rnflut_pony").contains("blue"))
    }

    func test_renameField_carriesIndexTogetherOver() throws {
        // Django: test_rename_field_index_together
        let pony = Model("Pony").field("id", .auto()).field("pink", .integer().default(3)).field("weight", .float())
            .indexTogether("weight", "pink")
        let state = Fixtures.state("test_rnflit", pony)
        let newState = try forwards(operation, "test_rnflit", state)
        try createTables(state)
        XCTAssertTrue(try hasIndex("test_rnflit_pony", on: ["weight", "pink"]))
        try apply(operation, "test_rnflit", from: state, to: newState)
        XCTAssertTrue(try columnNames("test_rnflit_pony").contains("blue"))
        XCTAssertFalse(try columnNames("test_rnflit_pony").contains("pink"))
        // The index constraint has been ported over.
        XCTAssertTrue(try hasIndex("test_rnflit_pony", on: ["weight", "blue"]))
        // Reversal.
        try unapply(operation, "test_rnflit", from: newState, to: state)
        XCTAssertTrue(try hasIndex("test_rnflit_pony", on: ["weight", "pink"]))
    }

    func test_renameField_thenAddsANonNullableFieldToAModelWithACompositeKey() throws {
        // Django: test_rename_field_add_non_nullable_field_with_composite_pk
        let app = "test_rnfafnnwcpk"
        let release = Model("Release").field("version", .integer()).field("name", .char(20))
            .primaryKey("version", "name")
        let state = Fixtures.state(app, release)
        try createTables(state)
        // Rename field used by CompositePrimaryKey.
        let rename = RenameField(modelName: "Release", oldName: "name", newName: "renamed_field")
        let renamed = try forwards(rename, app, state)
        try apply(rename, app, from: state, to: renamed)
        XCTAssertTrue(try columnNames("\(app)_release").contains("renamed_field"))
        // Add non-nullable field. Table is rebuilt on SQLite.
        let add = AddField(modelName: "Release", name: "new_non_nullable_field", field: .char(20).default("x"))
        try apply(add, app, from: renamed, to: try forwards(add, app, renamed))
        XCTAssertTrue(try columnNames("\(app)_release").contains("new_non_nullable_field"))
        XCTAssertTrue(try schemaSnapshot().joined().contains("PRIMARY KEY (\"version\", \"renamed_field\")"))
    }

    func test_renameField_leavesAnExplicitColumnAlone() throws {
        // Django: test_rename_field_with_db_column
        let pony = Model("Pony").field("id", .auto()).field("field", .integer().column("db_field"))
            .field("fk_field", .foreignKey("Pony").column("db_fk_field"))
        let state = Fixtures.state("test_rfwdbc", pony)
        try createTables(state)
        for (old, new, column) in [("field", "renamed_field", "db_field"), ("fk_field", "renamed_fk_field", "db_fk_field")] {
            let rename = RenameField(modelName: "Pony", oldName: old, newName: new)
            let newState = try forwards(rename, "test_rfwdbc", state)
            try apply(rename, "test_rfwdbc", from: state, to: newState)
            XCTAssertTrue(try columnNames("test_rfwdbc_pony").contains(column))
            try unapply(rename, "test_rfwdbc", from: newState, to: state)
            XCTAssertTrue(try columnNames("test_rfwdbc_pony").contains(column))
        }
        XCTAssertEqual([], changes)
    }

    func test_renameField_canChangeOnlyTheCaseOfTheColumn() throws {
        // Django: test_rename_field_case
        let pony = Model("Pony").field("id", .auto()).field("field", .integer())
        let state = Fixtures.state("test_rfmx", pony)
        let rename = RenameField(modelName: "Pony", oldName: "field", newName: "FiElD")
        let newState = try forwards(rename, "test_rfmx", state)
        try createTables(state)
        try apply(rename, "test_rfmx", from: state, to: newState)
        XCTAssertTrue(try columnNames("test_rfmx_pony").contains("FiElD"))
        try unapply(rename, "test_rfmx", from: newState, to: state)
        XCTAssertTrue(try columnNames("test_rfmx_pony").contains("field"))
    }

    func test_renameField_ignoresASwappedOutModel() throws {
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        let routing = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])
        try apply(operation, "app", from: state, to: newState, routing: routing)
        try unapply(operation, "app", from: newState, to: state, routing: routing)
        XCTAssertEqual([], changes)
    }
}
