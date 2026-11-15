import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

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
}
