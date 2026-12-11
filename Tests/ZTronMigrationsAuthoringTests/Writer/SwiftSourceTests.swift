import Foundation
import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

private let position = SQLite.Expression<Int>("position")
private let title = SQLite.Expression<String>("name")
private let toolTable = Table("TOOL"), toolName = SQLite.Expression<String>("name")
private let subtitle = SQLite.Expression<String?>("subtitle"), pos = SQLite.Expression<Int>("POS")
private let galleryTable = Table("GALLERY"), toolColumn = SQLite.Expression<String>("tool")
private let taken = SQLite.Expression<Date?>("taken")

/// The closures the typed cases name, as a client's code would.
enum TypedDefaults {
    static let now: @Sendable () -> Date = { Date(timeIntervalSince1970: 0) }
}

/// Every case pairs a value with the source that must be written for it. The source is the very
/// expression that created the value, so a passing test means the written code declares the same thing.
class SwiftSourceTests: XCTestCase {
    func test_string_escapesLikeASwiftLiteral() {
        XCTAssertEqual("\"plain\"", SwiftSource.string("plain"))
        XCTAssertEqual("\"a\\\"b\\\\c\\nd\\re\\tf\\0g\"", SwiftSource.string("a\"b\\c\nd\re\tf\0g"))
        XCTAssertEqual("\"\\u{1}\\u{7f}é\"", SwiftSource.string("\u{1}\u{7f}é"))
        XCTAssertEqual("\"a\", \"b\"", SwiftSource.strings(["a", "b"]))
        XCTAssertEqual("[\"a\", \"b\"]", SwiftSource.array(["a", "b"]))
        XCTAssertEqual("[]", SwiftSource.array([]))
    }

    func test_binding_writesEachType() throws {
        XCTAssertEqual("nil", try SwiftSource.binding(nil))
        XCTAssertEqual("true", try SwiftSource.binding(true))
        XCTAssertEqual("false", try SwiftSource.binding(false))
        XCTAssertEqual("42", try SwiftSource.binding(Int64(42)))
        XCTAssertEqual("-7", try SwiftSource.binding(-7))
        XCTAssertEqual("1.5", try SwiftSource.binding(1.5))
        XCTAssertEqual("\"it's\"", try SwiftSource.binding("it's"))
        XCTAssertEqual("Blob(bytes: [0, 15, 255])", try SwiftSource.binding(Blob(bytes: [0, 15, 255])))
        struct Strange: Binding {}
        XCTAssertThrowsError(try SwiftSource.binding(Strange())) { error in
            XCTAssertEqual("Cannot serialize: Strange()", "\(error)")
        }
    }

    func test_expression_keepsTemplateAndBindingsApart() throws {
        XCTAssertEqual("SQLite.Expression<Bool>(\"(\\\"position\\\" >= ?)\", [0])",
                       try SwiftSource.expression(SQLFragment(position >= 0)))
        XCTAssertEqual("SQLite.Expression<Void>(\"lower(\\\"name\\\")\", [])",
                       try SwiftSource.expression(SQLFragment(title.lowercaseString), as: "Void"))
        XCTAssertEqual("SQLite.Expression<Bool>(\"a = ? AND b = ?\", [\"x\", nil])",
                       try SwiftSource.expression(SQLFragment(sql: "a = ? AND b = ?", ["x", nil])))
    }

    func test_actionsAndOptions_areWrittenAsMembers() {
        let actions: [(TableBuilder.Dependency, String)] = [
            (.noAction, ".noAction"), (.restrict, ".restrict"), (.setNull, ".setNull"),
            (.setDefault, ".setDefault"), (.cascade, ".cascade")
        ]
        for (action, source) in actions {
            XCTAssertEqual(source, SwiftSource.action(action))
        }
        XCTAssertEqual(".initiallyDeferred", SwiftSource.deferrable(.initiallyDeferred))
        XCTAssertEqual(".initiallyImmediate", SwiftSource.deferrable(.initiallyImmediate))
        XCTAssertEqual("nil", SwiftSource.deferrable(nil))
        XCTAssertEqual("[\"a\", 1, 1.5, true, [false]]", SwiftSource.option(["a", 1, 1.5, true, [false]]))
    }

    func test_field_writesConstructors() throws {
        let cases: [(Field, String)] = [
            (Field(String.self), "Field(String.self)"),
            (Field(sql: "varchar(30)"), "Field(sql: \"varchar(30)\")"),
            (.auto(), ".auto()"), (.bigAuto(), ".bigAuto()"), (.smallAuto(), ".smallAuto()"),
            (.integer(), ".integer()"), (.bigInteger(), ".bigInteger()"), (.smallInteger(), ".smallInteger()"),
            (.positiveInteger(), ".positiveInteger()"), (.positiveBigInteger(), ".positiveBigInteger()"),
            (.positiveSmallInteger(), ".positiveSmallInteger()"), (.boolean(), ".boolean()"),
            (.char(30), ".char(30)"), (.char(), ".char()"), (.slug(), ".slug()"), (.slug(80), ".slug(80)"),
            (.text(), ".text()"), (.json(), ".json()"), (.float(), ".float()"), (.decimal(), ".decimal()"),
            (.date(), ".date()"), (.dateTime(), ".dateTime()"), (.time(), ".time()"), (.duration(), ".duration()"),
            (.binary(), ".binary()"), (.uuid(), ".uuid()"),
            (.foreignKey("ztron.Tool"), ".foreignKey(\"ztron.Tool\")"),
            (.foreignKey("Tool", "name"), ".foreignKey(\"Tool\", \"name\")"),
            (.oneToOne("self"), ".oneToOne(\"self\")")
        ]
        for (field, source) in cases {
            XCTAssertEqual(source, try SwiftSource.field(field))
        }
    }

    func test_field_writesModifiersThatDifferFromTheConstructor() throws {
        let cases: [(Field, String)] = [
            (Field(Double.self).null(), "Field(Double.self).null()"),
            (Field(String.self).blank().unique().indexed(), "Field(String.self).blank().unique().indexed()"),
            (Field(String.self).primaryKey(), "Field(String.self).primaryKey()"),
            (.auto().primaryKey(false), ".auto().primaryKey(false)"),
            (.slug().indexed(false), ".slug().indexed(false)"),
            (.oneToOne("T").unique(false), ".oneToOne(\"T\").unique(false)"),
            (Field(Int.self).default(3), "Field(Int.self).default(3)"),
            (.char(30).default("x"), ".char(30).default(\"x\")"),
            (Field(Blob.self).default(Blob(bytes: [1, 2])), "Field(Blob.self).default(Blob(bytes: [1, 2]))"),
            (Field(Int.self).dbDefault(7), "Field(Int.self).dbDefault(7)"),
            (Field(String.self).column("c").collate("NOCASE").comment("note"),
             "Field(String.self).column(\"c\").collate(\"NOCASE\").comment(\"note\")"),
            (Field(String.self).references("Tool", "name").onUpdate(.cascade).deferrable(nil),
             "Field(String.self).references(\"Tool\", \"name\").onUpdate(.cascade).deferrable(nil)"),
            (Field(String.self).references("Tool"), "Field(String.self).references(\"Tool\")"),
            (.foreignKey("ztron.Tool").onDelete(.cascade).deferrable(.initiallyImmediate).unconstrained(),
             ".foreignKey(\"ztron.Tool\").onDelete(.cascade).deferrable(.initiallyImmediate).unconstrained()")
        ]
        for (field, source) in cases {
            XCTAssertEqual(source, try SwiftSource.field(field))
        }
    }

    func test_field_writesDefaultsThatNeedSpecialForms() throws {
        XCTAssertEqual("Field(Int.self).default(\"Defaults.one\", Defaults.one)",
                       try SwiftSource.field(Field(Int.self).default("Defaults.one") { 1 }))
        XCTAssertEqual("Field(Int.self)", try SwiftSource.field(Field(Int.self).with { $0.defaultValue = .value(nil) }))
        XCTAssertEqual("Field(Int.self).null().dbDefault(expression: SQLite.Expression<Void>(literal: \"NULL\"))",
                       try SwiftSource.field(Field(Int.self).null().with { $0.dbDefault = .literal(nil) }))
        XCTAssertEqual(
            "Field(String.self).dbDefault(expression: SQLite.Expression<Void>(\"CURRENT_TIMESTAMP\", []))",
            try SwiftSource.field(Field(String.self)
                .dbDefault(expression: SQLite.Expression<Void>(literal: "CURRENT_TIMESTAMP")))
        )
    }

    func test_field_writesGeneratedColumns() throws {
        XCTAssertEqual(
            ".generated(SQLite.Expression<Void>(\"upper(\\\"name\\\")\", []), as: .char(30), stored: true)",
            try SwiftSource.field(.generated(title.uppercaseString, as: .char(30), stored: true))
        )
        XCTAssertEqual(".generated(SQLite.Expression<Void>(\"length(\\\"name\\\")\", []), as: Field(Int.self)).null()",
                       try SwiftSource.field(Field.generated(title.length, as: Field(Int.self)).null()))
        let broken = Field.generated(title.length, as: .integer()).with { $0.generated = nil }
        XCTAssertThrowsError(try SwiftSource.field(broken)) { error in
            XCTAssertEqual("Cannot serialize: a generated field without an expression", "\(error)")
        }
    }

    func test_field_refusesACompositePrimaryKey() {
        XCTAssertThrowsError(try SwiftSource.field(.compositePrimaryKey(["a", "b"]))) { error in
            XCTAssertEqual("Cannot serialize: a composite primary key is declared on its model", "\(error)")
        }
    }

    func test_baseline_isWhatTheConstructorLeaves() {
        let fields: [Field] = [
            Field(String.self), Field(sql: "x"), .auto(), .bigAuto(), .smallAuto(), .integer(), .bigInteger(),
            .smallInteger(), .positiveInteger(), .positiveBigInteger(), .positiveSmallInteger(), .boolean(),
            .char(3), .slug(), .text(), .json(), .float(), .decimal(), .date(), .dateTime(), .time(),
            .duration(), .binary(), .uuid(), .foreignKey("T", "f"), .oneToOne("T")
        ]
        for field in fields {
            let base = SwiftSource.baseline(field.null().column("c"))
            XCTAssertFalse(base.null)
            XCTAssertNil(base.dbColumn)
            XCTAssertEqual(field.kind, base.kind)
            XCTAssertEqual(field.datatype, base.datatype)
            XCTAssertEqual(field.relation, base.relation)
        }
    }

    func test_index_writesFieldsExpressionsAndCondition() throws {
        XCTAssertEqual("Index(\"i\", on: \"tool\", \"-position\")",
                       try SwiftSource.index(Index("i", on: "tool", "-position")))
        XCTAssertEqual("Index(\"i\", on: [])", try SwiftSource.index(Index("i", on: [])))
        XCTAssertEqual(
            "Index(\"i\", on: \"tool\").where(SQLite.Expression<Bool>(\"(\\\"position\\\" >= ?)\", [0]))",
            try SwiftSource.index(Index("i", on: "tool").where(position >= 0))
        )
        XCTAssertEqual("Index(\"i\", expressions: SQLite.Expression<Void>(\"lower(\\\"name\\\")\", []))",
                       try SwiftSource.index(Index("i", expressions: title.lowercaseString)))
    }

    func test_constraint_writesEachKind() throws {
        let condition = "SQLite.Expression<Bool>(\"(\\\"position\\\" >= ?)\", [0])"
        XCTAssertEqual(".check(\"c\", \(condition))", try SwiftSource.constraint(.check("c", position >= 0)))
        XCTAssertEqual(".unique(\"u\", \"a\", \"b\")", try SwiftSource.constraint(.unique("u", "a", "b")))
        XCTAssertEqual(".unique(\"u\", [])", try SwiftSource.constraint(.unique("u", [])))
        XCTAssertEqual(".unique(\"u\", [\"a\"], where: \(condition))",
                       try SwiftSource.constraint(.unique("u", ["a"], where: position >= 0)))
        XCTAssertEqual(
            ".unique(\"u\", expressions: [SQLite.Expression<Void>(\"lower(\\\"name\\\")\", [])], where: \(condition))",
            try SwiftSource.constraint(.unique("u", expressions: [title.lowercaseString], where: position >= 0))
        )
        XCTAssertEqual(".foreignKey(\"fk\", [\"a\"], references: \"T\", [\"b\"])",
                       try SwiftSource.constraint(.foreignKey("fk", ["a"], references: "T", ["b"])))
        XCTAssertEqual(
            ".foreignKey(\"fk\", [\"a\", \"b\"], references: \"ztron.Tool\", [\"c\", \"d\"], onUpdate: .cascade, " +
                "onDelete: .setNull, deferrable: .initiallyDeferred)",
            try SwiftSource.constraint(.foreignKey("fk", ["a", "b"], references: "ztron.Tool", ["c", "d"],
                                                   onUpdate: .cascade, onDelete: .setNull,
                                                   deferrable: .initiallyDeferred))
        )
    }

    func test_model_writesOneCallPerLine() throws {
        let model = Model("Gallery")
            .field("name", Field(String.self))
            .field("position", Field(Int.self))
            .field("tool", Field(String.self))
            .primaryKey("name", "tool")
            .table("GALLERY")
            .index(Index("gallery_tool_idx", on: "tool"))
            .check("gallery_position_gte_0", position >= 0)
            .unique("gallery_tool_position_uniq", "tool", "position")
            .constraint(.unique("gallery_active_uniq", ["tool"], where: position >= 0))
            .foreignKey("gallery_tool_fk", ["tool"], references: "Tool", ["name"], onUpdate: .cascade)
        XCTAssertEqual("""
                Model("Gallery")
                    .field("name", Field(String.self))
                    .field("position", Field(Int.self))
                    .field("tool", Field(String.self))
                    .primaryKey("name", "tool")
                    .table("GALLERY")
                    .index(Index("gallery_tool_idx", on: "tool"))
                    .check("gallery_position_gte_0", SQLite.Expression<Bool>("(\\"position\\" >= ?)", [0]))
                    .unique("gallery_tool_position_uniq", "tool", "position")
                    .constraint(.unique("gallery_active_uniq", ["tool"], where: \
            SQLite.Expression<Bool>("(\\"position\\" >= ?)", [0])))
                    .foreignKey("gallery_tool_fk", ["tool"], references: "Tool", ["name"], onUpdate: .cascade)
            """, try SwiftSource.model(model, indent: "    "))
    }

    func test_model_writesEveryOption() throws {
        let model = Model("M")
            .field("parent", .foreignKey("P"))
            .uniqueTogether("a", "b")
            .indexTogether("a", "b")
            .orderWithRespectTo("parent")
            .comment("a table")
            .unmanaged()
            .swappable("SLOT")
            .withoutRowid()
            .strict()
            .inheriting("ztron.Base", "Mixin")
            .option("verbose_name", "thing")
            .option("ordering", ["a", "-b"])
        XCTAssertEqual("""
            Model("M")
                .field("parent", .foreignKey("P"))
                .uniqueTogether("a", "b")
                .indexTogether("a", "b")
                .orderWithRespectTo("parent")
                .comment("a table")
                .unmanaged()
                .swappable("SLOT")
                .withoutRowid()
                .strict()
                .inheriting("ztron.Base", "Mixin")
                .option("ordering", ["a", "-b"])
                .option("verbose_name", "thing")
            """, try SwiftSource.model(model))
        XCTAssertEqual("Model(\"Empty\")", try SwiftSource.model(Model("Empty")))
    }

    // §3.y: a typed field is written as its String twin is.
    func test_typedFields_areWrittenAsTheirStringTwins() throws {
        let twins: [(Field, Field, String)] = [
            (.foreignKey(toolTable, toolName, app: "ztron").onDelete(.cascade),
             .foreignKey("ztron.TOOL", "name").onDelete(.cascade), ".foreignKey(\"ztron.TOOL\", \"name\").onDelete(.cascade)"),
            (.oneToOne(toolTable), .oneToOne("TOOL"), ".oneToOne(\"TOOL\")"),
            (.generated(subtitle.uppercaseString, stored: true),
             .generated(subtitle.uppercaseString, as: Field(String.self), stored: true).null(),
             ".generated(SQLite.Expression<Void>(\"upper(\\\"subtitle\\\")\", []), as: Field(String.self), stored: true).null()"),
            (Field(Date.self).default("TypedDefaults.now", TypedDefaults.now),
             Field(Date.self).default("TypedDefaults.now") { "1970-01-01T00:00:00.000" },
             "Field(Date.self).default(\"TypedDefaults.now\", TypedDefaults.now)"),
            (Field(String.self).collate(.nocase), Field(String.self).collate("NOCASE"), "Field(String.self).collate(\"NOCASE\")"),
            (Field(Int.self).column(pos), Field(Int.self).column("POS"), "Field(Int.self).column(\"POS\")"),
            (Field(String.self).references(toolTable, toolName), Field(String.self).references("TOOL", "name"),
             "Field(String.self).references(\"TOOL\", \"name\")")
        ]
        for (typed, string, source) in twins {
            XCTAssertEqual(source, try SwiftSource.field(typed))
            XCTAssertEqual(source, try SwiftSource.field(string))
        }
    }

    // §3.y and D13: the file written for typed fields imports Foundation, and its text builds the same migration.
    func test_typedFields_writeAFileThatBuildsTheSameMigration() throws {
        let typed = Migration("0002_gallery_taken").after("0001_initial")
            .addField("Gallery", "taken", Field(Date.self).default("TypedDefaults.now", TypedDefaults.now))
            .addField("Gallery", "tool", .foreignKey(toolTable, toolName, app: "ztron").null())
        let writer = MigrationWriter(typed.bound(to: "ztron"), extending: "ZTronSchema", includesHeader: false)
        XCTAssertEqual("""
            import Foundation
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0002GalleryTaken = Migration("0002_gallery_taken")
                    .after("0001_initial")
                    .addField("Gallery", "taken", Field(Date.self).default("TypedDefaults.now", TypedDefaults.now))
                    .addField("Gallery", "tool", .foreignKey("ztron.TOOL", "name").null())
            }

            """, try writer.source())
        let written = Migration("0002_gallery_taken")
            .after("0001_initial")
            .addField("Gallery", "taken", Field(Date.self).default("TypedDefaults.now", TypedDefaults.now))
            .addField("Gallery", "tool", .foreignKey("ztron.TOOL", "name").null())
        XCTAssertEqual(written, typed)
    }

    // §4.y: a typed model is written in the String form, as its twin is.
    func test_typedModel_isWrittenAsItsStringTwin() throws {
        let typed = Model(galleryTable)
            .field(toolName)
            .field("position", Field(Int.self).column(pos))
            .field(subtitle)
            .primaryKey(toolName, position)
            .index(Index("gallery_tool_idx", on: toolColumn))
            .unique("gallery_tool_subtitle_uniq", toolName, subtitle)
            .foreignKey("gallery_tool_fk", [toolName], references: toolTable, app: "ztron", [toolName])
            .uniqueTogether(toolName, subtitle)
            .inheriting(Table("BASE"))
        let string = Model("GALLERY")
            .table("GALLERY")
            .field("name", Field(String.self))
            .field("position", Field(Int.self).column("POS"))
            .field("subtitle", Field(String.self).null())
            .primaryKey("name", "position")
            .index(Index("gallery_tool_idx", on: "tool"))
            .unique("gallery_tool_subtitle_uniq", "name", "subtitle")
            .foreignKey("gallery_tool_fk", ["name"], references: "ztron.TOOL", ["name"])
            .uniqueTogether("name", "subtitle")
            .inheriting("BASE")
        XCTAssertEqual(string, typed)
        XCTAssertEqual(try SwiftSource.model(string), try SwiftSource.model(typed))
    }

    // §4.y and D13: the file written for a typed model of a Foundation type imports Foundation, and its
    // text builds the same migration.
    func test_typedModel_writesAFileThatBuildsTheSameMigration() throws {
        let typed = Migration("0001_initial").initial().createModel(Model(galleryTable).field(toolName).field(taken))
        let writer = MigrationWriter(typed.bound(to: "ztron"), extending: "ZTronSchema", includesHeader: false)
        XCTAssertEqual("""
            import Foundation
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0001Initial = Migration("0001_initial")
                    .initial()
                    .createModel(Model("GALLERY")
                        .field("name", Field(String.self))
                        .field("taken", Field(Date.self).null())
                        .table("GALLERY"))
            }

            """, try writer.source())
        let written = Migration("0001_initial")
            .initial()
            .createModel(Model("GALLERY")
                .field("name", Field(String.self))
                .field("taken", Field(Date.self).null())
                .table("GALLERY"))
        XCTAssertEqual(written, typed)
    }
}
