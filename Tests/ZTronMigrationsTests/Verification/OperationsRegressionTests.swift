import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F09, F26 and F27: what the proofs do not pin.
final class F09RegressionTests: XCTestCase {
    private func renamed(_ sql: String, _ old: String, _ new: String) -> String {
        SQLFragment(sql: sql).renaming(old, to: new).template
    }

    func test_aColumnIsRenamed_quotedOrBare() {
        XCTAssertEqual("(\"summary\" <> '') AND \"summary\" > lower(\"summary\")",
                       renamed("(\"desc\" <> '') AND [Desc] > lower(`desc`)", "desc", "summary"))
        XCTAssertEqual("\"body\" > 0 OR length(\"body\") = 1", renamed("text > 0 OR length(text) = 1", "text", "body"))
        XCTAssertEqual("\"t\".\"body\" IS NULL", renamed("\"t\".\"text\" IS NULL", "text", "body"))
    }

    func test_whatOnlyLooksLikeTheColumn_isLeftAlone() {
        XCTAssertEqual("\"title\" DESC", renamed("\"title\" DESC", "desc", "summary"))
        XCTAssertEqual("CASE WHEN \"n\" THEN 1 END", renamed("CASE WHEN \"n\" THEN 1 END", "end", "finish"))
        XCTAssertEqual("CAST (\"n\" AS TEXT)", renamed("CAST (\"n\" AS TEXT)", "text", "body"))
        XCTAssertEqual("CAST(\"n\" AS UNSIGNED BIG INT)", renamed("CAST(\"n\" AS UNSIGNED BIG INT)", "int", "whole"))
        XCTAssertEqual("\"n\" COLLATE \"nocase\" = 'x'", renamed("\"n\" COLLATE \"nocase\" = 'x'", "nocase", "plain"))
        XCTAssertEqual("\"tag\".\"label\" = 'x'", renamed("\"tag\".\"tag\" = 'x'", "tag", "label"))
        XCTAssertEqual("replace(\"n\", 'a', 'b')", renamed("replace(\"n\", 'a', 'b')", "replace", "swap"))
        XCTAssertEqual("'desc' <> \"n\" -- desc", renamed("'desc' <> \"n\" -- desc", "desc", "summary"))
    }

    func test_theKeywordList_isSQLitesOwn() {
        XCTAssertEqual(147, sqliteKeywords.count)
        XCTAssertTrue(sqliteKeywords.isSuperset(of: ["desc", "end", "key", "order", "row", "without"]))
        XCTAssertTrue(sqliteKeywords.isDisjoint(with: ["text", "integer", "true", "rowid", "nocase"]))
    }
}

final class F27RegressionTests: XCTestCase {
    func test_parametersAreNumberedAsSQLiteNumbersThem() {
        XCTAssertEqual("VALUES (20, 10)", inliningSQLParameters("VALUES (?2, ?1)", [10, 20]))
        XCTAssertEqual("a = 1 AND b = 1", inliningSQLParameters("a = :v AND b = :v", [1]))
        XCTAssertEqual("30, 40, 50, 60, 50", inliningSQLParameters("?3, ?, :a, $b, :a", [10, 20, 30, 40, 50, 60]))
        XCTAssertEqual("1, 2, 1, 3", inliningSQLParameters("@a, ?, @a, ?", [1, 2, 3]))
        XCTAssertEqual("1, 'x?'", inliningSQLParameters("?, ?", [1, "x?"]))
    }

    func test_aStatementThatExpectsAnotherNumberOfValues_isRefused() {
        XCTAssertNil(inliningSQLParameters("?3", [1, 2]))
        XCTAssertNil(inliningSQLParameters("?1", [1, 2]))
        XCTAssertNil(inliningSQLParameters("?0", [1]))
        XCTAssertNil(inliningSQLParameters(":a, :b", [1]))
        XCTAssertEqual(3, sqlPlaceholderCount("?3, ?1"))
        XCTAssertEqual(1, sqlPlaceholderCount(":v = :v"))
        XCTAssertEqual(0, sqlPlaceholderCount("'?' -- ?"))
    }
}

final class F26RegressionTests: XCTestCase {
    func test_clausesWithoutReferences_areReportedForAModelAndForAnOperation() {
        let stray = Field(Int.self).onDelete(.cascade)
        let message = "The field 'tool' of model Gallery has foreign key clauses (onDelete, onUpdate, deferrable or " +
            "unconstrained) but no references(_:_:)."
        let declared = Migrator().app("a", Migration("0001_initial").createModel(Model("Gallery").field("tool", stray)))
        XCTAssertThrowsError(try declared.validate()) { XCTAssertEqual(.badMigration(message), $0 as? MigrationError) }
        for operation: any MigrationOperation in [
            AddField(modelName: "Gallery", name: "tool", field: stray),
            AlterField(modelName: "Gallery", name: "tool", field: stray)
        ] {
            XCTAssertThrowsError(try operation.validate()) { XCTAssertEqual(.badMigration(message), $0 as? MigrationError) }
        }
        XCTAssertNoThrow(try AddField(modelName: "Gallery", name: "tool", field: stray.references("Tool")).validate())
    }
}
