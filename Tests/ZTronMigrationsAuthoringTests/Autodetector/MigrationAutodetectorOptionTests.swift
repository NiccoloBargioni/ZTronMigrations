import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ports the tests for model options of django/tests/migrations/test_autodetector.py
// (AutodetectorTests), under the names in the comments.

class MigrationAutodetectorOptionTests: AutodetectorTestCase {
    private let renamingModels = ScriptedQuestioner(renamesModels: true)

    // test_alter_db_table_add
    /// Tests detection for adding db_table in model's options.
    func test_dbTable_addedBecomesAnAlterModelTable() throws {
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorWithDbTableOptions])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTable"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelTable(name: "author", table: "author_one"))
    }

    // test_alter_db_table_change
    /// Tests detection for changing db_table in model's options'.
    func test_dbTable_changedBecomesAnAlterModelTable() throws {
        let changes = try getChanges([Fixture.authorWithDbTableOptions], [Fixture.authorWithNewDbTableOptions])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTable"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelTable(name: "author", table: "author_two"))
    }

    // test_alter_db_table_remove
    /// Tests detection for removing db_table in model's options.
    func test_dbTable_removedBecomesAnAlterModelTableToNone() throws {
        let changes = try getChanges([Fixture.authorWithDbTableOptions], [Fixture.authorEmpty])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTable"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelTable(name: "author", table: nil))
    }

    // test_alter_db_table_no_changes
    /// Alter_db_table doesn't generate a migration if no changes have been made.
    func test_dbTable_unchangedIsNoChange() throws {
        let changes = try getChanges([Fixture.authorWithDbTableOptions], [Fixture.authorWithDbTableOptions])
        // Right number of migrations?
        XCTAssertEqual(changes.count, 0)
    }

    // test_keep_db_table_with_model_change
    /// Tests when model changes but db_table stays as-is, autodetector must not create more than one
    /// operation.
    func test_dbTable_keptAcrossARenameAddsNoOperation() throws {
        let changes = try getChanges([Fixture.authorWithDbTableOptions], [Fixture.authorRenamedWithDbTableOptions],
                                     renamingModels)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RenameModel(oldName: "Author", newName: "NewAuthor"))
    }

    // test_alter_db_table_with_model_change
    /// Tests when model and db_table changes, autodetector must create two operations.
    func test_dbTable_changedAcrossARenameFollowsTheRename() throws {
        let changes = try getChanges([Fixture.authorWithDbTableOptions], [Fixture.authorRenamedWithNewDbTableOptions],
                                     renamingModels)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel", "AlterModelTable"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RenameModel(oldName: "Author", newName: "NewAuthor"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), AlterModelTable(name: "newauthor", table: "author_three"))
    }

    // test_alter_db_table_comment_add
    func test_dbTableComment_addedBecomesAnAlterModelTableComment() throws {
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorWithDbTableComment])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTableComment"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterModelTableComment(name: "author", tableComment: "Table comment"))
    }

    // test_alter_db_table_comment_change
    func test_dbTableComment_changedBecomesAnAlterModelTableComment() throws {
        let authorWithNewDbTableComment = autodetectorModel("testapp", "Author", ["id": .auto()]) {
            $0.comment("New table comment")
        }
        let changes = try getChanges([Fixture.authorWithDbTableComment], [authorWithNewDbTableComment])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTableComment"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterModelTableComment(name: "author", tableComment: "New table comment"))
    }

    // test_alter_db_table_comment_remove
    func test_dbTableComment_removedBecomesAnAlterModelTableCommentToNone() throws {
        let changes = try getChanges([Fixture.authorWithDbTableComment], [Fixture.authorEmpty])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelTableComment"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelTableComment(name: "author", tableComment: nil))
    }

    // test_alter_db_table_comment_no_changes
    func test_dbTableComment_unchangedIsNoChange() throws {
        let changes = try getChanges([Fixture.authorWithDbTableComment], [Fixture.authorWithDbTableComment])
        assertNumberMigrations(changes, "testapp", 0)
    }

    // test_alter_model_options
    /// Changing a model's options should make a change.
    func test_options_changedBecomeAnAlterModelOptions() throws {
        var changes = try getChanges([Fixture.authorEmpty], [Fixture.authorWithOptions])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelOptions"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as AlterModelOptions).options,
                       ["permissions": [["can_hire", "Can hire"]], "verbose_name": "Authi"])

        // Changing them back to empty should also make a change
        changes = try getChanges([Fixture.authorWithOptions], [Fixture.authorEmpty])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelOptions"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelOptions(name: "author", options: [:]))
    }

    // test_default_related_name_option
    func test_options_defaultRelatedNameIsCarriedAndRemoved() throws {
        let modelState = autodetectorModel("app", "model", ["id": .auto()]) {
            $0.option("default_related_name", "related_name")
        }
        var changes = try getChanges([], [modelState])
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["CreateModel"])
        let created: CreateModel = try operation(changes, "app", 0, 0)
        XCTAssertEqual(created.model.name, "model")
        XCTAssertEqual(created.model.extras, ["default_related_name": "related_name"])
        let alteredModelState = autodetectorModel("app", "Model", ["id": .auto()])
        changes = try getChanges([modelState], [alteredModelState])
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["AlterModelOptions"])
        XCTAssertEqual(try operation(changes, "app", 0, 0), AlterModelOptions(name: "model", options: [:]))
    }

    // test_unmanaged_create
    /// The autodetector correctly deals with managed models.
    func test_unmanagedModel_createdBecomesACreateModel() throws {
        // First, we test adding an unmanaged model
        let changes = try getChanges([Fixture.authorEmpty], [Fixture.authorEmpty, Fixture.authorUnmanaged])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        let operation: CreateModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(operation.model.name, "AuthorUnmanaged")
        XCTAssertFalse(operation.model.managed)
    }

    // test_unmanaged_delete
    func test_unmanagedModel_deletedBecomesADeleteModel() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.authorUnmanaged], [Fixture.authorEmpty])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteModel"])
    }

    // test_unmanaged_to_managed
    func test_unmanagedModel_madeManagedBecomesAnAlterModelOptions() throws {
        // Now, we test turning an unmanaged model into a managed model
        let changes = try getChanges([Fixture.authorEmpty, Fixture.authorUnmanaged],
                                     [Fixture.authorEmpty, Fixture.authorUnmanagedManaged])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelOptions"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterModelOptions(name: "authorunmanaged", options: [:]))
    }

    // test_managed_to_unmanaged
    func test_managedModel_madeUnmanagedBecomesAnAlterModelOptions() throws {
        // Now, we turn managed to unmanaged.
        let changes = try getChanges([Fixture.authorEmpty, Fixture.authorUnmanagedManaged],
                                     [Fixture.authorEmpty, Fixture.authorUnmanaged])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterModelOptions"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterModelOptions(name: "authorunmanaged", options: ["managed": false]))
    }

    // test_unmanaged_custom_pk
    /// #23415 - The autodetector must correctly deal with custom FK on unmanaged models.
    func test_foreignKey_toAModelWithACustomPrimaryKeyKeepsItsTarget() throws {
        for author in [Fixture.authorUnmanagedDefaultPk, Fixture.authorUnmanagedCustomPk] {
            // The field name the FK on the book model points to
            let changes = try getChanges([], [author, Fixture.book])
            let created: CreateModel = try operation(changes, "otherapp", 0, 0)
            let foreignKey = try XCTUnwrap(created.model.fields.pairs.last)
            XCTAssertEqual(foreignKey.name, "author")
            XCTAssertEqual(foreignKey.field.relation?.to, "testapp.Author")
        }
    }
}

// MARK: - unique_together

class MigrationAutodetectorUniqueTogetherTests: AutodetectorTestCase {
    private func author(_ name: Field = .char(200), _ age: Field = .integer(), together: [String]...) -> Model {
        autodetectorModel("testapp", "Author", ["id": .auto(), "name": name, "age": age]) { model in
            together.reduce(model) { partial, group in partial.with { $0.uniqueTogether.append(group) } }
        }
    }

    // test_empty_unique_together
    /// Empty unique_together shouldn't generate a migration. Django tells "not specified", `None` and
    /// an empty set apart; here there is the one empty value.
    func test_uniqueTogether_emptyIsNoChange() throws {
        let model = autodetectorModel("a", "model", ["id": .auto()])
        XCTAssertEqual(try getChanges([model], [model.with { $0.uniqueTogether = [] }]).count, 0)
    }

    // test_add_unique_together
    /// Tests unique_together detection.
    func test_uniqueTogether_addedBecomesAnAlterUniqueTogether() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.book], [Fixture.authorEmpty, Fixture.bookUniqueTogether])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       AlterUniqueTogether(name: "book", uniqueTogether: [["author", "title"]]))
    }

    // test_remove_unique_together
    /// Tests unique_together detection.
    func test_uniqueTogether_removedBecomesAnEmptyAlterUniqueTogether() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether], [Fixture.authorEmpty, Fixture.book])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), AlterUniqueTogether(name: "book", uniqueTogether: []))
    }

    // test_unique_together_remove_fk
    /// Tests unique_together and field removal detection & ordering
    func test_uniqueTogether_isEmptiedBeforeItsForeignKeyIsRemoved() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether],
                                     [Fixture.authorEmpty, Fixture.bookWithNoAuthor])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterUniqueTogether", "RemoveField"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), AlterUniqueTogether(name: "book", uniqueTogether: []))
        XCTAssertEqual(try operation(changes, "otherapp", 0, 1), RemoveField(modelName: "book", name: "author"))
    }

    /// The inverse of test_create_model_and_unique_together: a deleted model gives up its
    /// unique_together and its foreign key first, and the optimizer folds both into the DeleteModel.
    func test_uniqueTogether_ofADeletedModelGoesWithTheModel() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether], [Fixture.authorEmpty])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["DeleteModel"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), DeleteModel(name: "Book"))
    }

    // test_unique_together_no_changes
    /// unique_together doesn't generate a migration if no changes have been made.
    func test_uniqueTogether_unchangedIsNoChange() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether],
                                     [Fixture.authorEmpty, Fixture.bookUniqueTogether])
        // Right number of migrations?
        XCTAssertEqual(changes.count, 0)
    }

    // test_unique_together_ordering
    /// unique_together also triggers on ordering changes.
    func test_uniqueTogether_reorderedBecomesAnAlterUniqueTogether() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether],
                                     [Fixture.authorEmpty, Fixture.bookUniqueTogether2])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       AlterUniqueTogether(name: "book", uniqueTogether: [["title", "author"]]))
    }

    // test_add_field_and_unique_together
    /// Added fields will be created before using them in unique_together.
    func test_uniqueTogether_followsTheFieldItNames() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.book], [Fixture.authorEmpty, Fixture.bookUniqueTogether3])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AddField", "AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 1),
                       AlterUniqueTogether(name: "book", uniqueTogether: [["title", "newfield"]]))
    }

    // test_create_model_and_unique_together
    func test_uniqueTogether_followsTheForeignKeyToANewModel() throws {
        let author = autodetectorModel("otherapp", "Author", ["id": .auto(), "name": .char(200)])
        let bookWithAuthor = autodetectorModel("otherapp", "Book", [
            "id": .auto(), "author": .foreignKey("otherapp.Author").onDelete(.cascade), "title": .char(200)
        ]) { $0.uniqueTogether("title", "author") }
        let changes = try getChanges([Fixture.bookWithNoAuthor], [author, bookWithAuthor])
        // Right number of migrations?
        XCTAssertEqual(changes["otherapp"]?.count, 1)
        // Right number of actions?
        XCTAssertEqual(changes["otherapp"]?.first?.operationList.list.count, 3)
        // Right actions order?
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel", "AddField", "AlterUniqueTogether"])
    }

    // test_remove_field_and_unique_together
    /// Removed fields will be removed after updating unique_together.
    func test_uniqueTogether_isUpdatedBeforeAFieldItNamedIsRemoved() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether3],
                                     [Fixture.authorEmpty, Fixture.bookUniqueTogether])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterUniqueTogether", "RemoveField"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       AlterUniqueTogether(name: "book", uniqueTogether: [["author", "title"]]))
        XCTAssertEqual(try operation(changes, "otherapp", 0, 1), RemoveField(modelName: "book", name: "newfield"))
    }

    // test_alter_field_and_unique_together
    /// Fields are altered after deleting some unique_together.
    func test_uniqueTogether_isEmptiedBeforeFieldsAreAlteredAndSetAfterwards() throws {
        let initialAuthor = author(.char(200), .integer().indexed(), together: ["name"])
        let authorReversedConstraints = author(.char(200).unique(), .integer(), together: ["age"])
        let changes = try getChanges([initialAuthor], [authorReversedConstraints])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0,
                             ["AlterUniqueTogether", "AlterField", "AlterField", "AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AlterUniqueTogether(name: "author", uniqueTogether: []))
        let age: AlterField = try operation(changes, "testapp", 0, 1)
        XCTAssertEqual([age.modelName, age.name], ["author", "age"])
        let name: AlterField = try operation(changes, "testapp", 0, 2)
        XCTAssertEqual([name.modelName, name.name], ["author", "name"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 3),
                       AlterUniqueTogether(name: "author", uniqueTogether: [["age"]]))
    }

    // test_partly_alter_unique_together_increase
    func test_uniqueTogether_grownBecomesOneAlterUniqueTogether() throws {
        let changes = try getChanges([author(together: ["name"])], [author(together: ["name"], ["age"])])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterUniqueTogether(name: "author", uniqueTogether: [["name"], ["age"]]))
    }

    // test_partly_alter_unique_together_decrease
    func test_uniqueTogether_shrunkBecomesOneAlterUniqueTogether() throws {
        let changes = try getChanges([author(together: ["name"], ["age"])], [author(together: ["name"])])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterUniqueTogether(name: "author", uniqueTogether: [["name"]]))
    }

    // test_rename_field_and_unique_together
    /// Fields are renamed before updating unique_together.
    func test_uniqueTogether_isUpdatedAfterAFieldItNamesIsRenamed() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookUniqueTogether3],
                                     [Fixture.authorEmpty, Fixture.bookUniqueTogether4], ScriptedQuestioner(renames: true))
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       RenameField(modelName: "book", oldName: "newfield", newName: "newfield2"))
        assertOperationTypes(changes, "otherapp", 0, ["RenameField", "AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 1),
                       AlterUniqueTogether(name: "book", uniqueTogether: [["title", "newfield2"]]))
    }

    // test_does_not_crash_after_rename_on_unique_together
    func test_uniqueTogether_survivesARenameAppliedToTheState() throws {
        let before = makeProjectState([
            autodetectorModel("app", "Foo", ["id": .auto(), "first": .integer(), "second": .integer()]) {
                $0.uniqueTogether("first", "second")
            }
        ])
        var after = before
        try after.renameField("app", "foo", "first", "first_renamed")
        let changes = try MigrationAutodetector(from: before, to: after, questioner: ScriptedQuestioner(renames: true),
                                                infersDependencies: true).detectChanges()
        assertNumberMigrations(changes, "app", 1)
        XCTAssertEqual(try operation(changes, "app", 0, 0),
                       RenameField(modelName: "foo", oldName: "first", newName: "first_renamed"))
        assertOperationTypes(changes, "app", 0, ["RenameField", "AlterUniqueTogether"])
        XCTAssertEqual(try operation(changes, "app", 0, 1),
                       AlterUniqueTogether(name: "foo", uniqueTogether: [["first_renamed", "second"]]))
    }
}

// MARK: - order_with_respect_to

class MigrationAutodetectorOrderTests: AutodetectorTestCase {
    private func orderedAuthor(_ options: @escaping (Model) -> Model = { $0 }) -> Model {
        autodetectorModel("testapp", "Author", [
            "id": .auto(), "name": .char(200), "book": .foreignKey("otherapp.Book").onDelete(.cascade)
        ]) { options($0.orderWithRespectTo("book")) }
    }

    // test_set_alter_order_with_respect_to
    /// Setting order_with_respect_to adds a field.
    func test_orderWithRespectTo_setBecomesAnAlterOrderWithRespectTo() throws {
        let changes = try getChanges([Fixture.book, Fixture.authorWithBook], [Fixture.book, Fixture.authorWithBookOrderWrt])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterOrderWithRespectTo"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterOrderWithRespectTo(name: "author", orderWithRespectTo: "book"))
    }

    // test_add_alter_order_with_respect_to
    /// Setting order_with_respect_to when adding the FK too does things in the right order.
    func test_orderWithRespectTo_isSetAfterItsForeignKeyIsAdded() throws {
        let changes = try getChanges([Fixture.authorName], [Fixture.book, Fixture.authorWithBookOrderWrt])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "AlterOrderWithRespectTo"])
        let field: AddField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([field.modelName, field.name], ["author", "book"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 1),
                       AlterOrderWithRespectTo(name: "author", orderWithRespectTo: "book"))
    }

    // test_remove_alter_order_with_respect_to
    /// Removing order_with_respect_to when removing the FK too does things in the right order.
    func test_orderWithRespectTo_isUnsetBeforeItsForeignKeyIsRemoved() throws {
        let changes = try getChanges([Fixture.book, Fixture.authorWithBookOrderWrt], [Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterOrderWithRespectTo", "RemoveField"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0),
                       AlterOrderWithRespectTo(name: "author", orderWithRespectTo: nil))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), RemoveField(modelName: "author", name: "book"))
    }

    // test_add_model_order_with_respect_to
    /// Setting order_with_respect_to when adding the whole model does things in the right order.
    func test_orderWithRespectTo_ofANewModelIsFoldedIntoItsCreateModel() throws {
        let changes = try getChanges([], [Fixture.book, Fixture.authorWithBookOrderWrt])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        let created: CreateModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(created.model.name, "Author")
        XCTAssertFalse(created.model.fields.contains("_order"))
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.orderWithRespectTo, "book")
    }

    // test_add_model_order_with_respect_to_unique_together
    func test_orderWithRespectTo_ofANewModelIsFoldedWithItsUniqueTogether() throws {
        let changes = try getChanges([], [Fixture.book, orderedAuthor { $0.uniqueTogether("id", "_order") }])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        let created: CreateModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(created.model.name, "Author")
        XCTAssertEqual(created.model.orderWithRespectTo, "book")
        XCTAssertEqual(created.model.uniqueTogether, [["id", "_order"]])
    }

    // test_add_model_order_with_respect_to_constraint
    func test_orderWithRespectTo_ofANewModelIsFoldedWithItsConstraint() throws {
        let constraint = Constraint.check("book_order_gt_1", sql("\"_order\" > 1"))
        let changes = try getChanges([], [Fixture.book, orderedAuthor { $0.constraint(constraint) }])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        let created: CreateModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(created.model.name, "Author")
        XCTAssertEqual(created.model.orderWithRespectTo, "book")
        XCTAssertEqual(created.model.constraints, [constraint])
    }

    // test_add_model_order_with_respect_to_index
    func test_orderWithRespectTo_ofANewModelIsFoldedWithItsIndex() throws {
        let index = Index("book_order_idx", on: "_order")
        let changes = try getChanges([], [Fixture.book, orderedAuthor { $0.index(index) }])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        let created: CreateModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual(created.model.name, "Author")
        XCTAssertEqual(created.model.orderWithRespectTo, "book")
        XCTAssertEqual(created.model.indexes, [index])
    }

    // test_set_alter_order_with_respect_to_index_constraint_unique_together
    func test_orderWithRespectTo_isSetBeforeWhatNamesItsOrderColumn() throws {
        let tests: [(String, (Model) -> Model)] = [
            ("AddIndex", { $0.index(Index("book_order_idx", on: "_order")) }),
            ("AddConstraint", { $0.check("book_order_gt_1", sql("\"_order\" > 1")) }),
            ("AlterUniqueTogether", { $0.uniqueTogether("id", "_order") })
        ]
        for (operation, extraOption) in tests {
            let changes = try getChanges([Fixture.book, Fixture.authorWithBook], [Fixture.book, orderedAuthor(extraOption)])
            assertNumberMigrations(changes, "testapp", 1)
            assertOperationTypes(changes, "testapp", 0, ["AlterOrderWithRespectTo", operation])
        }
    }
}
