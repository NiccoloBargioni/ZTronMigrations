import XCTest
import SQLite
@testable import ZTronMigrations

private let position = SQLite.Expression<Int>("position")
private let title = SQLite.Expression<String>("name")
private let galleryTable = Table("GALLERY"), toolTable = Table("TOOL"), visualMedia = Table("VISUAL_MEDIA")
private let nameColumn = SQLite.Expression<String>("name"), titleColumn = SQLite.Expression<String>("title")
private let toolName = SQLite.Expression<String>("tool"), tab = SQLite.Expression<String>("tab")
private let rating = SQLite.Expression<Double?>("rating"), parent = SQLite.Expression<String?>("parent")
private let plainModel = "a model is named by a plain Table(name), without a database, an alias or a clause."
private let bareOrGallery = "a field is named by its column, SQLite.Expression<V>(name), bare or qualified by 'GALLERY'."

class ModelTests: XCTestCase {
    private var gallery: Model {
        Model("Gallery")
            .field("name", Field(String.self))
            .field("position", Field(Int.self))
            .field("tool", Field(String.self))
            .primaryKey("name", "tool")
            .table("GALLERY")
            .check("gallery_position_gte_0", position >= 0)
            .with { $0.appLabel = "ztron" }
    }

    func test_model_collectsFieldsInOrder() {
        XCTAssertEqual(["name", "position", "tool", "pk"], gallery.fields.names)
        XCTAssertEqual(["name", "tool"], gallery.fields["pk"]?.compositeFields)
        XCTAssertEqual("Gallery", gallery.name)
        XCTAssertEqual("gallery", gallery.nameLower)
        XCTAssertEqual(ModelKey("ztron", "gallery"), gallery.key)
        XCTAssertEqual("ztron.Gallery", gallery.label)
    }

    func test_tableName_defaultsToAppAndModelInLowerCase() {
        XCTAssertEqual("GALLERY", gallery.tableName)
        XCTAssertEqual("ztron_visualmedia", Model("VisualMedia").with { $0.appLabel = "ZTron" }.tableName)
    }

    // Django: Options.contribute_to_class takes an empty db_table for the default table.
    func test_tableName_takesAnEmptyTableForUnset() throws {
        XCTAssertEqual("ztron_gallery", Model("Gallery").table("").with { $0.appLabel = "ztron" }.tableName)
        var state = ProjectState()
        try CreateModel(model: Model("Gallery").field("id", .auto())).stateForwards("ztron", &state)
        try AlterModelTable(name: "Gallery", table: "").stateForwards("ztron", &state)
        XCTAssertEqual("ztron_gallery", try state.model("ztron", "gallery").tableName)
        let db = try Connection()
        try Migrator().app("ztron", Migration("0001_initial").createModel(Model("Gallery").table("").field("id", .auto())))
            .migrate(db)
        let tables = try db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite%'")
        XCTAssertEqual(["ztron_gallery", "ztron_migrations"], tables.compactMap { $0[0] as? String }.sorted())
    }

    func test_options_chain() {
        let model = Model("M")
            .index(Index("m_a_idx", on: "a"))
            .unique("m_a_b_uniq", "a", "b")
            .foreignKey("m_fk", ["a"], references: "ztron.Tool", ["name"], onUpdate: .cascade, onDelete: .restrict,
                        deferrable: .initiallyDeferred)
            .uniqueTogether("a", "b").uniqueTogether("a", "b").uniqueTogether("b", "c")
            .indexTogether("a", "b").indexTogether("a", "b")
            .orderWithRespectTo("a")
            .comment("a table")
            .unmanaged()
            .swappable("SLOT")
            .withoutRowid()
            .strict()
            .inheriting("ztron.Base", "Mixin")
            .option("ordering", ["a", "-b"])
            .option("verbose_name", "thing")
        XCTAssertEqual(["m_a_idx"], model.indexes.map(\.name))
        XCTAssertEqual(["m_a_b_uniq", "m_fk"], model.constraints.map(\.name))
        XCTAssertEqual([["a", "b"], ["b", "c"]], model.uniqueTogether)
        XCTAssertEqual([["a", "b"]], model.indexTogether)
        XCTAssertEqual("a", model.orderWithRespectTo)
        XCTAssertEqual("a table", model.dbTableComment)
        XCTAssertFalse(model.managed)
        XCTAssertEqual("SLOT", model.swappable)
        XCTAssertTrue(model.isWithoutRowid)
        XCTAssertTrue(model.isStrict)
        XCTAssertEqual(["ztron.Base", "Mixin"], model.bases)
        XCTAssertEqual(.list([.string("a"), .string("-b")]), model.extras["ordering"])
        XCTAssertEqual(.string("thing"), model.extras["verbose_name"])
        XCTAssertNoThrow(try model.validate())
    }

    func test_field_resolvesOrderToTheRelatedField() {
        let model = Model("M").field("parent", .foreignKey("P")).orderWithRespectTo("parent")
        XCTAssertEqual(.foreignKey("P"), model.field(named: "_order"))
        XCTAssertEqual(.foreignKey("P"), model.field(named: "parent"))
        XCTAssertNil(model.field(named: "missing"))
        XCTAssertNil(Model("M").field(named: "_order"))
    }

    func test_effectiveFields_addAnImplicitKeyAndTheOrderColumn() {
        let model = Model("M").field("parent", .foreignKey("P")).orderWithRespectTo("parent")
        XCTAssertEqual(["id", "parent", "_order"], model.effectiveFields.names)
        XCTAssertEqual(true, model.effectiveFields["id"]?.autoCreated)
        XCTAssertEqual("id", model.primaryKeyField?.name)
        XCTAssertEqual(["name", "position", "tool", "pk"], gallery.effectiveFields.names)
        XCTAssertEqual("pk", gallery.primaryKeyField?.name)
        let keyed = Model("K").field("code", Field(String.self).primaryKey())
        XCTAssertEqual(["code"], keyed.effectiveFields.names)
    }

    func test_lookups_throwDjangosMessages() throws {
        let model = Model("M").index(Index("i", on: "a")).check("c", position >= 0)
        XCTAssertEqual("i", try model.index(named: "i").name)
        XCTAssertEqual("c", try model.constraint(named: "c").name)
        assertThrows("No index named x on model M", try model.index(named: "x"))
        assertThrows("No constraint named x on model M", try model.constraint(named: "x"))
    }

    func test_validate_reportsDuplicateFields() {
        let model = Model("M").field("a", .integer()).field("a", .text())
        assertThrows("Found duplicate value a in CreateModel fields argument.", try model.validate())
    }

    // §2.3: a part's issues are the model's, and the field's come before the duplicate check.
    func test_parts_copyTheirIssuesInOrder() {
        var index = Index("i", on: "a")
        index.issues = ["index issue"]
        var constraint = Constraint.unique("u", "a")
        constraint.issues = ["constraint issue"]
        let field = Field.integer().with { $0.issues = ["field issue"] }
        let model = Model("M").field("a", .integer()).index(index).constraint(constraint).field("a", field)
        XCTAssertEqual(["index issue", "constraint issue", "field issue",
                        "Found duplicate value a in CreateModel fields argument."], model.issues)
        XCTAssertEqual(["index issue"], model.indexes.first?.issues)
        assertThrows("index issue", try model.validate())
        XCTAssertNotEqual(Model("M").index(Index("i", on: "a")), Model("M").index(index))
    }

    // §3.y: Python evaluates the field before CreateModel checks the names.
    func test_field_reportsTheIssuesOfItsFields() {
        let qualified = Field(Int.self).column(Table("M")[position])
        let model = Model("M").field("a", .integer()).field("a", qualified)
        let notBare = "Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got '\"M\".\"position\"'."
        XCTAssertEqual([notBare, "Found duplicate value a in CreateModel fields argument."], model.issues)
        assertThrows(notBare, try model.validate())
    }

    func test_validate_reportsDuplicateBases() {
        assertThrows("Found duplicate value ztron.base in CreateModel bases argument.",
                     try Model("M").inheriting("ztron.Base", "ztron.base").validate())
    }

    func test_validate_reportsUnnamedAndMixedIndexes() {
        assertThrows("Indexes passed to ModelState require a name attribute. <Index: fields=['a']> doesn't have one.",
                     try Model("M").index(Index("", on: "a")).validate())
        let mixed = Index(name: "i", fields: ["a"], expressions: [SQLFragment(title.lowercaseString)])
        assertThrows("Index.fields and expressions are mutually exclusive.", try Model("M").index(mixed).validate())
        assertThrows("A model needs a name.", try Model("").validate())
    }

    func test_validate_reportsUnbalancedFragments() {
        let broken = SQLite.Expression<Bool>("\"a\" = ? AND \"b\" = '?'", [1])
        assertThrows(
            "The SQL fragment '\"a\" = ? AND \"b\" = \\'?\\'' of model M must contain exactly one '?' per bound " +
                "value, and only as a placeholder.",
            try Model("M").check("c", broken).validate()
        )
        XCTAssertThrowsError(try Model("M").index(Index("i", on: "a").where(broken)).validate())
        XCTAssertThrowsError(try Model("M").field("g", .generated(broken, as: .integer())).validate())
        XCTAssertThrowsError(try Model("M").field("d", Field(Int.self).dbDefault(expression: broken)).validate())
    }

    func test_resolveRelation_scopesReferences() {
        XCTAssertEqual(ModelKey("ztron", "gallery"), resolveRelation("self", app: "ztron", model: "Gallery"))
        XCTAssertEqual(ModelKey("guides", "walkthrough"), resolveRelation("guides.Walkthrough", app: "ztron", model: "G"))
        XCTAssertEqual(ModelKey("ztron", "tool"), resolveRelation("Tool", app: "ztron", model: "Gallery"))
    }

    func test_optionValue_isExpressibleByLiterals() {
        let values: [OptionValue] = ["a", 1, 1.5, true, ["b", 2]]
        XCTAssertEqual([.string("a"), .integer(1), .double(1.5), .bool(true), .list([.string("b"), .integer(2)])], values)
    }

    // MARK: - Typed declarations (§4)

    func test_typed_lowerToTheirStringTwins() {
        let base = Model(galleryTable)
        let twins: [(Model, Model)] = [
            (base, Model("GALLERY").table("GALLERY")),
            (Model("VisualMedia").table(visualMedia), Model("VisualMedia").table("VISUAL_MEDIA")),
            (Model(Table("")), Model("").table("")),
            (Model("VisualMedia").table(Table("")), Model("VisualMedia").table("")),
            (base.field(titleColumn), base.field("title", Field(String.self))),
            (base.field(rating), base.field("rating", Field(Double.self).null())),
            (base.field(galleryTable[titleColumn]), base.field("title", Field(String.self))),
            (Model("VisualMedia").table(visualMedia).field(visualMedia[titleColumn]),
             Model("VisualMedia").table("VISUAL_MEDIA").field("title", Field(String.self))),
            (Model("Gallery").field(titleColumn, .text()), Model("Gallery").field("title", .text())),
            (base.field(rating, .float().null()), base.field("rating", .float().null())),
            (base.field(galleryTable[titleColumn], .char(30)), base.field("title", .char(30))),
            (base.field(parent, .foreignKey("GALLERY").null()), base.field("parent", .foreignKey("GALLERY").null())),
            (base.field(toolName, .foreignKey("TOOL")), base.field("tool", .foreignKey("TOOL"))),
            (base.field(SQLite.Expression<String>("loud"), .generated(titleColumn.uppercaseString)),
             base.field("loud", .generated(titleColumn.uppercaseString, as: Field(String.self)))),
            (base.field(position, Field(Int.self).column("position")), base.field("position", Field(Int.self).column("position"))),
            (base.primaryKey(nameColumn, toolName), base.primaryKey("name", "tool")),
            (base.primaryKey(galleryTable[nameColumn]), base.primaryKey("name")),
            (base.unique("u", nameColumn, galleryTable[titleColumn]), base.unique("u", "name", "title")),
            (base.foreignKey("fk", [toolName, tab], references: toolTable, app: "guides", [nameColumn, tab], onDelete: .cascade),
             base.foreignKey("fk", ["tool", "tab"], references: "guides.TOOL", ["name", "tab"], onDelete: .cascade)),
            (base.foreignKey("fk", [galleryTable[toolName]], references: toolTable, [toolTable[nameColumn]], onUpdate: .cascade,
                             deferrable: .initiallyDeferred),
             base.foreignKey("fk", ["tool"], references: "TOOL", ["name"], onUpdate: .cascade, deferrable: .initiallyDeferred)),
            (base.foreignKey("fk", [parent], references: galleryTable, [nameColumn]),
             base.foreignKey("fk", ["parent"], references: "GALLERY", ["name"])),
            (base.uniqueTogether(nameColumn, tab), base.uniqueTogether("name", "tab")),
            (base.uniqueTogether(nameColumn, tab).uniqueTogether(galleryTable[nameColumn], tab), base.uniqueTogether("name", "tab")),
            (base.indexTogether(toolName, tab), base.indexTogether("tool", "tab")),
            (base.indexTogether(toolName, tab).indexTogether(toolName, tab), base.indexTogether("tool", "tab")),
            (base.orderWithRespectTo(parent), base.orderWithRespectTo("parent")),
            (base.orderWithRespectTo(galleryTable[position]), base.orderWithRespectTo("position")),
            (base.inheriting(Table("BASE"), app: "core"), base.inheriting("core.BASE")),
            (base.inheriting(Table("BASE"), Table("MIXIN")), base.inheriting("BASE", "MIXIN")),
            (base.index(Index("i", on: toolName, tab)), base.index(Index("i", on: "tool", "tab"))),
            (base.constraint(.unique("u", titleColumn, where: position >= 0)),
             base.constraint(.unique("u", ["title"], where: position >= 0))),
            (base.constraint(.foreignKey("fk", [toolName], references: toolTable, [toolTable[nameColumn]])),
             base.constraint(.foreignKey("fk", ["tool"], references: "TOOL", ["name"])))
        ]
        for (typed, string) in twins {
            XCTAssertEqual(string, typed)
            XCTAssertEqual([], typed.issues)
        }
    }

    func test_typedNames_recordWhatTheyCannotRead() {
        let alias = "'SELECT * FROM \"GALLERY\" AS \"g\"' does not name a model: \(plainModel)"
        XCTAssertEqual([alias], Model(galleryTable.alias("g")).issues)
        XCTAssertEqual(Model(""), Model(galleryTable.alias("g")).with { $0.issues = [] })
        assertThrows(alias, try Model(galleryTable.alias("g")).validate())
        XCTAssertEqual(["The model name 'a.b' contains '.', which a reference reads as 'app.Model'."], Model(Table("a.b")).issues)
        XCTAssertEqual(["The table name 'a?b' contains '?', which cannot be written into a schema statement."],
                       Model(Table("a?b")).issues)
        XCTAssertEqual(Model("a?b").table("a?b"), Model(Table("a?b")).with { $0.issues = [] })
        assertThrows("A model needs a name.", try Model(Table("")).validate())

        let aux = "'SELECT * FROM \"aux\".\"VISUAL_MEDIA\"' does not name a table: a table is named by a plain Table(name), " +
            "without a database, an alias or a clause."
        let unplain = Model("VisualMedia").table("OLD").table(Table("VISUAL_MEDIA", database: "aux"))
        XCTAssertEqual([aux], unplain.issues)
        XCTAssertEqual(Model("VisualMedia").table("OLD"), unplain.with { $0.issues = [] })
        XCTAssertEqual(["The table name 'V?M' contains '?', which cannot be written into a schema statement."],
                       Model("VisualMedia").table(Table("V?M")).issues)
        XCTAssertEqual(Model("VisualMedia").table("V?M"), Model("VisualMedia").table(Table("V?M")).with { $0.issues = [] })
        // Question 7: the reading goes on after S1; only the first issue is thrown.
        XCTAssertEqual(alias, Model(galleryTable.alias("g")).field(toolTable[titleColumn]).issues.first)
    }

    func test_typedField_recordsWhatItCannotRead() {
        let base = Model(galleryTable)
        let lower = "'lower(\"title\")' does not name a field of model GALLERY: \(bareOrGallery)"
        XCTAssertEqual([lower], base.field(titleColumn.lowercaseString).issues)
        XCTAssertEqual(base, base.field(titleColumn.lowercaseString, .text()).with { $0.issues = [] })
        XCTAssertEqual(["'\"GALLERY\".\"title\"' does not name a field of model Gallery: a field is named by its column, " +
                            "SQLite.Expression<V>(name), bare."], Model("Gallery").field(galleryTable[titleColumn]).issues)
        XCTAssertEqual(["The column name 'a?b' contains '?', which cannot be written into a schema statement."],
                       base.field(SQLite.Expression<Int>("a?b")).issues)
        XCTAssertEqual(["GALLERY.title is named by the column 'title', but its field names the column 'TITLE'."],
                       base.field(titleColumn, Field(String.self).column("TITLE")).issues)
        XCTAssertEqual(["GALLERY.rating is declared 'real' (REAL affinity) and cannot be read as INTEGER (INTEGER affinity)."],
                       base.field(SQLite.Expression<Int?>("rating"), .float().null()).issues)
        XCTAssertEqual(["GALLERY.title allows NULL and cannot be read as SQLite.Expression<String>."],
                       base.field(titleColumn, Field(String.self).null()).issues)
        XCTAssertEqual(["GALLERY.subtitle is NOT NULL and cannot be read as SQLite.Expression<String?>."],
                       base.field(SQLite.Expression<String?>("subtitle"), Field(String.self)).issues)
        XCTAssertEqual([], base.field(parent, .foreignKey("GALLERY")).issues.filter { $0.contains("declared") })
        // Column, then the field's own, then the duplicate.
        let own = Field(String.self).null().column(galleryTable[titleColumn])
        let issues = base.field("title", .text()).field(titleColumn, own).issues
        XCTAssertEqual(3, issues.count)
        XCTAssertEqual("GALLERY.title allows NULL and cannot be read as SQLite.Expression<String>.", issues.first)
        XCTAssertTrue(issues[1].hasPrefix("Field.column(_:) takes a bare column"), issues[1])
        XCTAssertEqual("Found duplicate value title in CreateModel fields argument.", issues[2])
    }

    func test_typedKeysAndSets_recordColumnsThatNameNoField() {
        let base = Model(galleryTable)
        let lower = "'lower(\"title\")' does not name a field of model GALLERY: \(bareOrGallery)"
        XCTAssertEqual([lower], base.primaryKey(nameColumn, titleColumn.lowercaseString).issues)
        XCTAssertEqual(base.primaryKey("name"), base.primaryKey(nameColumn, titleColumn.lowercaseString).with { $0.issues = [] })
        XCTAssertEqual([lower], base.unique("u", titleColumn.lowercaseString, nameColumn).issues)
        XCTAssertEqual(base.unique("u", "name"), base.unique("u", titleColumn.lowercaseString, nameColumn).with { $0.issues = [] })
        XCTAssertEqual([lower], base.uniqueTogether(nameColumn, titleColumn.lowercaseString).issues)
        XCTAssertEqual([lower], base.indexTogether(titleColumn.lowercaseString, nameColumn).issues)
        XCTAssertEqual(base.indexTogether("name"), base.indexTogether(titleColumn.lowercaseString, nameColumn).with { $0.issues = [] })
        XCTAssertEqual(["'\"TOOL\".\"parent\"' does not name a field of model GALLERY: \(bareOrGallery)"],
                       base.orderWithRespectTo(toolTable[parent]).issues)
        XCTAssertEqual(base, base.orderWithRespectTo(toolTable[parent]).with { $0.issues = [] })

        let foreignKey = base.foreignKey("fk", [titleColumn.lowercaseString, toolName], references: toolTable.alias("t"),
                                         [galleryTable[nameColumn]])
        // Question 7: the reading goes on after S1, whose later texts are never shown, so only the issues up
        // to the model's are compared.
        XCTAssertEqual([lower, "'SELECT * FROM \"TOOL\" AS \"t\"' does not name a model: \(plainModel)"],
                       Array(foreignKey.issues.prefix(2)))
        XCTAssertEqual(3, foreignKey.issues.count)
        XCTAssertEqual(base.foreignKey("fk", ["tool"], references: "", []), foreignKey.with {
            $0.issues = []
            $0.constraints[0].issues = []
        })
        XCTAssertEqual(["'\"GALLERY\".\"name\"' does not name a field of model guides.TOOL: a field is named by its column, " +
                            "SQLite.Expression<V>(name), bare or qualified by 'TOOL'."],
                       base.foreignKey("fk", [toolName], references: toolTable, app: "guides", [galleryTable[nameColumn]]).issues)
        XCTAssertEqual(["'' is not an app label: a label is not empty and contains no '.'."],
                       base.foreignKey("fk", [toolName], references: toolTable, app: "", [nameColumn]).issues)
        XCTAssertEqual(["The model name 'a.b' contains '.', which a reference reads as 'app.Model'."],
                       base.foreignKey("fk", [toolName], references: Table("a.b"), [nameColumn]).issues)

        XCTAssertEqual(["'SELECT * FROM \"BASE\" AS \"b\"' does not name a model: \(plainModel)"],
                       base.inheriting(Table("BASE").alias("b"), Table("MIXIN")).issues)
        XCTAssertEqual(base.inheriting("MIXIN"), base.inheriting(Table("BASE").alias("b"), Table("MIXIN")).with { $0.issues = [] })
        XCTAssertEqual(["The model name 'a.b' contains '.', which a reference reads as 'app.Model'."],
                       base.inheriting(Table("a.b")).issues)
        XCTAssertEqual(["'x.y' is not an app label: a label is not empty and contains no '.'."],
                       base.inheriting(Table("BASE"), app: "x.y").issues)
        XCTAssertEqual(["Found duplicate value base in CreateModel bases argument."],
                       base.inheriting(Table("BASE"), Table("Base")).issues)
    }

    // §4.7: a Swift value passed where SQL is expected is bound, not parsed.
    func test_check_recordsABoundValue() {
        let message = "The SQL of constraint 'c' is the bound value 'position >= 0', not an expression: a Swift value " +
            "passed as SQL is bound, not parsed. Write it with the SQLite.swift DSL."
        XCTAssertEqual([message], Model("M").check("c", "position >= 0").issues)
        assertThrows(message, try Model("M").check("c", "position >= 0").validate())
        XCTAssertEqual([], Model("M").check("c", position >= 0).issues)
    }
}

class IndexTests: XCTestCase {
    private func withoutIssues(_ index: Index) -> Index {
        var copy = index
        copy.issues = []
        return copy
    }

    func test_index_splitsOrdersFromNames() {
        let index = Index("gallery_tool_position_idx", on: "tool", "-position")
        XCTAssertEqual("gallery_tool_position_idx", index.name)
        XCTAssertEqual(["tool", "position"], index.fieldNames)
        XCTAssertEqual([false, true], index.fieldsOrders.map(\.descending))
        XCTAssertEqual(index, Index("gallery_tool_position_idx", on: ["tool", "-position"]))
    }

    func test_index_takesExpressionsAndACondition() {
        let index = Index("i", expressions: title.lowercaseString).where(position >= 0)
        XCTAssertEqual(["lower(\"name\")"], index.expressions.map(\.sql))
        XCTAssertEqual("(\"position\" >= 0)", index.condition?.sql)
        XCTAssertTrue(index.fields.isEmpty)
        XCTAssertNotEqual(index, Index("i", expressions: title.lowercaseString))
    }

    func test_typedIndex_lowersToItsStringTwin() {
        XCTAssertEqual(Index("i", on: "tool", "tab"), Index("i", on: toolName, tab))
        XCTAssertEqual(Index("i", on: ["position"]), Index("i", on: position))
        XCTAssertEqual(Index("i", on: "tool", "-position"), Index("i", on: toolName, position.desc.expression))
        XCTAssertEqual(Index("i", on: "position"), Index("i", on: position.asc.expression))
        XCTAssertEqual(Index("i", on: "x DESC"), Index("i", on: SQLite.Expression<Int>("x DESC")))
        XCTAssertEqual([], Index("i", on: toolName, position.desc.expression).issues)
    }

    func test_typedIndex_recordsWhatItCannotRead() {
        XCTAssertEqual(["'lower(\"title\")' does not name a field of index 'i': a field is named by its column, " +
                            "SQLite.Expression<V>(name), bare. An index on expressions is declared with Index(_:expressions:)."],
                       Index("i", on: titleColumn.lowercaseString).issues)
        XCTAssertEqual(["'\"GALLERY\".\"tool\"' does not name a field of index 'i': a field is named by its column, " +
                            "SQLite.Expression<V>(name), bare. An index on expressions is declared with Index(_:expressions:)."],
                       Index("i", on: tab, galleryTable[toolName]).issues)
        XCTAssertEqual(Index("i", on: "tab"), withoutIssues(Index("i", on: tab, galleryTable[toolName])))
        XCTAssertEqual(["The index 'i' cannot name the field '-x' by its column: a leading '-' reads as descending order."],
                       Index("i", on: SQLite.Expression<Int>("-x"), position).issues)
        XCTAssertEqual(Index("i", on: "position"), withoutIssues(Index("i", on: SQLite.Expression<Int>("-x"), position)))
        // No trap on a placeholder without a value.
        XCTAssertEqual(1, Index("i", on: SQLite.Expression<String>(literal: "lower(?)")).issues.count)
    }

    // §4.7: a Swift value passed where SQL is expected is bound, not parsed.
    func test_expressionsAndCondition_recordABoundValue() {
        let bound = "is the bound value 'lower(name)', not an expression: a Swift value passed as SQL is bound, not parsed. " +
            "Write it with the SQLite.swift DSL."
        XCTAssertEqual(["The SQL of index 'i' \(bound)"], Index("i", expressions: title.lowercaseString, "lower(name)").issues)
        XCTAssertEqual(["The SQL of index 'i' is the bound value 1, not an expression: a Swift value passed as SQL is bound, " +
                            "not parsed. Write it with the SQLite.swift DSL."],
                       Index("i", on: "a").where(SQLite.Expression<Bool>(value: true)).issues)
        XCTAssertEqual([], Index("i", expressions: title.lowercaseString).where(position >= 0).issues)
        XCTAssertEqual(2, Index("i", expressions: "x").where("y").issues.count)
    }
}

class ConstraintTests: XCTestCase {
    func test_check_capturesItsCondition() {
        let constraint = Constraint.check("c", position >= 0)
        XCTAssertEqual("c", constraint.name)
        XCTAssertEqual(["(\"position\" >= 0)"], constraint.fragments.map(\.sql))
        XCTAssertNil(constraint.foreignKey)
        XCTAssertEqual(constraint, .check("c", position >= 0))
        XCTAssertNotEqual(constraint, .check("c", position >= 1))
    }

    func test_unique_takesFieldsExpressionsAndACondition() {
        XCTAssertEqual(Constraint.unique("u", "a", "b"), Constraint.unique("u", ["a", "b"]))
        XCTAssertEqual([], Constraint.unique("u", "a").fragments)
        XCTAssertEqual(["(\"position\" >= 0)"], Constraint.unique("u", ["a"], where: position >= 0).fragments.map(\.sql))
        XCTAssertEqual(["lower(\"name\")", "(\"position\" >= 0)"],
                       Constraint.unique("u", expressions: [title.lowercaseString], where: position >= 0)
                           .fragments.map(\.sql))
        XCTAssertEqual(["lower(\"name\")"], Constraint.unique("u", expressions: [title.lowercaseString]).fragments.map(\.sql))
    }

    func test_foreignKey_keepsEveryClause() {
        let constraint = Constraint.foreignKey("fk", ["tool", "tab"], references: "ztron.Tool", ["name", "tab"],
                                               onUpdate: .cascade, onDelete: .setNull, deferrable: .initiallyImmediate)
        XCTAssertEqual(["tool", "tab"], constraint.foreignKey?.fields)
        XCTAssertEqual("ztron.Tool", constraint.foreignKey?.to)
        XCTAssertEqual(["name", "tab"], constraint.foreignKey?.toFields)
        XCTAssertEqual(.cascade, constraint.foreignKey?.onUpdate)
        XCTAssertEqual(.setNull, constraint.foreignKey?.onDelete)
        XCTAssertEqual(.initiallyImmediate, constraint.foreignKey?.deferrable)
        XCTAssertEqual([], constraint.fragments)
        XCTAssertNil(Constraint.foreignKey("fk", ["a"], references: "T", ["b"]).foreignKey?.deferrable)
    }

    func test_typedUnique_lowersToItsStringTwin() {
        XCTAssertEqual(Constraint.unique("u", "tool", "tab"), Constraint.unique("u", toolName, tab))
        XCTAssertEqual(Constraint.unique("u", ["title"], where: position >= 0), Constraint.unique("u", titleColumn, where: position >= 0))
        XCTAssertEqual([], Constraint.unique("u", titleColumn, where: position >= 0).issues)
    }

    func test_typedUnique_recordsWhatItCannotRead() {
        let column = "'\"GALLERY\".\"title\"' does not name a field of constraint 'u': a field is named by its column, " +
            "SQLite.Expression<V>(name), bare."
        let bound = "The SQL of constraint 'u' is the bound value 'x > 0', not an expression: a Swift value passed as SQL is " +
            "bound, not parsed. Write it with the SQLite.swift DSL."
        XCTAssertEqual([column, bound], Constraint.unique("u", galleryTable[titleColumn], tab, where: "x > 0").issues)
        XCTAssertEqual(Constraint.unique("u", ["tab"], where: "x > 0"),
                       Constraint.unique("u", galleryTable[titleColumn], tab, where: "x > 0").with { $0.issues = [bound] })
    }

    func test_typedForeignKey_lowersToItsStringTwin() {
        XCTAssertEqual(Constraint.foreignKey("fk", ["tool"], references: "TOOL", ["name"]),
                       Constraint.foreignKey("fk", [toolName], references: toolTable, [toolTable[nameColumn]]))
        XCTAssertEqual(Constraint.foreignKey("fk", ["tool", "tab"], references: "guides.TOOL", ["name", "tab"], onUpdate: .cascade,
                                             onDelete: .setNull, deferrable: .initiallyImmediate),
                       Constraint.foreignKey("fk", [toolName, tab], references: toolTable, app: "guides", [nameColumn, tab],
                                             onUpdate: .cascade, onDelete: .setNull, deferrable: .initiallyImmediate))
    }

    func test_typedForeignKey_recordsWhatItCannotRead() {
        let constraint = Constraint.foreignKey("fk", [galleryTable[toolName]], references: Table("TOOL", database: "aux"),
                                               app: "guides", [nameColumn])
        XCTAssertEqual(["'\"GALLERY\".\"tool\"' does not name a field of constraint 'fk': a field is named by its column, " +
                            "SQLite.Expression<V>(name), bare.",
                        "'SELECT * FROM \"aux\".\"TOOL\"' does not name a model: \(plainModel)"], constraint.issues)
        XCTAssertEqual(Constraint.foreignKey("fk", [], references: "", ["name"]), constraint.with { $0.issues = [] })
    }

    // §4.7: a Swift value passed where SQL is expected is bound, not parsed.
    func test_sql_recordsABoundValue() {
        let bound = "is the bound value 'position >= 0', not an expression: a Swift value passed as SQL is bound, not parsed. " +
            "Write it with the SQLite.swift DSL."
        XCTAssertEqual(["The SQL of constraint 'c' \(bound)"], Constraint.check("c", "position >= 0").issues)
        XCTAssertEqual(["The SQL of constraint 'u' \(bound)"], Constraint.unique("u", ["a"], where: "position >= 0").issues)
        XCTAssertEqual(["The SQL of constraint 'u' \(bound)", "The SQL of constraint 'u' \(bound)"],
                       Constraint.unique("u", expressions: ["position >= 0"], where: "position >= 0").issues)
        XCTAssertEqual(["The SQL of constraint 'c' is the bound value 1, not an expression: a Swift value passed as SQL is " +
                            "bound, not parsed. Write it with the SQLite.swift DSL."],
                       Constraint.check("c", SQLite.Expression<Bool>(value: true)).issues)
        XCTAssertEqual([], Constraint.check("c", position >= 0).issues)
        XCTAssertEqual([], Constraint.unique("u", ["a"], where: position >= 0).issues)
        XCTAssertEqual([], Constraint.unique("u", expressions: [title.lowercaseString]).issues)
    }
}

class ProjectStateStorageTests: XCTestCase {
    private func model(_ app: String, _ name: String) -> Model {
        Model(name).field("id", .auto()).with { $0.appLabel = app }
    }

    func test_state_keepsModelsInInsertionOrder() throws {
        var state = ProjectState(models: [model("b", "Two"), model("a", "One")], realApps: ["real"])
        XCTAssertEqual(["Two", "One"], state.orderedModels.map(\.name))
        XCTAssertEqual(["real"], state.realApps)
        state.setModel(model("b", "Two").table("renamed"))
        XCTAssertEqual([ModelKey("b", "two"), ModelKey("a", "one")], state.modelKeys)
        XCTAssertEqual("renamed", try state.model("b", "TWO").tableName)
    }

    func test_state_reportsAMissingModel() {
        assertThrows("No installed app with label 'ztron' has a model named 'Missing'.",
                     try ProjectState().model("ztron", "Missing"))
    }

    func test_state_dropsModels() {
        var state = ProjectState(models: [model("a", "One"), model("a", "Two")])
        XCTAssertEqual("One", state.dropModel(ModelKey("a", "one"))?.name)
        XCTAssertNil(state.dropModel(ModelKey("a", "one")))
        XCTAssertEqual(["Two"], state.orderedModels.map(\.name))
    }

    func test_state_comparesByContent() {
        XCTAssertEqual(ProjectState(models: [model("a", "One")]), ProjectState(models: [model("a", "One")]))
        XCTAssertNotEqual(ProjectState(models: [model("a", "One")]), ProjectState())
        var withTrigger = ProjectState()
        withTrigger.triggers.append(TriggerState(app: "a", name: "t", model: "One", sql: "CREATE TRIGGER t"))
        withTrigger.views.append(ViewState(app: "a", name: "v", sql: "CREATE VIEW v", dependsOn: ["One"]))
        XCTAssertNotEqual(withTrigger, ProjectState())
        XCTAssertEqual(["One"], withTrigger.views.first?.dependsOn)
        XCTAssertEqual([], withTrigger.triggers.first?.dependsOn)
    }
}
