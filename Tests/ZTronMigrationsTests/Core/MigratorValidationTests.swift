import XCTest
import SQLite
@testable import ZTronMigrations

class MigratorValidationTests: XCTestCase {
    func test_validate_acceptsACoherentRegistry() {
        XCTAssertNoThrow(try Migrator().validate())
        XCTAssertNoThrow(try LoaderFixtures.basic.validate())
        XCTAssertNoThrow(try LoaderFixtures.squashedMultiApps(referencingSquashed: true).validate())
        XCTAssertNoThrow(try LoaderFixtures.basic
            .unmigrated("legacy", Model("Old").field("id", .auto()))
            .models("migrations", Model("Author").field("id", .auto()), Model("Book").field("id", .auto()))
            .validate())
    }

    func test_validate_refusesAMigrationRegisteredTwice() {
        let migrator = Migrator()
            .app("ztron", Migration("0001_initial"))
            .app("guides", Migration("0001_initial"))
            .app("ztron", Migration("0001_initial").after("guides", "0001_initial"))
        assertThrows("Migration ztron.0001_initial is registered more than once.", try migrator.validate())
        XCTAssertThrowsError(try migrator.validate()) { error in
            guard case .badMigration? = error as? MigrationError else {
                return XCTFail("expected badMigration, got \(error)")
            }
        }
    }

    func test_validate_refusesAnEmptyName() {
        assertThrows("A migration of app 'ztron' has an empty name.", try Migrator().app("ztron", Migration("")).validate())
    }

    // Counterpart of test_loader.py LoaderTests.test_ignore_files: Django does not load files whose
    // name starts with an underscore or a tilde. A registry cannot skip silently, so it refuses.
    func test_validate_refusesNamesDjangoWouldSkip() {
        assertThrows("Migration ztron._util has a name that starts with '_' or '~', which Django does not load.",
                     try Migrator().app("ztron", Migration("0001_initial"), Migration("_util")).validate())
        assertThrows("Migration ztron.~util has a name that starts with '_' or '~', which Django does not load.",
                     try Migrator().app("ztron", Migration("~util")).validate())
        XCTAssertNoThrow(try Migrator().app("ztron", Migration("0001_initial"), Migration("util_")).validate())
    }

    func test_validate_refusesAnEmptyAppLabel() {
        assertThrows("An app is registered with an empty label.", try Migrator().app("", Migration("0001")).validate())
        assertThrows("An app is registered with an empty label.", try Migrator().unmigrated("").validate())
    }

    func test_validate_refusesAHistoryTableTheBuilderCannotRender() {
        assertThrows("The history table name 'what?' must not be empty or contain '?'.",
                     try Migrator().historyTable("what?").validate())
        assertThrows("The history table name '' must not be empty or contain '?'.", try Migrator().historyTable("").validate())
        XCTAssertNoThrow(try Migrator().historyTable("django_migrations").validate())
    }

    func test_validate_refusesAnUnsetSwappableSetting() {
        let migrator = Migrator().app("shop", Migration("0001_initial").after(swappable: "USER"))
        assertThrows("Migration shop.0001_initial depends on the swappable setting 'USER', which was never given to " +
            "swappable(_:_:).", try migrator.validate())
        XCTAssertNoThrow(try migrator.swappable("USER", "accounts.Person").app("accounts", Migration("0001_initial"))
            .validate())
    }

    func test_validate_runsTheChecksOfModels() {
        let duplicate = Model("Gallery").field("name", .text()).field("name", .text())
        assertThrows("Found duplicate value name in CreateModel fields argument.",
                     try Migrator().models("ztron", duplicate).validate())
        assertThrows("Found duplicate value name in CreateModel fields argument.",
                     try Migrator().unmigrated("legacy", duplicate).validate())
        assertThrows("Conflicting 'gallery' models in application 'ztron'.",
                     try Migrator().models("ztron", Model("Gallery"), Model("GALLERY")).validate())
        XCTAssertNoThrow(try Migrator().models("ztron", Model("Gallery")).models("guides", Model("Gallery")).validate())
    }

    func test_validate_runsTheChecksOfOperations() {
        let migrator = Migrator().app("ztron", Migration("0001_initial"), Migration("0002_x").appending(StubInvalid()))
        assertThrows("StubInvalid is not a valid operation.", try migrator.validate())
    }

    func test_validate_reportsADependencyOnAMissingMigration() {
        let migrator = Migrator().app("ztron", Migration("0002_x").after("0001_initial"))
        assertThrows("Migration ztron.0002_x dependencies reference nonexistent parent node ('ztron', '0001_initial')",
                     try migrator.validate())
    }

    func test_validate_reportsACycle() {
        let migrator = Migrator().app("ztron", Migration("0001").after("0002"), Migration("0002").after("0001"))
        assertThrows("ztron.0001, ztron.0002", try migrator.validate())
    }

    func test_validate_reportsOperationsThatDoNotFitTheState() {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").creating("Gallery", "id"),
            Migration("0002_x").after("0001_initial").appending(StubDeleteModel(name: "Tool"))
        )
        assertThrows("No installed app with label 'ztron' has a model named 'Tool'.", try migrator.validate())
    }

    func test_registeredMigrations_sortByNameWithinRegistrationOrder() {
        let migrator = Migrator()
            .app("b", Migration("0002"), Migration("0001"))
            .unmigrated("legacy")
            .app("a", [Migration]())
            .unmigrated("older")
        XCTAssertEqual(["b", "a"], migrator.registeredMigrations.map(\.app))
        XCTAssertEqual([["0001", "0002"], []], migrator.registeredMigrations.map { $0.migrations.map(\.name) })
        XCTAssertEqual(["legacy", "older"], migrator.unmigratedAppLabels)
    }

    func test_dependencyKeys_resolveSwappableSettings() {
        let migrator = Migrator().swappable("USER", "accounts.Person")
        let migration = Migration("0001").after("0000").after(swappable: "USER").after(swappable: "OTHER").bound(to: "shop")
        XCTAssertEqual([MigrationKey("shop", "0000"), MigrationKey("accounts", "__first__")],
                       migrator.dependencyKeys(of: migration))
    }
}
