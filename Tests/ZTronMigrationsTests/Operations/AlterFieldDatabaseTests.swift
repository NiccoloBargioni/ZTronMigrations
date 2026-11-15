import XCTest
import SQLite
@testable import ZTronMigrations

// The database side of AlterField. See FieldOperationsDatabaseTests.swift for the list of the Django
// tests these files port.

private typealias Fixtures = FieldOperationFixtures

class AlterFieldDatabaseTests: FieldOperationTestCase {
    func test_alterField_changesNullabilityAndBack() throws {
        // Django: test_alter_field
        let operation = AlterField(modelName: "Pony", name: "pink", field: .integer().null())
        let state = Fixtures.state("test_alfl", Fixtures.pony())
        let newState = try forwards(operation, "test_alfl", state)
        try createTables(state)
        let before = try schemaShape()
        XCTAssertTrue(try isNotNull("test_alfl_pony", "pink"))
        try apply(operation, "test_alfl", from: state, to: newState)
        XCTAssertFalse(try isNotNull("test_alfl_pony", "pink"))
        try db.run("INSERT INTO test_alfl_pony (pink, weight) VALUES (NULL, 4.0)")
        // And test reversal: the rows without a value get the default of the field they return to.
        try unapply(operation, "test_alfl", from: newState, to: state)
        XCTAssertTrue(try isNotNull("test_alfl_pony", "pink"))
        XCTAssertEqual("3", try value("pink", of: "test_alfl_pony"))
        // As in Django the remake puts the altered column last, so only the order differs from before.
        XCTAssertEqual(before, try schemaShape())
        XCTAssertEqual("pink", try columnNames("test_alfl_pony").last)
    }

    func test_alterField_backfillsWithAOneOffDefaultAndDropsIt() throws {
        let operation = AlterField(modelName: "Pony", name: "green", field: .integer().default(7),
                                   preserveDefault: false)
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        XCTAssertEqual(.integer(), try newState.model("app", "pony").fields["green"])
        try createTables(state)
        try db.run("INSERT INTO app_pony (pink, weight) VALUES (3, 4.0)")
        try db.run("INSERT INTO app_pony (pink, weight, green) VALUES (3, 5.0, 1)")
        try apply(operation, "app", from: state, to: newState)
        XCTAssertEqual("7", try value("green", of: "app_pony", where: "weight = 4.0"))
        XCTAssertEqual("1", try value("green", of: "app_pony", where: "weight = 5.0"))
        XCTAssertTrue(try isNotNull("app_pony", "green"))
        // The default was only for the rows that existed.
        XCTAssertThrowsError(try db.run("INSERT INTO app_pony (pink, weight) VALUES (3, 6.0)"))
        // Reversal: the column takes NULL again, and the values stay.
        try unapply(operation, "app", from: newState, to: state)
        XCTAssertFalse(try isNotNull("app_pony", "green"))
        XCTAssertEqual("7", try value("green", of: "app_pony", where: "weight = 4.0"))
        try db.run("INSERT INTO app_pony (pink, weight) VALUES (3, 6.0)")
        XCTAssertEqual("NULL", try value("green", of: "app_pony", where: "weight = 6.0"))
    }

    func test_alterField_doesNothingWhenOnlyTheColumnNameIsSpelledOut() throws {
        // Django: test_alter_field_add_db_column_noop
        let state = Fixtures.state("test_afadbn", Fixtures.pony(), Fixtures.rider())
        try createTables(state)
        let weight = AlterField(modelName: "Pony", name: "weight", field: .float().column("weight"))
        var newState = try forwards(weight, "test_afadbn", state)
        XCTAssertNil(try state.model("test_afadbn", "pony").fields["weight"]?.dbColumn)
        XCTAssertEqual("weight", try newState.model("test_afadbn", "pony").fields["weight"]?.dbColumn)
        try apply(weight, "test_afadbn", from: state, to: newState)
        try unapply(weight, "test_afadbn", from: newState, to: state)
        XCTAssertEqual([], changes)
        XCTAssertTrue(try columnNames("test_afadbn_pony").contains("weight"))
        // A foreign key's column is named after the field here, where Django appends `_id`.
        let pony = AlterField(modelName: "Rider", name: "pony", field: .foreignKey("Pony").column("pony"))
        newState = try forwards(pony, "test_afadbn", state)
        XCTAssertEqual("pony", try newState.model("test_afadbn", "rider").fields["pony"]?.dbColumn)
        try apply(pony, "test_afadbn", from: state, to: newState)
        try unapply(pony, "test_afadbn", from: newState, to: state)
        XCTAssertEqual([], changes)
        XCTAssertTrue(try columnNames("test_afadbn_rider").contains("pony"))
    }

    func test_alterField_altersAPrimaryKey() throws {
        // Django: test_alter_field_pk
        let operation = AlterField(modelName: "Pony", name: "id", field: .integer().primaryKey())
        let state = Fixtures.state("test_alflpk", Fixtures.pony())
        let newState = try forwards(operation, "test_alflpk", state)
        XCTAssertEqual(.auto, try state.model("test_alflpk", "pony").fields["id"]?.kind)
        XCTAssertEqual(.integer, try newState.model("test_alflpk", "pony").fields["id"]?.kind)
        try createTables(state)
        let before = try schemaShape()
        try db.run("INSERT INTO test_alflpk_pony (pink, weight) VALUES (3, 4.0)")
        XCTAssertTrue(try tableSQL("test_alflpk_pony").contains("\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL"))
        try apply(operation, "test_alflpk", from: state, to: newState)
        XCTAssertTrue(try tableSQL("test_alflpk_pony").contains("\"id\" integer PRIMARY KEY NOT NULL"))
        XCTAssertFalse(try tableSQL("test_alflpk_pony").contains("AUTOINCREMENT"))
        // And test reversal
        try unapply(operation, "test_alflpk", from: newState, to: state)
        XCTAssertTrue(try tableSQL("test_alflpk_pony").contains("\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL"))
        XCTAssertEqual(before, try schemaShape())
        XCTAssertEqual("1", try value("id", of: "test_alflpk_pony"))
    }

    func test_alterField_refusesToChangeAGeneratedColumn() throws {
        // Django: test_invalid_generated_field_changes_stored, test_invalid_generated_field_changes_virtual
        let pink = Fixtures.pink
        for stored in [true, false] {
            let regular = Field.integer().default(1)
            let generated = Field.generated(pink + pink, as: .integer(), stored: stored)
            let other = Field.generated(pink + pink + pink, as: .integer(), stored: stored)
            let cases = [("test_igfc_1", regular, generated), ("test_igfc_2", generated, regular),
                         ("test_igfc_3", generated, other)]
            for (label, added, altered) in cases {
                let app = label + (stored ? "s" : "v")
                let state = Fixtures.state(app, Fixtures.pony())
                try createTables(state)
                let add = AddField(modelName: "Pony", name: "modified_pink", field: added)
                let alter = AlterField(modelName: "Pony", name: "modified_pink", field: altered)
                let withColumn = try forwards(add, app, state)
                try apply(add, app, from: state, to: withColumn)
                assertThrows(
                    "Modifying GeneratedFields is not supported - the field \(app).Pony.modified_pink must be " +
                        "removed and re-added with the new definition.",
                    try apply(alter, app, from: withColumn, to: try forwards(alter, app, withColumn))
                )
            }
        }
    }

    func test_alterField_refusesToChangeHowAGeneratedColumnIsKept() throws {
        // Django: test_invalid_generated_field_persistency_change
        let pink = Fixtures.pink
        let state = Fixtures.state("test_igfpc", Fixtures.pony())
        try createTables(state)
        let add = AddField(modelName: "Pony", name: "modified_pink", field: .generated(pink + 2, as: .integer(), stored: true))
        let alter = AlterField(modelName: "Pony", name: "modified_pink",
                               field: .generated(pink + 2, as: .integer(), stored: false))
        let withColumn = try forwards(add, "test_igfpc", state)
        try apply(add, "test_igfpc", from: state, to: withColumn)
        assertThrows(
            "Modifying GeneratedFields is not supported - the field test_igfpc.Pony.modified_pink must be removed " +
                "and re-added with the new definition.",
            try apply(alter, "test_igfpc", from: withColumn, to: try forwards(alter, "test_igfpc", withColumn))
        )
    }

    func test_alterField_changesTheOutputTypeOfAGeneratedColumn() throws {
        // Django: test_generated_field_changes_output_field
        let pink = Fixtures.pink
        let state = Fixtures.state("test_gfcof", Fixtures.pony())
        try createTables(state)
        let add = AddField(modelName: "Pony", name: "modified_pink",
                           field: .generated(pink + pink, as: .integer(), stored: true))
        let withColumn = try forwards(add, "test_gfcof", state)
        try apply(add, "test_gfcof", from: state, to: withColumn)
        XCTAssertEqual("integer", try declaredType("test_gfcof_pony", "modified_pink"))
        let alter = AlterField(modelName: "Pony", name: "modified_pink",
                               field: .generated(pink + pink, as: .decimal(), stored: true))
        try apply(alter, "test_gfcof", from: withColumn, to: try forwards(alter, "test_gfcof", withColumn))
        XCTAssertEqual("decimal", try declaredType("test_gfcof_pony", "modified_pink"))
    }

    func test_alterField_ignoresASwappedOutModel() throws {
        let operation = AlterField(modelName: "Pony", name: "pink", field: .integer().null())
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        let routing = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])
        try apply(operation, "app", from: state, to: newState, routing: routing)
        try unapply(operation, "app", from: newState, to: state, routing: routing)
        XCTAssertEqual([], changes)
    }

    func test_alterField_needsItsFieldInBothStates() throws {
        let operation = AlterField(modelName: "Pony", name: "height", field: .float())
        let state = Fixtures.state("app", Fixtures.pony())
        let withHeight = Fixtures.state("app", Fixtures.pony().field("height", .float()))
        try createTables(state)
        assertThrows("Pony has no field named 'height'", try apply(operation, "app", from: state, to: withHeight))
        assertThrows("Pony has no field named 'height'", try apply(operation, "app", from: withHeight, to: state))
    }

    func test_compositePrimaryKey_isAddedAndRemovedThroughItsMemberColumns() throws {
        // Django: test_composite_pk_operations
        let app = "test_d8d90af6"
        let table = "test_d8d90af6_pony"
        let state = Fixtures.state(app, Fixtures.pony())
        try createTables(state)
        let addComposite = AddField(modelName: "Pony", name: "pk", field: .compositePrimaryKey(["id", "pink"]))
        let noKey = AlterField(modelName: "Pony", name: "id", field: .integer())
        let removeComposite = RemoveField(modelName: "Pony", name: "pk")

        // 1. Add field (pk): the key has no column, and the table keeps the key it has.
        var current = try forwards(addComposite, app, state)
        try apply(addComposite, app, from: state, to: current)
        XCTAssertEqual([], changes)
        XCTAssertFalse(try columnNames(table).contains("pk"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)")
        XCTAssertEqual("3", try value("pink", of: table, where: "id = 1"))

        // 2. Alter field (id -> IntegerField()): the table now has the composite key.
        var next = try forwards(noKey, app, current)
        try apply(noKey, app, from: current, to: next)
        current = next
        XCTAssertTrue(try tableSQL(table).contains("PRIMARY KEY (\"id\", \"pink\")"))
        XCTAssertFalse(try tableSQL(table).contains("AUTOINCREMENT"))
        XCTAssertEqual("3", try value("pink", of: table, where: "id = 1"))
        try db.run("INSERT INTO \(table) (id, pink, weight) VALUES (2, 3, 2.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (id, pink, weight) VALUES (2, 3, 9.0)"))

        // 3. Remove field (pk): nothing happens to the table, as in Django.
        next = try forwards(removeComposite, app, current)
        resetTrace()
        try apply(removeComposite, app, from: current, to: next)
        XCTAssertEqual([], changes)
        XCTAssertEqual("2.0", try value("weight", of: table, where: "id = 2"))
        // And the reversal of each step touches the table as little as the step did.
        try unapply(removeComposite, app, from: next, to: current)
        XCTAssertEqual([], changes)
    }
}

class AlterFieldDefaultDatabaseTests: FieldOperationTestCase {
    func test_alterField_addsADatabaseDefault() throws {
        // Django: test_alter_field_add_database_default
        let app = "test_alfladd"
        let table = "test_alfladd_pony"
        let operation = AlterField(modelName: "Pony", name: "weight", field: .float().dbDefault(4.5))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        XCTAssertNil(try state.model(app, "pony").fields["weight"]?.dbDefault)
        XCTAssertEqual(.literal(4.5), try newState.model(app, "pony").fields["weight"]?.dbDefault)
        try createTables(state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink) VALUES (3)"))
        // Alter field.
        try apply(operation, app, from: state, to: newState)
        try db.run("INSERT INTO \(table) (pink) VALUES (3)")
        XCTAssertEqual("4.5", try value("weight", of: table))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink) VALUES (3)"))
        XCTAssertEqual("4.5", try value("weight", of: table))
    }

    func test_alterField_changesADefaultIntoADatabaseDefault() throws {
        // Django: test_alter_field_change_default_to_database_default
        let app = "test_alflcdtdd"
        let table = "test_alflcdtdd_pony"
        let operation = AlterField(modelName: "Pony", name: "pink", field: .integer().dbDefault(4))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        let oldPink = try XCTUnwrap(state.model(app, "pony").fields["pink"])
        XCTAssertEqual(.value(Int64(3)), oldPink.defaultValue)
        XCTAssertNil(oldPink.dbDefault)
        let newPink = try XCTUnwrap(newState.model(app, "pony").fields["pink"])
        XCTAssertEqual(.notProvided, newPink.defaultValue)
        XCTAssertEqual(.literal(Int64(4)), newPink.dbDefault)
        try createTables(state)
        // The default of the old field is for the model to apply: the column has none.
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (weight) VALUES (1.0)"))
        // Alter field.
        try apply(operation, app, from: state, to: newState)
        try db.run("INSERT INTO \(table) (weight) VALUES (1.0)")
        XCTAssertEqual("4", try value("pink", of: table))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (weight) VALUES (2.0)"))
        XCTAssertEqual("4", try value("pink", of: table))
    }

    func test_alterField_addsADatabaseDefaultThatIsAnExpression() throws {
        // Django: test_alter_field_add_database_default_func, with an expression every SQLite build has.
        let app = "test_alfladdf"
        let table = "test_alfladdf_pony"
        let expression = SQLite.Expression<Double>(literal: "1.5 + 2.5")
        let operation = AlterField(modelName: "Pony", name: "weight", field: .float().dbDefault(expression: expression))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        try createTables(state)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)")
        // Alter field.
        try apply(operation, app, from: state, to: newState)
        try db.run("INSERT INTO \(table) (pink) VALUES (4)")
        XCTAssertEqual("1.0", try value("weight", of: table, where: "pink = 3"))
        XCTAssertEqual("4.0", try value("weight", of: table, where: "pink = 4"))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink) VALUES (5)"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (5, 1.0)")
    }

    func test_alterField_changesANullableFieldIntoOneWithADatabaseDefault() throws {
        // Django: test_alter_field_change_nullable_to_database_default_not_null
        let app = "test_alflcntddnn"
        let table = "test_alflcntddnn_pony"
        let operation = AlterField(modelName: "Pony", name: "green", field: .integer().dbDefault(4))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        XCTAssertNil(try state.model(app, "pony").fields["green"]?.dbDefault)
        XCTAssertEqual(.literal(Int64(4)), try newState.model(app, "pony").fields["green"]?.dbDefault)
        try createTables(state)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)")
        XCTAssertEqual("NULL", try value("green", of: table))
        // Alter field.
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual("4", try value("green", of: table))
        XCTAssertTrue(try isNotNull(table, "green"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 2.0)")
        XCTAssertEqual("4", try value("green", of: table, where: "weight = 2.0"))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertFalse(try isNotNull(table, "green"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 3.0)")
        XCTAssertEqual("NULL", try value("green", of: table, where: "weight = 3.0"))
    }

    func test_alterField_changesANullableDecimalIntoOneWithADatabaseDefault() throws {
        // Django: test_alter_field_change_nullable_to_decimal_database_default_not_null
        let app = "test_alflcntdddn"
        let table = "test_alflcntdddn_pony"
        let add = AddField(modelName: "Pony", name: "height", field: .decimal().null())
        let alter = AlterField(modelName: "Pony", name: "height", field: .decimal().dbDefault(12.22))
        let state = Fixtures.state(app, Fixtures.pony())
        try createTables(state)
        XCTAssertFalse(try columnNames(table).contains("height"))
        // Add field.
        let withHeight = try applyAll([add], app, to: state)
        XCTAssertTrue(try columnNames(table).contains("height"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)")
        XCTAssertEqual("NULL", try value("height", of: table))
        // Alter field.
        try applyAll([alter], app, to: withHeight)
        XCTAssertEqual("12.22", try value("height", of: table))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 2.0)")
        XCTAssertEqual("12.22", try value("height", of: table, where: "weight = 2.0"))
    }

    func test_alterField_makesAFieldWithADatabaseDefaultNotNull() throws {
        // Django: test_alter_field_change_blank_nullable_database_default_to_not_null
        let app = "test_alflcbnddnn"
        let table = "test_alflcbnddnn_pony"
        let operation = AlterField(modelName: "Pony", name: "yellow", field: .char(20).blank().dbDefault("Yellow"))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        try createTables(state)
        let before = try schemaShape()
        XCTAssertFalse(try isNotNull(table, "yellow"))
        try db.run("INSERT INTO \(table) (pink, weight, yellow) VALUES (3, 1.0, NULL)")
        XCTAssertEqual("NULL", try value("yellow", of: table))
        // Alter field.
        try apply(operation, app, from: state, to: newState)
        XCTAssertTrue(try isNotNull(table, "yellow"))
        XCTAssertEqual("'Yellow'", try value("yellow", of: table))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 2.0)")
        XCTAssertEqual("'Yellow'", try value("yellow", of: table, where: "weight = 2.0"))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertFalse(try isNotNull(table, "yellow"))
        try db.run("INSERT INTO \(table) (pink, weight, yellow) VALUES (3, 3.0, NULL)")
        XCTAssertEqual("NULL", try value("yellow", of: table, where: "weight = 3.0"))
        XCTAssertEqual(before, try schemaShape())
    }
}

class AlterFieldRelationDatabaseTests: FieldOperationTestCase {
    func test_alterField_changesTheTypeOfTheColumnsThatReferToAPrimaryKey() throws {
        // Django: test_alter_field_pk_fk, without its many-to-many fields
        let app = "test_alflpkfk"
        let operation = AlterField(modelName: "Pony", name: "id", field: .float().primaryKey())
        let state = Fixtures.state(app, Fixtures.pony(), Fixtures.rider())
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(.auto, try state.model(app, "pony").fields["id"]?.kind)
        XCTAssertEqual(.float, try newState.model(app, "pony").fields["id"]?.kind)
        try createTables(state)
        let before = try schemaShape()
        let foreignKeys = try foreignKeys("test_alflpkfk_rider")
        XCTAssertEqual(["friend -> test_alflpkfk_rider.id", "pony -> test_alflpkfk_pony.id"], foreignKeys)
        XCTAssertEqual("integer", try declaredType("test_alflpkfk_pony", "id"))
        XCTAssertEqual("integer", try declaredType("test_alflpkfk_rider", "pony"))
        try db.run("INSERT INTO test_alflpkfk_pony (id, pink, weight) VALUES (7, 3, 1.0)")
        try db.run("INSERT INTO test_alflpkfk_rider (pony) VALUES (7)")
        // Test the database alteration
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual("real", try declaredType("test_alflpkfk_pony", "id"))
        XCTAssertEqual("real", try declaredType("test_alflpkfk_rider", "pony"))
        XCTAssertEqual(foreignKeys, try self.foreignKeys("test_alflpkfk_rider"))
        XCTAssertEqual("7.0", try value("pony", of: "test_alflpkfk_rider"))
        // And test reversal
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual("integer", try declaredType("test_alflpkfk_pony", "id"))
        XCTAssertEqual("integer", try declaredType("test_alflpkfk_rider", "pony"))
        XCTAssertEqual(foreignKeys, try self.foreignKeys("test_alflpkfk_rider"))
        XCTAssertEqual("7", try value("pony", of: "test_alflpkfk_rider"))
        XCTAssertEqual(before, try schemaShape())
    }

    func test_alterField_changesTheCollationOfTheColumnsThatReferToAPrimaryKey() throws {
        // Django: test_alter_field_pk_fk_db_collation, without its many-to-many field
        let app = "test_alflpkfkdbc"
        let pony = Model("Pony").field("id", .char(10).primaryKey())
        let rider = Model("Rider").field("pony", .foreignKey("Pony").onDelete(.cascade))
        let operation = AlterField(modelName: "Pony", name: "id", field: .char(10).primaryKey().collate("nocase"))
        let state = Fixtures.state(app, pony, rider)
        let newState = try forwards(operation, app, state)
        try createTables(state)
        let before = try schemaShape()
        XCTAssertFalse(try tableSQL("test_alflpkfkdbc_pony").contains("COLLATE"))
        XCTAssertFalse(try tableSQL("test_alflpkfkdbc_rider").contains("COLLATE"))
        // Database alteration.
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual("CREATE TABLE \"test_alflpkfkdbc_pony\" (\"id\" varchar(10) PRIMARY KEY NOT NULL COLLATE NOCASE)",
                       try tableSQL("test_alflpkfkdbc_pony"))
        XCTAssertTrue(try tableSQL("test_alflpkfkdbc_rider").hasSuffix("DEFERRABLE INITIALLY DEFERRED COLLATE NOCASE)"))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertFalse(try tableSQL("test_alflpkfkdbc_pony").contains("COLLATE"))
        XCTAssertFalse(try tableSQL("test_alflpkfkdbc_rider").contains("COLLATE"))
        XCTAssertEqual(before, try schemaShape())
    }

    func test_alterField_changesTheTypeOfTheColumnsThatReferToAUniqueField() throws {
        // Django: test_alter_field_reloads_state_on_fk_with_to_field_target_type_change
        let app = "test_alflrsfkwtflttc"
        let rider = Model("Rider").field("id", .auto()).field("code", .integer().unique())
        let pony = Model("Pony").field("id", .auto())
            .field("rider", .foreignKey("\(app).Rider", "code").onDelete(.cascade))
        let state = Fixtures.state(app, rider, pony)
        try createTables(state)
        XCTAssertEqual("integer", try declaredType("\(app)_pony", "rider"))
        try applyAll([AlterField(modelName: "Rider", name: "code", field: .char(100).unique())], app, to: state)
        XCTAssertEqual("varchar(100)", try declaredType("\(app)_rider", "code"))
        XCTAssertEqual("varchar(100)", try declaredType("\(app)_pony", "rider"))
        XCTAssertEqual(try isNotNull("\(app)_rider", "code"), try isNotNull("\(app)_pony", "rider"))
        XCTAssertEqual(["rider -> \(app)_rider.code"], try foreignKeys("\(app)_pony"))
    }

    func test_alterField_changesTheTypeOfTheColumnsThatReferToItThroughAnotherKey() throws {
        // Django: test_alter_field_reloads_state_on_transitive_attname_to_field_type_change
        let app = "test_alflrstatftc"
        let primary = Model("Primary").field("id", .auto()).field("code", .char(5).unique())
        let related = Model("Related").field("id", .auto())
            .field("primary", .oneToOne("\(app).Primary", "code").onDelete(.cascade))
        let dependent = Model("Dependent").field("id", .auto())
            .field("related", .foreignKey("\(app).Related", "primary").onDelete(.cascade))
        let state = Fixtures.state(app, primary, related, dependent)
        try createTables(state)
        func columnTypes() throws -> [String?] {
            [
                try declaredType("\(app)_primary", "code"),
                try declaredType("\(app)_related", "primary"),
                try declaredType("\(app)_dependent", "related")
            ]
        }
        XCTAssertEqual(["varchar(5)", "varchar(5)", "varchar(5)"], try columnTypes())
        XCTAssertEqual(["primary -> \(app)_primary.code"], try foreignKeys("\(app)_related"))
        XCTAssertEqual(["related -> \(app)_related.primary"], try foreignKeys("\(app)_dependent"))
        try applyAll([AlterField(modelName: "Primary", name: "code", field: .char(11).unique())], app, to: state)
        XCTAssertEqual(["varchar(11)", "varchar(11)", "varchar(11)"], try columnTypes())
        XCTAssertEqual(["primary -> \(app)_primary.code"], try foreignKeys("\(app)_related"))
        XCTAssertEqual(["related -> \(app)_related.primary"], try foreignKeys("\(app)_dependent"))
    }

    func test_alterField_altersAKeyAndThenAKeyThatRefersToIt() throws {
        // Django: test_alter_field_reloads_state_on_fk_target_changes
        let app = "alter_alter_field_reloads_state_on_fk_target_changes"
        let rider = Model("Rider").field("id", .char(100).primaryKey())
        let pony = Model("Pony").field("id", .char(100).primaryKey())
            .field("rider", .foreignKey("\(app).Rider").onDelete(.cascade))
        let ponyRider = Model("PonyRider").field("id", .auto())
            .field("pony", .foreignKey("\(app).Pony").onDelete(.cascade))
        let state = Fixtures.state(app, rider, pony, ponyRider)
        try createTables(state)
        try applyAll(
            [
                AlterField(modelName: "Rider", name: "id", field: .char(99).primaryKey()),
                AlterField(modelName: "Pony", name: "id", field: .char(99).primaryKey())
            ],
            app, to: state
        )
        for (table, column) in [("rider", "id"), ("pony", "rider"), ("pony", "id"), ("ponyrider", "pony")] {
            XCTAssertEqual("varchar(99)", try declaredType("\(app)_\(table)", column), "\(table).\(column)")
        }
        XCTAssertEqual(["rider -> \(app)_rider.id"], try foreignKeys("\(app)_pony"))
        XCTAssertEqual(["pony -> \(app)_pony.id"], try foreignKeys("\(app)_ponyrider"))
    }

    func test_alterField_altersAUniqueFieldAndThenOneThatRefersToIt() throws {
        // Django: test_alter_field_reloads_state_on_fk_with_to_field_target_changes
        let app = "alter_alter_field_reloads_state_on_fk_with_to_field_target_changes"
        let rider = Model("Rider").field("id", .char(100).primaryKey()).field("slug", .char(100).unique())
        let pony = Model("Pony").field("id", .char(100).primaryKey())
            .field("rider", .foreignKey("\(app).Rider", "slug").onDelete(.cascade))
            .field("slug", .char(100).unique())
        let ponyRider = Model("PonyRider").field("id", .auto())
            .field("pony", .foreignKey("\(app).Pony", "slug").onDelete(.cascade))
        let state = Fixtures.state(app, rider, pony, ponyRider)
        try createTables(state)
        try applyAll(
            [
                AlterField(modelName: "Rider", name: "slug", field: .char(99).unique()),
                AlterField(modelName: "Pony", name: "slug", field: .char(99).unique())
            ],
            app, to: state
        )
        for (table, column) in [("rider", "slug"), ("pony", "rider"), ("pony", "slug"), ("ponyrider", "pony")] {
            XCTAssertEqual("varchar(99)", try declaredType("\(app)_\(table)", column), "\(table).\(column)")
        }
        XCTAssertEqual(["rider -> \(app)_rider.slug"], try foreignKeys("\(app)_pony"))
        XCTAssertEqual(["pony -> \(app)_pony.slug"], try foreignKeys("\(app)_ponyrider"))
    }

    func test_alterField_altersAKeyAfterTheKeyItRefersToIsRenamed() throws {
        // Django: test_rename_field_reloads_state_on_fk_target_changes
        let app = "alter_rename_field_reloads_state_on_fk_target_changes"
        let rider = Model("Rider").field("id", .char(100).primaryKey())
        let pony = Model("Pony").field("id", .char(100).primaryKey())
            .field("rider", .foreignKey("\(app).Rider").onDelete(.cascade))
        let ponyRider = Model("PonyRider").field("id", .auto())
            .field("pony", .foreignKey("\(app).Pony").onDelete(.cascade))
        let state = Fixtures.state(app, rider, pony, ponyRider)
        try createTables(state)
        try applyAll(
            [
                RenameField(modelName: "Rider", oldName: "id", newName: "id2"),
                AlterField(modelName: "Pony", name: "id", field: .char(99).primaryKey())
            ],
            app, to: state
        )
        XCTAssertEqual(["id2"], try columnNames("\(app)_rider"))
        XCTAssertEqual("varchar(99)", try declaredType("\(app)_pony", "id"))
        XCTAssertEqual("varchar(99)", try declaredType("\(app)_ponyrider", "pony"))
        XCTAssertEqual(["rider -> \(app)_rider.id2"], try foreignKeys("\(app)_pony"))
        XCTAssertEqual(["pony -> \(app)_pony.id"], try foreignKeys("\(app)_ponyrider"))
    }

    func test_alterField_growsAnAutomaticKeyAndTheKeysThatReferToItFromAnotherApp() throws {
        // Django: test_autofield__bigautofield_foreignfield_growth,
        // test_smallfield_autofield_foreignfield_growth and test_smallfield_bigautofield_foreignfield_growth
        let cases: [(source: Field, target: Field, value: Int64)] = [
            (.auto(), .bigAuto(), 1 << 33),
            (.smallAuto(), .auto(), 1 << 22),
            (.smallAuto(), .bigAuto(), 1 << 33)
        ]
        for (index, (source, target, value)) in cases.enumerated() {
            let (blogApp, articleApp) = ("test_blog\(index)", "test_article\(index)")
            let (blogs, articles) = ("\(blogApp)_blog", "\(articleApp)_article")
            let blog = Model("Blog").with { $0.appLabel = blogApp }.field("id", source).field("name", .char(100))
            let article = Model("Article").with { $0.appLabel = articleApp }.field("id", source)
                .field("blog", .foreignKey("\(blogApp).Blog").onDelete(.cascade))
                .field("name", .char(100)).field("data", .text().default(""))
            var state = ProjectState(models: [blog, article])
            try createTables(state)
            XCTAssertEqual(source.relatedDatatype, try declaredType(articles, "blog"))
            // Django: create_initial_data
            try db.run("INSERT INTO \(blogs) (id, name) VALUES (1, 'web development done right')")
            try db.run("INSERT INTO \(articles) (blog, name, data) VALUES (1, 'Frameworks', '')")
            try db.run("INSERT INTO \(articles) (blog, name, data) VALUES (1, 'Programming Languages', '')")
            // Grow the key of the articles, then the key of the blogs they point at.
            state = try applyAll([AlterField(modelName: "Article", name: "id", field: target)], articleApp, to: state)
            XCTAssertEqual(target.kind, try state.model(articleApp, "article").fields["id"]?.kind)
            state = try applyAll([AlterField(modelName: "Blog", name: "id", field: target)], blogApp, to: state)
            XCTAssertEqual(target.kind, try state.model(blogApp, "blog").fields["id"]?.kind)
            // As in Django, every automatic key is an `integer` column on SQLite, so the type of the
            // key did not change and the tables that refer to it are not remade: their columns keep
            // the type they were created with, which holds the larger values all the same.
            XCTAssertEqual("integer", try declaredType(blogs, "id"))
            XCTAssertEqual(source.relatedDatatype, try declaredType(articles, "blog"))
            XCTAssertEqual(["blog -> \(blogs).id"], try foreignKeys(articles))
            // Django: create_big_data
            try db.run("INSERT INTO \(blogs) (id, name) VALUES (\(value), 'Frameworks')")
            try db.run("INSERT INTO \(articles) (blog, name, data) VALUES (\(value), 'Django', '')")
            try db.run("INSERT INTO \(articles) (id, blog, name, data) VALUES (\(value), \(value), 'Django2', '')")
            let keys = try db.prepare("SELECT id, blog FROM \(quoteName(articles)) ORDER BY id").map { row in
                row.map { quoteValue($0) ?? "?" }.joined(separator: " -> ")
            }
            XCTAssertEqual(["1 -> 1", "2 -> 1", "3 -> \(value)", "\(value) -> \(value)"], keys)
        }
    }

    func test_alterField_changesAPrimaryKeyFromTextToInteger() throws {
        // Django: test_alter_field_pk_fk_char_to_int
        let app = "alter_field_pk_fk_char_to_int"
        let parent = Model("Parent").field("id", .char(255).primaryKey())
        let child = Model("Child").field("id", .bigAuto())
            .field("parent", .foreignKey("\(app).Parent").onDelete(.cascade))
        let state = Fixtures.state(app, parent, child)
        try createTables(state)
        XCTAssertEqual("varchar(255)", try declaredType("\(app)_parent", "id"))
        XCTAssertEqual("varchar(255)", try declaredType("\(app)_child", "parent"))
        try applyAll(
            [
                AlterField(modelName: "parent", name: "id", field: .bigInteger().primaryKey()),
                AlterField(modelName: "child", name: "parent",
                           field: .foreignKey("\(app).Parent").onDelete(.cascade))
            ],
            app, to: state
        )
        XCTAssertEqual("bigint", try declaredType("\(app)_parent", "id"))
        XCTAssertEqual("bigint", try declaredType("\(app)_child", "parent"))
        XCTAssertEqual(["parent -> \(app)_parent.id"], try foreignKeys("\(app)_child"))
    }

    func test_alterField_turnsAUUIDIntoThePrimaryKeyAfterTheOldKeyIsRemoved() throws {
        // Django: test_alter_id_pk_to_uuid_pk
        let app = "test_alidpktuuidpk"
        let table = "test_alidpktuuidpk_pony"
        let state = Fixtures.state(app, Fixtures.pony())
        try createTables(state)
        // Add UUID field.
        var current = try applyAll([AddField(modelName: "Pony", name: "uuid", field: .uuid())], app, to: state)
        // Remove ID.
        current = try applyAll([RemoveField(modelName: "Pony", name: "id")], app, to: current)
        XCTAssertFalse(try columnNames(table).contains("id"))
        // Rename to ID.
        current = try applyAll([RenameField(modelName: "Pony", oldName: "uuid", newName: "id")], app, to: current)
        XCTAssertFalse(try columnNames(table).contains("uuid"))
        XCTAssertTrue(try columnNames(table).contains("id"))
        // Change to a primary key.
        try applyAll([AlterField(modelName: "Pony", name: "id", field: .uuid().primaryKey())], app, to: current)
        XCTAssertEqual(["char(32)"], try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))")
            .filter { $0[5] as? Int64 == 1 }.map { ($0[2] as? String ?? "").lowercased() })
        XCTAssertEqual(["id"], try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))")
            .filter { $0[5] as? Int64 == 1 }.compactMap { $0[1] as? String })
    }

    func test_alterField_keepsTheIndexesOfTheTable() throws {
        // Django: test_alter_field_with_index, test_alter_field_with_func_index and
        // test_alter_field_with_func_unique_constraint: indexes survive the remake of the table.
        let app = "test_alflin"
        let table = "test_alflin_pony"
        let columns: [Expressible] = [Fixtures.pink, Fixtures.weight]
        let pony = Fixtures.pony()
            .index(Index("pony_pink_idx", on: "pink"))
            .index(Index("pony_abs_idx", expressions: Fixtures.pink.absoluteValue))
            .constraint(.unique("pony_uq", expressions: columns))
        let operation = AlterField(modelName: "Pony", name: "pink", field: .integer().null())
        let state = Fixtures.state(app, pony)
        let newState = try forwards(operation, app, state)
        try createTables(state)
        let before = try schemaShape()
        XCTAssertEqual(["pony_abs_idx", "pony_pink_idx", "pony_uq"], try indexNames(table))
        XCTAssertTrue(try isNotNull(table, "pink"))
        // Test the database alteration
        try apply(operation, app, from: state, to: newState)
        XCTAssertFalse(try isNotNull(table, "pink"))
        // Index hasn't been dropped
        XCTAssertEqual(["pony_abs_idx", "pony_pink_idx", "pony_uq"], try indexNames(table))
        XCTAssertTrue(try hasIndex(table, on: ["pink"]))
        // And test reversal
        try unapply(operation, app, from: newState, to: state)
        // Ensure the index is still there
        XCTAssertEqual(before, try schemaShape())
    }

    func test_alterField_altersAForeignKeyInTheSessionThatCreatedItsTable() throws {
        // Django: test_alter_fk, "Creating and then altering an FK works correctly and deals with the
        // pending SQL (#23091)". Django's alteration no longer reaches the database; this one makes
        // the key nullable, so the table is remade while the index of the key is still pending.
        let app = "test_alfk"
        let rider = Model("Rider").field("id", .auto()).field("pony", .foreignKey("Pony").onDelete(.cascade))
        let operation = AlterField(modelName: "Rider", name: "pony",
                                   field: .foreignKey("Pony").onDelete(.cascade).null())
        try createTables(Fixtures.state(app, Fixtures.pony()))
        let createState = Fixtures.state(app, Fixtures.pony(), rider)
        let alterState = try forwards(operation, app, createState)
        try db.schemaEditor { editor in
            try editor.createModel(try createState.model(app, "rider"), in: createState)
            try operation.databaseForwards(app, editor, from: createState, to: alterState)
        }
        XCTAssertFalse(try isNotNull("test_alfk_rider", "pony"))
        XCTAssertTrue(try hasIndex("test_alfk_rider", on: ["pony"]))
        XCTAssertEqual(["pony -> test_alfk_pony.id"], try foreignKeys("test_alfk_rider"))
    }

    func test_alterField_turnsAForeignKeyIntoAPlainField() throws {
        // Django: test_alter_fk_non_fk, "Altering an FK to a non-FK works (#23244)". The column keeps
        // its name: a foreign key's column is named after the field here, where Django appends `_id`.
        let app = "test_afknfk"
        let operation = AlterField(modelName: "Rider", name: "pony", field: .float())
        let state = Fixtures.state(app, Fixtures.pony(), Fixtures.rider())
        let newState = try forwards(operation, app, state)
        try createTables(state)
        let before = try schemaShape()
        XCTAssertEqual(["friend -> test_afknfk_rider.id", "pony -> test_afknfk_pony.id"],
                       try foreignKeys("test_afknfk_rider"))
        XCTAssertTrue(try hasIndex("test_afknfk_rider", on: ["pony"]))
        // Test the database alteration
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual("real", try declaredType("test_afknfk_rider", "pony"))
        XCTAssertEqual(["friend -> test_afknfk_rider.id"], try foreignKeys("test_afknfk_rider"))
        XCTAssertFalse(try hasIndex("test_afknfk_rider", on: ["pony"]))
        // And test reversal
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual(before, try schemaShape())
    }

    func test_alterField_refusesANewExpressionAfterAFieldOfTheOldOneIsRenamed() throws {
        // Django: test_invalid_generated_field_changes_on_rename_stored, ..._virtual
        for stored in [true, false] {
            let app = stored ? "test_igfcors" : "test_igfcorv"
            let pink = Fixtures.pink
            let add = AddField(modelName: "Pony", name: "modified_pink",
                               field: .generated(pink + pink, as: .integer(), stored: stored))
            let state = Fixtures.state(app, Fixtures.pony())
            try createTables(state)
            // Add generated column.
            let withColumn = try applyAll([add], app, to: state)
            // Rename field used in the generated field.
            let operations: [any MigrationOperation] = [
                RenameField(modelName: "Pony", oldName: "pink", newName: "renamed_pink"),
                AlterField(modelName: "Pony", name: "modified_pink",
                           field: .generated(SQLite.Expression<Int>("renamed_pink"), as: .integer(), stored: stored))
            ]
            assertThrows(
                "Modifying GeneratedFields is not supported - the field \(app).Pony.modified_pink must be " +
                    "removed and re-added with the new definition.",
                try applyAll(operations, app, to: withColumn)
            )
            // The session is atomic, so the rename that came first is undone as well.
            XCTAssertTrue(try columnNames("\(app)_pony").contains("pink"))
        }
    }
}
