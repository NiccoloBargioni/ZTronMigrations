import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

private let gallery = Table("Gallery"), toolTable = Table("Tool")
private let titleColumn = SQLite.Expression<String>("title"), nameColumn = SQLite.Expression<String>("name")
private let pos = SQLite.Expression<Int>("POS")

/// The closures the typed and String defaults name.
private enum AdoptionDefaults {
    static let now: @Sendable () -> Date = { Date(timeIntervalSince1970: 0) }
    static let nowBinding: @Sendable () -> Binding? = { "1970-01-01T00:00:00.000" }
}

/// `makemigrations` through the author: what is written, what is printed and what is refused.
class MakeMigrationsTests: XCTestCase {
    private let tool = Model("Tool").field("name", .char(40))
    private let ratedTool = Model("Tool").field("name", .char(40)).field("rating", .float().null())
    private let starredTool = Model("Tool").field("name", .char(40)).field("rating", .float().null())
        .field("stars", .integer().default(0))

    private var files: MemoryFiles!
    private var output: BufferedOutput!

    override func setUp() {
        super.setUp()
        files = MemoryFiles()
        output = BufferedOutput()
    }

    /// The history that created `Tool` and then gave it a rating.
    private var history: Migrator {
        Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0002_tool_rating").after("0001_initial").addField("Tool", "rating", .float().null())
        )
    }

    private func author(_ migrator: Migrator, verbosity: Int = 1) -> MigrationAuthor {
        migrator.authoring()
            .writing("ztron", to: URL(fileURLWithPath: "/unused"), extending: "ZTronSchema")
            .writing("guides", to: URL(fileURLWithPath: "/unused"), extending: "GuidesSchema")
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

    // MARK: - Detecting

    func test_makeMigrations_writesTheInitialMigrationOfAnAppWithoutAny() throws {
        let keys = try author(Migrator().models("ztron", tool)).makeMigrations()
        XCTAssertEqual([MigrationKey("ztron", "0001_initial")], keys)
        XCTAssertEqual(["ztron/0001_initial.swift", "ztron/Migrations.swift"], files.names)
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0001_initial.swift
                + Create model Tool

            """, output.text)
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "ztron"))
        XCTAssertTrue(source.contains("extension ZTronSchema {"), source)
        XCTAssertTrue(source.contains(".initial()"), source)
        XCTAssertTrue(source.contains(".createModel(Model(\"Tool\")"), source)
        let index = try XCTUnwrap(files.read("Migrations.swift", app: "ztron"))
        XCTAssertTrue(index.contains("migration0001Initial"), index)
    }

    func test_makeMigrations_writesWhatTheModelsGained() throws {
        let keys = try author(history.models("ztron", starredTool)).makeMigrations()
        XCTAssertEqual([MigrationKey("ztron", "0003_tool_stars")], keys)
        XCTAssertEqual(["ztron/0003_tool_stars.swift", "ztron/Migrations.swift"], files.names)
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0003_tool_stars.swift
                + Add field stars to tool

            """, output.text)
        let source = try XCTUnwrap(files.read("0003_tool_stars.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".after(\"0002_tool_rating\")"), source)
        XCTAssertTrue(source.contains(".addField(\"tool\", \"stars\", .integer().default(0))"), source)
        let index = try XCTUnwrap(files.read("Migrations.swift", app: "ztron"))
        XCTAssertTrue(index.contains("migration0001Initial"), index)
        XCTAssertTrue(index.contains("migration0003ToolStars"), index)
    }

    func test_makeMigrations_addsAGeneratedColumnAfterTheColumnsItUses() throws {
        let base = SQLite.Expression<Int>("zz_base")
        // By name the generated column would come first, and a column cannot use one that is not there yet.
        let grown = ratedTool.field("zz_base", .integer().default(1)).field("aa_double", .generated(base * 2, as: .integer()))
        XCTAssertEqual([MigrationKey("ztron", "0003_tool_zz_base_tool_aa_double")],
                       try author(history.models("ztron", grown)).makeMigrations())
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0003_tool_zz_base_tool_aa_double.swift
                + Add field zz_base to tool
                + Add field aa_double to tool

            """, output.text)
    }

    func test_makeMigrations_removesAGeneratedColumnBeforeTheColumnsItUses() throws {
        let base = SQLite.Expression<Int>("aa_base")
        let grown = history.app("ztron", Migration("0003_more").after("0002_tool_rating")
            .addField("Tool", "aa_base", .integer().default(1))
            .addField("Tool", "zz_double", .generated(base * 2, as: .integer())))
        // By name the column would go first, and a column that another one uses cannot go.
        XCTAssertEqual([MigrationKey("ztron", "0004_remove_tool_zz_double_remove_tool_aa_base")],
                       try author(grown.models("ztron", ratedTool)).makeMigrations())
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0004_remove_tool_zz_double_remove_tool_aa_base.swift
                - Remove field zz_double from tool
                - Remove field aa_base from tool

            """, output.text)
    }

    func test_makeMigrations_saysWhenNothingChanged() throws {
        let unchanged = history.models("ztron", ratedTool).models("guides")
        XCTAssertEqual([], try author(unchanged).makeMigrations())
        XCTAssertEqual([], try author(unchanged).makeMigrations("ztron"))
        XCTAssertEqual([], try author(unchanged).makeMigrations("ztron", "guides", "ztron"))
        XCTAssertEqual("""
            No changes detected
            No changes detected in app 'ztron'
            No changes detected in apps 'ztron', 'guides'

            """, output.text)
        XCTAssertEqual([], files.names)
        XCTAssertFalse(try author(unchanged).hasChanges())
        XCTAssertFalse(try author(unchanged).hasChanges("ztron"))
    }

    func test_hasChanges_writesNothing() throws {
        let changed = author(history.models("ztron", starredTool), verbosity: 0)
        XCTAssertTrue(try changed.hasChanges())
        XCTAssertTrue(try changed.hasChanges("ztron"))
        XCTAssertEqual([], files.names)
        XCTAssertEqual("", output.text)
    }

    func test_hasChanges_isTrueForAColumnThatNeedsADefault() throws {
        let strict = Model("Tool").field("name", .char(40)).field("rating", .float().null()).field("stars", .integer())
        let changed = author(history.models("ztron", strict), verbosity: 0)
        XCTAssertTrue(try changed.hasChanges())
        // Writing it is another matter: nobody is there to give the default.
        XCTAssertEqual(
            "Field 'stars' on model 'tool' not migrated: it is impossible to add a non-nullable field without " +
                "specifying a default.",
            message { try changed.makeMigrations() }
        )
        XCTAssertEqual([], files.names)
    }

    func test_makeMigrations_asksTheQuestionerForAOneOffDefault() throws {
        let strict = Model("Tool").field("name", .char(40)).field("rating", .float().null()).field("stars", .integer())
        let prompt = ScriptedPrompt("1", "7")
        let asking = author(history.models("ztron", strict)).questioner(InteractiveQuestioner(prompt))
        XCTAssertEqual([MigrationKey("ztron", "0003_tool_stars")], try asking.makeMigrations())
        let source = try XCTUnwrap(files.read("0003_tool_stars.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".addField(\"tool\", \"stars\", .integer().default(7), preserveDefault: false)"), source)
        // Under a dry run nobody is asked.
        let silent = ScriptedPrompt()
        XCTAssertEqual(1, try asking.questioner(InteractiveQuestioner(silent)).dryRun().makeMigrations().count)
        XCTAssertEqual("", silent.output)
    }

    func test_dryRun_printsWithoutWriting() throws {
        let changed = history.models("ztron", starredTool)
        XCTAssertEqual([MigrationKey("ztron", "0003_tool_stars")], try author(changed).dryRun().makeMigrations())
        XCTAssertEqual([], files.names)
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0003_tool_stars.swift
                + Add field stars to tool

            """, output.text)
        output = BufferedOutput()
        try author(changed, verbosity: 3).dryRun().makeMigrations()
        XCTAssertTrue(output.text.contains("Full migrations file '0003_tool_stars.swift':\n"), output.text)
        XCTAssertTrue(output.text.contains("static let migration0003ToolStars = Migration(\"0003_tool_stars\")"), output.text)
        XCTAssertTrue(output.text.hasSuffix("}\n"), output.text)
        XCTAssertFalse(output.text.hasSuffix("}\n\n"), output.text)
    }

    func test_named_namesTheMigration() throws {
        let changed = author(history.models("ztron", starredTool), verbosity: 0)
        XCTAssertEqual([MigrationKey("ztron", "0003_add_stars")], try changed.named("add_stars").makeMigrations())
        XCTAssertEqual("The migration name must be a valid identifier.", message { try changed.named("add stars").makeMigrations() })
        XCTAssertEqual("The migration name must be a valid identifier.", message { try changed.named("3stars").makeMigrations() })
        XCTAssertEqual("The migration name must be a valid identifier.", message { try changed.named("").makeMigrations() })
        XCTAssertTrue(MigrationAuthor.isIdentifier("_stars3"))
    }

    func test_makeMigrations_refusesAnAppItDoesNotKnow() {
        do {
            try author(history).makeMigrations("nope", "ztron", "neither")
            XCTFail("expected an error")
        } catch MigrationError.command(let message, let exitCode) {
            XCTAssertEqual("No installed app with label 'nope'.\nNo installed app with label 'neither'.", message)
            XCTAssertEqual(2, exitCode)
        } catch {
            XCTFail("\(error)")
        }
    }

    func test_makeMigrations_convertsAnAppWithoutMigrationsWhenItIsNamed() throws {
        let legacy = Migrator().unmigrated("ztron", tool)
        XCTAssertEqual([], try author(legacy, verbosity: 0).makeMigrations())
        XCTAssertEqual([MigrationKey("ztron", "0001_initial")], try author(legacy, verbosity: 0).makeMigrations("ztron"))
        XCTAssertEqual(["ztron/0001_initial.swift", "ztron/Migrations.swift"], files.names)
    }

    // MARK: - Empty

    func test_empty_writesAMigrationWithoutOperations() throws {
        let empty = author(history.models("ztron", ratedTool)).empty()
        XCTAssertEqual("You must supply at least one app label when using --empty.", message { try empty.makeMigrations() })
        XCTAssertEqual([MigrationKey("ztron", "0003_backfill")], try empty.named("backfill").makeMigrations("ztron"))
        XCTAssertEqual("Migrations for 'ztron':\n  ztron/0003_backfill.swift\n", output.text)
        let source = try XCTUnwrap(files.read("0003_backfill.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".after(\"0002_tool_rating\")"), source)
        XCTAssertFalse(source.contains(".addField"), source)
    }

    func test_empty_namesTheFirstMigrationOfAnAppInitial() throws {
        let empty = author(Migrator().models("guides"), verbosity: 0).empty()
        XCTAssertEqual([MigrationKey("guides", "0001_initial")], try empty.makeMigrations("guides"))
    }

    // MARK: - Conflicts and merging

    private var forked: Migrator {
        Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0002_tool_rating").after("0001_initial").addField("Tool", "rating", .float().null()),
            Migration("0002_tool_stars").after("0001_initial").addField("Tool", "stars", .integer().default(0))
        ).models("ztron", starredTool)
    }

    func test_makeMigrations_refusesConflictingLeaves() {
        XCTAssertEqual(
            "Conflicting migrations detected; multiple leaf nodes in the migration graph: " +
                "(0002_tool_rating, 0002_tool_stars in ztron).\nTo fix them run 'makemigrations --merge'",
            message { try author(forked).makeMigrations() }
        )
        // A conflict in an app that was not asked about is not in the way of the others.
        XCTAssertEqual([], try author(forked.models("guides")).makeMigrations("guides"))
    }

    func test_merging_writesAMigrationThatJoinsTheLeaves() throws {
        XCTAssertEqual([MigrationKey("ztron", "0003_merge_0002_tool_rating_0002_tool_stars")],
                       try author(forked).merging().makeMigrations())
        XCTAssertEqual("""
            Merging ztron
              Branch 0002_tool_rating
                + Add field rating to Tool
              Branch 0002_tool_stars
                + Add field stars to Tool

            Created new merge migration ztron/0003_merge_0002_tool_rating_0002_tool_stars.swift

            """, output.text)
        let source = try XCTUnwrap(files.read("0003_merge_0002_tool_rating_0002_tool_stars.swift", app: "ztron"))
        XCTAssertTrue(source.contains(".after(\"0002_tool_rating\")"), source)
        XCTAssertTrue(source.contains(".after(\"0002_tool_stars\")"), source)
        XCTAssertEqual(["ztron/0003_merge_0002_tool_rating_0002_tool_stars.swift", "ztron/Migrations.swift"], files.names)
    }

    func test_merging_asksAQuestionerThatAsks() throws {
        let declining = ScriptedPrompt("n")
        XCTAssertEqual([], try author(forked).merging().questioner(InteractiveQuestioner(declining)).makeMigrations())
        XCTAssertTrue(declining.output.contains("Should these migration branches be merged? [y/N]"), declining.output)
        XCTAssertEqual([], files.names)
        let agreeing = author(forked, verbosity: 0).merging().questioner(InteractiveQuestioner(ScriptedPrompt("y")))
        XCTAssertEqual([MigrationKey("ztron", "0003_both")], try agreeing.named("both").makeMigrations())
        // The questioner that asks nobody merges, as `--merge --no-input` does.
        let unasked = author(forked, verbosity: 0).merging().questioner(NonInteractiveQuestioner())
        XCTAssertEqual(1, try unasked.dryRun().makeMigrations().count)
    }

    func test_merging_printsTheFileUnderADryRunAtVerbosityThree() throws {
        XCTAssertEqual(1, try author(forked, verbosity: 3).merging().dryRun().makeMigrations().count)
        XCTAssertEqual([], files.names)
        XCTAssertTrue(output.text.contains("Full merge migrations file '0003_merge_0002_tool_rating_0002_tool_stars.swift':\n"),
                      output.text)
        XCTAssertFalse(output.text.contains("Created new merge migration"), output.text)
    }

    func test_merging_saysWhenThereIsNothingToMerge() throws {
        XCTAssertEqual([], try author(history.models("ztron", ratedTool), verbosity: 0).merging().makeMigrations())
        XCTAssertEqual("No conflicts detected to merge.\n", output.text)
    }

    func test_merging_usesATimestampWhenTheLeafNamesAreLong() throws {
        let date = Date(timeIntervalSince1970: 1_794_000_000)
        let long = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0002_a_rather_long_name_for_a_rating").after("0001_initial").addField("Tool", "rating", .float().null()),
            Migration("0002_another_long_name_for_stars").after("0001_initial").addField("Tool", "stars", .integer().default(0))
        ).with { $0.now = { date } }
        XCTAssertEqual([MigrationKey("ztron", "0003_merge_\(Migration.nameTimestamp(date))")],
                       try author(long, verbosity: 0).merging().makeMigrations())
    }

    func test_merging_refusesBranchesThatDoNotCombine() {
        // Both branches rename the same column, so there is no schema that has both.
        let clashing = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0002_title").after("0001_initial").renameField("Tool", "name", to: "title"),
            Migration("0002_label").after("0001_initial").renameField("Tool", "name", to: "label")
        )
        let text = message { try author(clashing, verbosity: 0).merging().makeMigrations() }
        XCTAssertTrue(text.hasPrefix("The branches of 'ztron' do not combine into one schema: "), text)
        XCTAssertTrue(text.hasSuffix(" Nothing was written."), text)
        XCTAssertEqual([], files.names)
    }

    func test_merging_refusesBranchesWithoutACommonAncestor() {
        let rootless = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0001_other").createModel(Model("Other"))
        )
        XCTAssertEqual("Could not find common ancestor of 0001_initial, 0001_other",
                       message { try author(rootless, verbosity: 0).merging().makeMigrations() })
    }

    // MARK: - Updating

    func test_updating_foldsTheChangesIntoTheLatestMigration() throws {
        files.write("old", to: "0002_tool_rating.swift", app: "ztron")
        let keys = try author(history.models("ztron", starredTool)).updating().makeMigrations()
        XCTAssertEqual([MigrationKey("ztron", "0002_tool_rating_tool_stars")], keys)
        XCTAssertEqual("""
            Migrations for 'ztron':
              ztron/0002_tool_rating_tool_stars.swift
                + Add field rating to Tool
                + Add field stars to tool
            Deleted ztron/0002_tool_rating.swift

            """, output.text)
        XCTAssertEqual(["ztron/0002_tool_rating_tool_stars.swift", "ztron/Migrations.swift"], files.names)
        let index = try XCTUnwrap(files.read("Migrations.swift", app: "ztron"))
        XCTAssertFalse(index.contains("migration0002ToolRating,"), index)
        XCTAssertTrue(index.contains("migration0002ToolRatingToolStars"), index)
    }

    func test_updating_addsUpdatedWhenTheNameWouldNotChange() throws {
        let keys = try author(history.models("ztron", starredTool), verbosity: 0).updating().named("tool_rating").makeMigrations()
        XCTAssertEqual([MigrationKey("ztron", "0002_tool_rating_updated")], keys)
    }

    func test_updating_refusesWhatItCannotRewrite() throws {
        let fresh = author(Migrator().models("ztron", tool), verbosity: 0).updating()
        XCTAssertEqual("App ztron has no migration, cannot update last migration.", message { try fresh.makeMigrations() })

        let squashed = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(tool),
            Migration("0001_squashed_0002").replacing("0001_initial").createModel(tool)
        ).models("ztron", ratedTool)
        XCTAssertEqual("Cannot update squash migration 'ztron.0001_squashed_0002'.",
                       message { try author(squashed, verbosity: 0).updating().makeMigrations() })

        let needed = history.app("guides", Migration("0001_initial").after("ztron", "0002_tool_rating"))
            .models("ztron", starredTool)
        XCTAssertEqual("Cannot update migration 'ztron.0002_tool_rating' that migrations 'guides.0001_initial' depend on.",
                       message { try author(needed, verbosity: 0).updating().makeMigrations() })

        let db = try Connection()
        try history.migrate(db)
        XCTAssertEqual("Cannot update applied migration 'ztron.0002_tool_rating'.",
                       message { try author(history.models("ztron", starredTool), verbosity: 0).updating().makeMigrations(checking: db) })
        XCTAssertEqual([], files.names)
    }

    // MARK: - The history and the rehearsal

    func test_makeMigrations_checksTheHistoryOfTheDatabase() throws {
        let db = try Connection()
        try history.migrate(db)
        try db.run("DELETE FROM ztron_migrations WHERE name = '0001_initial'")
        let changed = author(history.models("ztron", starredTool), verbosity: 0)
        XCTAssertThrowsError(try changed.makeMigrations(checking: db)) { error in
            guard case MigrationError.inconsistentHistory = error else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual([], files.names)
        // Without a model that is migrated on the database, there is nothing to check. With no models
        // declared at all, what is left to write is the removal of the table.
        XCTAssertEqual([MigrationKey("ztron", "0003_delete_tool")], try author(history, verbosity: 0).dryRun().makeMigrations(checking: db))
    }

    func test_makeMigrations_warnsAboutAHistoryItCannotRead() throws {
        let db = try Connection()
        try db.run("CREATE TABLE ztron_migrations (app TEXT, name TEXT, applied TEXT)")
        try db.run("INSERT INTO ztron_migrations VALUES ('ztron', NULL, NULL)")
        XCTAssertEqual(1, try author(history.models("ztron", starredTool), verbosity: 0).makeMigrations(checking: db).count)
        XCTAssertTrue(output.text.hasPrefix(
            "Got an error checking a consistent migration history performed for database connection 'default': "
        ), output.text)
    }

    func test_makeMigrations_rehearsesWhatItWrites() throws {
        let guide = Model("Guide").field("tool", .foreignKey("ztron.Tool"))
        let both = Migrator().models("guides", guide).models("ztron", tool)
        // Nothing says that the guides need the tools first, so the first migration cannot apply.
        XCTAssertThrowsError(try author(both, verbosity: 0).makeMigrations()) { error in
            guard case MigrationError.unresolvedRelation(let text) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(
                "Migration guides.0001_initial does not apply: operation 1 (Create model Guide) failed: Related model " +
                    "'ztron.Tool' cannot be resolved. Declare what it depends on with depending(...), or use " +
                    "inferringDependencies().",
                text
            )
        }
        XCTAssertEqual([], files.names)
        // Declared, or derived from the relation, the order is right.
        XCTAssertEqual(2, try author(both, verbosity: 0).depending("guides", "Guide", on: "ztron", "Tool").dryRun().makeMigrations().count)
        XCTAssertEqual(2, try author(both, verbosity: 0).inferringDependencies().makeMigrations().count)
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "guides"))
        XCTAssertTrue(source.contains(".after(\"ztron\", \"0001_initial\")"), source)
    }

    // §7.3: the issue of a typed dependency is thrown by every author verb that loads, before it writes.
    func test_makeMigrations_throwsTheIssueOfATypedDependency() {
        let issue = "No installed app with label 'ztron' has a model named 'nobody'."
        let typed = author(history.models("ztron", starredTool)).depending("ztron", Table("Nobody"), on: "ztron", Table("Tool"))
        let verbs: [() throws -> Void] = [
            { _ = try typed.makeMigrations() }, { _ = try typed.hasChanges() }, { try typed.rehearse() }
        ]
        for verb in verbs {
            XCTAssertThrowsError(try verb()) { error in
                guard case MigrationError.badMigration(let message) = error else {
                    return XCTFail("\(error)")
                }
                XCTAssertEqual(issue, message)
            }
        }
        XCTAssertEqual([], files.names)
    }

    // MARK: - D14: typed declarations of the current schema

    /// A history of `Tool` and `Gallery` in the String form, as an app that adopts typed calls has it.
    private func adoptionHistory(_ gallery: Model) -> Migrator {
        Migrator().app("ztron", Migration("0001_initial").initial()
            .createModel(Model("Tool").field("name", .char(40).unique()))
            .createModel(gallery))
    }

    // §3.y: typed relations, collate, generated and default against a history written with "self",
    // "ztron.Tool" and a bare name.
    func test_makeMigrations_typedFields_haveNoChanges() throws {
        let string = Model("Gallery")
            .field("parent", .foreignKey("self").null())
            .field("tool", .foreignKey("ztron.Tool"))
            .field("other", .foreignKey("Tool").null())
            .field("title", Field(String.self).collate("NOCASE"))
            .field("loud", .generated(titleColumn.uppercaseString, as: Field(String.self)))
            .field("taken", Field(Date.self).default("AdoptionDefaults.now", AdoptionDefaults.nowBinding))
        let typed = Model("Gallery")
            .field("parent", .foreignKey(gallery).null())
            .field("tool", .foreignKey(toolTable, app: "ztron"))
            .field("other", .foreignKey(toolTable).null())
            .field("title", Field(String.self).collate(.nocase))
            .field("loud", .generated(titleColumn.uppercaseString))
            .field("taken", Field(Date.self).default("AdoptionDefaults.now", AdoptionDefaults.now))
        let current = adoptionHistory(string).models("ztron", Model("Tool").field("name", .char(40).unique()), typed)
        XCTAssertEqual([], try author(current).makeMigrations())
        XCTAssertEqual("No changes detected\n", output.text)
        XCTAssertFalse(try author(current).hasChanges())
    }

    // §9.4, question 4: the typed column and references of a field.
    func test_makeMigrations_typedColumnsAndReferences_haveNoChanges() throws {
        let string = Model("Gallery")
            .field("position", Field(Int.self).column("POS"))
            .field("owner", Field(String.self).references("Tool", "name").null())
            .field("maker", Field(String.self).references("ztron.Tool", "name").null())
        let typed = Model("Gallery")
            .field("position", Field(Int.self).column(pos))
            .field("owner", Field(String.self).references(toolTable, nameColumn).null())
            .field("maker", Field(String.self).references(toolTable, toolTable[nameColumn], app: "ztron").null())
        let current = adoptionHistory(string).models("ztron", Model("Tool").field("name", .char(40).unique()), typed)
        XCTAssertEqual([], try author(current).makeMigrations())
        XCTAssertEqual("No changes detected\n", output.text)
        XCTAssertFalse(try author(current).hasChanges())
    }

    // §5.2: a history that renames with the typed verb is the state of the current schema, and the
    // author, told yes, writes the same pair for the same change.
    func test_makeMigrations_typedRename_matchesTheRenamedSchema() throws {
        let initial = Migration("0001_initial").initial()
            .createModel(Model("GALLERY").table("GALLERY").field("name", .char(40)))
            .createModel(Model("TOOL").table("TOOL").field("gallery", .foreignKey("GALLERY")))
        let renamed = [Model("PICTURE").table("PICTURE").field("name", .char(40)),
                       Model("TOOL").table("TOOL").field("gallery", .foreignKey("PICTURE"))]
        let typed = Migrator().app("ztron", initial, Migration("0002_rename").after("0001_initial")
            .renameModel(Table("GALLERY"), to: Table("PICTURE")))
        XCTAssertFalse(try author(typed.models("ztron", renamed)).hasChanges())

        let questioner = ScriptedQuestioner(renamesModels: true)
        let keys = try author(Migrator().app("ztron", initial).models("ztron", renamed)).questioner(questioner).makeMigrations()
        XCTAssertEqual(["askRenameModel(ztron, GALLERY, PICTURE)"], questioner.questions)
        XCTAssertEqual([MigrationKey("ztron", "0002_rename_gallery_picture_alter_picture_table")], keys)
        XCTAssertEqual("""
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0002RenameGalleryPictureAlterPictureTable = Migration("0002_rename_gallery_picture_alter_picture_table")
                    .after("0001_initial")
                    .renameModel("GALLERY", to: "PICTURE")
                    .alterModelTable("picture", to: "PICTURE")
            }

            """, files.read("0002_rename_gallery_picture_alter_picture_table.swift", app: "ztron"))
    }

    // §6.8, D14: each typed trigger declaration and the typed view replace the String declaration of the
    // same statement, against an unchanged String history that spells the model Gallery or GALLERY.
    func test_typedTrigger_onATableNamedLikeItsModel_hasNoChanges() throws {
        let galleries = Table("GALLERY"), summary = View("gallery_summary")
        let forbid = galleries.createTrigger("forbid", .before, .insert, when: NEW[titleColumn] == "") { raise(.abort, "x") }
        let touch = galleries.createTrigger("touch", .after, .update()) { raise(.ignore) }
        let insertSummary = summary.createTrigger("insert_summary", insteadOf: .insert) { raise(.ignore) }
        let deleteSummary = summary.createTrigger("delete_summary", insteadOf: .delete, when: OLD[titleColumn] != "") {
            raise(.ignore)
        }
        let viewSQL = summary.create(galleries.select(titleColumn))
        for spelling in ["Gallery", "GALLERY"] {
            let gallery = Model(spelling).table("GALLERY").field("title", .char(40))
            let history = Migrator().app("ztron", Migration("0001_initial").initial()
                .createModel(gallery)
                .createView("gallery_summary", viewSQL, dependsOn: [spelling])
                .createTrigger("forbid", on: spelling, forbid)
                .createTrigger("touch", on: spelling, touch)
                .createTrigger("insert_summary", on: "gallery_summary", insertSummary)
                .createTrigger("delete_summary", on: "gallery_summary", deleteSummary))
            let string = history.models("ztron", gallery)
                .view("ztron", "gallery_summary", viewSQL, dependsOn: [spelling])
                .trigger("ztron", "forbid", on: spelling, forbid)
                .trigger("ztron", "touch", on: spelling, touch)
                .trigger("ztron", "insert_summary", on: "gallery_summary", insertSummary)
                .trigger("ztron", "delete_summary", on: "gallery_summary", deleteSummary)
            XCTAssertFalse(try author(string).hasChanges(), spelling)

            // One declaration at a time, then all of them.
            let typedView = history.models("ztron", gallery)
                .view("ztron", summary, galleries.select(titleColumn), dependsOn: [galleries])
                .trigger("ztron", "forbid", on: spelling, forbid)
                .trigger("ztron", "touch", on: spelling, touch)
                .trigger("ztron", "insert_summary", on: "gallery_summary", insertSummary)
                .trigger("ztron", "delete_summary", on: "gallery_summary", deleteSummary)
            XCTAssertFalse(try author(typedView).hasChanges(), spelling)
            let typedForbid = history.models("ztron", gallery)
                .view("ztron", "gallery_summary", viewSQL, dependsOn: [spelling])
                .trigger("ztron", "forbid", on: galleries, .before, .insert, when: NEW[titleColumn] == "") { raise(.abort, "x") }
                .trigger("ztron", "touch", on: spelling, touch)
                .trigger("ztron", "insert_summary", on: "gallery_summary", insertSummary)
                .trigger("ztron", "delete_summary", on: "gallery_summary", deleteSummary)
            XCTAssertFalse(try author(typedForbid).hasChanges(), spelling)
            let typed = history.models("ztron", gallery)
                .view("ztron", summary, galleries.select(titleColumn), dependsOn: [galleries])
                .trigger("ztron", "forbid", on: galleries, .before, .insert, when: NEW[titleColumn] == "") { raise(.abort, "x") }
                .trigger("ztron", "touch", on: galleries, .after, .update()) { raise(.ignore) }
                .trigger("ztron", "insert_summary", on: summary, insteadOf: .insert) { raise(.ignore) }
                .trigger("ztron", "delete_summary", on: summary, insteadOf: .delete, when: OLD[titleColumn] != "") {
                    raise(.ignore)
                }
            XCTAssertEqual([], typed.issues)
            XCTAssertFalse(try author(typed).hasChanges(), spelling)
            XCTAssertEqual([], try author(typed).makeMigrations(), spelling)
        }
    }

    // MARK: - Views that others depend on

    // The rehearsal builds the old schema's views before its triggers, so a trigger on a view does not
    // stop a run, whatever it detects.
    func test_makeMigrations_rehearsesAHistoryWithATriggerOnAView() throws {
        let declared = ViewDependents.declared(Migrator().app("ztron", ViewDependents.initial), adding: tool)
        XCTAssertTrue(try author(declared).hasChanges())
        XCTAssertEqual([MigrationKey("ztron", "0002_tool")], try author(declared).makeMigrations())
    }

    // A changed view is dropped and created again. SQLite drops its triggers with it, and while it is
    // gone a view or a trigger that names it breaks the rebuild of GALLERY; so all of them are dropped
    // in front of the view and created again behind it.
    func test_makeMigrations_recreatesWhatARecreatedViewTakesDown() throws {
        let declared = ViewDependents.declared(Migrator().app("ztron", ViewDependents.initial),
                                               gallery: ViewDependents.wideGallery, namesChanged: true)
        XCTAssertEqual(1, try author(declared).makeMigrations().count)
        XCTAssertEqual([
            "    - Delete trigger log_names",
            "    - Delete trigger names_insert",
            "    - Delete view summary",
            "    - Delete view names",
            "    ~ Alter field title on gallery",
            "    + Create view names",
            "    + Create view summary",
            "    + Create trigger names_insert on model names",
            "    + Create trigger log_names on model Log"
        ], output.text.split(separator: "\n").dropFirst(2).map(String.init))
    }
}
