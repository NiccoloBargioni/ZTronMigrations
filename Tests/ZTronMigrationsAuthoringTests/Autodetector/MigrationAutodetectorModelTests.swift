import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

private let gallery = Table("GALLERY"), toolTable = Table("TOOL"), visualMedia = Table("VISUAL_MEDIA")
private let nameColumn = SQLite.Expression<String>("name"), title = SQLite.Expression<String>("title")
private let toolName = SQLite.Expression<String>("tool"), tab = SQLite.Expression<String>("tab")
private let position = SQLite.Expression<Int>("position"), parent = SQLite.Expression<String?>("parent")

// Ports the model tests of django/tests/migrations/test_autodetector.py (AutodetectorTests), under
// the names in the comments.

class MigrationAutodetectorModelTests: AutodetectorTestCase {
    private let renamingModels = ScriptedQuestioner(renamesModels: true)

    // test_new_model
    /// Tests autodetection of new models. Django's test also checks the managers of the model.
    func test_newModel_becomesACreateModel() throws {
        let changes = try getChanges([], [Fixture.otherPony])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        let operation: CreateModel = try operation(changes, "otherapp", 0, 0)
        XCTAssertEqual(operation.model.name, "Pony")
        XCTAssertEqual(operation.model.appLabel, "")
    }

    // test_old_model
    /// Tests deletion of old models.
    func test_oldModel_becomesADeleteModel() throws {
        let changes = try getChanges([Fixture.authorEmpty], [])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as DeleteModel).name, "Author")
    }

    // test_rename_model
    /// Tests autodetection of renamed models.
    func test_renamedModel_becomesARenameModel() throws {
        let changes = try getChanges([Fixture.authorWithBook, Fixture.book],
                                     [Fixture.authorRenamedWithBook, Fixture.bookWithAuthorRenamed], renamingModels)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel"])
        let operation: RenameModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["Author", "Writer"])
        // Now that RenameModel handles related fields too, there should be no AlterField for the
        // related field.
        assertNumberMigrations(changes, "otherapp", 0)
        XCTAssertEqual(renamingModels.questions, ["askRenameModel(testapp, Author, Writer)"])
    }

    // test_rename_model_case
    /// Model name is case-insensitive. Changing case doesn't lead to any autodetected operations.
    func test_renamedModel_inCaseOnlyIsNoChange() throws {
        let authorRenamed = autodetectorModel("testapp", "author", ["id": .auto()])
        let changes = try getChanges([Fixture.authorEmpty, Fixture.book], [authorRenamed, Fixture.book], renamingModels)
        assertNumberMigrations(changes, "testapp", 0)
        assertNumberMigrations(changes, "otherapp", 0)
    }

    // test_rename_model_with_renamed_rel_field
    /// Tests autodetection of renamed models while simultaneously renaming one of the fields that
    /// relate to the renamed model.
    func test_renamedModel_isFollowedByARenamedFieldThatPointsAtIt() throws {
        let questioner = ScriptedQuestioner(renames: true, renamesModels: true)
        let changes = try getChanges([Fixture.authorWithBook, Fixture.book],
                                     [Fixture.authorRenamedWithBook, Fixture.bookWithFieldAndAuthorRenamed], questioner)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel"])
        let model: RenameModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([model.oldName, model.newName], ["Author", "Writer"])
        // Right number/type of migrations for related field rename? Alter is already taken care of.
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["RenameField"])
        let field: RenameField = try operation(changes, "otherapp", 0, 0)
        XCTAssertEqual([field.oldName, field.newName], ["author", "writer"])
    }

    // test_rename_model_with_fks_in_different_position
    /// #24537 - The order of fields in a model does not influence the RenameModel detection.
    func test_renamedModel_isDetectedWhateverTheOrderOfItsFields() throws {
        let before = [
            autodetectorModel("testapp", "EntityA", ["id": .auto()]),
            autodetectorModel("testapp", "EntityB", [
                "id": .auto(), "some_label": .char(255), "entity_a": .foreignKey("testapp.EntityA").onDelete(.cascade)
            ])
        ]
        let after = [
            autodetectorModel("testapp", "EntityA", ["id": .auto()]),
            autodetectorModel("testapp", "RenamedEntityB", [
                "id": .auto(), "entity_a": .foreignKey("testapp.EntityA").onDelete(.cascade), "some_label": .char(255)
            ])
        ]
        let changes = try getChanges(before, after, renamingModels)
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RenameModel"])
        let operation: RenameModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["EntityB", "RenamedEntityB"])
    }

    // test_rename_model_reverse_relation_dependencies
    /// The migration to rename a model pointed to by a foreign key in another app must run after the
    /// other app's migration that adds the foreign key with model's original name. Therefore, the
    /// renaming migration has a dependency on that other migration.
    func test_renamedModel_dependsOnTheAppsThatPointAtIt() throws {
        let before = [
            autodetectorModel("testapp", "EntityA", ["id": .auto()]),
            autodetectorModel("otherapp", "EntityB", [
                "id": .auto(), "entity_a": .foreignKey("testapp.EntityA").onDelete(.cascade)
            ])
        ]
        let after = [
            autodetectorModel("testapp", "RenamedEntityA", ["id": .auto()]),
            autodetectorModel("otherapp", "EntityB", [
                "id": .auto(), "entity_a": .foreignKey("testapp.RenamedEntityA").onDelete(.cascade)
            ])
        ]
        let changes = try getChanges(before, after, renamingModels)
        assertNumberMigrations(changes, "testapp", 1)
        assertMigrationDependencies(changes, "testapp", 0, [("otherapp", "__first__")])
        assertOperationTypes(changes, "testapp", 0, ["RenameModel"])
        let operation: RenameModel = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([operation.oldName, operation.newName], ["EntityA", "RenamedEntityA"])
    }

    // test_fk_dependency
    /// Having a ForeignKey automatically adds a dependency.
    func test_foreignKey_addsADependencyOnTheOtherApp() throws {
        // Note that testapp (author) has no dependencies, otherapp (book) depends on testapp (author),
        // thirdapp (edition) depends on otherapp (book)
        let changes = try getChanges([], [Fixture.authorName, Fixture.book, Fixture.edition])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        assertMigrationDependencies(changes, "testapp", 0, [])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        XCTAssertEqual((try operation(changes, "otherapp", 0, 0) as CreateModel).model.name, "Book")
        assertMigrationDependencies(changes, "otherapp", 0, [("testapp", "auto_1")])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "thirdapp", 1)
        XCTAssertEqual((try operation(changes, "thirdapp", 0, 0) as CreateModel).model.name, "Edition")
        assertMigrationDependencies(changes, "thirdapp", 0, [("otherapp", "auto_1")])
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        assertOperationTypes(changes, "thirdapp", 0, ["CreateModel"])
    }

    // test_same_app_no_fk_dependency
    /// A migration with a FK between two models of the same app does not have a dependency to itself.
    func test_foreignKey_insideAnAppAddsNoDependency() throws {
        let changes = try getChanges([], [Fixture.authorWithPublisher, Fixture.publisher])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertMigrationDependencies(changes, "testapp", 0, [])
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Publisher")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as CreateModel).model.name, "Author")
    }

    // test_circular_fk_dependency
    /// Having a circular ForeignKey dependency automatically resolves the situation into 2 migrations
    /// on one side and 1 on the other.
    func test_circularForeignKeys_splitOneAppIntoTwoMigrations() throws {
        let changes = try getChanges([], [Fixture.authorWithBook, Fixture.book, Fixture.publisherWithBook])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as CreateModel).model.name, "Publisher")
        assertMigrationDependencies(changes, "testapp", 0, [("otherapp", "auto_1")])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 2)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        assertOperationTypes(changes, "otherapp", 1, ["AddField"])
        assertMigrationDependencies(changes, "otherapp", 0, [])
        assertMigrationDependencies(changes, "otherapp", 1, [("otherapp", "auto_1"), ("testapp", "auto_1")])
        // both split migrations should be `initial`
        XCTAssertEqual(changes["otherapp"]?.map(\.initial), [true, true])
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel"])
    }

    // test_same_app_circular_fk_dependency
    /// A migration with a FK between two models of the same app does not have a dependency to itself.
    func test_circularForeignKeys_insideAnAppAddOneOfThemLater() throws {
        let changes = try getChanges([], [Fixture.authorWithPublisher, Fixture.publisherWithAuthor])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertMigrationDependencies(changes, "testapp", 0, [])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as CreateModel).model.name, "Publisher")
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel", "AddField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as AddField).name, "publisher")
    }

    // test_same_app_circular_fk_dependency_with_unique_together_and_indexes
    /// #22275 - A migration with circular FK dependency does not try to create unique together
    /// constraint and indexes before creating all required fields first.
    func test_circularForeignKeys_insideAnAppAreAddedBeforeUniqueTogether() throws {
        let changes = try getChanges([], [Fixture.knight, Fixture.rabbit])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "eggs", 1)
        assertMigrationDependencies(changes, "eggs", 0, [])
        XCTAssertEqual((try operation(changes, "eggs", 0, 0) as CreateModel).model.uniqueTogether, [])
        assertOperationTypes(changes, "eggs", 0, ["CreateModel", "CreateModel"])
    }

    // test_replace_string_with_foreignkey
    /// #22300 - Adding an FK in the same "spot" as a deleted CharField should work.
    func test_foreignKey_replacesAStringField() throws {
        let changes = try getChanges([Fixture.authorWithPublisherString], [Fixture.authorWithPublisher, Fixture.publisher])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "RemoveField", "AddField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Publisher")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as RemoveField).name, "publisher_name")
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as AddField).name, "publisher")
    }

    // test_foreign_key_removed_before_target_model
    /// Removing an FK and the model it targets in the same change must remove the FK field before the
    /// model to maintain consistency.
    func test_foreignKey_isRemovedBeforeTheModelItPointsAt() throws {
        let changes = try getChanges([Fixture.authorWithPublisher, Fixture.publisher], [Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "DeleteModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as RemoveField).name, "publisher")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as DeleteModel).name, "Publisher")
    }

    // test_non_circular_foreignkey_dependency_removal
    /// If two models with a ForeignKey from one to the other are removed at the same time, the
    /// autodetector should remove them in the correct order.
    func test_foreignKey_isRemovedBeforeBothModelsAre() throws {
        let changes = try getChanges([Fixture.authorWithPublisher, Fixture.publisherWithAuthor], [])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "DeleteModel", "DeleteModel"])
        let field: RemoveField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([field.name, field.modelName], ["author", "publisher"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as DeleteModel).name, "Author")
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as DeleteModel).name, "Publisher")
    }

    // test_alter_fk_before_model_deletion
    /// ForeignKeys are altered _before_ the model they used to refer to are deleted.
    func test_foreignKey_isAlteredBeforeItsOldTargetIsDeleted() throws {
        let changes = try getChanges([Fixture.authorName, Fixture.publisherWithAuthor],
                                     [Fixture.aardvarkTestapp, Fixture.publisherWithAardvarkAuthor])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "AlterField", "DeleteModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Aardvark")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as AlterField).name, "author")
        XCTAssertEqual((try operation(changes, "testapp", 0, 2) as DeleteModel).name, "Author")
    }

    // test_fk_dependency_other_app
    /// #23100 - ForeignKeys correctly depend on other apps' models.
    func test_addedForeignKey_dependsOnTheOtherApp() throws {
        let changes = try getChanges([Fixture.authorName, Fixture.book], [Fixture.authorWithBook, Fixture.book])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as AddField).name, "book")
        assertMigrationDependencies(changes, "testapp", 0, [("otherapp", "__first__")])
    }

    // test_alter_field_to_fk_dependency_other_app
    func test_fieldAlteredToAForeignKey_dependsOnTheOtherApp() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookWithNoAuthorFk], [Fixture.authorEmpty, Fixture.book])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AlterField"])
        assertMigrationDependencies(changes, "otherapp", 0, [("testapp", "__first__")])
    }

    // test_circular_dependency_mixed_addcreate
    /// #23315 - The dependency resolver knows to put all CreateModel before AddField and not become
    /// unsolvable.
    func test_circularDependency_putsEveryCreateModelBeforeTheAddFields() throws {
        let address = autodetectorModel("a", "Address", [
            "id": .auto(), "country": .foreignKey("b.DeliveryCountry").onDelete(.cascade)
        ])
        let person = autodetectorModel("a", "Person", ["id": .auto()])
        let apackage = autodetectorModel("b", "APackage", [
            "id": .auto(), "person": .foreignKey("a.Person").onDelete(.cascade)
        ])
        let country = autodetectorModel("b", "DeliveryCountry", ["id": .auto()])
        let changes = try getChanges([], [address, person, apackage, country])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "a", 2)
        assertNumberMigrations(changes, "b", 1)
        assertOperationTypes(changes, "a", 0, ["CreateModel", "CreateModel"])
        assertOperationTypes(changes, "a", 1, ["AddField"])
        assertOperationTypes(changes, "b", 0, ["CreateModel", "CreateModel"])
    }

    // test_mti_inheritance_model_removal
    func test_inheritingModel_isDeletedAlone() throws {
        let animal = autodetectorModel("app", "Animal", ["id": .auto()])
        let dog = autodetectorModel("app", "Dog") { $0.inheriting("app.Animal") }
        let changes = try getChanges([animal, dog], [animal])
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["DeleteModel"])
        XCTAssertEqual((try operation(changes, "app", 0, 0) as DeleteModel).name, "Dog")
    }

    // test_add_model_with_field_removed_from_base_model
    /// Removing a base field takes place before adding a new inherited model that has a field with
    /// the same name.
    func test_inheritingModel_isCreatedAfterItsBaseLosesTheFieldItDeclares() throws {
        let before = [autodetectorModel("app", "readable", ["id": .auto(), "title": .char(200)])]
        let after = [
            autodetectorModel("app", "readable", ["id": .auto()]),
            autodetectorModel("app", "book", ["title": .char(200)]) { $0.inheriting("app.readable") }
        ]
        let changes = try getChanges(before, after)
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["RemoveField", "CreateModel"])
        let field: RemoveField = try operation(changes, "app", 0, 0)
        XCTAssertEqual([field.name, field.modelName], ["title", "readable"])
        XCTAssertEqual((try operation(changes, "app", 0, 1) as CreateModel).model.name, "book")
    }

    // test_bases_first
    /// Bases of other models come first.
    func test_bases_areCreatedFirst() throws {
        let changes = try getChanges([], [Fixture.aardvarkBasedOnAuthor, Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as CreateModel).model.name, "Aardvark")
    }

    // test_bases_first_mixed_case_app_label
    func test_bases_areCreatedFirstInAnAppWithAMixedCaseLabel() throws {
        let appLabel = "MiXedCaseApp"
        let changes = try getChanges([], [
            autodetectorModel(appLabel, "owner", ["id": .auto()]),
            autodetectorModel(appLabel, "place", [
                "id": .auto(), "owner": .foreignKey("MiXedCaseApp.owner").onDelete(.cascade)
            ]),
            autodetectorModel(appLabel, "restaurant") { $0.inheriting("MiXedCaseApp.place") }
        ])
        assertNumberMigrations(changes, appLabel, 1)
        XCTAssertEqual((try operation(changes, appLabel, 0, 0) as CreateModel).model.name, "owner")
        XCTAssertEqual((try operation(changes, appLabel, 0, 1) as CreateModel).model.name, "place")
        XCTAssertEqual((try operation(changes, appLabel, 0, 2) as CreateModel).model.name, "restaurant")
        assertOperationTypes(changes, appLabel, 0, ["CreateModel", "CreateModel", "CreateModel"])
    }

    // test_multiple_bases
    /// Inheriting models doesn't move *_ptr fields into AddField operations.
    func test_bases_ofSeveralModelsAreCreatedFirst() throws {
        let modelA = autodetectorModel("app", "A", ["a_id": .auto()])
        let modelB = autodetectorModel("app", "B", ["b_id": .auto()])
        let inheriting = ["C", "D", "E"].map { name in autodetectorModel("app", name) { $0.inheriting("app.A", "app.B") } }
        let changes = try getChanges([], [modelA, modelB] + inheriting)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "app", 1)
        assertOperationTypes(changes, "app", 0, ["CreateModel", "CreateModel", "CreateModel", "CreateModel", "CreateModel"])
        for (index, name) in ["A", "B", "C", "D", "E"].enumerated() {
            XCTAssertEqual((try operation(changes, "app", 0, index) as CreateModel).model.name, name)
        }
    }

    // test_pk_fk_included
    /// A relation used as the primary key is kept as part of CreateModel.
    func test_primaryKeyRelation_staysInTheCreateModel() throws {
        let changes = try getChanges([], [Fixture.aardvarkPkFkAuthor, Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        let aardvark: CreateModel = try operation(changes, "testapp", 0, 1)
        XCTAssertEqual(aardvark.model.name, "Aardvark")
        XCTAssertEqual(aardvark.model.fields.names, ["id"])
    }

    // MARK: - D14: a typed current schema against a String history

    private let tool = Model("Tool").field("name", Field(String.self).primaryKey()).table("TOOL").with { $0.appLabel = "ztron" }

    private func assertNoChanges(_ before: Model, _ after: Model, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual([], after.issues, file: file, line: line)
        let changes = try getChanges([tool, before.with { $0.appLabel = "ztron" }], [tool, after.with { $0.appLabel = "ztron" }])
        XCTAssertTrue(changes.pairs.isEmpty, repr(changes), file: file, line: line)
    }

    // §4.1: a model whose name is its table's up to case takes Model(table); any other keeps its name.
    func test_typedModel_namedByItsTable_hasNoChanges() throws {
        try assertNoChanges(Model("Gallery").table("GALLERY").field("name", Field(String.self)),
                            Model(gallery).field(nameColumn))
        try assertNoChanges(Model("VisualMedia").table("VISUAL_MEDIA").field("title", .char(30)),
                            Model("VisualMedia").table(visualMedia).field(title, .char(30)))
        // The check sees a difference: without its table the String model is another table.
        let untabled = Model("Gallery").field("name", Field(String.self)).with { $0.appLabel = "ztron" }
        let typed = Model(gallery).field(nameColumn).with { $0.appLabel = "ztron" }
        XCTAssertFalse(try getChanges([tool, untabled], [tool, typed]).pairs.isEmpty)
    }

    // §9.4, question 4: typed indexes and constraints inside a model.
    func test_typedIndexesAndConstraints_haveNoChanges() throws {
        let string = Model("Gallery").table("GALLERY")
            .field("title", Field(String.self)).field("tool", Field(String.self)).field("tab", Field(String.self))
            .field("position", Field(Int.self))
            .index(Index("gallery_tool_tab_idx", on: "tool", "tab"))
            .constraint(.unique("gallery_title_uniq", ["title"], where: position >= 0))
            .constraint(.foreignKey("gallery_tool_fk", ["tool"], references: "TOOL", ["name"]))
        let typed = Model(gallery).field(title).field(toolName).field(tab).field(position)
            .index(Index("gallery_tool_tab_idx", on: toolName, tab))
            .constraint(.unique("gallery_title_uniq", title, where: position >= 0))
            .constraint(.foreignKey("gallery_tool_fk", [toolName], references: toolTable, [toolTable[nameColumn]]))
        try assertNoChanges(string, typed)
    }

    // §9.4, question 4: a model's typed keys, sets and foreign key.
    func test_typedKeysSetsAndForeignKey_haveNoChanges() throws {
        let string = Model("Gallery").table("GALLERY")
            .field("name", Field(String.self)).field("tool", Field(String.self)).field("tab", Field(String.self))
            .field("parent", Field.foreignKey("GALLERY").null())
            .primaryKey("name", "tool")
            .unique("gallery_name_tab_uniq", "name", "tab")
            .foreignKey("gallery_tool_fk", ["tool"], references: "TOOL", ["name"], onDelete: .cascade)
            .uniqueTogether("tool", "tab")
            .indexTogether("name", "tab")
            .orderWithRespectTo("parent")
        let typed = Model(gallery)
            .field(nameColumn).field(toolName).field(tab)
            .field(parent, .foreignKey(gallery).null())
            .primaryKey(nameColumn, toolName)
            .unique("gallery_name_tab_uniq", nameColumn, tab)
            .foreignKey("gallery_tool_fk", [toolName], references: toolTable, [nameColumn], onDelete: .cascade)
            .uniqueTogether(toolName, gallery[tab])
            .indexTogether(nameColumn, tab)
            .orderWithRespectTo(parent)
        try assertNoChanges(string, typed)
    }
}
