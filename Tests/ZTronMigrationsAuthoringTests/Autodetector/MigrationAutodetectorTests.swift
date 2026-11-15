import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ports django/tests/migrations/test_autodetector.py (AutodetectorTests), under the names in the
// comments. The ports are spread over this file and its neighbours:
//
//   MigrationAutodetectorTests            naming, numbering, trimming and migration dependencies
//   MigrationAutodetectorFieldTests       fields
//   MigrationAutodetectorModelTests       models, their relations and their bases
//   MigrationAutodetectorOptionTests      tables, options, unique_together and order_with_respect_to
//   MigrationAutodetectorIndexTests       indexes and constraints
//   MigrationAutodetectorSwappableTests   swappable models
//
// Every port runs with `RelationalDependencies` on, because Django's expectations are the order and
// the dependencies its own derivation produces.
//
// What Django has no test for, or does not have at all, is tested beside the ports:
//
//   AutodetectorGeneratorOrderTests       no provider: the order of the generators (design 4.9)
//   DeclaredDependenciesTests             the table that translates the client's declarations
//   RelationalDependenciesTests           Django's dependency lists, operation by operation
//   MigrationAutodetectorExtensionTests   triggers and views (design 4.11)
//   MigrationAutodetectorArrangeTests     errors, the entry point, apps without an initial migration
//   MigrationAutodetectorRelationTests    foreign key constraints and index_together
//   AutodetectorConvergenceTests          generated migrations, applied, leave nothing to detect
//
// Of the 163 tests of AutodetectorTests, 122 are ported. The other 41 are left out for one of four
// reasons; two of the four have no test here.
//
// ORM (27): the test is about a feature of Django's ORM that this package has no counterpart for.
//   auto_now and auto_now_add:
//     test_add_date_fields_with_auto_now_not_asking_for_default
//     test_add_date_fields_with_auto_now_add_not_asking_for_null_addition
//     test_add_date_fields_with_auto_now_add_asking_for_default
//   many-to-many fields and their through models:
//     test_renamed_referenced_m2m_model_case, test_rename_m2m_through_model,
//     test_swappable_many_to_many_model_case, test_add_many_to_many, test_alter_many_to_many,
//     test_create_with_through_model, test_create_with_through_model_separate_apps,
//     test_many_to_many_removed_before_through_model, test_many_to_many_removed_before_through_model_2,
//     test_m2m_w_through_multistep_remove, test_concrete_field_changed_to_many_to_many,
//     test_many_to_many_changed_to_concrete_field, test_m2m_target_change_generates_remove_and_add,
//     test_alter_unique_together_fk_to_m2m
//   proxy models:
//     test_proxy_fk_dependency, test_proxy, test_proxy_non_model_parent, test_proxy_custom_pk,
//     test_proxy_to_mti_with_fk_to_proxy, test_proxy_to_mti_with_fk_to_proxy_proxy,
//     test_alter_model_options_proxy, test_proxy_bases_first
//   managers:
//     test_alter_model_managers
//   the validation attributes of a constraint (violation_error_code, violation_error_message), the
//   only difference Django's AlterConstraint is generated for without a renamed field:
//     test_alter_constraint
//
// PYTHON (14): the test is about how Python values are deconstructed and compared.
//   test_supports_functools_partial, test_foreign_object_from_to_fields_list,
//   test_identical_regex_doesnt_alter, test_different_regex_does_alter,
//   test_alter_regex_string_to_compiled_regex, test_add_constraints_with_dict_keys,
//   test_custom_deconstructible, test_deconstruct_field_kwarg, test_deconstructible_list,
//   test_deconstructible_tuple, test_deconstructible_dict, test_nested_deconstructible_objects,
//   test_deconstruct_type, test_add_custom_fk_with_hardcoded_to
//
// BACKEND (0) and DEVIATION-Vn (0): no test is left out for a difference between database backends
// or for a numbered deviation of the design. Where a deviation changes what a port asserts, the port
// says so: V9 (a foreign key's column is named after its field) in the tests with `db_column`.
//
// Adapted rather than left out: test_rename_foreign_object_fields uses a foreign key constraint where
// Django uses a ForeignObject; test_new_model and test_empty_unique_together drop what they say about
// managers and about the three ways Python spells an empty unique_together; the swappable tests name
// the setting in the autodetector's arguments instead of overriding settings.AUTH_USER_MODEL.
// MigrationSuggestNameTests, the other class of Django's file, belongs to Migration.suggestName.

private func key(_ app: String, _ name: String) -> MigrationKey {
    MigrationKey(app, name)
}

class MigrationAutodetectorTests: AutodetectorTestCase {
    private func graph(_ nodes: [MigrationKey], _ dependencies: [(child: MigrationKey, parent: MigrationKey)] = []) throws
        -> MigrationGraph<Void> {
        let graph = MigrationGraph<Void>()
        for node in nodes {
            try graph.addNode(node, ())
        }
        for dependency in dependencies {
            try graph.addDependency(dependency.child, dependency.child, dependency.parent)
        }
        return graph
    }

    private func autodetector(_ before: [Model], _ after: [Model]) -> MigrationAutodetector {
        MigrationAutodetector(from: makeProjectState(before), to: makeProjectState(after), questioner: ScriptedQuestioner(),
                              infersDependencies: true)
    }

    // test_arrange_for_graph
    /// Tests auto-naming of migrations for graph matching.
    func test_arrangeForGraph_numbersAndNamesAfterTheLeaves() throws {
        // Make a fake graph
        let graph = try graph(
            [key("testapp", "0001_initial"), key("testapp", "0002_foobar"), key("otherapp", "0001_initial")],
            [(key("testapp", "0002_foobar"), key("testapp", "0001_initial")),
             (key("testapp", "0002_foobar"), key("otherapp", "0001_initial"))]
        )
        // Use project state to make a new migration change set
        let autodetector = autodetector([Fixture.publisher, Fixture.otherPony],
                                        [Fixture.authorEmpty, Fixture.publisher, Fixture.otherPony, Fixture.otherStable])
        var changes = try autodetector.detectChanges()
        // Run through arrange_for_graph
        changes = autodetector.arrangeForGraph(changes, graph, initialApps: [])
        // Make sure there's a new name, deps match, etc.
        XCTAssertEqual(dependencies(try XCTUnwrap(changes["testapp"]?.first)), ["(testapp, 0002_foobar)"])
        XCTAssertEqual(dependencies(try XCTUnwrap(changes["otherapp"]?.first)), ["(otherapp, 0001_initial)"])
        XCTAssertEqual(changes["testapp"]?.first?.name, "0003_author")
        XCTAssertEqual(changes["otherapp"]?.first?.name, "0002_stable")
    }

    // test_arrange_for_graph_with_multiple_initial
    func test_arrangeForGraph_namesEveryMigrationOfANewAppInitial() throws {
        // Make a fake graph.
        let graph = MigrationGraph<Void>()
        // Use project state to make a new migration change set.
        let autodetector = autodetector([], [Fixture.authorWithBook, Fixture.book, Fixture.attribution])
        var changes = try autodetector.detectChanges()
        changes = autodetector.arrangeForGraph(changes, graph, initialApps: ["otherapp", "testapp"])

        let other = try XCTUnwrap(changes["otherapp"])
        XCTAssertEqual(other.map(\.name), ["0001_initial", "0002_initial"])
        XCTAssertEqual(dependencies(other[0]), [])
        XCTAssertEqual(Set(dependencies(other[1])), ["(testapp, 0001_initial)", "(otherapp, 0001_initial)"])
        let testapp = try XCTUnwrap(changes["testapp"])
        XCTAssertEqual(testapp.map(\.name), ["0001_initial"])
        XCTAssertEqual(dependencies(testapp[0]), ["(otherapp, 0001_initial)"])
    }

    // test_trim_apps
    /// Trim does not remove dependencies but does remove unwanted apps.
    func test_trimToApps_keepsDependenciesAndDropsOtherApps() throws {
        // Use project state to make a new migration change set
        let autodetector = autodetector([], [Fixture.authorEmpty, Fixture.otherPony, Fixture.otherStable,
                                             Fixture.thirdThing])
        var changes = try autodetector.detectChanges()
        // Run through arrange_for_graph
        let graph = MigrationGraph<Void>()
        changes = autodetector.arrangeForGraph(changes, graph, initialApps: ["testapp", "otherapp", "thirdapp"])
        changes.update("testapp", default: []) { $0[0].dependencies.append(.migration(key("otherapp", "0001_initial"))) }
        changes = autodetector.trimToApps(changes, ["testapp"])
        // Make sure there's the right set of migrations
        XCTAssertEqual(changes["testapp"]?.first?.name, "0001_initial")
        XCTAssertEqual(changes["otherapp"]?.first?.name, "0001_initial")
        XCTAssertFalse(changes.contains("thirdapp"))
    }

    // test_custom_migration_name
    /// Tests custom naming of migrations for graph matching.
    func test_arrangeForGraph_usesAGivenName() throws {
        // Make a fake graph
        let graph = try graph(
            [key("testapp", "0001_initial"), key("testapp", "0002_foobar"), key("otherapp", "0001_initial")],
            [(key("testapp", "0002_foobar"), key("testapp", "0001_initial"))]
        )
        // Use project state to make a new migration change set
        let autodetector = autodetector([], [Fixture.authorEmpty, Fixture.otherPony, Fixture.otherStable])
        var changes = try autodetector.detectChanges()
        // Run through arrange_for_graph
        let migrationName = "custom_name"
        changes = autodetector.arrangeForGraph(changes, graph, migrationName: migrationName, initialApps: [])
        // Make sure there's a new name, deps match, etc.
        XCTAssertEqual(changes["testapp"]?.first?.name, "0003_\(migrationName)")
        XCTAssertEqual(dependencies(try XCTUnwrap(changes["testapp"]?.first)), ["(testapp, 0002_foobar)"])
        XCTAssertEqual(changes["otherapp"]?.first?.name, "0002_\(migrationName)")
        XCTAssertEqual(dependencies(try XCTUnwrap(changes["otherapp"]?.first)), ["(otherapp, 0001_initial)"])
    }

    // test_parse_number
    func test_parseNumber_readsTheLeadingOrTheSquashedNumber() {
        let tests: [(String, Int?)] = [
            ("no_number", nil),
            ("0001_initial", 1),
            ("0002_model3", 2),
            ("0002_auto_20380101_1112", 2),
            ("0002_squashed_0003", 3),
            ("0002_model2_squashed_0003_other4", 3),
            ("0002_squashed_0003_squashed_0004", 4),
            ("0002_model2_squashed_0003_other4_squashed_0005_other6", 5),
            ("0002_custom_name_20380101_1112_squashed_0003_model", 3),
            ("2_squashed_4", 4)
        ]
        for (migrationName, expectedNumber) in tests {
            XCTAssertEqual(MigrationAutodetector.parseNumber(migrationName), expectedNumber, migrationName)
        }
    }

    // test_first_dependency
    /// A dependency to an app with no migrations uses `__first__`.
    func test_detectChanges_dependsOnTheFirstMigrationOfAnAppWithoutAny() throws {
        // Load graph
        let graph = MigrationGraph<Void>()
        var after = makeProjectState([Fixture.bookMigrationsFk])
        after.realApps = ["migrations"]
        let autodetector = MigrationAutodetector(from: makeProjectState([]), to: after, questioner: ScriptedQuestioner(),
                                                 infersDependencies: true)
        let changes = try autodetector.detectChanges(graph: graph)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertMigrationDependencies(changes, "otherapp", 0, [("migrations", "__first__")])
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        let operation: CreateModel = try operation(changes, "otherapp", 0, 0)
        XCTAssertEqual(operation.model.name, "Book")
    }

    // test_last_dependency
    /// A dependency to an app with existing migrations uses the last migration of that app.
    func test_detectChanges_dependsOnTheLastMigrationOfAnAppWithSome() throws {
        // Load graph
        let graph = try graph([key("migrations", "0001_initial"), key("migrations", "0002_second")],
                              [(key("migrations", "0002_second"), key("migrations", "0001_initial"))])
        var after = makeProjectState([Fixture.bookMigrationsFk])
        after.realApps = ["migrations"]
        let autodetector = MigrationAutodetector(from: makeProjectState([]), to: after, questioner: ScriptedQuestioner(),
                                                 infersDependencies: true)
        let changes = try autodetector.detectChanges(graph: graph)
        // Right number/type of migrations?
        assertNumberMigrations(changes, "otherapp", 1)
        assertMigrationDependencies(changes, "otherapp", 0, [("migrations", "0002_second")])
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        let operation: CreateModel = try operation(changes, "otherapp", 0, 0)
        XCTAssertEqual(operation.model.name, "Book")
    }
}
