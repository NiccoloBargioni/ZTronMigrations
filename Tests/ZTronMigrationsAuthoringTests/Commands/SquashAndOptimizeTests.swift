import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// Ported from Django 6.1.3: the SquashMigrationsTests and OptimizeMigrationTests of
// tests/migrations/test_commands.py, through the author instead of the command line (the command
// line has its own in CommandLineTests). Not ported: the tests about `.py` file headers, `black`
// and manual porting of functions (PYTHON).
class SquashAndOptimizeTests: XCTestCase {
    private let tool = Model("Tool").field("name", .char(40))
    private var files: MemoryFiles!
    private var output: BufferedOutput!

    override func setUp() {
        super.setUp()
        files = MemoryFiles()
        output = BufferedOutput()
    }

    /// Three migrations of one app, and one of another that the second depends on.
    private var history: Migrator {
        Migrator()
            .app("people", Migration("0001_initial").initial().createModel(Model("Person").field("name", .char(40))))
            .app(
                "ztron",
                Migration("0001_initial").initial().createModel(tool),
                Migration("0002_tool_rating").after("0001_initial").after("people", "0001_initial")
                    .after(swappable: "AUTH_USER_MODEL")
                    .addField("Tool", "rating", .float().null()),
                Migration("0003_tool_stars").after("0002_tool_rating").after("people", "0001_initial")
                    .addField("Tool", "stars", .integer().default(0))
            )
            .swappable("AUTH_USER_MODEL", "people.Person")
    }

    private func author(_ migrator: Migrator, verbosity: Int = 1) -> MigrationAuthor {
        migrator.authoring().writing("ztron", to: URL(fileURLWithPath: "/unused"), extending: "ZTronSchema")
            .files(files).output(output, verbosity: verbosity).withoutHeader()
    }

    private func message(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) -> String {
        do {
            try body()
            XCTFail("expected an error", file: file, line: line)
            return ""
        } catch MigrationError.command(let message, _) {
            return message
        } catch {
            return "\(type(of: error)): \(error)"
        }
    }

    // MARK: - Squashing

    // Django: SquashMigrationsTests.test_squashmigrations_squashes, test_squashmigrations_optimizes
    func test_squash_writesOneOptimizedMigration() throws {
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0003_tool_stars"), try author(history).squash("ztron", through: "0003"))
        XCTAssertEqual("""
            Will squash the following migrations:
             - 0001_initial
             - 0002_tool_rating
             - 0003_tool_stars
            Optimizing...
              Optimized from 3 operations to 1 operations.
            Created new squashed migration ztron/0001_squashed_0003_tool_stars.swift
              You should commit this migration but leave the old ones in place;
              the new migration will be used for new installs. Once you are sure
              all instances of the codebase have applied the migrations you squashed,
              you can delete them.

            """, output.text)
        let source = try XCTUnwrap(files.read("0001_squashed_0003_tool_stars.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".replacing(\"0001_initial\", \"0002_tool_rating\", \"0003_tool_stars\")"), source)
        XCTAssertTrue(source.contains(".initial()"), source)
        // Every dependency of the first migration, and those on other apps of the rest, once each.
        XCTAssertEqual(1, source.components(separatedBy: ".after(\"people\", \"0001_initial\")").count - 1, source)
        XCTAssertEqual(1, source.components(separatedBy: ".after(swappable: \"AUTH_USER_MODEL\")").count - 1, source)
        XCTAssertFalse(source.contains(".after(\"0001_initial\")"), source)
        XCTAssertEqual(1, source.components(separatedBy: ".createModel(").count - 1, source)
        XCTAssertFalse(source.contains(".addField("), source)
        XCTAssertEqual(["ztron/0001_squashed_0003_tool_stars.swift", "ztron/Migrations.swift"], files.names)
    }

    // Django: SquashMigrationsTests.test_squashmigrations_doesnt_optimize
    func test_squash_keepsTheOperationsWithoutOptimizing() throws {
        try author(history).withoutOptimizing().squash("ztron", through: "0002")
        XCTAssertTrue(output.text.contains("(Skipping optimization.)\n"), output.text)
        let source = try XCTUnwrap(files.read("0001_squashed_0002_tool_rating.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".addField("), source)
    }

    // Django: SquashMigrationsTests.test_squashed_name_with_start_migration_name, test_squashed_name_without_start_migration_name
    func test_squash_namesTheResult() throws {
        let quiet = author(history, verbosity: 0)
        XCTAssertEqual(MigrationKey("ztron", "0002_tool_rating_squashed_0003_tool_stars"),
                       try quiet.squash("ztron", from: "0002", through: "0003"))
        XCTAssertEqual(MigrationKey("ztron", "0002_both"), try quiet.named("both").squash("ztron", from: "0002", through: "0003"))
        XCTAssertEqual(MigrationKey("ztron", "0001_everything"), try quiet.named("everything").squash("ztron", through: "0003"))
        // A squash that starts later is not the app's initial migration, and keeps its own start's dependencies.
        let source = try XCTUnwrap(files.read("0002_both.swift", app: "ztron"))
        XCTAssertFalse(source.contains(".initial()"), source)
        XCTAssertTrue(source.contains(".after(\"0001_initial\")"), source)
        XCTAssertEqual("", output.text)
    }

    // Django: SquashMigrationsTests.test_squashmigrations_invalid_start, test_squashmigrations_nonexistent_app_label,
    // test_squashmigrations_app_name_specified_as_label, test_squashed_name_exists
    func test_squash_refusesWhatItCannotSquash() throws {
        let quiet = author(history.unmigrated("legacy", Model("Old")), verbosity: 0)
        XCTAssertEqual(
            "The migration 'ztron.0003_tool_stars' cannot be found. Maybe it comes after the migration " +
                "'ztron.0002_tool_rating'?\nHave a look at:\n  showmigrations ztron\nto debug this issue.",
            message { try quiet.squash("ztron", from: "0003", through: "0002") }
        )
        XCTAssertEqual("No installed app with label 'nope'.", message { try quiet.squash("nope", through: "0001") })
        XCTAssertEqual("App 'legacy' does not have migrations (so squashmigrations on it makes no sense)",
                       message { try quiet.squash("legacy", through: "0001") })
        XCTAssertEqual("More than one migration matches '000' in app 'ztron'. Please be more specific.",
                       message { try quiet.squash("ztron", through: "000") })
        XCTAssertEqual("Cannot find a migration matching 'zzz' from app 'ztron'.",
                       message { try quiet.squash("ztron", through: "zzz") })
        XCTAssertEqual([], files.names)
        try quiet.squash("ztron", through: "0002")
        XCTAssertEqual("Migration 0001_squashed_0002_tool_rating already exists. Use a different name.",
                       message { try quiet.squash("ztron", through: "0002") })
        XCTAssertEqual("Migration 0001_initial already exists. Use a different name.",
                       message { try quiet.named("initial").squash("ztron", through: "0002") })
    }

    func test_squash_needsATypeToExtend() {
        let nowhere = history.authoring().files(files)
        XCTAssertEqual("No type to extend with the migrations of app 'ztron'. Name one with writing(_:to:extending:).",
                       message { try nowhere.squash("ztron", through: "0002") })
        XCTAssertEqual([], files.names)
    }

    func test_squash_writesNothingUnderADryRun() throws {
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_tool_rating"),
                       try author(history, verbosity: 0).dryRun().squash("ztron", through: "0002"))
        XCTAssertEqual([], files.names)
    }

    func test_squash_rehearsesTheResult() {
        // The second migration removes a column that was never there, so the squash cannot apply.
        let broken = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0002_broken").after("0001_initial").removeField("Tool", "rating")
        )
        let text = message { try author(broken, verbosity: 0).withoutOptimizing().squash("ztron", through: "0002") }
        XCTAssertTrue(text.hasPrefix("Migration ztron.0001_squashed_0002_broken does not apply: operation 2 " +
                                     "(Remove field rating from Tool) failed: "), text)
        XCTAssertTrue(text.hasSuffix(" Nothing was written."), text)
        XCTAssertEqual([], files.names)
    }

    // D12: a self reference by name follows a rename the squash folds into the model's creation.
    func test_squash_foldsARenameIntoASelfReferencingModel() throws {
        let renamed = Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("GALLERY").table("GALLERY").field("parent", .foreignKey("GALLERY").null())),
            Migration("0002_rename").after("0001_initial")
                .renameModel("GALLERY", to: "PICTURE").alterModelTable("PICTURE", to: "PICTURE")
        )
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_rename"),
                       try author(renamed, verbosity: 0).squash("ztron", through: "0002"))
        let source = try XCTUnwrap(files.read("0001_squashed_0002_rename.swift", app: "ztron"))
        XCTAssertEqual(1, source.components(separatedBy: ".createModel(").count - 1, source)
        XCTAssertTrue(source.contains("Model(\"PICTURE\")"), source)
        XCTAssertTrue(source.contains(".table(\"PICTURE\")"), source)
        XCTAssertTrue(source.contains(".foreignKey(\"ztron.PICTURE\")"), source)
        XCTAssertFalse(source.contains("GALLERY"), source)
        XCTAssertFalse(source.contains(".renameModel("), source)
    }

    // §5.2: the optimizer folds the typed rename into the model's creation, unless an operation between
    // them names the model.
    func test_squash_foldsATypedRenameIntoTheModelsCreation() throws {
        let gallery = Model("GALLERY").table("GALLERY").field("name", .char(40))
        let rename = Migration("0002_rename").after("0001_initial").renameModel(Table("GALLERY"), to: Table("PICTURE"))
        let alone = Migrator().app("ztron", Migration("0001_initial").initial().createModel(gallery), rename)
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_rename"), try author(alone, verbosity: 0).squash("ztron", through: "0002"))
        let source = try XCTUnwrap(files.read("0001_squashed_0002_rename.swift", app: "ztron"))
        XCTAssertEqual(1, source.components(separatedBy: ".createModel(").count - 1, source)
        XCTAssertTrue(source.contains(".createModel(Model(\"PICTURE\")"), source)
        XCTAssertTrue(source.contains(".table(\"PICTURE\")"), source)
        XCTAssertFalse(source.contains("GALLERY"), source)

        files = MemoryFiles()
        let between = Migrator().app("ztron", Migration("0001_initial").initial().createModel(gallery)
            .createModel(Model("TOOL").table("TOOL").field("gallery", .foreignKey("GALLERY"))), rename)
        _ = try author(between, verbosity: 0).squash("ztron", through: "0002")
        let four = try XCTUnwrap(files.read("0001_squashed_0002_rename.swift", app: "ztron"))
        XCTAssertEqual(2, four.components(separatedBy: ".createModel(").count - 1, four)
        XCTAssertTrue(four.contains(".renameModel(\"GALLERY\", to: \"PICTURE\")"), four)
        XCTAssertTrue(four.contains(".alterModelTable(\"PICTURE\", to: \"PICTURE\")"), four)
    }

    // §6.6: a typed runSQL with several statements and a reverse is written as the list form, which
    // builds the operation the history holds.
    func test_squash_writesTypedRunSQLAsAList() throws {
        let galleries = Table("GALLERY"), title = SQLite.Expression<String>("title")
        let welcome = Migration("0002_welcome").after("0001_initial")
            .runSQL(statements: galleries.insert(title <- "Welcome"), galleries.insert(title <- "Hello"),
                    reverse: [galleries.filter(title == "Welcome").delete()])
        let history = Migrator().app("ztron", Migration("0001_initial").initial()
            .createModel(Model("GALLERY").table("GALLERY").field("title", .char(40))), welcome)
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_welcome"),
                       try author(history, verbosity: 0).squash("ztron", through: "0002"))
        let source = try XCTUnwrap(files.read("0001_squashed_0002_welcome.swift", app: "ztron"))
        XCTAssertTrue(source.contains(#"""
                    .runSQL(bound: [
                        ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Welcome"]),
                        ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Hello"])
                    ], reverse: [
                        ("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])
                    ])
            """#), source)
        // The written call, as the file holds it, builds the operation of the history.
        let written = Operations()
            .runSQL(bound: [
                ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Welcome"]),
                ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Hello"])
            ], reverse: [
                ("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])
            ])
        XCTAssertTrue(sameOperations(welcome.operationList.list, written.list))
    }

    // MARK: - Optimizing

    // Django: OptimizeMigrationTests.test_optimizemigration_check, test_no_optimization_possible
    func test_optimize_rewritesAMigrationInPlace() throws {
        let verbose = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool).addField("Tool", "rating", .float().null())
        )
        XCTAssertTrue(try author(verbose).dryRun().optimize("ztron", "0001"))
        XCTAssertEqual([], files.names)
        XCTAssertTrue(try author(verbose).optimize("ztron", "0001"))
        XCTAssertEqual("""
            Optimizing from 2 operations to 1 operations.
            Optimizing from 2 operations to 1 operations.
            Optimized migration ztron/0001_initial.swift

            """, output.text)
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "ztron"))
        XCTAssertFalse(source.contains(".addField("), source)
        XCTAssertFalse(try author(history, verbosity: 0).optimize("ztron", "0002"))
    }

    // Django: OptimizeMigrationTests.test_app_without_migrations, test_ambigious_prefix, test_unknown_prefix
    func test_optimize_refusesWhatItCannotFind() {
        let quiet = author(history.unmigrated("legacy", Model("Old")), verbosity: 0)
        XCTAssertEqual("App 'legacy' does not have migrations.", message { try quiet.optimize("legacy", "0001") })
        XCTAssertEqual("No installed app with label 'nope'.", message { try quiet.optimize("nope", "0001") })
        XCTAssertEqual("More than one migration matches '000' in app 'ztron'. Please be more specific.",
                       message { try quiet.optimize("ztron", "000") })
        XCTAssertEqual("Cannot find a migration matching 'zzz' from app 'ztron'.", message { try quiet.optimize("ztron", "zzz") })
    }

    // §7.3: squash and optimize throw the issue of a typed dependency, after their app check and before
    // they look the migration up.
    func test_squashAndOptimize_throwTheIssueOfATypedDependency() {
        let issue = "'SELECT * FROM \"Tool\" AS \"t\"' does not name a model: a model is named by a plain Table(name), " +
            "without a database, an alias or a clause."
        let typed = author(history.models("ztron", tool)).depending("ztron", Table("Tool").alias("t"), on: "ztron", Table("Tool"))
        XCTAssertEqual("MigrationError: \(issue)", message { _ = try typed.squash("ztron", through: "0002") })
        XCTAssertEqual("MigrationError: \(issue)", message { _ = try typed.optimize("ztron", "0002") })
        XCTAssertEqual("MigrationError: \(issue)", message { _ = try typed.optimize("ztron", "zzz") })
        XCTAssertEqual("No installed app with label 'nope'.", message { _ = try typed.optimize("nope", "0001") })
        XCTAssertEqual([], files.names)
    }

    // MARK: - Rehearsing

    func test_rehearse_appliesEveryMigrationInMemory() throws {
        try history.authoring().rehearse()
        let broken = Migrator().app("ztron", Migration("0001_initial").runSQL("CREATE TABLE"))
        XCTAssertThrowsError(try broken.authoring().rehearse())
    }
    // MARK: - Views with triggers

    // The squash is rehearsed on a schema that holds a trigger on a view.
    func test_squash_rehearsesARangeThatStartsAfterATriggerOnAView() throws {
        let history = Migrator().app(
            "ztron",
            ViewDependents.initial,
            Migration("0002_tool").after("0001_initial").createModel(tool),
            Migration("0003_tool_rating").after("0002_tool").addField("Tool", "rating", .float().null())
        )
        XCTAssertEqual(MigrationKey("ztron", "0002_tool_squashed_0003_tool_rating"),
                       try author(history).squash("ztron", from: "0002", through: "0003"))
    }

    // SQLite drops a view's triggers with it, so the optimizer cannot drop a view together with its
    // deletion across a trigger on the view: the trigger would be left on a view that never exists.
    func test_squash_keepsAViewThatATriggerIsOn() throws {
        let initial = Migration("0001_initial").initial().createModel(ViewDependents.gallery)
            .createView("names", ViewDependents.namesSQL(), dependsOn: ["Gallery"])
            .createTrigger("names_insert", on: "names", ViewDependents.namesInsert)
        let deleted = Migrator().app("ztron", initial, Migration("0002_delete_names").after("0001_initial").deleteView("names"))
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_delete_names"),
                       try author(deleted).squash("ztron", through: "0002"))
        let recreated = Migrator().app("ztron", initial, Migration("0002_names").after("0001_initial")
            .deleteView("names").createView("names", ViewDependents.namesSQL(changed: true), dependsOn: ["Gallery"]))
        XCTAssertEqual(MigrationKey("ztron", "0001_squashed_0002_names"),
                       try author(recreated).squash("ztron", through: "0002"))
        let source = try XCTUnwrap(files.read("0001_squashed_0002_names.swift", app: "ztron"))
        let create = try XCTUnwrap(source.range(of: ".createView(\"names\""))
        let trigger = try XCTUnwrap(source.range(of: ".createTrigger(\"names_insert\""))
        XCTAssertLessThan(create.lowerBound, trigger.lowerBound, source)
    }
}

class RehearsalTests: XCTestCase {
    private func state(after migrations: Migration...) throws -> ProjectState {
        try migrations.reduce(ProjectState()) { try $1.mutateState($0) }
    }

    private let initial = Migration("0001_initial").bound(to: "ztron")
        .createModel(Model("Tool").field("name", .char(40)).field("size", .integer()).indexTogether("name", "size"))
        .createTrigger("tool_guard", on: "Tool",
                       "CREATE TRIGGER \"tool_guard\" BEFORE DELETE ON \"ztron_tool\" BEGIN SELECT 1; END")
        .createView("tool_names", "CREATE VIEW \"tool_names\" AS SELECT \"name\" FROM \"ztron_tool\"")

    func test_run_buildsTheStateAndSkipsSQLAndCode() throws {
        struct Unreachable: Error {}
        let next = Migration("0002_tool_rating").bound(to: "ztron").after("0001_initial")
            .addField("Tool", "rating", .float().null())
            .runSQL("this is not SQL")
            .runSwift { _ in throw Unreachable() }
        try Rehearsal.run([next], from: state(after: initial))
        try Rehearsal.run([], from: state(after: initial))
    }

    // The old schema is built views first: a trigger on a view needs the view to exist.
    func test_run_buildsAViewBeforeTheTriggerOnIt() throws {
        let next = Migration("0002_tool").bound(to: "ztron").after("0001_initial").createModel(Model("Tool"))
        try Rehearsal.run([next], from: state(after: ViewDependents.initial.bound(to: "ztron")))
    }

    func test_run_followsTheStateAnOperationAccountsFor() throws {
        // Neither statement can run here, but both say what they do to the schema, and the
        // operations after them rely on it: widening a column remakes the table and copies it.
        let next = Migration("0002_raw").bound(to: "ztron").after("0001_initial")
            .runSQL("this is not SQL", state: Operations().addField("Tool", "rating", .float().null()))
            .separate(database: Operations().runSQL("nor is this"),
                      state: Operations().addField("Tool", "stars", .integer().default(0)))
            .alterField("Tool", "rating", .float().default(1.5))
            .alterField("Tool", "stars", .bigInteger().default(0))
        try Rehearsal.run([next], from: state(after: initial))
    }

    func test_run_appliesTheMigrationsInDependencyOrder() throws {
        let rating = Migration("0002_tool_rating").bound(to: "ztron").after("0001_initial")
            .addField("Tool", "rating", .float().null())
        let renamed = Migration("0003_rename").bound(to: "ztron").after("0002_tool_rating")
            .renameField("Tool", "rating", to: "stars")
        // Given backwards, they still apply: the second needs the column the first adds.
        try Rehearsal.run([renamed, rating], from: state(after: initial))
    }

    func test_run_reportsTheOperationThatFails() throws {
        let broken = Migration("0002_broken").bound(to: "ztron").removeField("Tool", "rating")
        XCTAssertThrowsError(try Rehearsal.run([broken], from: state(after: initial))) { error in
            guard case MigrationError.command(let message, _) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(message.hasPrefix(
                "Migration ztron.0002_broken does not apply: operation 1 (Remove field rating from Tool) failed: "
            ), message)
        }
    }

    func test_run_reportsAReferenceThatCannotBeResolved() throws {
        let orphan = Migration("0002_guide").bound(to: "ztron")
            .createModel(Model("Guide").field("owner", .foreignKey("people.Person")))
        XCTAssertThrowsError(try Rehearsal.run([orphan], from: state(after: initial))) { error in
            guard case MigrationError.unresolvedRelation(let message) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(message.hasPrefix("Migration ztron.0002_guide does not apply: operation 1 (Create model Guide) failed: "),
                          message)
            XCTAssertTrue(message.hasSuffix(" Declare what it depends on with depending(...), or use inferringDependencies()."),
                          message)
        }
    }

    func test_run_refusesMigrationsThatDependOnEachOther() throws {
        let first = Migration("0002_a").bound(to: "ztron").after("0003_b")
        let second = Migration("0003_b").bound(to: "ztron").after("0002_a")
        XCTAssertThrowsError(try Rehearsal.run([first, second], from: ProjectState())) { error in
            XCTAssertEqual(
                .circularDependency("The generated migrations depend on each other in a cycle: ztron.0002_a, ztron.0003_b"),
                error as? MigrationError
            )
        }
    }

}
