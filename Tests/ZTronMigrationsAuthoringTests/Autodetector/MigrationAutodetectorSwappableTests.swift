import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ports the tests for swappable models of django/tests/migrations/test_autodetector.py
// (AutodetectorTests), under the names in the comments.
//
// Django reads which model fills a swappable slot from `settings.AUTH_USER_MODEL`; here the
// autodetector is given the settings (`Migrator.swappable(_:_:)`). A model Django takes for swappable
// because it inherits from `AbstractBaseUser` says so itself here.

class MigrationAutodetectorSwappableTests: AutodetectorTestCase {
    private let setting = "AUTH_USER_MODEL"

    private func swappableUser(_ app: String, _ name: String, _ fields: KeyValuePairs<String, Field>,
                               bases: [String] = []) -> Model {
        autodetectorModel(app, name, fields) { model in
            model.swappable("AUTH_USER_MODEL").with { $0.bases = bases }
        }
    }

    // test_swappable
    func test_swappable_foreignKeyDependsOnTheSetting() throws {
        let changes = try getChanges([Fixture.customUser], [Fixture.customUser, Fixture.authorWithCustomUser],
                                     swappables: [setting: "thirdapp.CustomUser"])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Author")
        assertMigrationDependencies(changes, "testapp", 0, [("__setting__", "AUTH_USER_MODEL")])
        try skipUnlessOperationsReduce()
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
    }

    // test_swappable_lowercase
    func test_swappable_foreignKeyInLowerCaseDependsOnTheSetting() throws {
        let modelState = autodetectorModel("testapp", "Document", [
            "id": .auto(), "owner": .foreignKey("auth.user").onDelete(.cascade)
        ])
        let changes = try getChanges([], [modelState], swappables: [setting: "auth.User"])
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as CreateModel).model.name, "Document")
        assertMigrationDependencies(changes, "testapp", 0, [("__setting__", "AUTH_USER_MODEL")])
        try skipUnlessOperationsReduce()
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
    }

    // test_swappable_changed
    func test_swappable_changedSettingAltersTheForeignKey() throws {
        let before = makeProjectState([Fixture.customUser, Fixture.authorWithUser])
        let after = makeProjectState([Fixture.customUser, Fixture.authorWithCustomUser])
        let autodetector = MigrationAutodetector(from: before, to: after, questioner: ScriptedQuestioner(),
                                                 infersDependencies: true, swappables: [setting: "thirdapp.CustomUser"])
        let changes = try autodetector.detectChanges()
        // Right number/type of migrations?
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["AlterField"])
        let operation: AlterField = try operation(changes, "testapp", 0, 0)
        XCTAssertEqual([operation.modelName, operation.name], ["author", "user"])
        XCTAssertEqual(operation.field.relation?.to, "thirdapp.CustomUser")
    }

    // test_swappable_first_inheritance
    /// Swappable models get their CreateModel first.
    func test_swappable_modelThatSaysSoIsCreatedFirst() throws {
        let changes = try getChanges([], [Fixture.customUser, Fixture.aardvark])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "thirdapp", 1)
        assertOperationTypes(changes, "thirdapp", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "thirdapp", 0, 0) as CreateModel).model.name, "CustomUser")
        XCTAssertEqual((try operation(changes, "thirdapp", 0, 1) as CreateModel).model.name, "Aardvark")
    }

    // test_swappable_first_setting
    /// Swappable models get their CreateModel first.
    func test_swappable_modelASettingNamesIsCreatedFirst() throws {
        let changes = try getChanges([], [Fixture.customUserNoInherit, Fixture.aardvark],
                                     swappables: [setting: "thirdapp.CustomUser"])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "thirdapp", 1)
        assertOperationTypes(changes, "thirdapp", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "thirdapp", 0, 0) as CreateModel).model.name, "CustomUser")
        XCTAssertEqual((try operation(changes, "thirdapp", 0, 1) as CreateModel).model.name, "Aardvark")
    }

    // test_circular_dependency_swappable
    /// #23322 - The dependency resolver knows to explicitly resolve swappable models.
    func test_swappable_circularDependencyIsResolvedThroughTheSetting() throws {
        let tenant = swappableUser("a", "Tenant", [
            "id": .auto(), "primary_address": .foreignKey("b.Address").onDelete(.cascade)
        ])
        let address = autodetectorModel("b", "Address", [
            "id": .auto(), "tenant": .foreignKey("a.Tenant").onDelete(.cascade)
        ])
        let changes = try getChanges([], [address, tenant], swappables: [setting: "a.Tenant"])

        // Right number/type of migrations?
        assertNumberMigrations(changes, "a", 2)
        assertOperationTypes(changes, "a", 0, ["CreateModel"])
        assertOperationTypes(changes, "a", 1, ["AddField"])
        assertMigrationDependencies(changes, "a", 0, [])
        assertMigrationDependencies(changes, "a", 1, [("a", "auto_1"), ("b", "auto_1")])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "b", 1)
        assertMigrationDependencies(changes, "b", 0, [("__setting__", "AUTH_USER_MODEL")])
        try skipUnlessOperationsReduce()
        assertOperationTypes(changes, "b", 0, ["CreateModel"])
    }

    // test_circular_dependency_swappable2
    /// #23322 - The dependency resolver knows to explicitly resolve swappable models but with the
    /// swappable not being the first migrated model.
    func test_swappable_circularDependencyIsResolvedWhenTheSwappableComesSecond() throws {
        let address = autodetectorModel("a", "Address", [
            "id": .auto(), "tenant": .foreignKey("b.Tenant").onDelete(.cascade)
        ])
        let tenant = swappableUser("b", "Tenant", [
            "id": .auto(), "primary_address": .foreignKey("a.Address").onDelete(.cascade)
        ])
        let changes = try getChanges([], [address, tenant], swappables: [setting: "b.Tenant"])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "a", 2)
        assertOperationTypes(changes, "a", 0, ["CreateModel"])
        assertOperationTypes(changes, "a", 1, ["AddField"])
        assertMigrationDependencies(changes, "a", 0, [])
        assertMigrationDependencies(changes, "a", 1, [("__setting__", "AUTH_USER_MODEL"), ("a", "auto_1")])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "b", 1)
        assertMigrationDependencies(changes, "b", 0, [("a", "auto_1")])
        try skipUnlessOperationsReduce()
        assertOperationTypes(changes, "b", 0, ["CreateModel"])
    }

    // test_circular_dependency_swappable_self
    /// #23322 - The dependency resolver knows to explicitly resolve swappable models.
    func test_swappable_foreignKeyToItselfAddsNoDependency() throws {
        let person = autodetectorModel("a", "Person", [
            "id": .auto(), "parent1": .foreignKey("a.Person").onDelete(.cascade)
        ])
        let changes = try getChanges([], [person], swappables: [setting: "a.Person"])
        // Right number/type of migrations?
        assertNumberMigrations(changes, "a", 1)
        assertMigrationDependencies(changes, "a", 0, [])
        try skipUnlessOperationsReduce()
        assertOperationTypes(changes, "a", 0, ["CreateModel"])
    }

    // test_swappable_circular_multi_mti
    func test_swappable_modelIsCreatedAfterTheBasesItInheritsFrom() throws {
        let parent = autodetectorModel("a", "Parent", ["user": .foreignKey("a.User").onDelete(.cascade)])
        let child = autodetectorModel("a", "Child") { $0.inheriting("a.Parent") }
        let user = swappableUser("a", "User", [:], bases: ["a.Child"])
        let changes = try getChanges([], [parent, child, user], swappables: [setting: "a.User"])
        assertNumberMigrations(changes, "a", 1)
        assertOperationTypes(changes, "a", 0, ["CreateModel", "CreateModel", "CreateModel", "AddField"])
    }
}
