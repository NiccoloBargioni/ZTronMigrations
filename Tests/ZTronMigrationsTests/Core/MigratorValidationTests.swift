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

    // §7.1: a typed history table that is not plain records S1, keeps the default and nothing traps.
    func test_validate_refusesATypedHistoryTableThatIsNotPlain() {
        let history = Table("django_migrations"), app = SQLite.Expression<String>("app")
        let cases: [(Table, String)] = [
            (Table("django_migrations", database: "aux"), #"SELECT * FROM "aux"."django_migrations""#),
            (history.alias("h"), #"SELECT * FROM "django_migrations" AS "h""#),
            (history.filter(app == "a?b"), #"SELECT * FROM "django_migrations" WHERE ("app" = 'a?b')"#),
            (history.filter(SQLite.Expression<Bool>(literal: "x = ?")), #"SELECT * FROM "django_migrations" WHERE x = ?"#),
            (history.select(app), #"SELECT "app" FROM "django_migrations""#),
            (history.order(app), #"SELECT * FROM "django_migrations" ORDER BY "app""#),
            (history.limit(1), #"SELECT * FROM "django_migrations" LIMIT 1"#),
            (history.join(Table("other"), on: app == Table("other")[app]),
             #"SELECT * FROM "django_migrations" INNER JOIN "other" ON ("app" = "other"."app")"#)
        ]
        for (table, sql) in cases {
            let message = "\(pythonRepr(sql)) does not name a history table: a history table is named by a plain " +
                "Table(name), without a database, an alias or a clause."
            let migrator = Migrator().historyTable(table)
            XCTAssertEqual([message], migrator.issues)
            XCTAssertEqual("ztron_migrations", migrator.historyTableName)
            assertThrows(message, try migrator.validate())
            XCTAssertThrowsError(try migrator.validate()) { error in
                guard case .badMigration? = error as? MigrationError else {
                    return XCTFail("expected badMigration, got \(error)")
                }
            }
        }
    }

    // §7.1: a `?` or an empty name lowers, and the String form's check refuses it.
    func test_validate_leavesTheNameOfATypedHistoryTableToTheStringCheck() {
        assertThrows("The history table name 'what?' must not be empty or contain '?'.",
                     try Migrator().historyTable(Table("what?")).validate())
        assertThrows("The history table name '' must not be empty or contain '?'.", try Migrator().historyTable(Table("")).validate())
        XCTAssertEqual([], Migrator().historyTable(Table("what?")).issues)
    }

    // §7.1: a typed swappable records S1, S4 or S5 and sets nothing; a `?` or an empty name lowers.
    func test_validate_refusesATypedSwappableThatIsNotOneReference() {
        let notPlain = "'SELECT * FROM \"Person\" AS \"p\"' does not name a model: a model is named by a plain Table(name), " +
            "without a database, an alias or a clause."
        let cases: [(Migrator, [String])] = [
            (Migrator().swappable("USER", Table("Person").alias("p"), app: "people"), [notPlain]),
            (Migrator().swappable("USER", Table("auth.User"), app: "people"),
             ["The model name 'auth.User' contains '.', which a reference reads as 'app.Model'."]),
            (Migrator().swappable("USER", Table("Person"), app: "a.b"),
             ["'a.b' is not an app label: a label is not empty and contains no '.'."]),
            (Migrator().swappable("USER", Table("Person"), app: ""),
             ["'' is not an app label: a label is not empty and contains no '.'."])
        ]
        for (migrator, issues) in cases {
            XCTAssertEqual(issues, migrator.issues)
            XCTAssertEqual([:], migrator.routing.swappables)
            XCTAssertEqual([], migrator.typedSwappables)
            assertThrows(issues[0], try migrator.validate())
        }
        XCTAssertEqual(["USER": "people.Wh?o"], Migrator().swappable("USER", Table("Wh?o"), app: "people").routing.swappables)
        XCTAssertEqual(["USER": "people."], Migrator().swappable("USER", Table(""), app: "people").routing.swappables)
        XCTAssertEqual(["people."], Migrator().swappable("USER", Table(""), app: "people").typedSwappables)
    }

    // §7.3: the first issue is thrown before the checks of the history table and the apps.
    func test_validate_throwsTheFirstIssueFirst() {
        let unset = Migrator().app("shop", Migration("0001_initial").after(swappable: "USER"))
        let migrator = unset.swappable("USER", Table("Person"), app: "")
        assertThrows("'' is not an app label: a label is not empty and contains no '.'.", try migrator.validate())
        let two = migrator.historyTable(Table("h", database: "aux"))
        XCTAssertEqual(2, two.issues.count)
        assertThrows("'' is not an app label: a label is not empty and contains no '.'.", try two.validate())
    }

    // §7.1, D2: validate() looks the model of a typed swappable up in the declared models and the state.
    func test_validate_refusesATypedSwappableThatNamesNoModel() {
        let history = Migrator().app("ztron", Migration("0001_initial").createModel(Model("Person").field("id", .auto())))
        assertThrows("No installed app with label 'ztron' has a model named 'nobody'.",
                     try history.swappable("USER", Table("Nobody"), app: "ztron").validate())
        XCTAssertNoThrow(try history.swappable("USER", Table("PERSON"), app: "ztron").validate())
        XCTAssertNoThrow(try Migrator().models("people", Model("Person")).swappable("USER", Table("Person"), app: "people")
            .validate())
        XCTAssertNoThrow(try Migrator().swappable("USER", "ztron.Nobody").validate())
        assertThrows("No installed app with label 'ztron' has a model named 'nobody'.",
                     try history.swappable("USER", Table("Nobody"), app: "ztron").swappable("USER", "ztron.Person").validate())
    }

    // §10, question 14: validate() looks up the model of every trigger, declared or migrated, typed or String,
    // among the models and the views of its app.
    func test_validate_looksUpTheModelOfEveryTrigger() {
        let media = Table("VISUAL_MEDIA"), name = SQLite.Expression<String>("name")
        func sql(_ trigger: String) -> String {
            media.createTrigger(trigger, .before, .insert) { raise(.ignore) }
        }
        let declared = Migrator().models("ztron", Model("VisualMedia").table("VISUAL_MEDIA"))
        assertThrows("No installed app with label 'ztron' has a model named 'visual_media'.",
                     try declared.trigger("ztron", "t", on: media, .before, .insert) { raise(.ignore) }.validate())
        assertThrows("No installed app with label 'ztron' has a model named 'nobody'.",
                     try declared.trigger("ztron", "t", on: "Nobody", sql("t")).validate())
        XCTAssertNoThrow(try declared.trigger("ztron", "t", on: "VisualMedia", sql("t")).validate())
        XCTAssertNoThrow(try Migrator().models("guides", Model("Guide"))
            .trigger("ztron", "t", on: Table("Guide"), app: "guides", .before, .insert) { raise(.ignore) }.validate())
        XCTAssertNoThrow(try declared.view("ztron", View("v"), media.select(name)).trigger("ztron", "t", on: "V", sql("t"))
            .validate())
        XCTAssertNoThrow(try Migrator().unmigrated("legacy", Model("Old")).trigger("ztron", "t", on: "legacy.Old", sql("t"))
            .validate())
        let migrated = Migrator().app("ztron", Migration("0001_initial")
            .createModel(Model("Gallery").field("id", .auto()))
            .createView("v", View("v").create(Table("Gallery").select(name)))
            .createTrigger("t", on: "Gallery", sql("t"))
            .createTrigger("u", on: "v", sql("u")))
        XCTAssertNoThrow(try migrated.trigger("ztron", "w", on: "Gallery", sql("w")).trigger("ztron", "x", on: "V", sql("x"))
            .validate())
        let dangling = Migrator().app("ztron", Migration("0001_initial").createTrigger("t", on: "Nobody", sql("t")))
        assertThrows("No installed app with label 'ztron' has a model named 'nobody'.", try dangling.validate())
        assertThrows("No installed app with label 'nowhere' has a model named 'x'.",
                     try declared.trigger("ztron", "t", on: "nowhere.X", sql("t")).validate())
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

    // §4.y: the issues of a typed model reach validate() through Migrator.models and createModel.
    func test_validate_runsTheChecksOfTypedModels() {
        let gallery = Table("GALLERY"), title = SQLite.Expression<String>("title")
        let model = Model(gallery).field(title).foreignKey("fk", [title], references: Table("TOOL", database: "aux"), [title])
        let message = "'SELECT * FROM \"aux\".\"TOOL\"' does not name a model: a model is named by a plain Table(name), " +
            "without a database, an alias or a clause."
        assertThrows(message, try Migrator().models("ztron", model).validate())
        assertThrows(message, try Migrator().unmigrated("legacy", model).validate())
        assertThrows(message, try Migrator().app("ztron", Migration("0001_initial").createModel(model)).validate())
        XCTAssertNoThrow(try Migrator().models("ztron", Model(gallery).field(title)).validate())
    }

    // D7: validate() renders the state, as Django's StateApps does, so a dangling reference in any
    // migration is found before the first one is applied.
    func test_validate_resolvesLazyReferences() throws {
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(Model("Label").field("id", .auto())),
            Migration("0002_g").after("0001_initial").addField("Label", "g", .foreignKey("Nope").null())
        )
        let message = "The field ztron.Label.g was declared with a lazy reference to 'ztron.nope', but app 'ztron' " +
            "doesn't provide model 'nope'."
        assertThrows(message, try migrator.validate())
        let db = try Connection()
        assertThrows(message, try migrator.migrate(db, "ztron", to: "0001"))
        XCTAssertEqual(0, try db.scalar("SELECT count(*) FROM sqlite_master") as? Int64)
    }

    // D7: a declared trigger or view that could never migrate is refused before any verb runs.
    func test_validate_runsTheChecksOfDeclaredTriggersAndViews() {
        let galleries = Table("GALLERY"), name = SQLite.Expression<String>("name")
        let triggerSQL = galleries.createTrigger("forbid_empty_name", .before, .insert, when: NEW[name] == "") {
            raise(.abort, "a gallery needs a name")
        }
        let viewSQL = View("gallery_summary").create(galleries.select(name))
        XCTAssertNoThrow(try Migrator()
            .models("ztron", Model("Gallery"))
            .trigger("ztron", "forbid_empty_name", on: "Gallery", triggerSQL)
            .view("ztron", "gallery_summary", viewSQL, dependsOn: ["Gallery"])
            .validate())
        assertThrows("The trigger name 'what?' contains '?', which cannot be written into a schema statement.",
                     try Migrator().trigger("ztron", "what?", on: "Gallery", triggerSQL).validate())
        assertThrows("A trigger needs a name.", try Migrator().trigger("ztron", "", on: "Gallery", triggerSQL).validate())
        assertThrows("The trigger 'forbid_empty_name' needs the model it is on.",
                     try Migrator().trigger("ztron", "forbid_empty_name", on: "", triggerSQL).validate())
        assertThrows("The statement of trigger 'other' does not create it: it does not mention that name.",
                     try Migrator().trigger("ztron", "other", on: "Gallery", triggerSQL).validate())
        assertThrows("The view 'gallery_summary' needs the statement that creates it.",
                     try Migrator().view("ztron", "gallery_summary", " ").validate())
        assertThrows("A view needs a name.", try Migrator().view("ztron", "", viewSQL).validate())
        // The typed forms lower their empty names as the String forms take them.
        assertThrows("A trigger needs a name.", try Migrator().trigger("ztron", "", on: galleries, .before, .insert) {
            raise(.abort, "a gallery needs a name")
        }.validate())
        assertThrows("A view needs a name.", try Migrator().view("ztron", View(""), galleries.select(name)).validate())
        XCTAssertNoThrow(try Migrator()
            .models("ztron", Model("Gallery"))
            .trigger("ztron", "forbid_empty_name", on: galleries, .before, .insert, when: NEW[name] == "") {
                raise(.abort, "a gallery needs a name")
            }
            .view("ztron", View("gallery_summary"), galleries.select(name), dependsOn: [galleries])
            .validate())
    }

    // §6.3: a typed trigger or view that cannot be read leaves its issues and declares nothing, and
    // validate() throws the first before it checks the history table.
    func test_validate_throwsTheIssueOfATypedTriggerOrView() {
        let galleries = Table("GALLERY"), name = SQLite.Expression<String>("name")
        let migrator = Migrator()
            .historyTable("what?")
            .trigger("ztron", "t", on: galleries.alias("g"), .before, .insert) { raise(.ignore) }
            .view("ztron", View("v?"), galleries.select(name))
            .trigger("ztron", "valid", on: galleries, .before, .insert) { raise(.ignore) }
        let message = "'SELECT * FROM \"GALLERY\" AS \"g\"' does not name a model: a model is named by a plain " +
            "Table(name), without a database, an alias or a clause."
        assertThrows(message, try migrator.validate())
        XCTAssertEqual([message, "The view name 'v?' contains '?', which cannot be written into a schema statement."],
                       migrator.issues)
        XCTAssertEqual(["valid"], migrator.apps.flatMap(\.triggers).map(\.name))
        XCTAssertEqual([], migrator.apps.flatMap(\.views).map(\.name))
    }

    func test_validate_runsTheChecksOfOperations() {
        let migrator = Migrator().app("ztron", Migration("0001_initial"), Migration("0002_x").appending(StubInvalid()))
        assertThrows("StubInvalid is not a valid operation.", try migrator.validate())
    }

    // §2.3: what a typed verb could not read fails registration, alone or nested.
    func test_validate_refusesAnInvalidDeclaration() {
        let invalid = InvalidDeclaration("The model name 'a.b' contains '.', which a reference reads as 'app.Model'.")
        let alone = Migrator().app("ztron", Migration("0001_initial").appending(invalid))
        assertThrows(invalid.message, try alone.validate())
        let nested = Migrator().app("ztron", Migration("0001_initial").separate(state: Operations().appending(invalid)))
        assertThrows(invalid.message, try nested.validate())
    }

    // §7.3: the migrator's own issues come first, before the history table and every app.
    func test_validate_throwsTheFirstIssueOfTheMigrator() {
        let migrator = Migrator().historyTable("what?").app("", Migration("0001")).with {
            $0.issues = ["first", "second"]
        }
        assertThrows("first", try migrator.validate())
        assertThrows("first", try migrator.validateDeclarations())
        XCTAssertNoThrow(try Migrator().with { $0.issues = [] }.validate())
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
