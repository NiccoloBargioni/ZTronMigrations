import XCTest
import SQLite
@testable import ZTronMigrations

private let position = SQLite.Expression<Int>("position")
private let title = SQLite.Expression<String>("name")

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
}

class IndexTests: XCTestCase {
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
