import XCTest
import SQLite
@testable import ZTronMigrations

class StateReferencesTests: XCTestCase {
    private let gallery = ModelKey("ztron", "gallery")
    private let tool = ModelKey("ztron", "tool")

    // MARK: - field_references

    func test_fieldReferences_isFalseWithoutARelationOrForAnotherModel() {
        XCTAssertFalse(fieldReferences(gallery, .integer(), tool))
        XCTAssertFalse(fieldReferences(gallery, .foreignKey("ztron.Map"), tool))
        XCTAssertFalse(fieldReferences(gallery, .foreignKey("guides.Tool"), tool))
    }

    func test_fieldReferences_resolvesTheModelInItsScope() {
        XCTAssertTrue(fieldReferences(gallery, .foreignKey("ztron.Tool"), tool))
        XCTAssertTrue(fieldReferences(gallery, .foreignKey("Tool"), tool))
        XCTAssertTrue(fieldReferences(tool, .foreignKey("self"), tool))
        XCTAssertFalse(fieldReferences(gallery, .foreignKey("self"), tool))
        XCTAssertFalse(fieldReferences(ModelKey("guides", "walkthrough"), .foreignKey("Tool"), tool))
    }

    func test_fieldReferences_comparesANamedToField() {
        let byName = Field.foreignKey("Tool", "name")
        XCTAssertTrue(fieldReferences(gallery, byName, tool, "name"))
        XCTAssertFalse(fieldReferences(gallery, byName, tool, "tab"))
        XCTAssertTrue(fieldReferences(gallery, byName, tool, "name", .char(30)))
    }

    func test_fieldReferences_takesAnUnnamedToFieldAsThePrimaryKey() {
        let toPrimaryKey = Field.foreignKey("Tool")
        // Without the referenced field the answer is the conservative one.
        XCTAssertTrue(fieldReferences(gallery, toPrimaryKey, tool, "name"))
        XCTAssertTrue(fieldReferences(gallery, toPrimaryKey, tool, "id", .auto()))
        XCTAssertFalse(fieldReferences(gallery, toPrimaryKey, tool, "tab", .char(30)))
    }

    // MARK: - Foreign key constraints

    func test_constraintReferences_looksAtForeignKeysOnly() {
        let position = SQLite.Expression<Int>("position")
        XCTAssertFalse(constraintReferences(gallery, .check("c", position >= 0), tool))
        XCTAssertFalse(constraintReferences(gallery, .unique("u", "tool"), tool))
        let constraint = stateForeignKey("fk", ["tool", "tab"], "Tool", ["name", "tab"])
        XCTAssertTrue(constraintReferences(gallery, constraint, tool))
        XCTAssertTrue(constraintReferences(gallery, constraint, tool, "tab"))
        XCTAssertFalse(constraintReferences(gallery, constraint, tool, "tool"))
        XCTAssertFalse(constraintReferences(gallery, constraint, ModelKey("ztron", "map")))
        XCTAssertTrue(constraintReferences(tool, stateForeignKey("fk", ["parent"], "self", ["name"]), tool, "name"))
    }

    func test_withForeignKey_changesOnlyForeignKeys() {
        let constraint = stateForeignKey("fk", ["tool"], "Tool", ["name"])
        XCTAssertEqual(stateForeignKey("fk", ["tool"], "ztron.Instrument", ["name"]),
                       constraint.withForeignKey { $0.to = "ztron.Instrument" })
        XCTAssertEqual(.unique("u", "tool"), Constraint.unique("u", "tool").withForeignKey { $0.to = "x" })
    }

    // MARK: - get_references

    private func state() -> ProjectState {
        ProjectState(models: [
            stateModel("ztron", "Tool", ["name": Field(String.self).primaryKey(), "tab": Field(String.self)]),
            stateModel("ztron", "Gallery", [
                "name": Field(String.self), "tool": .foreignKey("Tool"), "tab": .foreignKey("ztron.Tool", "tab"),
                "parent": .foreignKey("self")
            ]).constraint(stateForeignKey("gallery_tool_fk", ["tool", "tab"], "Tool", ["name", "tab"])),
            stateModel("guides", "Walkthrough", ["tool": .foreignKey("ztron.Tool")])
        ])
    }

    func test_references_listsFieldsAndConstraintsInOrder() {
        let references = state().references(to: tool)
        XCTAssertEqual([gallery, gallery, gallery, ModelKey("guides", "walkthrough")], references.map(\.model))
        XCTAssertEqual(["tool", "tab", "gallery_tool_fk", "tool"], references.map(\.name))
        XCTAssertEqual(.field(.foreignKey("Tool")), references.first?.source)
        XCTAssertEqual(.constraint(stateForeignKey("gallery_tool_fk", ["tool", "tab"], "Tool", ["name", "tab"])),
                       references[2].source)
        XCTAssertEqual(["parent"], state().references(to: gallery).map(\.name))
        XCTAssertEqual([], state().references(to: ModelKey("guides", "walkthrough")))
        XCTAssertEqual(StateReference(model: gallery, name: "parent", source: .field(.foreignKey("self"))),
                       state().references(to: gallery).first)
    }

    func test_references_toAFieldFollowTheToFields() throws {
        let state = state()
        let tab = try XCTUnwrap(state.models[tool]?.fields["tab"])
        XCTAssertEqual(["tab", "gallery_tool_fk"], state.references(to: tool, field: ("tab", tab)).map(\.name))
        let name = try XCTUnwrap(state.models[tool]?.fields["name"])
        XCTAssertEqual(["tool", "gallery_tool_fk", "tool"], state.references(to: tool, field: ("name", name)).map(\.name))
    }

    // Django: django.db.migrations.utils.field_is_referenced
    func test_isFieldReferenced_asksWhetherAnyModelRefersToTheField() throws {
        let state = state()
        let tab = try XCTUnwrap(state.models[tool]?.fields["tab"])
        XCTAssertTrue(state.isFieldReferenced(tool, "tab", tab))
        let galleryName = try XCTUnwrap(state.models[gallery]?.fields["name"])
        XCTAssertFalse(state.isFieldReferenced(gallery, "name", galleryName))
    }

    // MARK: - Models and generated columns

    func test_modelReferences_checksFieldsAndConstraints() {
        let withField = Model("Gallery").field("tool", .foreignKey("Tool"))
        XCTAssertTrue(withField.references(tool, app: "ztron"))
        XCTAssertFalse(withField.references(tool, app: "guides"))
        XCTAssertFalse(withField.references(tool, app: "ztron", field: "tab", .char(30)))
        let withConstraint = Model("Gallery").field("tool", Field(String.self))
            .constraint(stateForeignKey("fk", ["tool"], "ztron.Tool", ["name"]))
        XCTAssertTrue(withConstraint.references(tool, app: "guides"))
        XCTAssertTrue(withConstraint.references(tool, app: "guides", field: "name"))
        XCTAssertFalse(withConstraint.references(tool, app: "guides", field: "tab"))
        XCTAssertFalse(Model("Plain").field("id", .auto()).references(tool, app: "ztron"))
        XCTAssertTrue(Model("Tool").field("parent", .foreignKey("self")).references(tool, app: "ztron"))
    }

    func test_generatedExpressionMentions_scansIdentifiers() {
        let name = SQLite.Expression<String>("name")
        let field = Field.generated(name.uppercaseString + "position", as: .text())
        XCTAssertTrue(field.generatedExpressionMentions("name"))
        XCTAssertTrue(field.generatedExpressionMentions("NAME"))
        // A bound text value is not in the template, so it is not an identifier.
        XCTAssertFalse(field.generatedExpressionMentions("position"))
        XCTAssertFalse(Field.text().generatedExpressionMentions("name"))
    }
}
