import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ports the field tests of django/tests/migrations/test_autodetector.py (AutodetectorTests), under
// the names in the comments. A generated column's expression is SQL here; where Django's expression
// names a foreign key column `publisher_id`, the SQL names it `publisher` (design V9).

class MigrationAutodetectorFieldTests: AutodetectorTestCase {
    private func lowerFullName(_ expression: String, _ length: Int?) -> Field {
        .generated(sql(expression), as: .char(length), stored: true)
    }

    // test_add_field
    /// Tests autodetection of new fields.
    func test_addedField_becomesAnAddField() throws {
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField"])
        let operation: AddField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
    }

    // test_add_not_null_field_with_db_default
    func test_addedField_withADatabaseDefaultAsksNothing() throws {
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorNameDbDefault], questioner)
        XCTAssertEqual(questioner.count("askNotNullAddition"), 0)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField"])
        let operation: AddField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertTrue(operation.preserveDefault)
        XCTAssertEqual(operation.field.dbDefault, .literal("Ada Lovelace"))
    }

    // test_add_field_before_generated_field
    func test_addedField_precedesTheGeneratedFieldThatUsesIt() throws {
        let initialState = autodetectorModel("testapp", "Author", ["name": .char(20)])
        let updatedState = autodetectorModel("testapp", "Author", [
            "name": .char(20), "surname": .char(20),
            "lower_full_name": lowerFullName("lower(\"name\") || lower(\"surname\")", 30)
        ])
        let changes = try getChanges([initialState], [updatedState])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "AddField"])
        let operation: AddField = try operation(changes, "testapp", 0, 1)
        XCTAssertEqual(operation.field.generated?.expression, sql("lower(\"name\") || lower(\"surname\")"))
    }

    // test_add_fk_before_generated_field
    func test_addedForeignKey_precedesTheGeneratedFieldThatUsesIt() throws {
        let initialState = autodetectorModel("testapp", "Author", ["name": .char(20)])
        let updatedState = [
            autodetectorModel("testapp", "Publisher", ["name": .char(20)]),
            autodetectorModel("testapp", "Author", [
                "name": .char(20), "publisher": .foreignKey("testapp.Publisher").onDelete(.cascade),
                "lower_full_name": lowerFullName("\"name\" || \"publisher\"", 20)
            ])
        ]
        let changes = try getChanges([initialState], updatedState)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "AddField", "AddField"])
        let operation: AddField = try operation(changes, "testapp", 0, 2)
        XCTAssertEqual(operation.field.generated?.expression, sql("\"name\" || \"publisher\""))
    }

    // test_remove_field
    /// Tests autodetection of removed fields.
    func test_removedField_becomesARemoveField() throws {
        let changes = try getChanges([Fixture.authorName], [Fixture.authorEmpty])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField"])
        let operation: RemoveField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
    }

    // test_remove_generated_field_before_its_base_field
    func test_removedGeneratedField_precedesItsBaseField() throws {
        let initialState = [autodetectorModel("testapp", "Author", [
            "name": .char(20), "upper_name": lowerFullName("upper(\"name\")", nil)
        ])]
        let updatedState = [autodetectorModel("testapp", "Author")]
        let changes = try getChanges(initialState, updatedState)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "RemoveField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as RemoveField).name, "upper_name")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as RemoveField).name, "name")
    }

    // test_remove_generated_field_before_multiple_base_fields
    func test_removedGeneratedField_precedesAllItsBaseFields() throws {
        let initialState = [autodetectorModel("testapp", "Author", [
            "first_name": .char(20), "last_name": .char(20),
            "full_name": lowerFullName("\"first_name\" || \"last_name\"", nil)
        ])]
        let updatedState = [autodetectorModel("testapp", "Author")]
        let changes = try getChanges(initialState, updatedState)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "RemoveField", "RemoveField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as RemoveField).name, "full_name")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as RemoveField).name, "first_name")
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as RemoveField).name, "last_name")
    }

    // test_remove_generated_field_and_one_of_multiple_base_fields
    func test_removedGeneratedField_precedesTheOneBaseFieldThatGoes() throws {
        let initialState = [autodetectorModel("testapp", "Author", [
            "first_name": .char(20), "last_name": .char(20),
            "full_name": lowerFullName("\"first_name\" || \"last_name\"", nil)
        ])]
        let updatedState = [autodetectorModel("testapp", "Author", ["last_name": .char(20)])]
        let changes = try getChanges(initialState, updatedState)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "RemoveField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as RemoveField).name, "full_name")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as RemoveField).name, "first_name")
    }

    // test_alter_field
    /// Tests autodetection of new fields.
    func test_alteredField_becomesAnAlterField() throws {
        let changes = try getChanges([Fixture.authorName], [Fixture.authorNameLonger])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertTrue(operation.preserveDefault)
    }

    // test_alter_field_to_not_null_with_default
    func test_alteredField_toNotNullWithADefaultAsksNothing() throws {
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorNameNull], [Fixture.authorNameDefault], questioner)
        XCTAssertEqual(questioner.count("askNotNullAlteration"), 0)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertTrue(operation.preserveDefault)
        XCTAssertEqual(operation.field.defaultValue, .value("Ada Lovelace"))
    }

    // test_alter_field_to_not_null_with_db_default
    func test_alteredField_toNotNullWithADatabaseDefaultAsksNothing() throws {
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorNameNull], [Fixture.authorNameDbDefault], questioner)
        XCTAssertEqual(questioner.count("askNotNullAlteration"), 0)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertTrue(operation.preserveDefault)
        XCTAssertEqual(operation.field.dbDefault, .literal("Ada Lovelace"))
    }

    // test_add_auto_field_does_not_request_default
    func test_addedAutoField_requestsNoDefault() throws {
        let initialState = autodetectorModel("testapp", "Author", ["pkfield": .integer().primaryKey()])
        for autoField in [Field.auto(), .bigAuto(), .smallAuto()] {
            let updatedState = autodetectorModel("testapp", "Author", ["id": autoField, "pkfield": .integer()])
            let questioner = ScriptedQuestioner()
            _ = try getChanges([initialState], [updatedState], questioner)
            XCTAssertEqual(questioner.count("askNotNullAddition"), 0, autoField.kind.className)
        }
    }

    // test_alter_field_to_not_null_without_default
    func test_alteredField_toNotNullKeepsNoDefaultWhenNoneIsProvided() throws {
        let questioner = ScriptedQuestioner(alteration: .notProvided)
        let changes = try getChanges([Fixture.authorNameNull], [Fixture.authorName], questioner)
        XCTAssertEqual(questioner.count("askNotNullAlteration"), 1)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertTrue(operation.preserveDefault)
        XCTAssertEqual(operation.field.defaultValue, .notProvided)
    }

    // test_alter_field_to_not_null_oneoff_default
    func test_alteredField_toNotNullTakesAOneOffDefault() throws {
        let questioner = ScriptedQuestioner(alteration: .value("Some Name"))
        let changes = try getChanges([Fixture.authorNameNull], [Fixture.authorName], questioner)
        XCTAssertEqual(questioner.count("askNotNullAlteration"), 1)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.name, "name")
        XCTAssertFalse(operation.preserveDefault)
        XCTAssertEqual(operation.field.defaultValue, .value("Some Name"))
    }

    // test_add_field_with_default
    /// #22030 - Adding a field with a default should work.
    func test_addedField_withADefaultIsAdded() throws {
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorNameDefault])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as AddField).name, "name")
    }

    // test_add_blank_textfield_and_charfield
    /// #23405 - Adding a NOT NULL and blank `CharField` or `TextField` without default should not
    /// prompt for a default.
    func test_addedBlankTextFields_requestNoDefault() throws {
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorWithBiographyBlank], questioner)
        XCTAssertEqual(questioner.count("askNotNullAddition"), 0)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "AddField"])
    }

    // test_add_non_blank_textfield_and_charfield
    /// #23405 - Adding a NOT NULL and non-blank `CharField` or `TextField` without default should
    /// prompt for a default.
    func test_addedNonBlankTextFields_requestADefault() throws {
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorWithBiographyNonBlank], questioner)
        XCTAssertEqual(questioner.count("askNotNullAddition"), 2)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "AddField"])
    }

    /// The question Django asks before it adds a unique field whose default is computed: every
    /// existing row would get the same value.
    func test_addedUniqueField_withACallableDefaultIsReported() throws {
        let token = Field.char(32).unique().default("makeToken") { "token" }
        let questioner = ScriptedQuestioner()
        let changes = try getChanges([Fixture.authorEmpty],
                                     [autodetectorModel("testapp", "Author", ["id": .auto(), "token": token])], questioner)
        XCTAssertEqual(questioner.questions, ["askUniqueCallableDefaultAddition(token, author)"])
        assertOperationTypes(changes, "testapp", 0, ["AddField"])
        let operation: AddField = try operation(changes, "testapp", 0, 0)
        XCTAssertTrue(operation.preserveDefault)
        XCTAssertEqual(operation.field, token)
    }

    /// `_order` stands for the field `order_with_respect_to` names; Django raises a `KeyError` for a
    /// model that orders by a field it does not have.
    func test_field_thatAnOrderNamesButTheModelLacksIsReported() {
        let after = autodetectorModel("testapp", "Author", ["id": .auto(), "_order": .integer()]) {
            $0.orderWithRespectTo("missing")
        }
        assertThrows("testapp.Author has no field named 'missing'", try getChanges([Fixture.authorEmpty], [after]))
    }

    // test_add_composite_pk
    func test_addedCompositePrimaryKey_requestsNoDefault() throws {
        let before = [autodetectorModel("app", "foo", ["id": .auto()])]
        let after = [autodetectorModel("app", "foo", ["id": .integer()]) { $0.primaryKey("foo_id", "bar_id") }]
        let questioner = ScriptedQuestioner()
        let changes = try getChanges(before, after, questioner)
        XCTAssertEqual(questioner.count("askNotNullAddition"), 0)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["AddField", "AlterField"])
        let added: AddField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([added.name, added.modelName], ["pk", "foo"])
        XCTAssertTrue(added.preserveDefault)
        let altered: AlterField = try operation(changes, "app", 0, 1)
        XCTAssertEqual([altered.name, altered.modelName], ["id", "foo"])
        XCTAssertTrue(altered.preserveDefault)
    }

    // test_remove_composite_pk
    func test_removedCompositePrimaryKey_isRemovedBeforeTheKeyIsAltered() throws {
        let before = [autodetectorModel("app", "foo", ["id": .integer()]) { $0.primaryKey("foo_id", "bar_id") }]
        let after = [autodetectorModel("app", "foo", ["id": .auto()])]
        let changes = try getChanges(before, after)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RemoveField", "AlterField"])
        let removed: RemoveField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([removed.name, removed.modelName], ["pk", "foo"])
        let altered: AlterField = try operation(changes, "app", 0, 1)
        XCTAssertEqual([altered.name, altered.modelName], ["id", "foo"])
        XCTAssertTrue(altered.preserveDefault)
    }
}

// MARK: - Renamed fields

class MigrationAutodetectorRenamedFieldTests: AutodetectorTestCase {
    private let renaming = ScriptedQuestioner(renames: true)

    // test_rename_field
    /// Tests autodetection of renamed fields.
    func test_renamedField_becomesARenameField() throws {
        let changes = try getChanges([Fixture.authorName], [Fixture.authorNameRenamed], renaming)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameField"])
        let operation: RenameField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["name", "names"])
        XCTAssertEqual(renaming.questions, ["askRename(author, name, names, CharField)"])
    }

    // test_rename_field_foreign_key_to_field
    func test_renamedField_isFollowedByTheForeignKeyThatNamesIt() throws {
        let before = [
            autodetectorModel("app", "Foo", ["id": .auto(), "field": .integer().unique()]),
            autodetectorModel("app", "Bar", ["id": .auto(), "foo": .foreignKey("app.Foo", "field").onDelete(.cascade)])
        ]
        let after = [
            autodetectorModel("app", "Foo", ["id": .auto(), "renamed_field": .integer().unique()]),
            autodetectorModel("app", "Bar", [
                "id": .auto(), "foo": .foreignKey("app.Foo", "renamed_field").onDelete(.cascade)
            ])
        ]
        let changes = try getChanges(before, after, renaming)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RenameField"])
        let operation: RenameField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["field", "renamed_field"])
    }

    // test_rename_foreign_object_fields
    /// Django's test uses a `ForeignObject`; its counterpart here is a foreign key constraint.
    func test_renamedFields_areFollowedByTheForeignKeyConstraintThatNamesThem() throws {
        let fields = ["first", "second"]
        let renamedFields = ["first_renamed", "second_renamed"]
        let before = [
            autodetectorModel("app", "Foo", ["id": .auto(), "first": .integer(), "second": .integer()]) {
                $0.uniqueTogether("first", "second")
            },
            autodetectorModel("app", "Bar", ["id": .auto(), "first": .integer(), "second": .integer()]) {
                $0.foreignKey("bar_foo", fields, references: "app.Foo", fields, onDelete: .cascade)
            }
        ]
        // Case 1: to_fields renames.
        var after = [
            autodetectorModel("app", "Foo", ["id": .auto(), "first_renamed": .integer(), "second_renamed": .integer()]) {
                $0.uniqueTogether("first_renamed", "second_renamed")
            },
            autodetectorModel("app", "Bar", ["id": .auto(), "first": .integer(), "second": .integer()]) {
                $0.foreignKey("bar_foo", fields, references: "app.Foo", renamedFields, onDelete: .cascade)
            }
        ]
        var changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        var first: RenameField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([first.modelName, first.oldName, first.newName], ["foo", "first", "first_renamed"])
        var second: RenameField = try operation(changes, "app", 0, 1)
        XCTAssertEqual([second.modelName, second.oldName, second.newName], ["foo", "second", "second_renamed"])
        assertOperationTypes(changes, "app", 0, ["RenameField", "RenameField", "AlterUniqueTogether"])
        // Case 2: from_fields renames.
        after = [
            autodetectorModel("app", "Foo", ["id": .auto(), "first": .integer(), "second": .integer()]) {
                $0.uniqueTogether("first", "second")
            },
            autodetectorModel("app", "Bar", ["id": .auto(), "first_renamed": .integer(), "second_renamed": .integer()]) {
                $0.foreignKey("bar_foo", renamedFields, references: "app.Foo", fields, onDelete: .cascade)
            }
        ]
        changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RenameField", "RenameField"])
        first = try operation(changes, "app", 0, 0)
        XCTAssertEqual([first.modelName, first.oldName, first.newName], ["bar", "first", "first_renamed"])
        second = try operation(changes, "app", 0, 1)
        XCTAssertEqual([second.modelName, second.oldName, second.newName], ["bar", "second", "second_renamed"])
    }

    // test_rename_referenced_primary_key
    func test_renamedPrimaryKey_leavesTheForeignKeysToItAlone() throws {
        let before = [
            autodetectorModel("app", "Foo", ["id": .char().primaryKey()]),
            autodetectorModel("app", "Bar", ["id": .auto(), "foo": .foreignKey("app.Foo").onDelete(.cascade)])
        ]
        let after = [
            autodetectorModel("app", "Foo", ["renamed_id": .char().primaryKey()]),
            autodetectorModel("app", "Bar", ["id": .auto(), "foo": .foreignKey("app.Foo").onDelete(.cascade)])
        ]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RenameField"])
        let operation: RenameField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["id", "renamed_id"])
    }

    // test_rename_field_preserved_db_column
    func test_renamedField_thatKeepsItsColumnIsAlteredFirst() throws {
        let before = [autodetectorModel("app", "Foo", ["id": .auto(), "field": .integer()])]
        let after = [autodetectorModel("app", "Foo", ["id": .auto(), "renamed_field": .integer().column("field")])]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["AlterField", "RenameField"])
        let altered: AlterField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([altered.modelName, altered.name], ["foo", "field"])
        XCTAssertEqual(altered.field, Field.integer().column("field"))
        let renamed: RenameField = try operation(changes, "app", 0, 1)
        XCTAssertEqual([renamed.modelName, renamed.oldName, renamed.newName], ["foo", "field", "renamed_field"])
    }

    // test_rename_related_field_preserved_db_column
    /// A foreign key's column is named after the field here (design V9), so the column that is kept
    /// is `foo`, not `foo_id`.
    func test_renamedForeignKey_thatKeepsItsColumnIsAlteredFirst() throws {
        let before = [
            autodetectorModel("app", "Foo", ["id": .auto()]),
            autodetectorModel("app", "Bar", ["id": .auto(), "foo": .foreignKey("app.Foo").onDelete(.cascade)])
        ]
        let after = [
            autodetectorModel("app", "Foo", ["id": .auto()]),
            autodetectorModel("app", "Bar", [
                "id": .auto(), "renamed_foo": .foreignKey("app.Foo").onDelete(.cascade).column("foo")
            ])
        ]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["AlterField", "RenameField"])
        let altered: AlterField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([altered.modelName, altered.name], ["bar", "foo"])
        XCTAssertEqual(altered.field, Field.foreignKey("app.Foo").onDelete(.cascade).column("foo"))
        let renamed: RenameField = try operation(changes, "app", 0, 1)
        XCTAssertEqual([renamed.modelName, renamed.oldName, renamed.newName], ["bar", "foo", "renamed_foo"])
    }

    // test_rename_field_preserve_db_column_preserve_constraint
    func test_renamedField_thatKeepsItsColumnKeepsItsConstraint() throws {
        let before = [autodetectorModel("app", "Foo", [
            "id": .auto(), "field": .integer().column("full_field1_name"), "field2": .integer()
        ]) { $0.unique("unique_field", "field", "field2") }]
        let after = [autodetectorModel("app", "Foo", [
            "id": .auto(), "full_field1_name": .integer().column("full_field1_name"), "field2": .integer()
        ]) { $0.unique("unique_field", "full_field1_name", "field2") }]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RenameField", "AlterConstraint"])
        let operation: AlterConstraint = try operation(changes, "app", 0, 1)
        XCTAssertEqual(operation, AlterConstraint(modelName: "foo", name: "unique_field",
                                                  constraint: .unique("unique_field", "full_field1_name", "field2")))
    }

    // test_rename_field_without_db_column_recreate_constraint
    func test_renamedField_withoutAColumnNameRecreatesItsConstraint() throws {
        let before = [autodetectorModel("app", "Foo", ["id": .auto(), "field": .integer()]) {
            $0.unique("unique_field", "field")
        }]
        let after = [autodetectorModel("app", "Foo", ["id": .auto(), "full_field1_name": .integer()]) {
            $0.unique("unique_field", "full_field1_name")
        }]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RemoveConstraint", "RenameField", "AddConstraint"])
    }

    // test_rename_field_preserve_db_column_recreate_constraint
    func test_renamedFields_thatKeepTheirColumnsRecreateAConstraintThatChanged() throws {
        let before = [autodetectorModel("app", "Foo", [
            "id": .auto(), "field1": .integer().column("field1"), "field2": .integer().column("field2")
        ]) { $0.unique("unique_fields", "field1", "field2") }]
        let after = [autodetectorModel("app", "Foo", [
            "id": .auto(), "renamed_field1": .integer().column("field1"), "renamed_field2": .integer().column("field2")
        ]) { $0.unique("unique_fields", "renamed_field1") }]
        let changes = try getChanges(before, after, renaming)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RemoveConstraint", "RenameField", "RenameField", "AddConstraint"])
    }

    // test_rename_field_with_renamed_model
    func test_renamedField_followsTheRenameOfItsModel() throws {
        let questioner = ScriptedQuestioner(renames: true, renamesModels: true)
        let changes = try getChanges(
            [Fixture.authorName],
            [autodetectorModel("testapp", "RenamedAuthor", ["id": .auto(), "renamed_name": .char(200)])],
            questioner
        )
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel", "RenameField"])
        let model: RenameModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([model.oldName, model.newName], ["Author", "RenamedAuthor"])
        let field: RenameField = try operation(changes, "testapp", 0, 1)
        XCTAssertEqual([field.oldName, field.newName], ["name", "renamed_name"])
    }
}
