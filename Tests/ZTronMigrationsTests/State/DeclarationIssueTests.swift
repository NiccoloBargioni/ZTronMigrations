import XCTest
import SQLite
@testable import ZTronMigrations

private let gallery = Table("GALLERY")
private let title = SQLite.Expression<String>("title"), position = SQLite.Expression<Int>("position")

/// §2.2: every message of what a typed declaration cannot lower, with its whole text.
class DeclarationIssueTests: XCTestCase {
    func test_notPlain_namesEachKind() {
        XCTAssertEqual("'SELECT * FROM \"GALLERY\" AS \"g\"' does not name a model: a model is named by a plain " +
                       "Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(gallery.alias("g"), naming: "model"))
        XCTAssertEqual("'SELECT * FROM \"aux\".\"VISUAL_MEDIA\"' does not name a table: a table is named by a plain " +
                       "Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(Table("VISUAL_MEDIA", database: "aux"), naming: "table"))
        XCTAssertEqual("'SELECT * FROM \"v\" AS \"a\"' does not name a view: a view is named by a plain View(name), " +
                       "without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(View("v").alias("a"), naming: "view"))
        XCTAssertEqual("'SELECT * FROM \"aux\".\"django_migrations\"' does not name a history table: a history table " +
                       "is named by a plain Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(Table("django_migrations", database: "aux"), naming: "history table"))
    }

    func test_notPlain_showsTheValuesOfAFilter() {
        XCTAssertEqual("'SELECT * FROM \"TOOL\" WHERE (\"position\" > 3)' does not name a model: a model is named by a " +
                       "plain Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(Table("TOOL").filter(position > 3), naming: "model"))
    }

    func test_notAColumn_endsWithTheTableItMayBeQualifiedBy() {
        XCTAssertEqual("'lower(\"title\")' does not name a field of model GALLERY: a field is named by its column, " +
                       "SQLite.Expression<V>(name), bare or qualified by 'GALLERY'.",
                       DeclarationIssue.notAColumn(title.lowercaseString, of: "model GALLERY", table: "GALLERY"))
        XCTAssertEqual("'lower(\"title\")' does not name a field of index 'i': a field is named by its column, " +
                       "SQLite.Expression<V>(name), bare.",
                       DeclarationIssue.notAColumn(title.lowercaseString, of: "index 'i'", table: nil))
    }

    func test_questionMark_isTheTextOfTheStringCheck() {
        for kind in ["table", "column", "collation", "trigger", "view"] {
            let expected = "The \(kind) name 'a?b' contains '?', which cannot be written into a schema statement."
            XCTAssertEqual(expected, DeclarationIssue.questionMark("a?b", kind: kind))
            assertThrows(expected, try validateSchemaObjectName(kind, "a?b"))
        }
    }

    func test_namesAndLabels() {
        XCTAssertEqual("The model name 'a.b' contains '.', which a reference reads as 'app.Model'.",
                       DeclarationIssue.dottedModelName("a.b"))
        XCTAssertEqual("'a.b' is not an app label: a label is not empty and contains no '.'.",
                       DeclarationIssue.badAppLabel("a.b"))
    }

    func test_typesAndColumns() {
        XCTAssertEqual("GALLERY.rating is declared 'real' (REAL affinity) and cannot be read as INTEGER (INTEGER affinity).",
                       DeclarationIssue.typeMismatch("GALLERY.rating", declared: "real", readAs: "INTEGER"))
        XCTAssertEqual("GALLERY.title allows NULL and cannot be read as SQLite.Expression<String>.",
                       DeclarationIssue.nullability("GALLERY.title", null: true, readAs: "SQLite.Expression<String>"))
        XCTAssertEqual("GALLERY.subtitle is NOT NULL and cannot be read as SQLite.Expression<String?>.",
                       DeclarationIssue.nullability("GALLERY.subtitle", null: false, readAs: "SQLite.Expression<String?>"))
        XCTAssertEqual("GALLERY.title is named by the column 'title', but its field names the column 'TITLE'.",
                       DeclarationIssue.otherColumn("GALLERY", "title", column: "TITLE"))
        XCTAssertEqual("The index 'i' cannot name the field '-x' by its column: a leading '-' reads as descending order.",
                       DeclarationIssue.leadingMinus("-x", index: "i"))
        XCTAssertEqual("The field is declared 'INTEGER' (INTEGER affinity) and cannot reference TOOL.name, which is read " +
                       "as TEXT (TEXT affinity).",
                       DeclarationIssue.cannotReference("TOOL.name", declared: "INTEGER", readAs: "TEXT"))
        XCTAssertEqual("Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got " +
                       "'\"GALLERY\".\"title\"'.",
                       DeclarationIssue.notBare(gallery[title]))
    }

    func test_boundValue_showsTheValue() {
        XCTAssertEqual("The SQL of constraint 'c' is the bound value 'position >= 0', not an expression: a Swift value " +
                       "passed as SQL is bound, not parsed. Write it with the SQLite.swift DSL.",
                       DeclarationIssue.boundValue("position >= 0", of: "constraint 'c'"))
        XCTAssertEqual("The SQL of index 'i' is the bound value 1, not an expression: a Swift value passed as SQL is " +
                       "bound, not parsed. Write it with the SQLite.swift DSL.",
                       DeclarationIssue.boundValue(SQLite.Expression<Bool>(value: true), of: "index 'i'"))
    }

    func test_fragments() {
        XCTAssertEqual("The SQL fragment 'x = ?' of trigger 'touch' must contain exactly one '?' per bound value, and " +
                       "only as a placeholder.",
                       DeclarationIssue.unrenderable(SQLite.Expression<Bool>(literal: "x = ?"), of: "trigger 'touch'"))
        XCTAssertEqual("The SQL fragment 'x = ?1' of trigger 'touch' contains the numbered parameter '?1': the " +
                       "SQLite.swift builders fill a '?' with the next bound value and keep the digits after it. Write " +
                       "one bare '?' per bound value.",
                       DeclarationIssue.numberedParameter(SQLite.Expression<Bool>("x = ?1", [5]), "?1",
                                                          of: "trigger 'touch'"))
    }

    func test_isBoundValue_isOneBoundValueAndNothingElse() {
        XCTAssertTrue(DeclarationIssue.isBoundValue("position >= 0"))
        XCTAssertTrue(DeclarationIssue.isBoundValue(SQLite.Expression<Bool>(value: true)))
        XCTAssertFalse(DeclarationIssue.isBoundValue(position >= 0))
        XCTAssertFalse(DeclarationIssue.isBoundValue(position >= 3))
        XCTAssertFalse(DeclarationIssue.isBoundValue(SQLite.Expression<Bool>(literal: "?")))
        XCTAssertFalse(DeclarationIssue.isBoundValue(SQLite.Expression<Bool>("?", [1, 2])))
    }

    func test_rendering_isEmptyWhenTheBuilderCanRun() {
        let fragments: [any Expressible] = [title, position >= 3, gallery[title] == "?1", SQLite.Expression<Bool>(
            literal: "\"a?1\" = '?2'")]
        XCTAssertEqual([], DeclarationIssue.rendering(["trigger": "touch", "table": "GALLERY"], [title, position >= 3],
                                                      of: "trigger 'touch'"))
        // A ?1 in a bound value is no template text; one in a quoted name or a literal is no parameter.
        XCTAssertEqual(DeclarationIssue.rendering([:], [fragments[3]], of: "trigger 'touch'"),
                       [DeclarationIssue.unrenderable(fragments[3], of: "trigger 'touch'")])
        XCTAssertEqual([], DeclarationIssue.rendering(["trigger": "touch"], Array(fragments.prefix(3)), of: "trigger 'touch'"))
    }

    // §10, question 15: a numbered parameter outside comments is refused, although its count is right.
    func test_rendering_scansForNumberedParametersOutsideComments() {
        XCTAssertEqual(["The SQL fragment '\"a\" = 1 -- ?1' of trigger 'touch' must contain exactly one '?' per bound " +
                        "value, and only as a placeholder."],
                       DeclarationIssue.rendering(["trigger": "touch"], [SQLite.Expression<Bool>(literal: "\"a\" = 1 -- ?1")],
                                                  of: "trigger 'touch'"))
        XCTAssertEqual([DeclarationIssue.numberedParameter(SQLite.Expression<Bool>("x = ?12", [5]), "?12", of: "view 'v'")],
                       DeclarationIssue.rendering([:], [SQLite.Expression<Bool>("x = ?12", [5])], of: "view 'v'"))
    }

    func test_rendering_recordsNamesThenEachFragmentInOrder() {
        let fragments: [any Expressible] = [
            SQLite.Expression<Bool>(literal: "x = ?"), position >= 3, SQLite.Expression<Bool>("x = ?1 AND y = ?2", [5, 6]),
            SQLite.Expression<Bool>("x = ?1 AND ?", [5])
        ]
        XCTAssertEqual([
            "The trigger name 't?' contains '?', which cannot be written into a schema statement.",
            "The column name 'c?' contains '?', which cannot be written into a schema statement.",
            "The SQL fragment 'x = ?' of trigger 't?' must contain exactly one '?' per bound value, and only as a " +
                "placeholder.",
            DeclarationIssue.numberedParameter(fragments[2], "?1", of: "trigger 't?'"),
            DeclarationIssue.numberedParameter(fragments[2], "?2", of: "trigger 't?'"),
            DeclarationIssue.unrenderable(fragments[3], of: "trigger 't?'"),
            DeclarationIssue.numberedParameter(fragments[3], "?1", of: "trigger 't?'")
        ], DeclarationIssue.rendering(["trigger": "t?", "table": "GALLERY", "column": "c?"], fragments,
                                      of: "trigger 't?'"))
    }

    func test_rendering_refusesAValueSQLiteCannotBind() {
        struct Point: Binding {}
        XCTAssertEqual(["The SQL fragment 'x = ?' of view 'v' must contain exactly one '?' per bound value, and only as " +
                        "a placeholder."],
                       DeclarationIssue.rendering([:], [SQLite.Expression<Bool>("x = ?", [Point()])], of: "view 'v'"))
    }

    // Messages never render through the fork's description, which traps on a placeholder without a value.
    func test_messages_keepAPlaceholderWithoutAValue() {
        XCTAssertEqual("'lower(?)' does not name a field of model GALLERY: a field is named by its column, " +
                       "SQLite.Expression<V>(name), bare.",
                       DeclarationIssue.notAColumn(SQLite.Expression<String>(literal: "lower(?)"), of: "model GALLERY",
                                                   table: nil))
        XCTAssertEqual("'SELECT * FROM \"GALLERY\" WHERE x = ?' does not name a model: a model is named by a plain " +
                       "Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(gallery.filter(SQLite.Expression<Bool>(literal: "x = ?")), naming: "model"))
    }

    // §10, question 5: a value is rendered as the fork renders it, outside quoted names.
    func test_messages_renderAValueOutsideQuotedNames() {
        let condition = NEW[SQLite.Expression<String>("a?")] == "x"
        XCTAssertEqual("'(\"NEW\".\"a?\" = \\'x\\')' does not name a field of trigger 't': a field is named by its column, " +
                       "SQLite.Expression<V>(name), bare.",
                       DeclarationIssue.notAColumn(condition, of: "trigger 't'", table: nil))
        XCTAssertEqual("'SELECT * FROM \"a?\" WHERE (\"position\" > 3)' does not name a model: a model is named by a " +
                       "plain Table(name), without a database, an alias or a clause.",
                       DeclarationIssue.notPlain(Table("a?").filter(position > 3), naming: "model"))
        XCTAssertEqual("x = 5", DeclarationIssue.sql(SQLite.Expression<Bool>("x = ?1", [5])))
    }
}
