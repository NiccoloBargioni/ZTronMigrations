import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the database side of the field
// operations. This file holds AddField and RemoveField; AlterFieldDatabaseTests.swift and
// RenameFieldDatabaseTests.swift hold the other two.
//
//   test_add_field, test_add_charfield, test_add_binaryfield, test_column_name_quoting,
//   test_add_field_preserve_default, test_add_field_database_default,
//   test_add_field_database_default_special_char_escaping, test_add_field_database_default_function,
//   test_add_field_both_defaults, test_remove_field, test_remove_fk, test_alter_field,
//   test_alter_field_add_database_default, test_alter_field_change_default_to_database_default,
//   test_alter_field_add_database_default_func,
//   test_alter_field_change_nullable_to_database_default_not_null,
//   test_alter_field_change_nullable_to_decimal_database_default_not_null,
//   test_alter_field_change_blank_nullable_database_default_to_not_null,
//   test_alter_field_add_db_column_noop, test_alter_field_pk, test_alter_field_pk_fk,
//   test_alter_field_pk_fk_db_collation, test_alter_id_pk_to_uuid_pk,
//   test_alter_field_reloads_state_on_fk_with_to_field_target_type_change,
//   test_alter_field_reloads_state_on_transitive_attname_to_field_type_change,
//   test_alter_field_reloads_state_on_fk_target_changes,
//   test_alter_field_reloads_state_on_fk_with_to_field_target_changes,
//   test_rename_field_reloads_state_on_fk_target_changes,
//   test_alter_field_pk_fk_char_to_int, test_rename_field, test_rename_field_unique_together,
//   test_rename_field_index_together, test_rename_field_add_non_nullable_field_with_composite_pk,
//   test_rename_field_with_db_column, test_rename_field_case, test_alter_field_with_func_index,
//   test_alter_field_with_index, test_alter_field_with_func_unique_constraint, test_alter_fk,
//   test_alter_fk_non_fk, test_invalid_generated_field_changes_stored and _virtual,
//   test_invalid_generated_field_changes_on_rename_stored and _virtual,
//   test_invalid_generated_field_persistency_change, test_generated_field_changes_output_field,
//   test_add_generated_field_stored and _virtual, test_remove_generated_field_stored and _virtual,
//   test_add_field_after_generated_field, test_composite_pk_operations,
//   test_autofield__bigautofield_foreignfield_growth, test_smallfield_autofield_foreignfield_growth,
//   test_smallfield_bigautofield_foreignfield_growth and
//   SwappableOperationTests.test_add_field_ignore_swapped
//
// Where Django sets its models up with `CreateModel`, these tests create the tables through the
// schema editor, and where it reads rows through the ORM they use SQL.
//
// Not ported, by reason:
//   ORM      test_add_textfield (the same path as test_add_charfield here); every test of a
//            many-to-many field; test_alter_field_python_level_on_delete_noop (no Python-level
//            `on_delete`); test_alter_field_foreignobject_noop (no `ForeignObject`);
//            test_alter_field_pk_mti_fk and test_alter_field_pk_mti_and_fk_to_base (no multi-table
//            inheritance); the many-to-many halves of test_alter_field_pk_fk and
//            test_alter_field_pk_fk_db_collation
//            test_alter_field_reloads_state_fk_with_to_field_related_name_target_type_change (the
//            path of the test without `related_name`, which is ported)

private typealias Fixtures = FieldOperationFixtures

class AddFieldDatabaseTests: FieldOperationTestCase {
    func test_addField_addsTheColumnAndRemovesItAgain() throws {
        // Django: test_add_field
        let operation = AddField(modelName: "Pony", name: "height", field: .float().null().default(5.0))
        let state = Fixtures.state("test_adfl", Fixtures.pony())
        let newState = try forwards(operation, "test_adfl", state)
        try createTables(state)
        let before = try schemaSnapshot()
        try db.run("INSERT INTO test_adfl_pony (pink, weight) VALUES (3, 4.0)")
        XCTAssertFalse(try columnNames("test_adfl_pony").contains("height"))
        try apply(operation, "test_adfl", from: state, to: newState)
        XCTAssertTrue(try columnNames("test_adfl_pony").contains("height"))
        XCTAssertEqual("5.0", try value("height", of: "test_adfl_pony"))
        // And test reversal
        try unapply(operation, "test_adfl", from: newState, to: state)
        XCTAssertFalse(try columnNames("test_adfl_pony").contains("height"))
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertEqual("4.0", try value("weight", of: "test_adfl_pony"))
    }

    func test_addField_addsANullableColumnInPlace() throws {
        let operation = AddField(modelName: "Pony", name: "height", field: Field(Double.self).null())
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        try apply(operation, "app", from: state, to: newState)
        XCTAssertEqual(["ALTER TABLE \"app_pony\" ADD COLUMN \"height\" REAL"], changes)
        resetTrace()
        try unapply(operation, "app", from: newState, to: state)
        XCTAssertEqual(["ALTER TABLE \"app_pony\" DROP COLUMN \"height\""], changes)
    }

    func test_addField_backfillsWithAOneOffDefaultAndDropsIt() throws {
        // Django: test_add_field_preserve_default
        let operation = AddField(modelName: "Pony", name: "height", field: .float().default(4.0),
                                 preserveDefault: false)
        let state = Fixtures.state("test_adflpd", Fixtures.pony())
        let newState = try forwards(operation, "test_adflpd", state)
        try createTables(state)
        try db.run("INSERT INTO test_adflpd_pony (pink, weight) VALUES (3, 4.0)")
        try apply(operation, "test_adflpd", from: state, to: newState)
        XCTAssertEqual("4.0", try value("height", of: "test_adflpd_pony"))
        XCTAssertTrue(try isNotNull("test_adflpd_pony", "height"))
        // The default was only for the rows that existed.
        XCTAssertThrowsError(try db.run("INSERT INTO test_adflpd_pony (pink, weight) VALUES (3, 5.0)"))
    }

    func test_addField_quotesTextDefaults() throws {
        // Django: test_add_charfield
        let state = Fixtures.state("test_adchfl", Fixtures.pony())
        try createTables(state)
        try db.run("INSERT INTO test_adchfl_pony (pink, weight) VALUES (3, 42.0)")
        var current = state
        let defaults = [("text", "some text"), ("empty", ""), ("digits", "42"), ("quotes", "\"'\"")]
        for (name, value) in defaults {
            let operation = AddField(modelName: "Pony", name: name, field: .char(10).default(value))
            let next = try forwards(operation, "test_adchfl", current)
            try apply(operation, "test_adchfl", from: current, to: next)
            current = next
        }
        for (name, expected) in defaults {
            XCTAssertEqual(quoteValue(expected), try value(name, of: "test_adchfl_pony"))
        }
    }

    func test_addField_quotesBlobDefaults() throws {
        // Django: test_add_binaryfield
        let state = Fixtures.state("test_adbinfl", Fixtures.pony())
        try createTables(state)
        try db.run("INSERT INTO test_adbinfl_pony (pink, weight) VALUES (3, 42.0)")
        var current = state
        let defaults = [("blob", "some text"), ("empty", ""), ("digits", "42"), ("quotes", "\"'\"")]
        for (name, text) in defaults {
            let operation = AddField(modelName: "Pony", name: name,
                                     field: .binary().default(Blob(bytes: Array(text.utf8))))
            let next = try forwards(operation, "test_adbinfl", current)
            try apply(operation, "test_adbinfl", from: current, to: next)
            current = next
        }
        for (name, text) in defaults {
            XCTAssertEqual(quoteValue(Blob(bytes: Array(text.utf8))), try value(name, of: "test_adbinfl_pony"))
        }
    }

    func test_addField_quotesAColumnNamedLikeAKeyword() throws {
        // Django: test_column_name_quoting
        let operation = AddField(modelName: "Pony", name: "order", field: .integer().default(0))
        let state = Fixtures.state("test_regr22168", Fixtures.pony())
        try createTables(state)
        try apply(operation, "test_regr22168", from: state, to: try forwards(operation, "test_regr22168", state))
        XCTAssertTrue(try columnNames("test_regr22168_pony").contains("order"))
    }

    func test_addField_setsADatabaseDefault() throws {
        // Django: test_add_field_database_default
        let operation = AddField(modelName: "Pony", name: "height", field: .float().null().dbDefault(4.0))
        let state = Fixtures.state("test_adfldd", Fixtures.pony())
        let newState = try forwards(operation, "test_adfldd", state)
        XCTAssertEqual(.notProvided, try newState.model("test_adfldd", "pony").fields["height"]?.defaultValue)
        try createTables(state)
        try db.run("INSERT INTO test_adfldd_pony (pink, weight) VALUES (3, 4.0)")
        try apply(operation, "test_adfldd", from: state, to: newState)
        XCTAssertEqual("4.0", try value("height", of: "test_adfldd_pony", where: "weight = 4.0"))
        try db.run("INSERT INTO test_adfldd_pony (pink, weight) VALUES (3, 5.0)")
        XCTAssertEqual("4.0", try value("height", of: "test_adfldd_pony", where: "weight = 5.0"))
        // Reversal.
        try unapply(operation, "test_adfldd", from: newState, to: state)
        XCTAssertFalse(try columnNames("test_adfldd_pony").contains("height"))
    }

    func test_addField_escapesSpecialCharactersInADatabaseDefault() throws {
        // Django: test_add_field_database_default_special_char_escaping
        let state = Fixtures.state("test_adflddsce", Fixtures.pony())
        try createTables(state)
        try db.run("INSERT INTO test_adflddsce_pony (pink, weight) VALUES (3, 4.0)")
        for special in ["%", "'", "\""] {
            let operation = AddField(modelName: "Pony", name: "special_char", field: .char(1).dbDefault(special))
            let newState = try forwards(operation, "test_adflddsce", state)
            try apply(operation, "test_adflddsce", from: state, to: newState)
            try db.run("INSERT INTO test_adflddsce_pony (pink, weight) VALUES (3, 5.0)")
            XCTAssertEqual(quoteValue(special), try value("special_char", of: "test_adflddsce_pony", where: "weight = 5.0"))
            XCTAssertEqual(quoteValue(special), try value("special_char", of: "test_adflddsce_pony", where: "weight = 4.0"))
            try unapply(operation, "test_adflddsce", from: newState, to: state)
            try db.run("DELETE FROM test_adflddsce_pony WHERE weight = 5.0")
        }
    }

    func test_addField_setsADatabaseDefaultThatIsAnExpression() throws {
        // Django: test_add_field_database_default_function, with an expression every SQLite build has.
        let expression = SQLite.Expression<Double>(literal: "1.5 + 2.5")
        let operation = AddField(modelName: "Pony", name: "height", field: .float().dbDefault(expression: expression))
        let state = Fixtures.state("test_adflddf", Fixtures.pony())
        let newState = try forwards(operation, "test_adflddf", state)
        try createTables(state)
        try db.run("INSERT INTO test_adflddf_pony (pink, weight) VALUES (3, 4.0)")
        try apply(operation, "test_adflddf", from: state, to: newState)
        XCTAssertEqual("4.0", try value("height", of: "test_adflddf_pony", where: "weight = 4.0"))
        try db.run("INSERT INTO test_adflddf_pony (pink, weight) VALUES (3, 5.0)")
        XCTAssertEqual("4.0", try value("height", of: "test_adflddf_pony", where: "weight = 5.0"))
    }

    func test_addField_prefersTheDatabaseDefaultForExistingRows() throws {
        // Django: test_add_field_both_defaults
        let operation = AddField(modelName: "Pony", name: "height", field: .float().default(3.0).dbDefault(4.0))
        let state = Fixtures.state("test_adflbddd", Fixtures.pony())
        let newState = try forwards(operation, "test_adflbddd", state)
        let field = try newState.model("test_adflbddd", "pony").fields["height"]
        XCTAssertEqual(.value(3.0), field?.defaultValue)
        XCTAssertEqual(.literal(4.0), field?.dbDefault)
        try createTables(state)
        try db.run("INSERT INTO test_adflbddd_pony (pink, weight) VALUES (3, 4.0)")
        try apply(operation, "test_adflbddd", from: state, to: newState)
        try db.run("INSERT INTO test_adflbddd_pony (pink, weight) VALUES (3, 10.0)")
        XCTAssertEqual("4.0", try value("height", of: "test_adflbddd_pony", where: "weight = 4.0"))
        XCTAssertEqual("4.0", try value("height", of: "test_adflbddd_pony", where: "weight = 10.0"))
        // Reversal.
        try unapply(operation, "test_adflbddd", from: newState, to: state)
        XCTAssertFalse(try columnNames("test_adflbddd_pony").contains("height"))
    }

    func test_addField_addsAForeignKey() throws {
        // The key refers to a model of the state the operation leads to.
        let operation = AddField(modelName: "Rider", name: "stable", field: .foreignKey("Stable").null())
        let state = Fixtures.state("app", Fixtures.pony(), Fixtures.rider(), Fixtures.stable())
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        let before = try schemaSnapshot()
        try apply(operation, "app", from: state, to: newState)
        XCTAssertEqual(["friend -> app_rider.id", "pony -> app_pony.id", "stable -> app_stable.id"],
                       try foreignKeys("app_rider"))
        XCTAssertTrue(try hasIndex("app_rider", on: ["stable"]))
        // Reversal.
        try unapply(operation, "app", from: newState, to: state)
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addField_ignoresASwappedOutModel() throws {
        // Django: SwappableOperationTests.test_add_field_ignore_swapped
        let operation = AddField(modelName: "Pony", name: "height", field: .float().null().default(5.0))
        let state = Fixtures.state("test_adfligsw", Fixtures.pony())
        let newState = try forwards(operation, "test_adfligsw", state)
        let routing = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])
        XCTAssertEqual([], try tableNames())
        try apply(operation, "test_adfligsw", from: state, to: newState, routing: routing)
        XCTAssertEqual([], try tableNames())
        try unapply(operation, "test_adfligsw", from: newState, to: state, routing: routing)
        XCTAssertEqual([], try tableNames())
        XCTAssertEqual([], changes)
    }

    func test_addField_needsItsModelInBothStates() throws {
        let operation = AddField(modelName: "Pony", name: "height", field: .float().null())
        let state = Fixtures.state("app", Fixtures.pony())
        assertThrows("No installed app with label 'app' has a model named 'Pony'.",
                     try apply(operation, "app", from: state, to: ProjectState()))
        assertThrows("No installed app with label 'app' has a model named 'Pony'.",
                     try unapply(operation, "app", from: ProjectState(), to: state))
        // The field has to be in the state the operation leads to.
        assertThrows("Pony has no field named 'height'", try apply(operation, "app", from: state, to: state))
    }

    func test_addField_addsAStoredOrVirtualGeneratedColumn() throws {
        // Django: test_add_generated_field_stored, test_add_generated_field_virtual
        for stored in [true, false] {
            let app = stored ? "test_agfs" : "test_agfv"
            let pink = Fixtures.pink
            let operation = AddField(modelName: "Pony", name: "modified_pink",
                                     field: .generated(pink + pink, as: .integer(), stored: stored))
            let state = Fixtures.state(app, Fixtures.pony())
            let newState = try forwards(operation, app, state)
            XCTAssertEqual(6, try newState.model(app, "pony").fields.count)
            try createTables(state)
            try apply(operation, app, from: state, to: newState)
            XCTAssertTrue(try columnNames("\(app)_pony").contains("modified_pink"))
            try db.run("INSERT INTO \(app)_pony (pink, weight) VALUES (5, 3.23)")
            XCTAssertEqual("10", try value("modified_pink", of: "\(app)_pony"))
            // Reversal.
            try unapply(operation, app, from: newState, to: state)
            XCTAssertFalse(try columnNames("\(app)_pony").contains("modified_pink"))
        }
    }

    func test_addField_keepsAGeneratedColumnWhenAnotherFieldIsAdded() throws {
        // Django: test_add_field_after_generated_field
        let generated = AddField(modelName: "Pony", name: "generated",
                                 field: .generated(SQLite.Expression<Int>(value: 1), as: .integer(), stored: true))
        let plain = AddField(modelName: "Pony", name: "static", field: .integer().default(2))
        let state = Fixtures.state("test_adfagf", Fixtures.pony())
        let withGenerated = try forwards(generated, "test_adfagf", state)
        try createTables(state)
        try apply(generated, "test_adfagf", from: state, to: withGenerated)
        try db.run("INSERT INTO test_adfagf_pony (pink, weight) VALUES (3, 20.0)")
        XCTAssertEqual("1", try value("generated", of: "test_adfagf_pony"))
        let withBoth = try forwards(plain, "test_adfagf", withGenerated)
        try apply(plain, "test_adfagf", from: withGenerated, to: withBoth)
        XCTAssertEqual("1", try value("generated", of: "test_adfagf_pony"))
        XCTAssertEqual("2", try value("static", of: "test_adfagf_pony"))
    }
}

class RemoveFieldDatabaseTests: FieldOperationTestCase {
    func test_removeField_dropsTheColumnAndRestoresIt() throws {
        // Django: test_remove_field
        let operation = RemoveField(modelName: "Pony", name: "pink")
        let state = Fixtures.state("test_rmfl", Fixtures.pony())
        let newState = try forwards(operation, "test_rmfl", state)
        try createTables(state)
        let before = try schemaShape()
        try db.run("INSERT INTO test_rmfl_pony (pink, weight) VALUES (9, 4.0)")
        try apply(operation, "test_rmfl", from: state, to: newState)
        XCTAssertFalse(changes.isEmpty)
        XCTAssertFalse(changes.contains { $0.contains("CASCADE") })
        XCTAssertFalse(try columnNames("test_rmfl_pony").contains("pink"))
        // And test reversal: the column comes back with the field's default for existing rows.
        try unapply(operation, "test_rmfl", from: newState, to: state)
        XCTAssertTrue(try columnNames("test_rmfl_pony").contains("pink"))
        XCTAssertEqual("3", try value("pink", of: "test_rmfl_pony"))
        XCTAssertEqual("4.0", try value("weight", of: "test_rmfl_pony"))
        // As in Django the remake appends the restored column, so only the order differs from before.
        XCTAssertEqual(before, try schemaShape())
        XCTAssertEqual("pink", try columnNames("test_rmfl_pony").last)
    }

    func test_removeField_dropsAForeignKey() throws {
        // Django: test_remove_fk
        let operation = RemoveField(modelName: "Rider", name: "pony")
        let state = Fixtures.state("test_rfk", Fixtures.pony(), Fixtures.rider())
        let newState = try forwards(operation, "test_rfk", state)
        try createTables(state)
        XCTAssertTrue(try columnNames("test_rfk_rider").contains("pony"))
        try apply(operation, "test_rfk", from: state, to: newState)
        XCTAssertFalse(try columnNames("test_rfk_rider").contains("pony"))
        try unapply(operation, "test_rfk", from: newState, to: state)
        XCTAssertTrue(try columnNames("test_rfk_rider").contains("pony"))
    }

    func test_removeField_dropsAGeneratedColumn() throws {
        // Django: test_remove_generated_field_stored, test_remove_generated_field_virtual
        for stored in [true, false] {
            let app = stored ? "test_rgfs" : "test_rgfv"
            let pink = Fixtures.pink
            let add = AddField(modelName: "Pony", name: "modified_pink",
                               field: .generated(pink + pink, as: .integer(), stored: stored))
            let state = Fixtures.state(app, Fixtures.pony())
            let withColumn = try forwards(add, app, state)
            try createTables(state)
            try apply(add, app, from: state, to: withColumn)
            let remove = RemoveField(modelName: "Pony", name: "modified_pink")
            try apply(remove, app, from: withColumn, to: try forwards(remove, app, withColumn))
            XCTAssertFalse(try columnNames("\(app)_pony").contains("modified_pink"))
        }
    }

    func test_removeField_ignoresASwappedOutModel() throws {
        let operation = RemoveField(modelName: "Pony", name: "pink")
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        let routing = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])
        try apply(operation, "app", from: state, to: newState, routing: routing)
        try unapply(operation, "app", from: newState, to: state, routing: routing)
        XCTAssertEqual([], changes)
    }
}
