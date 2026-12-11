import XCTest
import SQLite
@testable import ZTronMigrations

class ProjectStateMutationTests: XCTestCase {
    private let missingGallery = "No installed app with label 'ztron' has a model named 'gallery'."

    private var empty = ProjectState()

    private func makeState() -> ProjectState {
        var state = ProjectState()
        state.addModel(stateModel("ztron", "Tool", ["name": Field(String.self).primaryKey(), "tab": Field(String.self)]))
        state.addModel(
            stateModel("ztron", "Gallery", [
                "name": Field(String.self), "position": Field(Int.self), "tool": Field(String.self).references("Tool")
            ])
            .primaryKey("name", "tool")
            .uniqueTogether("tool", "position")
            .indexTogether("tool", "position")
            .indexTogether("name", "position")
        )
        return state
    }

    private func gallery(_ state: ProjectState) throws -> Model {
        try state.model("ztron", "gallery")
    }

    // MARK: - Models

    func test_addModel_storesTheModelUnderItsKey() throws {
        XCTAssertEqual([ModelKey("ztron", "tool"), ModelKey("ztron", "gallery")], makeState().modelKeys)
        XCTAssertEqual("Gallery", try gallery(makeState()).name)
        var replaced = makeState()
        replaced.addModel(stateModel("ztron", "TOOL", ["id": .auto()]))
        XCTAssertEqual([ModelKey("ztron", "tool"), ModelKey("ztron", "gallery")], replaced.modelKeys)
        XCTAssertEqual(["id"], try replaced.model("ztron", "tool").fields.names)
    }

    func test_removeModel_removesIt() throws {
        var state = makeState()
        try state.removeModel("ztron", "Gallery")
        XCTAssertEqual([ModelKey("ztron", "tool")], state.modelKeys)
        assertThrows("No installed app with label 'ztron' has a model named 'Gallery'.",
                     try state.removeModel("ztron", "Gallery"))
    }

    func test_renameModel_repointsRelationsAndMovesTheModelToTheEnd() throws {
        var state = makeState()
        try state.addField("ztron", "tool", "parent", .foreignKey("self"), preserveDefault: true)
        try state.addField("ztron", "tool", "twin", .foreignKey("ztron.Tool"), preserveDefault: true)
        try state.renameModel("ztron", "Tool", "Instrument")
        XCTAssertEqual([ModelKey("ztron", "gallery"), ModelKey("ztron", "instrument")], state.modelKeys)
        XCTAssertEqual("Instrument", try state.model("ztron", "instrument").name)
        XCTAssertEqual("ztron.Instrument", try gallery(state).fields["tool"]?.relation?.to)
        XCTAssertEqual("self", try state.model("ztron", "instrument").fields["parent"]?.relation?.to)
        XCTAssertEqual("ztron.Instrument", try state.model("ztron", "instrument").fields["twin"]?.relation?.to)
        assertThrows("No installed app with label 'ztron' has a model named 'Tool'.",
                     try state.renameModel("ztron", "Tool", "Other"))
    }

    // §3.z: a typed self reference lowers to the bare name, which a rename repoints; "self" stays.
    func test_renameModel_repointsATypedSelfReference() throws {
        let node = Model("Node").field("id", .auto()).field("parent", .foreignKey(Table("Node")).null())
            .field("twin", .foreignKey("self").null())
        var state = ProjectState()
        state.addModel(node.with { $0.appLabel = "ztron" })
        try state.renameModel("ztron", "Node", "Vertex")
        XCTAssertEqual("ztron.Vertex", try state.model("ztron", "vertex").fields["parent"]?.relation?.to)
        XCTAssertEqual("self", try state.model("ztron", "vertex").fields["twin"]?.relation?.to)

        let db = try Connection()
        try Migrator().app("ztron", Migration("0001_initial").initial().createModel(node),
                           Migration("0002_rename").after("0001_initial").renameModel("Node", to: "Vertex"))
            .migrate(db)
        let sql = try XCTUnwrap(try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'ztron_vertex'") as? String)
        XCTAssertEqual(3, sql.components(separatedBy: "REFERENCES \"ztron_vertex\"").count, sql)
    }

    func test_renameModel_leavesBasesAlone() throws {
        var state = makeState()
        state.addModel(stateModel("ztron", "Child", ["id": .auto()]).inheriting("ztron.Tool"))
        try state.renameModel("ztron", "Tool", "Instrument")
        XCTAssertEqual(["ztron.Tool"], try state.model("ztron", "child").bases)
    }

    func test_renameModel_changingOnlyTheCaseKeepsTheModel() throws {
        var state = makeState()
        _ = state.relations
        try state.renameModel("ztron", "Tool", "TOOL")
        XCTAssertEqual([ModelKey("ztron", "tool"), ModelKey("ztron", "gallery")], state.modelKeys)
        XCTAssertEqual("TOOL", try state.model("ztron", "tool").name)
        XCTAssertEqual("ztron.TOOL", try gallery(state).fields["tool"]?.relation?.to)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    // MARK: - Fields

    func test_addField_appendsAndHonoursPreserveDefault() throws {
        var state = makeState()
        try state.addField("ztron", "gallery", "rating", Field(Double.self).default(1.5), preserveDefault: true)
        try state.addField("ztron", "gallery", "stars", Field(Int.self).default(3), preserveDefault: false)
        let fields = try gallery(state).fields
        XCTAssertEqual(["name", "position", "tool", "pk", "rating", "stars"], fields.names)
        XCTAssertEqual(.value(1.5), fields["rating"]?.defaultValue)
        XCTAssertEqual(.notProvided, fields["stars"]?.defaultValue)
        assertThrows("No installed app with label 'ztron' has a model named 'missing'.",
                     try state.addField("ztron", "missing", "a", .integer(), preserveDefault: true))
    }

    func test_removeField_removesIt() throws {
        var state = makeState()
        try state.removeField("ztron", "gallery", "position")
        XCTAssertEqual(["name", "tool", "pk"], try gallery(state).fields.names)
        assertThrows("ztron.gallery has no field named 'position'", try state.removeField("ztron", "gallery", "position"))
        XCTAssertEqual(["name", "tool", "pk"], try gallery(state).fields.names)
    }

    func test_alterField_keepsThePositionAndHonoursPreserveDefault() throws {
        var state = makeState()
        try state.alterField("ztron", "gallery", "position", Field(Int.self).default(7).null(), preserveDefault: false)
        let fields = try gallery(state).fields
        XCTAssertEqual(["name", "position", "tool", "pk"], fields.names)
        XCTAssertEqual(true, fields["position"]?.null)
        XCTAssertEqual(.notProvided, fields["position"]?.defaultValue)
        try state.alterField("ztron", "gallery", "position", Field(Int.self).default(7), preserveDefault: true)
        XCTAssertEqual(.value(Int64(7)), try gallery(state).fields["position"]?.defaultValue)
        assertThrows("ztron.gallery has no field named 'missing'",
                     try state.alterField("ztron", "gallery", "missing", .integer(), preserveDefault: true))
    }

    func test_alterField_keepsThePositionWhenRelationsAreResolved() throws {
        var state = makeState()
        _ = state.relations
        try state.alterField("ztron", "gallery", "name", .text(), preserveDefault: true)
        XCTAssertEqual(["name", "position", "tool", "pk"], try gallery(state).fields.names)
    }

    func test_renameField_movesTheFieldToTheEndAndFixesLocalReferences() throws {
        var state = makeState()
        try state.renameField("ztron", "gallery", "tool", "instrument")
        let model = try gallery(state)
        XCTAssertEqual(["name", "position", "pk", "instrument"], model.fields.names)
        XCTAssertEqual(["name", "instrument"], model.fields["pk"]?.compositeFields)
        XCTAssertEqual([["instrument", "position"]], model.uniqueTogether)
        XCTAssertEqual([["instrument", "position"], ["name", "position"]], model.indexTogether)
        assertThrows("ztron.gallery has no field named 'tool'", try state.renameField("ztron", "gallery", "tool", "x"))
        assertThrows(missingGallery, try empty.renameField("ztron", "gallery", "tool", "x"))
    }

    func test_renameField_mergesTogetherOptionsThatBecomeEqual() throws {
        var state = ProjectState()
        state.addModel(stateModel("ztron", "M", ["a": .integer(), "b": .integer(), "c": .integer()])
            .uniqueTogether("a", "c").uniqueTogether("b", "c"))
        try state.removeField("ztron", "m", "b")
        try state.renameField("ztron", "m", "a", "b")
        XCTAssertEqual([["b", "c"]], try state.model("ztron", "m").uniqueTogether)
    }

    func test_renameField_fixesTheToFieldOfForeignKeys() throws {
        var state = makeState()
        try state.addField("ztron", "gallery", "tab", Field(String.self).references("ztron.Tool", "tab"), preserveDefault: true)
        try state.renameField("ztron", "tool", "tab", "page")
        XCTAssertEqual("page", try gallery(state).fields["tab"]?.relation?.toField)
        // A foreign key to the primary key names no field, so there is nothing to rewrite.
        try state.renameField("ztron", "tool", "name", "title")
        XCTAssertNil(try gallery(state).fields["tool"]?.relation?.toField)
        XCTAssertEqual(["page", "title"], try state.model("ztron", "tool").fields.names)
    }

    func test_renameField_takesIndexesAndConstraintsAlong() throws {
        var state = makeState()
        try state.addIndex("ztron", "gallery", Index("gallery_position_idx", on: "tool", "-position"))
        try state.addConstraint("ztron", "gallery", .unique("gallery_position_uniq", "position"))
        try state.alterModel("ztron", "gallery") { $0.orderWithRespectTo = "position" }
        try state.renameField("ztron", "gallery", "position", "ordinal")
        let model = try gallery(state)
        // Django leaves both alone; SQLite renames the column in both, and the state says what the table says.
        XCTAssertEqual(["tool", "-ordinal"], model.indexes.first?.fields)
        XCTAssertEqual(.unique("gallery_position_uniq", "ordinal"), model.constraints.first)
        // So does the option, which Django's state leaves alone and its `CreateModel.reduce` renames.
        XCTAssertEqual("ordinal", model.orderWithRespectTo)
    }

    func test_renameField_renamesTheColumnInTheSQLOfTheModel() throws {
        let position = SQLite.Expression<Int>("position")
        var state = makeState()
        try state.addConstraint("ztron", "gallery", .check("gallery_position_gte_0", position >= 0))
        try state.addConstraint("ztron", "gallery", .unique("gallery_active_uniq", ["tool"], where: position > 1))
        try state.addIndex("ztron", "gallery", Index("gallery_shifted_idx", expressions: position + 5).where(position < 9))
        try state.addField("ztron", "gallery", "double", .generated(position * 2, as: .integer()), preserveDefault: true)
        try state.renameField("ztron", "gallery", "position", "ordinal")
        let model = try gallery(state)
        let ordinal = SQLite.Expression<Int>("ordinal")
        XCTAssertEqual([.check("gallery_position_gte_0", ordinal >= 0),
                        .unique("gallery_active_uniq", ["tool"], where: ordinal > 1)], model.constraints)
        XCTAssertEqual([Index("gallery_shifted_idx", expressions: ordinal + 5).where(ordinal < 9)], model.indexes)
        XCTAssertEqual(SQLFragment(ordinal * 2), model.fields["double"]?.generated?.expression)
    }

    func test_renameField_leavesTheSQLAloneWhenTheFieldNamesItsColumn() throws {
        let position = SQLite.Expression<Int>("pos")
        var state = makeState()
        try state.addField("ztron", "gallery", "rank", Field(Int.self).column("pos"), preserveDefault: true)
        try state.addConstraint("ztron", "gallery", .check("gallery_pos_gte_0", position >= 0))
        try state.renameField("ztron", "gallery", "rank", "ordinal")
        XCTAssertEqual([.check("gallery_pos_gte_0", position >= 0)], try gallery(state).constraints)
        // Moving the field to another column is what renames it in the SQL.
        try state.alterField("ztron", "gallery", "ordinal", Field(Int.self).column("place"), preserveDefault: true)
        XCTAssertEqual([.check("gallery_pos_gte_0", SQLite.Expression<Int>("place") >= 0)], try gallery(state).constraints)
    }

    func test_fragmentRenaming_goesByIdentifierTokens() {
        let fragment = SQLFragment(sql: "date(\"date\") > date(?) AND [Date] != 'date' AND date IS NOT NULL", ["2026-01-01"])
        // The function keeps its name; the column is renamed however it is written; the string is not touched.
        XCTAssertEqual(SQLFragment(sql: "date(\"day\") > date(?) AND \"day\" != 'date' AND \"day\" IS NOT NULL", ["2026-01-01"]),
                       fragment.renaming("date", to: "day"))
        XCTAssertEqual(fragment, fragment.renaming("other", to: "day"))
    }

    // MARK: - Options

    func test_alterModel_changesTypedOptions() throws {
        var state = makeState()
        try state.alterModel("ztron", "gallery") { model in
            model.dbTable = "GALLERY"
            model.dbTableComment = "galleries"
            model.orderWithRespectTo = "tool"
            model.uniqueTogether = []
        }
        let model = try gallery(state)
        XCTAssertEqual("GALLERY", model.tableName)
        XCTAssertEqual("galleries", model.dbTableComment)
        XCTAssertEqual("tool", model.orderWithRespectTo)
        XCTAssertEqual([], model.uniqueTogether)
        assertThrows(missingGallery, try empty.alterModel("ztron", "gallery") { _ in })
    }

    func test_alterModel_refusesToRenameOrMoveTheModel() throws {
        var state = makeState()
        assertThrows("The options of ztron.Gallery cannot rename it or move it to another app; use renameModel.",
                     try state.alterModel("ztron", "gallery") { $0.name = "Album" })
        assertThrows("The options of ztron.Gallery cannot rename it or move it to another app; use renameModel.",
                     try state.alterModel("ztron", "gallery") { $0.appLabel = "guides" })
        XCTAssertEqual("Gallery", try gallery(state).name)
        try state.alterModel("ztron", "gallery") { $0.name = "GALLERY" }
        XCTAssertEqual("GALLERY", try gallery(state).name)
    }

    func test_alterModel_passesOnWhatTheChangeThrowsAndKeepsTheState() throws {
        var state = makeState()
        let before = state
        assertThrows("stop", try state.alterModel("ztron", "gallery") { model in
            model.dbTable = "changed"
            throw MigrationError.invalid("stop")
        })
        XCTAssertEqual(before, state)
        XCTAssertNil(try gallery(state).dbTable)
    }

    func test_alterModel_rebuildsRelationsWhenFieldsOrConstraintsChange() throws {
        var state = makeState()
        let tool = ModelKey("ztron", "tool")
        let gallery = ModelKey("ztron", "gallery")
        XCTAssertEqual([gallery], state.relations[tool].keys)
        try state.alterModel("ztron", "gallery") { $0.fields["tool"] = Field(String.self) }
        XCTAssertEqual([], state.relations[tool].keys)
        try state.alterModel("ztron", "gallery") { $0.constraints.append(stateForeignKey("fk", ["tool"], "Tool", ["name"])) }
        XCTAssertEqual([gallery], state.relations[tool].keys)
        XCTAssertEqual(["fk"], state.relations[tool][gallery]?.constraints.keys)
    }

    func test_alterModelOptions_setsAndRemovesByName() throws {
        var state = makeState()
        try state.alterModelOptions("ztron", "gallery", ["managed": false, "ordering": ["name"], "verbose_name": "g"])
        XCTAssertFalse(try gallery(state).managed)
        XCTAssertEqual(["ordering": ["name"], "verbose_name": "g"], try gallery(state).extras)
        // The keys AlterModelOptions owns are removed when it does not set them.
        try state.alterModelOptions("ztron", "gallery", ["verbose_name": "h", "db_tablespace": "x"],
                                    optionKeys: ProjectState.alterOptionKeys)
        XCTAssertTrue(try gallery(state).managed)
        XCTAssertEqual(["verbose_name": "h", "db_tablespace": "x"], try gallery(state).extras)
        assertThrows(missingGallery, try empty.alterModelOptions("ztron", "gallery", [:]))
    }

    func test_alterModelOptions_readsManagedLikePython() throws {
        var state = makeState()
        let values: [(OptionValue, Bool)] = [
            (true, true), (false, false), (1, true), (0, false), (0.5, true), (0.0, false), ("yes", true), ("", false),
            (["a"], true), (.list([]), false)
        ]
        for (value, expected) in values {
            try state.alterModelOptions("ztron", "gallery", ["managed": value])
            XCTAssertEqual(expected, try gallery(state).managed, "\(value)")
        }
        XCTAssertEqual(11, ProjectState.alterOptionKeys.count)
        XCTAssertTrue(ProjectState.alterOptionKeys.contains("managed"))
    }

    func test_removeModelOption_removesOneSetOfFields() throws {
        var state = makeState()
        try state.removeModelOption("ztron", "gallery", \.indexTogether, ["tool", "position"])
        XCTAssertEqual([["name", "position"]], try gallery(state).indexTogether)
        try state.removeModelOption("ztron", "gallery", \.uniqueTogether, ["tool", "position"])
        XCTAssertEqual([], try gallery(state).uniqueTogether)
        try state.removeModelOption("ztron", "gallery", \.uniqueTogether, ["missing"])
        XCTAssertEqual([], try gallery(state).uniqueTogether)
        assertThrows(missingGallery, try empty.removeModelOption("ztron", "gallery", \.indexTogether, []))
    }

    // MARK: - Indexes and constraints

    func test_indexes_areAddedRenamedAndRemovedByName() throws {
        var state = makeState()
        try state.addIndex("ztron", "gallery", Index("first", on: "name"))
        try state.addIndex("ztron", "gallery", Index("second", on: "position"))
        try state.renameIndex("ztron", "gallery", "first", "renamed")
        try state.renameIndex("ztron", "gallery", "missing", "other")
        XCTAssertEqual(["renamed", "second"], try gallery(state).indexes.map(\.name))
        XCTAssertEqual(["name"], try gallery(state).indexes.first?.fields)
        try state.removeIndex("ztron", "gallery", "renamed")
        try state.removeIndex("ztron", "gallery", "missing")
        XCTAssertEqual(["second"], try gallery(state).indexes.map(\.name))
        assertThrows(missingGallery, try empty.addIndex("ztron", "gallery", Index("i", on: "a")))
        assertThrows(missingGallery, try empty.removeIndex("ztron", "gallery", "i"))
        assertThrows(missingGallery, try empty.renameIndex("ztron", "gallery", "i", "j"))
    }

    func test_constraints_areAddedAlteredAndRemovedByName() throws {
        var state = makeState()
        let position = SQLite.Expression<Int>("position")
        try state.addConstraint("ztron", "gallery", .check("positive", position >= 0))
        try state.addConstraint("ztron", "gallery", .unique("unique_name", "name"))
        try state.alterConstraint("ztron", "gallery", "positive", .check("positive", position > 0))
        try state.alterConstraint("ztron", "gallery", "missing", .unique("missing", "tool"))
        XCTAssertEqual([.check("positive", position > 0), .unique("unique_name", "name")], try gallery(state).constraints)
        try state.removeConstraint("ztron", "gallery", "positive")
        try state.removeConstraint("ztron", "gallery", "missing")
        XCTAssertEqual(["unique_name"], try gallery(state).constraints.map(\.name))
        assertThrows(missingGallery, try empty.addConstraint("ztron", "gallery", .unique("u", "a")))
        assertThrows(missingGallery, try empty.removeConstraint("ztron", "gallery", "u"))
        assertThrows(missingGallery, try empty.alterConstraint("ztron", "gallery", "u", .unique("u", "a")))
    }

    // MARK: - Value semantics and performance (P5)

    func test_copy_isUnaffectedByLaterMutations() throws {
        let original = makeState()
        var copy = original
        try copy.addField("ztron", "gallery", "rating", Field(Double.self).null(), preserveDefault: true)
        try copy.renameModel("ztron", "Tool", "Instrument")
        try copy.alterModel("ztron", "gallery") { $0.dbTable = "G" }
        try copy.addTrigger(TriggerState(app: "ztron", name: "t", model: "Gallery", sql: "CREATE TRIGGER t"))
        XCTAssertEqual(makeState(), original)
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(["name", "position", "tool", "pk"], try gallery(original).fields.names)
        XCTAssertEqual("Tool", try gallery(original).fields["tool"]?.relation?.to)
        XCTAssertNotNil(original.models[ModelKey("ztron", "tool")])
        XCTAssertTrue(original.triggers.isEmpty)
    }

    func test_thousandOperations_overHundredModelsComplete() throws {
        var state = ProjectState()
        for index in 0..<100 {
            var model = Model("Model\(index)").with { $0.appLabel = "app\(index % 4)" }
            for field in 0..<14 {
                model = model.field("field\(field)", field == 0 ? .auto() : .integer())
            }
            state.addModel(model.field("parent", .foreignKey("app\((index + 1) % 4).Model\((index + 1) % 100)")))
        }
        XCTAssertEqual(1_500, state.orderedModels.reduce(0) { $0 + $1.fields.count })
        XCTAssertEqual(100, state.relations.keys.count)

        var snapshots = [ProjectState]()
        for operation in 0..<1_000 {
            let (app, name) = ("app\(operation % 4)", "model\(operation % 100)")
            switch operation % 5 {
            case 0:
                try state.addField(app, name, "extra\(operation)", .integer().default(0), preserveDefault: false)
            case 1:
                try state.alterField(app, name, "field1", .bigInteger(), preserveDefault: true)
            case 2:
                try state.renameField(app, name, "field2", "renamed\(operation)")
                try state.renameField(app, name, "renamed\(operation)", "field2")
            case 3:
                try state.addIndex(app, name, Index("index\(operation)", on: "field3"))
            default:
                try state.alterModel(app, name) { $0.dbTableComment = "comment \(operation)" }
            }
            if operation % 100 == 0 {
                snapshots.append(state)
            }
        }
        XCTAssertEqual(1_700, state.orderedModels.reduce(0) { $0 + $1.fields.count })
        XCTAssertEqual(200, state.orderedModels.reduce(0) { $0 + $1.indexes.count })
        XCTAssertEqual(100, state.relations.keys.count)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
        // Each snapshot is a copy that later mutations did not touch.
        XCTAssertEqual(10, snapshots.count)
        XCTAssertEqual(1_501, snapshots[0].orderedModels.reduce(0) { $0 + $1.fields.count })
        XCTAssertEqual(1_681, snapshots[9].orderedModels.reduce(0) { $0 + $1.fields.count })
    }
}
