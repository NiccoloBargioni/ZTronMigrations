import XCTest
import SQLite
@testable import ZTronMigrations

// The values of a migration file: literals local to it (D11).
private let gallery = Table("GALLERY"), picture = Table("PICTURE"), tool = Table("TOOL")
private let visualMedia = Table("VISUAL_MEDIA")
private let nameColumn = SQLite.Expression<String>("name"), title = SQLite.Expression<String>("title")
private let toolName = SQLite.Expression<String>("tool"), tab = SQLite.Expression<String>("tab")
private let position = SQLite.Expression<Int>("position"), rating = SQLite.Expression<Double?>("rating")
private let parent = SQLite.Expression<String?>("parent")

/// The typed verbs of §5: each builds the operations of its String twin, and a verb that cannot read
/// an argument appends one `InvalidDeclaration` with the first issue in their place.
final class OperationVerbsTypedTests: MigrationTestCase {
    private typealias Chain = (any OperationChain) -> any OperationChain

    /// Asserts that `typed` builds the operations `twin` builds, on a list and on a migration.
    private func assertSame(_ typed: Chain, _ twin: Chain, file: StaticString = #filePath, line: UInt = #line) {
        for start in [Operations() as any OperationChain, Migration("0002_x") as any OperationChain] {
            let built = typed(start).operations.list, expected = twin(start).operations.list
            XCTAssertTrue(sameOperations(built, expected), "\(built) is not \(expected)", file: file, line: line)
            XCTAssertFalse(built.isEmpty, file: file, line: line)
            XCTAssertFalse(built.contains { $0 is InvalidDeclaration }, "\(built)", file: file, line: line)
        }
    }

    /// Asserts that a verb appended one `InvalidDeclaration` with `message`, and nothing else.
    private func assertIssue(_ message: String, _ built: Operations, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(1, built.list.count, "\(built.list)", file: file, line: line)
        XCTAssertEqual(message, (built.list.first as? InvalidDeclaration)?.message, file: file, line: line)
    }

    private static let notAModel = " does not name a model: a model is named by a plain Table(name), without a database, " +
        "an alias or a clause."
    private static let notATable = " does not name a table: a table is named by a plain Table(name), without a database, " +
        "an alias or a clause."
    private static let notAField = " does not name a field of model GALLERY: a field is named by its column, " +
        "SQLite.Expression<V>(name), bare or qualified by 'GALLERY'."

    // MARK: - Lowering

    func test_typedVerbs_lowerToTheirStringTwins() {
        assertSame({ $0.deleteModel(gallery) }, { $0.deleteModel("GALLERY") })
        assertSame({ $0.renameModel(gallery, to: picture) },
                   { $0.renameModel("GALLERY", to: "PICTURE").alterModelTable("PICTURE", to: "PICTURE") })
        assertSame({ $0.renameModel(Table("Gallery"), to: gallery) },
                   { $0.renameModel("Gallery", to: "GALLERY").alterModelTable("GALLERY", to: "GALLERY") })
        assertSame({ $0.alterModelTable("VisualMedia", to: visualMedia) },
                   { $0.alterModelTable("VisualMedia", to: "VISUAL_MEDIA") })
        assertSame({ $0.alterModelTable("GALLERY", to: picture) }, { $0.alterModelTable("GALLERY", to: "PICTURE") })
        assertSame({ $0.alterModelTable("Gallery", to: Table("")) }, { $0.alterModelTable("Gallery", to: "") })
        assertSame({ $0.alterModelTableComment(gallery, to: "Photos") }, { $0.alterModelTableComment("GALLERY", to: "Photos") })
        assertSame({ $0.alterModelTableComment(gallery, to: nil) }, { $0.alterModelTableComment("GALLERY", to: nil) })
        assertSame({ $0.alterModelOptions(gallery, ["verbose_name": "photo"]) },
                   { $0.alterModelOptions("GALLERY", ["verbose_name": "photo"]) })
        assertSame({ $0.alterModelOptions(gallery, [:]) }, { $0.alterModelOptions("GALLERY", [:]) })
        assertSame({ $0.alterUniqueTogether(gallery, [[nameColumn, title], [tab, position]]) },
                   { $0.alterUniqueTogether("GALLERY", [["name", "title"], ["tab", "position"]]) })
        assertSame({ $0.alterUniqueTogether(gallery, [[nameColumn, position], [nameColumn, position]]) },
                   { $0.alterUniqueTogether("GALLERY", [["name", "position"], ["name", "position"]]) })
        assertSame({ $0.alterUniqueTogether(gallery, []) }, { $0.alterUniqueTogether("GALLERY", []) })
        assertSame({ $0.alterIndexTogether(gallery, [[gallery[toolName], tab]]) },
                   { $0.alterIndexTogether("GALLERY", [["tool", "tab"]]) })
        assertSame({ $0.alterIndexTogether(gallery, []) }, { $0.alterIndexTogether("GALLERY", []) })
        assertSame({ $0.alterOrderWithRespectTo(gallery, parent) }, { $0.alterOrderWithRespectTo("GALLERY", "parent") })
        assertSame({ $0.alterOrderWithRespectTo(gallery, gallery[parent]) },
                   { $0.alterOrderWithRespectTo("GALLERY", "parent") })
        assertSame({ $0.alterOrderWithRespectTo(gallery, nil) }, { $0.alterOrderWithRespectTo("GALLERY", nil) })

        assertSame({ $0.addField(gallery, rating) }, { $0.addField("GALLERY", "rating", Field(Double.self).null()) })
        assertSame({ $0.addField(gallery, position) }, { $0.addField("GALLERY", "position", Field(Int.self)) })
        assertSame({ $0.addField(gallery, position, Field(Int.self).default(0)) },
                   { $0.addField("GALLERY", "position", Field(Int.self).default(0)) })
        assertSame({ $0.addField(gallery, rating, .float().null(), preserveDefault: false) },
                   { $0.addField("GALLERY", "rating", .float().null(), preserveDefault: false) })
        assertSame({ $0.addField(gallery, gallery[position], Field(Int.self).default(1)) },
                   { $0.addField("GALLERY", "position", Field(Int.self).default(1)) })
        assertSame({ $0.addField(gallery, parent, .foreignKey("GALLERY").null()) },
                   { $0.addField("GALLERY", "parent", .foreignKey("GALLERY").null()) })
        assertSame({ $0.removeField(gallery, rating) }, { $0.removeField("GALLERY", "rating") })
        assertSame({ $0.removeField(gallery, gallery[position]) }, { $0.removeField("GALLERY", "position") })
        assertSame({ $0.alterField(gallery, rating, .float().null()) }, { $0.alterField("GALLERY", "rating", .float().null()) })
        assertSame({ $0.alterField(gallery, position, .integer().default(0), preserveDefault: false) },
                   { $0.alterField("GALLERY", "position", .integer().default(0), preserveDefault: false) })
        assertSame({ $0.alterField(gallery, gallery[title], Field(String.self).unique()) },
                   { $0.alterField("GALLERY", "title", Field(String.self).unique()) })
        assertSame({ $0.renameField(gallery, nameColumn, to: title) }, { $0.renameField("GALLERY", "name", to: "title") })
        assertSame({ $0.renameField(gallery, rating, to: SQLite.Expression<Double?>("stars")) },
                   { $0.renameField("GALLERY", "rating", to: "stars") })

        assertSame({ $0.addIndex(gallery, Index("gallery_tool_tab_idx", on: toolName, tab)) },
                   { $0.addIndex("GALLERY", Index("gallery_tool_tab_idx", on: "tool", "tab")) })
        assertSame({ $0.removeIndex(gallery, "gallery_tool_tab_idx") }, { $0.removeIndex("GALLERY", "gallery_tool_tab_idx") })
        assertSame({ $0.renameIndex(gallery, "gallery_tool_idx", to: "gallery_tool_tab_idx") },
                   { $0.renameIndex("GALLERY", "gallery_tool_idx", to: "gallery_tool_tab_idx") })
        assertSame({ $0.renameIndex(gallery, fields: [toolName, tab], to: "gallery_tool_tab_idx") },
                   { $0.renameIndex("GALLERY", fields: ["tool", "tab"], to: "gallery_tool_tab_idx") })
        assertSame({ $0.renameIndex(gallery, fields: [position, gallery[toolName]], to: "i") },
                   { $0.renameIndex("GALLERY", fields: ["position", "tool"], to: "i") })
        assertSame({ $0.renameIndex(gallery, fields: [], to: "i") }, { $0.renameIndex("GALLERY", fields: [], to: "i") })
        assertSame({ $0.addConstraint(gallery, .unique("gallery_title_uniq", title)) },
                   { $0.addConstraint("GALLERY", .unique("gallery_title_uniq", "title")) })
        assertSame({ $0.removeConstraint(gallery, "gallery_title_uniq") }, { $0.removeConstraint("GALLERY", "gallery_title_uniq") })
        assertSame({ $0.alterConstraint(gallery, "gallery_title_uniq", .unique("gallery_title_uniq", title)) },
                   { $0.alterConstraint("GALLERY", "gallery_title_uniq", .unique("gallery_title_uniq", "title")) })
    }

    // The shapes the writer and the guide produce keep the String overloads, next to the typed ones.
    func test_stringVerbs_keepTheirOverloads() {
        let model = "Gallery", table: String? = "GALLERY", sets: [[String]] = [["a"]]
        XCTAssertEqual(DeleteModel(name: "Gallery"), Migration("0002").deleteModel(model).operations.list.first as? DeleteModel)
        XCTAssertTrue(sameOperations([RenameModel(oldName: "Gallery", newName: "Picture")],
                                     Operations().renameModel(model, to: "Picture").list))
        XCTAssertTrue(sameOperations([AlterModelTable(name: "Gallery", table: "GALLERY"), AlterModelTable(name: "Gallery", table: nil),
                                      AlterModelTable(name: "Gallery", table: nil)],
                                     Operations().alterModelTable("Gallery", to: table).alterModelTable("Gallery", to: nil)
                                        .alterModelTable(model, to: nil).list))
        XCTAssertTrue(sameOperations([AlterModelTableComment(name: "Gallery", tableComment: nil),
                                      AlterModelOptions(name: "Gallery", options: [:])],
                                     Operations().alterModelTableComment("Gallery", to: nil).alterModelOptions("Gallery", [:]).list))
        XCTAssertTrue(sameOperations([AlterUniqueTogether(name: "Gallery", uniqueTogether: []),
                                      AlterUniqueTogether(name: "Gallery", uniqueTogether: [["a"]]),
                                      AlterIndexTogether(name: "Gallery", indexTogether: [])],
                                     Operations().alterUniqueTogether("Gallery", []).alterUniqueTogether(model, sets)
                                        .alterIndexTogether("Gallery", []).list))
        XCTAssertTrue(sameOperations([AlterOrderWithRespectTo(name: "Gallery", orderWithRespectTo: nil),
                                      AlterOrderWithRespectTo(name: "Gallery", orderWithRespectTo: nil)],
                                     Operations().alterOrderWithRespectTo("Gallery", nil).alterOrderWithRespectTo(model, nil).list))
        XCTAssertTrue(sameOperations([AddField(modelName: "Gallery", name: "rating", field: .float()),
                                      AddField(modelName: "Gallery", name: "rating", field: .float().default(0.0), preserveDefault: false),
                                      AddField(modelName: "Gallery", name: "rating", field: .float()),
                                      RemoveField(modelName: "Gallery", name: "rating"),
                                      AlterField(modelName: "Gallery", name: "rating", field: .float(), preserveDefault: false),
                                      RenameField(modelName: "Gallery", oldName: "a", newName: "b")],
                                     Operations().addField("Gallery", "rating", .float())
                                        .addField("Gallery", "rating", .float().default(0.0), preserveDefault: false)
                                        .addField(model, "rating", .float()).removeField("Gallery", "rating")
                                        .alterField("Gallery", "rating", .float(), preserveDefault: false)
                                        .renameField("Gallery", "a", to: "b").list))
        let fieldNames = ["a", "b"], noNames: [String] = []
        XCTAssertTrue(sameOperations([AddIndex(modelName: "Gallery", index: Index("i", on: "a")),
                                      AddIndex(modelName: "Gallery", index: Index("i", on: noNames)),
                                      RemoveIndex(modelName: "Gallery", name: "i"),
                                      RenameIndex(modelName: "Gallery", newName: "j", oldName: "i"),
                                      RenameIndex(modelName: "Gallery", newName: "j", oldFields: ["a", "b"]),
                                      RenameIndex(modelName: "Gallery", newName: "j", oldFields: []),
                                      RenameIndex(modelName: "Gallery", newName: "j", oldFields: ["a", "b"])],
                                     Operations().addIndex("Gallery", Index("i", on: "a")).addIndex("Gallery", Index("i", on: []))
                                        .removeIndex("Gallery", "i").renameIndex("Gallery", "i", to: "j")
                                        .renameIndex("Gallery", fields: ["a", "b"], to: "j").renameIndex("Gallery", fields: [], to: "j")
                                        .renameIndex(model, fields: fieldNames, to: "j").list))
        XCTAssertTrue(sameOperations([AddConstraint(modelName: "Gallery", constraint: .unique("u", ["a"])),
                                      RemoveConstraint(modelName: "Gallery", name: "u"),
                                      AlterConstraint(modelName: "Gallery", name: "u", constraint: .unique("u", ["a"]))],
                                     Operations().addConstraint("Gallery", .unique("u", ["a"])).removeConstraint("Gallery", "u")
                                        .alterConstraint("Gallery", "u", .unique("u", ["a"])).list))
        // The guide's chain (Documentation/Index.md, "Operations").
        let cleanup = Migration("0003_gallery_cleanup").after("0002_gallery_rating")
            .renameField("Gallery", "position", to: "ordinal")
            .addIndex("Gallery", Index("gallery_tool_ordinal_idx", on: "tool", "ordinal"))
            .removeField("Gallery", "rating")
        XCTAssertTrue(sameOperations([RenameField(modelName: "Gallery", oldName: "position", newName: "ordinal"),
                                      AddIndex(modelName: "Gallery", index: Index("gallery_tool_ordinal_idx", on: "tool", "ordinal")),
                                      RemoveField(modelName: "Gallery", name: "rating")], cleanup.operations.list))
    }

    // MARK: - Issues

    // Only the first issue is compared once the model records one (§10, question 7).
    func test_typedVerbs_appendOneInvalidDeclaration() {
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel, Operations().deleteModel(gallery.alias("g")))
        assertIssue("The model name 'a.b' contains '.', which a reference reads as 'app.Model'.",
                    Operations().deleteModel(Table("a.b")))
        assertIssue("'SELECT * FROM \"aux\".\"VISUAL_MEDIA\"'" + Self.notATable,
                    Operations().alterModelTable("VisualMedia", to: Table("VISUAL_MEDIA", database: "aux")))
        assertIssue("The table name 'a?b' contains '?', which cannot be written into a schema statement.",
                    Operations().alterModelTable("VisualMedia", to: Table("a?b")))
        assertIssue("The table name 'a?b' contains '?', which cannot be written into a schema statement.",
                    Operations().renameModel(gallery, to: Table("a?b")))
        // The two operations of a rename become one.
        assertIssue("'SELECT * FROM \"PICTURE\" AS \"p\"'" + Self.notAModel, Operations().renameModel(gallery, to: picture.alias("p")))
        assertIssue("The model name 'a.b' contains '.', which a reference reads as 'app.Model'.",
                    Operations().renameModel(Table("a.b"), to: Table("c?d")))
        assertIssue("'lower(\"title\")'" + Self.notAField, Operations().alterUniqueTogether(gallery, [[nameColumn, title.lowercaseString]]))
        assertIssue("'\"TOOL\".\"tab\"'" + Self.notAField, Operations().alterIndexTogether(gallery, [[tool[tab]]]))
        assertIssue("'\"TOOL\".\"parent\"'" + Self.notAField, Operations().alterOrderWithRespectTo(gallery, tool[parent]))
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                    Operations().alterModelTableComment(gallery.alias("g"), to: "c"))
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel, Operations().alterModelOptions(gallery.alias("g"), [:]))
        // With three issues, the first one wins.
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                    Operations().alterUniqueTogether(gallery.alias("g"), [[title.lowercaseString, tool[tab]]]))

        assertIssue("'lower(\"title\")'" + Self.notAField, Operations().renameIndex(gallery, fields: [toolName, title.lowercaseString], to: "i"))
        for chain in [Operations().addIndex(Table("a.b"), Index("i", on: "a")), Operations().removeIndex(Table("a.b"), "i"),
                      Operations().renameIndex(Table("a.b"), "i", to: "j"), Operations().addConstraint(Table("a.b"), .unique("u", ["a"])),
                      Operations().removeConstraint(Table("a.b"), "u"), Operations().alterConstraint(Table("a.b"), "u", .unique("u", ["a"]))] {
            assertIssue("The model name 'a.b' contains '.', which a reference reads as 'app.Model'.", chain)
        }
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                    Operations().addIndex(gallery.alias("g"), Index("i", on: toolName)))
        // The parts keep their own issues, and the operations that carry them throw the first.
        let index = Index("i", on: title.lowercaseString), constraint = Constraint.unique("u", title.lowercaseString)
        let parts = Operations().addIndex(gallery, index).addConstraint(gallery, constraint).alterConstraint(gallery, "u", constraint)
        XCTAssertTrue(sameOperations([AddIndex(modelName: "GALLERY", index: index), AddConstraint(modelName: "GALLERY", constraint: constraint),
                                      AlterConstraint(modelName: "GALLERY", name: "u", constraint: constraint)], parts.list))
        for operation in parts.list {
            XCTAssertThrowsError(try operation.validate())
        }
        assertIssue("'lower(\"title\")'" + Self.notAField, Operations().removeField(gallery, title.lowercaseString))
        assertIssue("'\"TOOL\".\"title\"'" + Self.notAField, Operations().removeField(gallery, tool[title]))
        assertIssue("'\"TOOL\".\"position\"'" + Self.notAField, Operations().addField(gallery, tool[position]))
        assertIssue("'\"TOOL\".\"title\"'" + Self.notAField, Operations().renameField(gallery, nameColumn, to: tool[title]))
        assertIssue("The column name 'a?b' contains '?', which cannot be written into a schema statement.",
                    Operations().addField(gallery, SQLite.Expression<Int>("a?b")))
        assertIssue("The column name 'a?b' contains '?', which cannot be written into a schema statement.",
                    Operations().renameField(gallery, nameColumn, to: SQLite.Expression<String>("a?b")))
        assertIssue("GALLERY.position is declared 'TEXT' (TEXT affinity) and cannot be read as INTEGER (INTEGER affinity).",
                    Operations().addField(gallery, position, Field(String.self)))
        assertIssue("GALLERY.rating is declared 'real' (REAL affinity) and cannot be read as INTEGER (INTEGER affinity).",
                    Operations().alterField(gallery, SQLite.Expression<Int?>("rating"), .float().null()))
        assertIssue("GALLERY.title allows NULL and cannot be read as SQLite.Expression<String>.",
                    Operations().addField(gallery, title, Field(String.self).null()))
        assertIssue("GALLERY.parent is NOT NULL and cannot be read as SQLite.Expression<String?>.",
                    Operations().alterField(gallery, parent, Field(String.self)))
        assertIssue("GALLERY.name is named by the column 'name', but its field names the column 'NAME'.",
                    Operations().alterField(gallery, nameColumn, Field(String.self).column("NAME")))
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                    Operations().renameField(gallery.alias("g"), title.lowercaseString, to: SQLite.Expression<String>("a?b")))
        // The field's own issues stay on it, and AddField throws the first.
        let typedField = Operations().addField(gallery, position, Field(Int.self).column(tool[position]))
        XCTAssertNotNil(typedField.list.first as? AddField)
        XCTAssertThrowsError(try typedField.list.first?.validate())
        // A chain keeps what came before the verb.
        let chain = Operations().deleteModel("TOOL").deleteModel(Table("a.b"))
        XCTAssertEqual(2, chain.list.count)
        XCTAssertEqual(DeleteModel(name: "TOOL"), chain.list.first as? DeleteModel)
    }

    // MARK: - Validation and the database

    /// A history that creates `GALLERY` and then runs `second`.
    private func history(_ second: Migration, _ base: Model = Model("GALLERY").table("GALLERY").field("name", .char(40))) -> Migrator {
        Migrator().app("ztron", Migration("0001_initial").initial().createModel(base), second.after("0001_initial"))
    }

    func test_validate_reportsTypedVerbs() {
        let alias = "'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel
        assertThrows(alias, try history(Migration("0002_x").deleteModel(gallery.alias("g"))).validate())
        assertThrows(alias, try history(Migration("0002_x").separate(state: Operations().deleteModel(gallery.alias("g")))).validate())
        assertThrows(alias, try history(Migration("0002_x").separate(database: Operations().deleteModel(gallery.alias("g")))).validate())
        // What needs the state is the state's to report, in the twin's words.
        assertThrows("No installed app with label 'ztron' has a model named 'ztron_gallery'.",
                     try history(Migration("0002_x").deleteModel(Table("ZTRON_GALLERY")),
                                 Model("Gallery").table("ZTRON_GALLERY")).validate())
        assertThrows("ztron.gallery has no field named 'rating'", try history(Migration("0002_x").removeField(gallery, rating)).validate())
        assertThrows("ztron.gallery has no field named 'rating'",
                     try history(Migration("0002_x").alterField(gallery, rating, .float().null())).validate())
        assertThrows("ztron.gallery has no field named 'rating'",
                     try history(Migration("0002_x").renameField(gallery, rating, to: SQLite.Expression<Double?>("stars"))).validate())
        // The sets store their names unchecked, as their twins do.
        let nope = SQLite.Expression<String>("nope")
        XCTAssertNoThrow(try history(Migration("0002_x").alterUniqueTogether(gallery, [[nope]])).validate())
        XCTAssertNoThrow(try history(Migration("0002_x").alterIndexTogether(gallery, [[nope]])).validate())
        XCTAssertNoThrow(try history(Migration("0002_x").alterOrderWithRespectTo(gallery, nope)).validate())
        XCTAssertNoThrow(try history(Migration("0002_x").renameIndex(gallery, fields: [nope], to: "i")).validate())
        assertThrows("RenameIndex requires one of old_name and old_fields arguments to be set.",
                     try history(Migration("0002_x").renameIndex(gallery, fields: [], to: "i")).validate())
    }

    // The typed rename writes `RenameModel` and `AlterModelTable`, so the table follows the model's name.
    func test_renameModel_movesTheTableWithTheName() throws {
        let initial = Migration("0001_initial").initial()
            .createModel(Model("GALLERY").table("GALLERY").field("name", .char(40)))
            .createModel(Model("TOOL").table("TOOL").field("gallery", .foreignKey("GALLERY")))
        let renamed = Migrator().app("ztron", initial, Migration("0002_rename").after("0001_initial").renameModel(gallery, to: picture))
        _ = try renamed.migrate(db)
        let fresh = try Connection()
        _ = try Migrator().app("ztron", Migration("0001_initial").initial()
            .createModel(Model("PICTURE").table("PICTURE").field("name", .char(40)))
            .createModel(Model("TOOL").table("TOOL").field("gallery", .foreignKey("PICTURE")))).migrate(fresh)
        XCTAssertEqual(try snapshot(fresh), try snapshot(db))
        XCTAssertEqual(0, try db.prepare("PRAGMA foreign_key_check").map { $0 }.count)

        _ = try renamed.migrate(db, "ztron", to: "0001_initial")
        let original = try Connection()
        _ = try Migrator().app("ztron", initial).migrate(original)
        XCTAssertEqual(try snapshot(original), try snapshot(db))

        XCTAssertEqual("""
            BEGIN;
            --
            -- Rename model GALLERY to PICTURE
            --
            -- (no-op)
            --
            -- Rename table for PICTURE to PICTURE
            --
            ALTER TABLE "GALLERY" RENAME TO "PICTURE";
            COMMIT;
            """, try renamed.sql(try Connection(), "ztron", "0002_rename"))

        let folded = MigrationOptimizer.optimize([CreateModel(model: Model("GALLERY").table("GALLERY").field("name", .char(40)))] +
                                                 Operations().renameModel(gallery, to: picture).list, "ztron")
        XCTAssertTrue(sameOperations([CreateModel(model: Model("PICTURE").table("PICTURE").field("name", .char(40)))], folded),
                      "\(folded)")
    }

    // A NOT NULL column without a default cannot be added to a table that has rows, typed or not.
    func test_addField_columnOnlyIsNotNullWithoutDefault() throws {
        let initial = Migration("0001_initial").initial().createModel(Model("GALLERY").table("GALLERY").field("name", .char(40)))
        _ = try Migrator().app("ztron", initial).migrate(db)
        try db.run("INSERT INTO \"GALLERY\" (\"name\") VALUES ('a')")
        let typed = Migrator().app("ztron", initial, Migration("0002_position").after("0001_initial").addField(gallery, position))
        let twin = Migrator().app("ztron", initial,
                                  Migration("0002_position").after("0001_initial").addField("GALLERY", "position", Field(Int.self)))
        var messages: [String] = []
        for migrator in [typed, twin] {
            XCTAssertThrowsError(try migrator.migrate(db)) { messages.append("\($0)") }
        }
        XCTAssertEqual(["NOT NULL constraint failed: new__GALLERY.position (code: 19)"], Array(Set(messages)))
        XCTAssertEqual(2, messages.count)
    }

    /// The schema without the history table.
    private func snapshot(_ connection: Connection) throws -> [String] {
        try connection.prepare("SELECT type, name, tbl_name, sql FROM sqlite_master WHERE name NOT LIKE 'ztron_migrations%' " +
                               "ORDER BY type, name").map { row in row.map { $0.map { "\($0)" } ?? "NULL" }.joined(separator: " | ") }
    }
}
