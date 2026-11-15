import XCTest
import SQLite
@testable import ZTronMigrations

/// Django renders a state into model classes to find these errors; `resolve()` finds them without.
class ProjectStateResolutionTests: XCTestCase {
    private let invalidBasesHint = "\nThis can happen if you are inheriting models from an app with migrations " +
        "(e.g. contrib.auth)\n in an app with no migrations; see " +
        "https://docs.djangoproject.com/en/6.1/topics/migrations/#dependencies for more"

    private func author() -> Model {
        stateModel("migrations", "Author", ["name": .text()])
    }

    private func publisher() -> Model {
        stateModel("migrations", "Publisher", ["name": .text()])
    }

    private func book() -> Model {
        stateModel("migrations", "Book", [
            "author": .foreignKey("migrations.Author").onDelete(.cascade),
            "publisher": .foreignKey("migrations.Publisher").onDelete(.cascade)
        ])
    }

    func test_resolve_marksTheStateAndSurvivesCopiesAndMutations() throws {
        var state = ProjectState(models: [author(), publisher(), book()])
        XCTAssertFalse(state.isResolved)
        try state.resolve()
        XCTAssertTrue(state.isResolved)
        var copy = state
        XCTAssertTrue(copy.isResolved)
        try copy.removeModel("migrations", "book")
        copy.addModel(stateModel("migrations", "Tag", ["id": .auto()]))
        XCTAssertTrue(copy.isResolved)
        XCTAssertFalse(ProjectState(models: [author()]).isResolved)
    }

    // Django: StateTests.test_dangling_references_throw_error
    func test_resolve_reportsDanglingReferences() throws {
        // Make a valid ProjectState and render it
        var valid = ProjectState(models: [author(), publisher(), book()])
        XCTAssertNoThrow(try valid.resolve())

        // now make an invalid one with a ForeignKey
        var invalid = ProjectState()
        invalid.addModel(book())
        assertThrows(
            "The field migrations.Book.author was declared with a lazy reference to 'migrations.author', but app " +
                "'migrations' doesn't provide model 'author'.\n" +
                "The field migrations.Book.publisher was declared with a lazy reference to 'migrations.publisher', " +
                "but app 'migrations' doesn't provide model 'publisher'.",
            try invalid.resolve()
        )
        XCTAssertFalse(invalid.isResolved)
        XCTAssertThrowsError(try invalid.resolve()) { error in
            guard case MigrationError.unresolvedRelation = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        // And now with multiple models and multiple fields: the messages are sorted.
        invalid.addModel(stateModel("migrations", "Article", ["writer": .foreignKey("Author")]))
        assertThrows(
            "The field migrations.Article.writer was declared with a lazy reference to 'migrations.author', but app " +
                "'migrations' doesn't provide model 'author'.\n" +
                "The field migrations.Book.author was declared with a lazy reference to 'migrations.author', but app " +
                "'migrations' doesn't provide model 'author'.\n" +
                "The field migrations.Book.publisher was declared with a lazy reference to 'migrations.publisher', " +
                "but app 'migrations' doesn't provide model 'publisher'.",
            try invalid.resolve()
        )
    }

    func test_resolve_reportsAnAppThatIsNotInstalled() throws {
        var state = ProjectState(models: [stateModel("migrations", "Book", ["author": .foreignKey("library.Author")])])
        assertThrows(
            "The field migrations.Book.author was declared with a lazy reference to 'library.author', but app " +
                "'library' isn't installed.",
            try state.resolve()
        )
    }

    func test_resolve_reportsDanglingForeignKeyConstraints() throws {
        var state = ProjectState(models: [
            stateModel("migrations", "Book", ["author": .integer()])
                .constraint(stateForeignKey("book_author_fk", ["author"], "Author", ["id"]))
        ])
        assertThrows(
            "The foreign key constraint migrations.Book.book_author_fk was declared with a lazy reference to " +
                "'migrations.author', but app 'migrations' doesn't provide model 'author'.",
            try state.resolve()
        )
        state.addModel(stateModel("migrations", "Author", ["id": .auto()]))
        XCTAssertNoThrow(try state.resolve())
    }

    // Django: StateTests.test_reference_mixed_case_app_label
    func test_resolve_acceptsAMixedCaseAppLabel() throws {
        var state = ProjectState(models: [
            stateModel("MiXedCase_migrations", "Author", ["id": .auto()]),
            stateModel("MiXedCase_migrations", "Book", ["author": .foreignKey("MiXedCase_migrations.Author")]),
            stateModel("MiXedCase_migrations", "Magazine", ["author": .foreignKey("Author"), "self": .foreignKey("self")])
        ])
        XCTAssertNoThrow(try state.resolve())
        XCTAssertEqual(3, state.models.count)
    }

    // Django: StateTests.test_real_apps
    func test_resolve_acceptsReferencesToRealApps() throws {
        let model = stateModel("migrations", "TestModel", ["ct": .foreignKey("contenttypes.ContentType")])
        // If we just stick it into an empty state it should fail
        var state = ProjectState(models: [model])
        XCTAssertThrowsError(try state.resolve())

        // If we include the real app it should succeed
        var withRealApp = ProjectState(models: [model], realApps: ["contenttypes"])
        XCTAssertNoThrow(try withRealApp.resolve())
        XCTAssertEqual(["migrations"], withRealApp.models.keys.map(\.app))

        // When the models of the real app are known, the model must be one of them.
        let contentType = stateModel("contenttypes", "ContentType", ["id": .auto()])
        var known = ProjectState(models: [model], realApps: ["contenttypes"], realModels: [contentType])
        XCTAssertNoThrow(try known.resolve())
        var unknown = ProjectState(models: [model], realApps: ["contenttypes"],
                                   realModels: [stateModel("contenttypes", "Other", ["id": .auto()])])
        assertThrows(
            "The field migrations.TestModel.ct was declared with a lazy reference to 'contenttypes.contenttype', but " +
                "app 'contenttypes' doesn't provide model 'contenttype'.",
            try unknown.resolve()
        )
    }

    // Django: ModelStateTests.test_repr
    func test_resolve_reportsBasesThatCannotBeResolved() throws {
        var state = ProjectState()
        state.addModel(stateModel("app", "Model", ["name": .char(1)]).inheriting("app.A", "app.B", "app.C"))
        assertThrows("Cannot resolve bases for [<ModelState: 'app.Model'>]" + invalidBasesHint, try state.resolve())
        XCTAssertThrowsError(try state.resolve()) { error in
            guard case MigrationError.invalidBases = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        XCTAssertFalse(state.isResolved)
    }

    // Django: StateTests.test_render_project_dependencies
    func test_resolve_followsBasesInAnyOrder() throws {
        let models = [
            stateModel("migrations", "A"),
            stateModel("migrations", "B").inheriting("migrations.A"),
            stateModel("migrations", "C").inheriting("B"),
            stateModel("migrations", "D").inheriting("migrations.a"),
            stateModel("migrations", "E").inheriting("migrations.B", "migrations.D"),
            stateModel("other", "F").inheriting("migrations.D")
        ]
        var ordered = ProjectState(models: models)
        XCTAssertNoThrow(try ordered.resolve())
        // Now make a copy of the project state and add models in a scrambled order
        var scrambled = ProjectState(models: [models[2], models[5], models[4], models[1], models[3], models[0]])
        XCTAssertNoThrow(try scrambled.resolve())
        XCTAssertTrue(scrambled.isResolved)
    }

    func test_resolve_reportsEveryModelBehindAMissingBaseOrACycle() throws {
        var state = ProjectState(models: [
            stateModel("migrations", "Root"),
            stateModel("migrations", "Child").inheriting("migrations.Missing"),
            stateModel("migrations", "Grandchild").inheriting("Child"),
            stateModel("migrations", "Loop").inheriting("self"),
            stateModel("migrations", "Fine").inheriting("Root")
        ])
        assertThrows(
            "Cannot resolve bases for [<ModelState: 'migrations.Child'>, <ModelState: 'migrations.Grandchild'>, " +
                "<ModelState: 'migrations.Loop'>]" + invalidBasesHint,
            try state.resolve()
        )
    }

    func test_resolve_acceptsBasesFromRealApps() throws {
        let child = stateModel("migrations", "Child").inheriting("auth.User")
        var unknownApp = ProjectState(models: [child])
        XCTAssertThrowsError(try unknownApp.resolve())
        var trusted = ProjectState(models: [child], realApps: ["auth"])
        XCTAssertNoThrow(try trusted.resolve())
        var known = ProjectState(models: [child], realApps: ["auth"], realModels: [stateModel("auth", "User")])
        XCTAssertNoThrow(try known.resolve())
        var other = ProjectState(models: [child], realApps: ["auth"], realModels: [stateModel("auth", "Group")])
        XCTAssertThrowsError(try other.resolve())
    }
}
