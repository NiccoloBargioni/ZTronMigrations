import Foundation
import XCTest
import SQLite
@testable import ZTronMigrations

private let gallery = Table("GALLERY"), tool = Table("TOOL")
private let nameColumn = SQLite.Expression<String>("name"), title = SQLite.Expression<String>("title")
private let position = SQLite.Expression<Int>("position"), rating = SQLite.Expression<Double?>("rating")

/// §2.1: the names read out of fork values, and the reading of a column against its field.
class ForkNameTests: XCTestCase {
    // The pin row: it fails at once if a new fork revision renders tables differently.
    func test_table_readsAPlainTable() {
        XCTAssertEqual("GALLERY", ForkName.table(Table("GALLERY")))
    }

    func test_table_refusesATableThatIsNotPlain() {
        XCTAssertNil(ForkName.table(Table("GALLERY", database: "aux")))
        XCTAssertNil(ForkName.table(gallery.alias("g")))
        XCTAssertNil(ForkName.table(gallery.filter(position > 3)))
        XCTAssertNil(ForkName.table(gallery.filter(title == title)))
        XCTAssertNil(ForkName.table(gallery.select(title)))
        XCTAssertNil(ForkName.table(gallery.select(distinct: title)))
        XCTAssertNil(ForkName.table(gallery.order(title)))
        XCTAssertNil(ForkName.table(gallery.limit(1)))
        XCTAssertNil(ForkName.table(gallery.join(tool, on: SQLite.Expression<Bool>(literal: "1"))))
        XCTAssertNil(ForkName.table(gallery.group(title)))
        XCTAssertNil(ForkName.table(gallery.union(tool)))
    }

    func test_table_readsWhatRendersAsAPlainTable() {
        XCTAssertEqual("GALLERY", ForkName.table(gallery.select(*)))
        XCTAssertEqual("a\"b", ForkName.table(Table("a\"b")))
        XCTAssertEqual("a\".\"b", ForkName.table(Table("a\".\"b")))
        XCTAssertEqual("a?b", ForkName.table(Table("a?b")))
        XCTAssertEqual("", ForkName.table(Table("")))
        XCTAssertEqual(" G ", ForkName.table(Table(" G ")))
        for name in ["G\u{0}", "G\n", "G\u{600}", "\"\u{301}x"] {
            XCTAssertEqual(Array(name.unicodeScalars), ForkName.table(Table(name)).map { Array($0.unicodeScalars) })
        }
    }

    func test_table_readsViewsVirtualTablesAndTheTriggerTables() {
        XCTAssertEqual("v", ForkName.table(View("v")))
        XCTAssertNil(ForkName.table(View("v").alias("a")))
        XCTAssertEqual("search", ForkName.table(VirtualTable("search")))
        XCTAssertEqual("NEW", ForkName.table(NEW))
        XCTAssertEqual("OLD", ForkName.table(OLD))
    }

    func test_column_readsABareOrOwnTableColumn() {
        XCTAssertEqual("title", ForkName.column(title, of: "GALLERY"))
        XCTAssertEqual("title", ForkName.column(title, of: nil))
        XCTAssertEqual("title", ForkName.column(gallery[title], of: "GALLERY"))
        XCTAssertNil(ForkName.column(gallery[title], of: nil))
        XCTAssertEqual("ROWID", ForkName.column(rowid, of: "GALLERY"))
        XCTAssertEqual("ROWID", ForkName.column(rowid, of: nil))
        for name in ["ti\"tle", "a\".\"b", "a?b", "", "\"\u{301}x"] {
            let column = SQLite.Expression<String>(name)
            XCTAssertEqual(Array(name.unicodeScalars), ForkName.column(column, of: "GALLERY").map { Array($0.unicodeScalars) })
            XCTAssertEqual(Array(name.unicodeScalars), ForkName.column(column, of: nil).map { Array($0.unicodeScalars) })
            XCTAssertEqual(Array(name.unicodeScalars),
                           ForkName.column(gallery[column], of: "GALLERY").map { Array($0.unicodeScalars) })
        }
    }

    func test_column_refusesAnythingElse() {
        let others: [any Expressible] = [
            tool[title], Table("GALLERY", database: "aux")[title], gallery.alias("g")[title], NEW[title],
            title.lowercaseString, title.desc, position >= 0, gallery[*], SQLite.Expression<String>(literal: "title"),
            SQLite.Expression<Int>(value: 3), "title", SQLite.Expression<String>(literal: "\"a\" \"b\""),
            SQLite.Expression<String>(literal: "\"GALLERY\".\"title\" x"), SQLite.Expression<String>(literal: "\"GALLERY\"x"),
            SQLite.Expression<String>(literal: "\"GALLERY\".x"), SQLite.Expression<String>(literal: "\"open")
        ]
        for column in others {
            XCTAssertNil(ForkName.column(column, of: "GALLERY"), column.expression.template)
            XCTAssertNil(ForkName.column(column, of: nil), column.expression.template)
        }
    }

    func test_indexField_readsABareColumnAndItsOrder() {
        XCTAssertEqual("position", ForkName.indexField(position)?.name)
        XCTAssertEqual(false, ForkName.indexField(position)?.descending)
        XCTAssertEqual("position", ForkName.indexField(position.desc)?.name)
        XCTAssertEqual(true, ForkName.indexField(position.desc)?.descending)
        XCTAssertEqual("position", ForkName.indexField(position.asc)?.name)
        XCTAssertEqual(false, ForkName.indexField(position.asc)?.descending)
        let spelled = SQLite.Expression<Int>("x DESC")
        XCTAssertEqual("x DESC", ForkName.indexField(spelled)?.name)
        XCTAssertEqual(false, ForkName.indexField(spelled)?.descending)
        XCTAssertEqual("x DESC", ForkName.indexField(spelled.desc)?.name)
        XCTAssertEqual(true, ForkName.indexField(spelled.desc)?.descending)
    }

    func test_indexField_refusesAQualifiedOrderingAndAnOrderedExpression() {
        XCTAssertNil(ForkName.indexField(gallery[position].desc))
        XCTAssertNil(ForkName.indexField(title.lowercaseString.desc))
        XCTAssertNil(ForkName.indexField(title.lowercaseString))
        XCTAssertNil(ForkName.indexField(SQLite.Expression<Int>(value: 3)))
        XCTAssertNil(ForkName.indexField(SQLite.Expression<Int>(literal: "x DESC")))
    }

    func test_modelName_readsAPlainTableAndRecordsS1AndS4() {
        var issues = [String]()
        XCTAssertEqual("GALLERY", ForkName.modelName(gallery, issues: &issues))
        XCTAssertEqual([], issues)
        XCTAssertNil(ForkName.modelName(gallery.alias("g"), issues: &issues))
        XCTAssertNil(ForkName.modelName(Table("a.b"), issues: &issues))
        XCTAssertEqual([DeclarationIssue.notPlain(gallery.alias("g"), naming: "model"),
                        DeclarationIssue.dottedModelName("a.b")], issues)
    }

    func test_reference_lowersWithAndWithoutAnApp() {
        var issues = [String]()
        XCTAssertEqual("TOOL", ForkName.reference(tool, app: nil, issues: &issues))
        XCTAssertEqual("guides.TOOL", ForkName.reference(tool, app: "guides", issues: &issues))
        XCTAssertEqual([], issues)
    }

    func test_reference_returnsNilWithEachIssue() {
        var issues = [String]()
        XCTAssertNil(ForkName.reference(tool, app: "", issues: &issues))
        XCTAssertNil(ForkName.reference(tool, app: "x.y", issues: &issues))
        XCTAssertNil(ForkName.reference(tool.alias("t"), app: nil, issues: &issues))
        XCTAssertNil(ForkName.reference(Table("a.b"), app: "guides", issues: &issues))
        XCTAssertNil(ForkName.reference(Table("a.b"), app: "", issues: &issues))
        XCTAssertEqual([
            "'' is not an app label: a label is not empty and contains no '.'.",
            "'x.y' is not an app label: a label is not empty and contains no '.'.",
            DeclarationIssue.notPlain(tool.alias("t"), naming: "model"),
            "The model name 'a.b' contains '.', which a reference reads as 'app.Model'.",
            "The model name 'a.b' contains '.', which a reference reads as 'app.Model'.",
            "'' is not an app label: a label is not empty and contains no '.'."
        ], issues)
    }

    func test_fields_leavesOutAndRecordsWhatNamesNoField() {
        var issues = [String]()
        XCTAssertEqual(["name", "title"], ForkName.fields([nameColumn, title.lowercaseString, gallery[title]],
                                                         of: "model GALLERY", table: "GALLERY", issues: &issues))
        XCTAssertEqual(["name"], ForkName.fields([nameColumn, gallery[title]], of: "index 'i'", table: nil, issues: &issues))
        XCTAssertEqual([
            "'lower(\"title\")' does not name a field of model GALLERY: a field is named by its column, " +
                "SQLite.Expression<V>(name), bare or qualified by 'GALLERY'.",
            "'\"GALLERY\".\"title\"' does not name a field of index 'i': a field is named by its column, " +
                "SQLite.Expression<V>(name), bare."
        ], issues)
    }

    // MARK: - readField and readIssue

    func test_readField_recordsS2WithAndWithoutATable() {
        var issues = [String]()
        let read = readField(title.lowercaseString, as: String.self, optional: false, nil, of: "GALLERY",
                             table: "GALLERY", issues: &issues)
        XCTAssertEqual("", read.name)
        XCTAssertEqual(Field(String.self), read.field)
        let kept = readField(gallery[title], as: String.self, optional: false, .text(), of: "VisualMedia", table: nil,
                             issues: &issues)
        XCTAssertEqual("", kept.name)
        XCTAssertEqual(.text(), kept.field)
        XCTAssertEqual([
            "'lower(\"title\")' does not name a field of model GALLERY: a field is named by its column, " +
                "SQLite.Expression<V>(name), bare or qualified by 'GALLERY'.",
            "'\"GALLERY\".\"title\"' does not name a field of model VisualMedia: a field is named by its column, " +
                "SQLite.Expression<V>(name), bare."
        ], issues)
    }

    func test_readField_recordsAQuestionMark() {
        var issues = [String]()
        let read = readField(SQLite.Expression<String>("a?b"), as: String.self, optional: false, nil, of: "GALLERY",
                             table: "GALLERY", issues: &issues)
        XCTAssertEqual("a?b", read.name)
        XCTAssertEqual(["The column name 'a?b' contains '?', which cannot be written into a schema statement."], issues)
    }

    func test_readField_buildsTheColumnOnlyForm() {
        var issues = [String]()
        let plain = readField(title, as: String.self, optional: false, nil, of: "GALLERY", table: "GALLERY",
                              issues: &issues)
        XCTAssertEqual("title", plain.name)
        XCTAssertEqual(Field(String.self), plain.field)
        let nullable = readField(gallery[rating], as: Double.self, optional: true, nil, of: "GALLERY", table: "GALLERY",
                                 issues: &issues)
        XCTAssertEqual("rating", nullable.name)
        XCTAssertEqual(Field(Double.self).null(), nullable.field)
        XCTAssertEqual([], issues)
    }

    func test_readField_recordsAnotherColumnThenTheTypeAndTheOptionality() {
        var issues = [String]()
        let field = Field(Int.self).column("RATING")
        let read = readField(rating, as: Double.self, optional: true, field, of: "GALLERY", table: "GALLERY",
                             issues: &issues)
        XCTAssertEqual("rating", read.name)
        XCTAssertEqual(field, read.field)
        XCTAssertEqual([
            "GALLERY.rating is named by the column 'rating', but its field names the column 'RATING'.",
            "GALLERY.rating is declared 'INTEGER' (INTEGER affinity) and cannot be read as REAL (REAL affinity).",
            "GALLERY.rating is NOT NULL and cannot be read as SQLite.Expression<Double?>."
        ], issues)
    }

    func test_readField_acceptsAFieldThatAgrees() {
        var issues = [String]()
        _ = readField(title, as: String.self, optional: false, Field(String.self).column("title"), of: "GALLERY",
                      table: "GALLERY", issues: &issues)
        _ = readField(rating, as: Double.self, optional: true, .float().null(), of: "GALLERY", table: "GALLERY",
                      issues: &issues)
        _ = readField(SQLite.Expression<Date>("taken"), as: Date.self, optional: false, .dateTime(), of: "GALLERY",
                      table: "GALLERY", issues: &issues)
        _ = readField(SQLite.Expression<Bool>("active"), as: Bool.self, optional: false, .boolean(), of: "GALLERY",
                      table: "GALLERY", issues: &issues)
        _ = readField(SQLite.Expression<UUID>("key"), as: UUID.self, optional: false, .uuid(), of: "GALLERY",
                      table: "GALLERY", issues: &issues)
        // A relation has no declared type, and is not compared.
        _ = readField(SQLite.Expression<Int>("tool"), as: Int.self, optional: false, .foreignKey("Tool"), of: "GALLERY",
                      table: "GALLERY", issues: &issues)
        XCTAssertEqual([], issues)
    }

    func test_readField_recordsANullableFieldReadAsNotNull() {
        var issues = [String]()
        _ = readField(title, as: String.self, optional: false, Field(String.self).null(), of: "GALLERY", table: "GALLERY",
                      issues: &issues)
        XCTAssertEqual(["GALLERY.title allows NULL and cannot be read as SQLite.Expression<String>."], issues)
    }

    func test_readIssue_takesTheSubjectOfTheCaller() {
        var issues = [String]()
        Field(String.self).readIssue("The field of column 'position'", as: Int.self, optional: nil, issues: &issues)
        Field(Int.self).null().readIssue("The field of column 'position'", as: Int.self, optional: nil, issues: &issues)
        Field.compositePrimaryKey(["a", "b"]).readIssue("GALLERY.pk", as: Int.self, optional: false, issues: &issues)
        XCTAssertEqual([
            "The field of column 'position' is declared 'TEXT' (TEXT affinity) and cannot be read as INTEGER " +
                "(INTEGER affinity)."
        ], issues)
    }
}
