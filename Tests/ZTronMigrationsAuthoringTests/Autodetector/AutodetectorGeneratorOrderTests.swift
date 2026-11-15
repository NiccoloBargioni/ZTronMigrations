import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// What the autodetector does when nothing tells it what depends on what, which is the default
/// (design V1): the operations keep the order of the generators, every app gets one migration chained
/// to its leaf, and no migration depends on another app.
///
/// The first four tests are the rows of the table in design 4.9: the situations inside one app in
/// which Django needs its sort, and what happens here without a declaration. The second row no
/// longer goes wrong: what a generated column needs of its own table is always derived.
class AutodetectorGeneratorOrderTests: AutodetectorTestCase {
    private func autodetector(_ before: [Model], _ after: [Model]) -> MigrationAutodetector {
        MigrationAutodetector(from: makeProjectState(before), to: makeProjectState(after), questioner: ScriptedQuestioner())
    }

    private func createdModels(_ changes: Changes, _ app: String) -> [String?] {
        (changes[app]?.first?.operationList.list ?? []).map { ($0 as? CreateModel)?.model.name }
    }

    /// Row 1: `CreateModel` can precede the model it refers to. Django's derivation puts the author
    /// first (test_pk_fk_included, test_bases_first).
    func test_newModel_canPrecedeTheModelItsPrimaryKeyOrItsBasesReferTo() throws {
        var changes = try autodetector([], [Fixture.aardvarkPkFkAuthor, Fixture.authorName]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual(createdModels(changes, "testapp"), ["Aardvark", "Author"])

        changes = try autodetector([], [Fixture.aardvarkBasedOnAuthor, Fixture.authorName]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual(createdModels(changes, "testapp"), ["Aardvark", "Author"])
    }

    /// Row 2: by name the `AddField` of a generated column would precede the column it uses. No
    /// declaration could put that right, so the order comes from the column's SQL, as in Django's
    /// derivation: the surname is added first (test_add_field_before_generated_field).
    func test_generatedColumn_followsTheColumnItUses() throws {
        let generated = Field.generated(sql("lower(\"name\") || lower(\"surname\")"), as: .char(30), stored: true)
        let initialState = autodetectorModel("testapp", "Author", ["name": .char(20)])
        let updatedState = autodetectorModel("testapp", "Author", [
            "name": .char(20), "surname": .char(20), "lower_full_name": generated
        ])
        let changes = try autodetector([initialState], [updatedState]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddField", "AddField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as AddField).name, "surname")
        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as AddField).name, "lower_full_name")
    }

    /// Row 3: `RemoveField` precedes `AlterOrderWithRespectTo`. Django's derivation unsets the order
    /// first (test_remove_alter_order_with_respect_to).
    func test_orderWithRespectTo_isUnsetAfterItsFieldIsRemoved() throws {
        let changes = try autodetector([Fixture.book, Fixture.authorWithBookOrderWrt], [Fixture.authorName]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "AlterOrderWithRespectTo"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RemoveField(modelName: "author", name: "book"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1),
                       AlterOrderWithRespectTo(name: "author", orderWithRespectTo: nil))
    }

    /// Row 4: `DeleteModel` precedes the `RemoveField` of a foreign key to the model. Django's
    /// derivation removes the field first (test_foreign_key_removed_before_target_model).
    func test_deletedModel_precedesTheRemovalOfAForeignKeyToIt() throws {
        let changes = try autodetector([Fixture.authorWithPublisher, Fixture.publisher], [Fixture.authorName]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["DeleteModel", "RemoveField"])
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as DeleteModel).name, "Publisher")
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), RemoveField(modelName: "author", name: "publisher"))
    }

    /// What the order of the generators guarantees on its own: every `CreateModel` ahead of the
    /// foreign keys between the new models, which the optimizer then folds back in where it can.
    func test_newModels_withForeignKeysBetweenThemNeedNoDeclaration() throws {
        let changes = try autodetector([], [Fixture.authorWithPublisher, Fixture.publisherWithAuthor]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel", "AddField"])
        XCTAssertEqual(createdModels(changes, "testapp").prefix(2), ["Author", "Publisher"])
        assertMigrationDependencies(changes, "testapp", 0, [])
    }

    /// Django makes the `CreateModel` operations of the managed models first and of the unmanaged ones
    /// second, and puts each in front of the list.
    func test_newUnmanagedModels_areCreatedInFrontOfTheManagedOnes() throws {
        let unmanaged = ["Zebra", "Yak"].map { autodetectorModel("testapp", $0, ["id": .auto()]) { $0.unmanaged() } }
        let changes = try autodetector([], unmanaged + [Fixture.publisher, Fixture.authorEmpty]).detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual(createdModels(changes, "testapp"), ["Yak", "Zebra", "Author", "Publisher"])
    }

    func test_everyApp_getsOneMigrationThatDependsOnNoOtherApp() throws {
        // With Django's derivation these circular foreign keys split the other app in two
        // (test_circular_fk_dependency).
        let changes = try autodetector([], [Fixture.authorWithBook, Fixture.book, Fixture.publisherWithBook]).detectChanges()
        XCTAssertEqual(changes.keys, ["otherapp", "testapp"])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel", "CreateModel"])
        assertMigrationDependencies(changes, "testapp", 0, [])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        assertMigrationDependencies(changes, "otherapp", 0, [])
    }

    func test_everyApp_isChainedToItsLeafAndNothingElse() throws {
        let graph = MigrationGraph<Void>()
        try graph.addNode(MigrationKey("testapp", "0001_initial"), ())
        try graph.addNode(MigrationKey("otherapp", "0001_initial"), ())
        try graph.addNode(MigrationKey("otherapp", "0002_pony"), ())
        try graph.addDependency(nil, MigrationKey("otherapp", "0002_pony"), MigrationKey("otherapp", "0001_initial"))
        // The author gains a foreign key to the book of the other app, the book loses its own to the author.
        let changes = try autodetector([Fixture.authorName, Fixture.book], [Fixture.authorWithBook, Fixture.bookWithNoAuthor])
            .changes(graph: graph)
        XCTAssertEqual(changes["testapp"]?.map(\.name), ["0002_author_book"])
        assertMigrationDependencies(changes, "testapp", 0, [("testapp", "0001_initial")])
        XCTAssertEqual(changes["otherapp"]?.map(\.name), ["0003_remove_book_author"])
        assertMigrationDependencies(changes, "otherapp", 0, [("otherapp", "0002_pony")])
    }
}
