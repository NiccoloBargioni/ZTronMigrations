import Foundation
import XCTest
import SQLite
@testable import ZTronMigrations

private let gallery = Table("GALLERY"), tool = Table("TOOL")
private let nameColumn = SQLite.Expression<String>("name"), title = SQLite.Expression<String>("title")
private let position = SQLite.Expression<Int>("position"), rating = SQLite.Expression<Double?>("rating")
private let pos = SQLite.Expression<Int>("POS")

private enum Defaults {
    static let epoch: @Sendable () -> Date = { Date(timeIntervalSince1970: 0) }
    static let none: @Sendable () -> Int? = { nil }
}

/// §3: the typed overloads of `Field` lower to their String twins, and record what they cannot lower.
class FieldTypedTests: XCTestCase {
    func test_generated_takesTheTypeOfItsExpression() {
        XCTAssertEqual(Field.generated(nameColumn.uppercaseString, as: Field(String.self), stored: true),
                       Field.generated(nameColumn.uppercaseString, stored: true))
        XCTAssertEqual(Field.generated(position * 2, as: Field(Int.self)), Field.generated(position * 2))
        XCTAssertEqual(Field.generated(rating * 2, as: Field(Double.self), stored: true).null(),
                       Field.generated(rating * 2, stored: true))
        XCTAssertTrue(Field.generated(rating * 2).null)
        XCTAssertTrue(Field.generated(rating * 2).issues.isEmpty)
    }

    func test_relations_lowerToTheirStringTwins() {
        let twins: [(Field, Field)] = [
            (.foreignKey(tool), .foreignKey("TOOL")),
            (.foreignKey(tool, nameColumn), .foreignKey("TOOL", "name")),
            (.foreignKey(tool, tool[nameColumn]), .foreignKey("TOOL", "name")),
            (.foreignKey(tool, nameColumn, app: "ztron").onDelete(.cascade), .foreignKey("ztron.TOOL", "name").onDelete(.cascade)),
            (.foreignKey(tool, app: "guides"), .foreignKey("guides.TOOL")),
            (.foreignKey(NEW), .foreignKey("NEW")),
            (.foreignKey(Table("self")), .foreignKey("self")),
            (.foreignKey(Table("")), .foreignKey("")),
            (.oneToOne(tool), .oneToOne("TOOL")),
            (.oneToOne(tool, nameColumn), .oneToOne("TOOL", "name")),
            (.oneToOne(tool, tool[nameColumn], app: "guides"), .oneToOne("guides.TOOL", "name")),
            (Field(String.self).references(tool), Field(String.self).references("TOOL")),
            (Field(String.self).references(tool, nameColumn).onUpdate(.cascade),
             Field(String.self).references("TOOL", "name").onUpdate(.cascade)),
            (Field(String.self).references(tool, app: "guides"), Field(String.self).references("guides.TOOL")),
            (Field(String.self).onDelete(.cascade).references(tool), Field(String.self).onDelete(.cascade).references("TOOL"))
        ]
        for (typed, string) in twins {
            XCTAssertEqual(string, typed)
            XCTAssertTrue(typed.issues.isEmpty)
        }
    }

    func test_modifiers_lowerToTheirStringTwins() {
        XCTAssertEqual(Field(String.self).collate("BINARY"), Field(String.self).collate(.binary))
        XCTAssertEqual(Field(String.self).collate("NOCASE"), Field(String.self).collate(.nocase))
        XCTAssertEqual(Field(String.self).collate("RTRIM"), Field(String.self).collate(.rtrim))
        XCTAssertEqual(Field(String.self).collate("my_coll"), Field(String.self).collate(.custom("my_coll")))
        XCTAssertEqual(Field(Int.self).column("POS"), Field(Int.self).column(pos))
        XCTAssertEqual(Field.integer().column("POS"), Field.integer().column(pos))
        XCTAssertEqual(Field(Double.self).null().column("rating"), Field(Double.self).null().column(rating))
        XCTAssertEqual(Field(Int.self).column("title"), Field(Int.self).column(SQLite.Expression<Int>("title")))
        XCTAssertEqual(Field.foreignKey("Tool").column("tool_id"),
                       Field.foreignKey("Tool").column(SQLite.Expression<String>("tool_id")))
    }

    func test_default_storesTheDatatypeValueOfTheClosure() throws {
        let cases: [(Field, Binding?)] = [
            (Field(Int.self).default("one") { 1 }, Int64(1)),
            (Field(Bool.self).default("yes") { true }, Int64(1)),
            (Field(Date.self).default("Defaults.epoch", Defaults.epoch), "1970-01-01T00:00:00.000"),
            (Field(Int.self).null().default("Defaults.none", Defaults.none), nil)
        ]
        for (field, value) in cases {
            guard case .callable(_, let body) = field.defaultValue else {
                return XCTFail("expected a callable default, got \(field.defaultValue)")
            }
            XCTAssertTrue(sameLiteral(value, body()), "\(String(describing: body()))")
            if let expected = value as? Int64 {
                // The typed overload stores the datatypeValue: Int64(1), not 1 or true.
                XCTAssertEqual(expected, body() as? Int64, "\(String(describing: body()))")
            }
        }
        XCTAssertEqual(Field(Date.self).default("Defaults.epoch") { nil },
                       Field(Date.self).default("Defaults.epoch", Defaults.epoch))
        XCTAssertEqual(Field(Int.self).null().default("Defaults.none") { nil },
                       Field(Int.self).null().default("Defaults.none", Defaults.none))
    }

    func test_issues_takePartInEquality() {
        let typed = Field.foreignKey(tool.alias("t"))
        XCTAssertEqual(Field.foreignKey(""), typed.with { $0.issues = [] })
        XCTAssertNotEqual(Field.foreignKey(""), typed)
    }

    func test_relations_recordWhatTheyCannotLower() {
        let plain = "does not name a model: a model is named by a plain Table(name), without a database, an alias or a clause."
        let notPlain: [(Table, String)] = [
            (Table("TOOL", database: "aux"), "'SELECT * FROM \"aux\".\"TOOL\"' \(plain)"),
            (tool.alias("t"), "'SELECT * FROM \"TOOL\" AS \"t\"' \(plain)"),
            (tool.filter(position > 3), "'SELECT * FROM \"TOOL\" WHERE (\"position\" > 3)' \(plain)"),
            (tool.join(gallery, on: SQLite.Expression<Bool>(literal: "1")),
             "'SELECT * FROM \"TOOL\" INNER JOIN \"GALLERY\" ON 1' \(plain)")
        ]
        for (table, message) in notPlain {
            XCTAssertEqual([message], Field.foreignKey(table).issues)
            XCTAssertEqual([message], Field.oneToOne(table).issues)
            XCTAssertEqual([message], Field.foreignKey(table, nameColumn).issues)
            XCTAssertEqual([message], Field.oneToOne(table, nameColumn).issues)
            XCTAssertEqual([message], Field(String.self).references(table).issues)
            XCTAssertEqual(Field.foreignKey(""), Field.foreignKey(table).with { $0.issues = [] })
        }
        XCTAssertEqual(["The model name 'a.b' contains '.', which a reference reads as 'app.Model'."],
                       Field.foreignKey(Table("a.b")).issues)
        XCTAssertEqual(["'' is not an app label: a label is not empty and contains no '.'."],
                       Field.foreignKey(tool, app: "").issues)
        XCTAssertEqual(["'x.y' is not an app label: a label is not empty and contains no '.'."],
                       Field.oneToOne(tool, app: "x.y").issues)
        XCTAssertEqual(Field.foreignKey(""), Field.foreignKey(tool, app: "x.y").with { $0.issues = [] })
        XCTAssertEqual(Field.foreignKey("TO?OL"), Field.foreignKey(Table("TO?OL")))
        XCTAssertEqual(Field.foreignKey("NEW"), Field.foreignKey(NEW))
        XCTAssertEqual(Field.foreignKey("self"), Field.foreignKey(Table("self")))
        XCTAssertEqual(Field.foreignKey(""), Field.foreignKey(Table("")))
        // No trap on a placeholder without a value: the message keeps the '?'.
        let unbound = gallery.filter(SQLite.Expression<Bool>(literal: "x = ?"))
        XCTAssertEqual(["'SELECT * FROM \"GALLERY\" WHERE x = ?' \(plain)"], Field.foreignKey(unbound).issues)
    }

    func test_relations_recordAColumnOfAnotherTable() {
        let field = "does not name a field of model"
        let rule = "a field is named by its column, SQLite.Expression<V>(name), bare or qualified by 'TOOL'."
        XCTAssertEqual(["'\"GALLERY\".\"name\"' \(field) TOOL: \(rule)"], Field.foreignKey(tool, gallery[nameColumn]).issues)
        XCTAssertEqual(["'\"GALLERY\".\"name\"' \(field) guides.TOOL: \(rule)"],
                       Field.oneToOne(tool, gallery[nameColumn], app: "guides").issues)
        XCTAssertEqual(["'upper(\"name\")' \(field) TOOL: \(rule)"],
                       Field(String.self).references(tool, nameColumn.uppercaseString).issues)
        XCTAssertEqual(Field.foreignKey("TOOL", ""), Field.foreignKey(tool, gallery[nameColumn]).with { $0.issues = [] })
        // After S1 the reading goes on: the first issue is the one thrown.
        let issues = Field.foreignKey(tool.alias("t"), gallery[nameColumn]).issues
        XCTAssertEqual(2, issues.count)
        XCTAssertTrue(issues[0].hasPrefix("'SELECT * FROM \"TOOL\" AS \"t\"' does not name a model"))
    }

    func test_references_recordsATypeDisagreement() {
        XCTAssertEqual(["The field is declared 'INTEGER' (INTEGER affinity) and cannot reference TOOL.name, which is read " +
                            "as TEXT (TEXT affinity)."], Field(Int.self).references(tool, nameColumn).issues)
        XCTAssertEqual(["The field is declared 'real' (REAL affinity) and cannot reference guides.TOOL.name, which is " +
                            "read as TEXT (TEXT affinity)."], Field.float().references(tool, nameColumn, app: "guides").issues)
        XCTAssertEqual([], Field.decimal().references(tool, nameColumn).issues)
        XCTAssertEqual([], Field.char(30).references(tool, nameColumn).issues)
        XCTAssertEqual([], Field(Int.self).references(tool, position).issues)
        XCTAssertEqual([], Field.foreignKey("Gallery").references(tool, nameColumn).issues)
        XCTAssertEqual(Field.decimal().references("TOOL", "name"), Field.decimal().references(tool, nameColumn))
    }

    func test_column_recordsWhatItCannotLower() {
        XCTAssertEqual(["Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got " +
                            "'\"GALLERY\".\"position\"'."], Field(Int.self).column(gallery[position]).issues)
        XCTAssertNil(Field(Int.self).column(gallery[position]).dbColumn)
        XCTAssertEqual(["Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got '3'."],
                       Field(Int.self).column(SQLite.Expression<Int>(value: 3)).issues)
        XCTAssertEqual(["Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got " +
                            "'lower(\"title\")'."], Field(String.self).column(title.lowercaseString).issues)
        XCTAssertEqual(["The column name 'P?S' contains '?', which cannot be written into a schema statement."],
                       Field(Int.self).column(SQLite.Expression<Int>("P?S")).issues)
        XCTAssertEqual(["The field of column 'position' is declared 'TEXT' (TEXT affinity) and cannot be read as INTEGER " +
                            "(INTEGER affinity)."], Field(String.self).column(position).issues)
        XCTAssertEqual(["The field of column 'rating' is declared 'varchar(30)' (TEXT affinity) and cannot be read as " +
                            "REAL (REAL affinity)."], Field.char(30).null().column(rating).issues)
        XCTAssertEqual(Field(String.self).column("position"), Field(String.self).column(position).with { $0.issues = [] })
        XCTAssertEqual([], Field.foreignKey("Tool").column(position).issues)
        // Optionality is not compared: a later null() would make the check depend on the order.
        XCTAssertEqual([], Field(Double.self).column(rating).issues)
        XCTAssertEqual([], Field(Double.self).null().column(SQLite.Expression<Double>("rating")).issues)
    }

    func test_collate_recordsAQuestionMark() {
        XCTAssertEqual(["The collation name 'my?coll' contains '?', which cannot be written into a schema statement."],
                       Field(String.self).collate(.custom("my?coll")).issues)
        XCTAssertEqual(Field(String.self).collate("my?coll"),
                       Field(String.self).collate(.custom("my?coll")).with { $0.issues = [] })
    }

    func test_issues_reachTheFirstVerb() {
        let message = "Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got " +
            "'\"GALLERY\".\"position\"'."
        let field = Field(Int.self).column(gallery[position])
        let model = Model("Gallery").field("position", field)
        assertThrows(message, try model.validate())
        assertThrows(message, try Migrator().models("ztron", model).validate())
        assertThrows(message, try Migrator().app("ztron", Migration("0001_initial").createModel(model)).validate())
        assertThrows(message, try AlterField(modelName: "gallery", name: "position", field: field).validate())
        assertThrows(message, try AddField(modelName: "gallery", name: "position", field: field).validate())
        XCTAssertThrowsError(try Migrator().models("ztron", model).validate()) { error in
            guard case .badMigration? = error as? MigrationError else {
                return XCTFail("expected badMigration, got \(error)")
            }
        }
    }
}
