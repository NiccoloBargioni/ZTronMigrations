import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ports the index and constraint tests of django/tests/migrations/test_autodetector.py
// (AutodetectorTests), under the names in the comments. Conditions are SQL here, where Django builds
// them from `Q` objects.

class MigrationAutodetectorIndexTests: AutodetectorTestCase {
    // test_create_model_with_indexes
    /// Test creation of new model with indexes already defined.
    func test_index_ofANewModelIsFoldedIntoItsCreateModel() throws {
        let addedIndex = Index("create_model_with_indexes_idx", on: "name")
        let author = autodetectorModel("otherapp", "Author", ["id": .auto(), "name": .char(200)]) { $0.index(addedIndex) }
        let changes = try getChanges([], [author])
        // Right number of migrations?
        XCTAssertEqual(changes["otherapp"]?.count, 1)
        XCTAssertEqual((try operation(changes, "otherapp", 0, 0) as CreateModel).model.name, "Author")
        try skipUnlessOperationsReduce()
        // Right number of actions?
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        XCTAssertEqual((try operation(changes, "otherapp", 0, 0) as CreateModel).model.indexes, [addedIndex])
    }

    // test_add_indexes
    /// Test change detection of new indexes.
    func test_index_addedBecomesAnAddIndex() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.book], [Fixture.authorEmpty, Fixture.bookIndexes])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AddIndex"])
        let addedIndex = Index("book_title_author_idx", on: "author", "title")
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), AddIndex(modelName: "book", index: addedIndex))
    }

    // test_remove_indexes
    /// Test change detection of removed indexes.
    func test_index_removedBecomesARemoveIndex() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookIndexes], [Fixture.authorEmpty, Fixture.book])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["RemoveIndex"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), RemoveIndex(modelName: "book", name: "book_title_author_idx"))
    }

    // test_remove_field_with_model_options
    func test_index_andConstraintAreRemovedBeforeTheForeignKeyOfADeletedModel() throws {
        let beforeState = [
            autodetectorModel("testapp", "Animal"),
            autodetectorModel("testapp", "Dog", [
                "name": .char(100), "animal": .foreignKey("testapp.Animal").onDelete(.cascade)
            ]) { $0.index(Index("animal_name_idx", on: "animal", "name")).unique("animal_name_idx", "animal", "name") }
        ]
        let changes = try getChanges(beforeState, [])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0,
                             ["RemoveIndex", "RemoveConstraint", "RemoveField", "DeleteModel", "DeleteModel"])
    }

    // test_remove_field_with_remove_index_or_constraint_dependency
    func test_constraint_isRemovedBeforeTheForeignKeyItNames() throws {
        let beforeState = [
            autodetectorModel("testapp", "Category"),
            autodetectorModel("testapp", "Model", [
                "date": .date(), "category": .foreignKey("testapp.Category").onDelete(.setNull).null()
            ]) { $0.unique("unique_category_for_date", "date", "category") }
        ]
        let changes = try getChanges(beforeState, [autodetectorModel("testapp", "Model", ["date": .date()])])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveConstraint", "RemoveField", "DeleteModel"])
    }

    // test_rename_indexes
    func test_index_renamedBecomesARenameIndex() throws {
        let bookRenamedIndexes = autodetectorModel("otherapp", "Book", [
            "id": .auto(), "author": .foreignKey("testapp.Author").onDelete(.cascade), "title": .char(200)
        ]) { $0.index(Index("renamed_book_title_author_idx", on: "author", "title")) }
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookIndexes], [Fixture.authorEmpty, bookRenamedIndexes])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["RenameIndex"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       RenameIndex(modelName: "book", newName: "renamed_book_title_author_idx",
                                   oldName: "book_title_author_idx"))
    }

    // test_order_fields_indexes
    /// Test change detection of reordering of fields in indexes.
    func test_index_withReorderedFieldsIsRemovedAndAdded() throws {
        let changes = try getChanges([Fixture.authorEmpty, Fixture.bookIndexes],
                                     [Fixture.authorEmpty, Fixture.bookUnorderedIndexes])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["RemoveIndex", "AddIndex"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0), RemoveIndex(modelName: "book", name: "book_title_author_idx"))
        let addedIndex = Index("book_author_title_idx", on: "title", "author")
        XCTAssertEqual(try operation(changes, "otherapp", 0, 1), AddIndex(modelName: "book", index: addedIndex))
    }

    // test_add_index_with_new_model
    func test_index_followsTheForeignKeyToANewModel() throws {
        let bookWithIndexTitleAndPony = autodetectorModel("otherapp", "Book", [
            "id": .auto(), "title": .char(200), "pony": .foreignKey("otherapp.Pony").onDelete(.cascade)
        ]) { $0.index(Index("index_title_pony", on: "title", "pony")) }
        let changes = try getChanges([Fixture.bookWithNoAuthor], [bookWithIndexTitleAndPony, Fixture.otherPony])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel", "AddField", "AddIndex"])
    }
}

// MARK: - Constraints

class MigrationAutodetectorConstraintTests: AutodetectorTestCase {
    private let nameContainsBob = Constraint.check("name_contains_bob", sql("\"name\" LIKE '%Bob%'"))

    private var authorNameCheckConstraint: Model {
        autodetectorModel("testapp", "Author", ["id": .auto(), "name": .char(200)]) { $0.constraint(nameContainsBob) }
    }

    // test_create_model_with_check_constraint
    /// Test creation of new model with constraints already defined.
    func test_constraint_ofANewModelIsFoldedIntoItsCreateModel() throws {
        let author = autodetectorModel("otherapp", "Author", ["id": .auto(), "name": .char(200)]) {
            $0.constraint(nameContainsBob)
        }
        let changes = try getChanges([], [author])
        // Right number of migrations?
        XCTAssertEqual(changes["otherapp"]?.count, 1)
        XCTAssertEqual((try operation(changes, "otherapp", 0, 0) as CreateModel).model.name, "Author")
        try skipUnlessOperationsReduce()
        // Right number of actions?
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        XCTAssertEqual((try operation(changes, "otherapp", 0, 0) as CreateModel).model.constraints, [nameContainsBob])
    }

    // test_add_constraints
    /// Test change detection of new constraints.
    func test_constraint_addedBecomesAnAddConstraint() throws {
        let changes = try getChanges([Fixture.authorName], [authorNameCheckConstraint])
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AddConstraint"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), AddConstraint(modelName: "author", constraint: nameContainsBob))
    }

    // test_add_constraints_with_new_model
    func test_constraint_followsTheForeignKeyToANewModel() throws {
        let bookWithUniqueTitleAndPony = autodetectorModel("otherapp", "Book", [
            "id": .auto(), "title": .char(200), "pony": .foreignKey("otherapp.Pony").onDelete(.cascade)
        ]) { $0.unique("unique_title_pony", "title", "pony") }
        let changes = try getChanges([Fixture.bookWithNoAuthor], [bookWithUniqueTitleAndPony, Fixture.otherPony])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel", "AddField", "AddConstraint"])
    }

    // test_remove_constraints
    /// Test change detection of removed constraints.
    func test_constraint_removedBecomesARemoveConstraint() throws {
        let changes = try getChanges([authorNameCheckConstraint], [Fixture.authorName])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveConstraint"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RemoveConstraint(modelName: "author", name: "name_contains_bob"))
    }

    // test_constraint_dropped_and_recreated
    func test_constraint_changedIsDroppedAndRecreated() throws {
        let alteredConstraint = Constraint.check("name_contains_bob", sql("\"name\" LIKE '%bob%'"))
        let authorNameCheckConstraintLowercased = authorNameCheckConstraint.with { $0.constraints = [alteredConstraint] }
        let changes = try getChanges([authorNameCheckConstraint], [authorNameCheckConstraintLowercased])

        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["RemoveConstraint", "AddConstraint"])
        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RemoveConstraint(modelName: "author", name: "name_contains_bob"))
        XCTAssertEqual(try operation(changes, "testapp", 0, 1), AddConstraint(modelName: "author", constraint: alteredConstraint))
    }
}
