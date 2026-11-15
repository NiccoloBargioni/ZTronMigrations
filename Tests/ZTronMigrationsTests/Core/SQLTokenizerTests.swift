import XCTest
import SQLite
@testable import ZTronMigrations

class SQLTokenizerTests: XCTestCase {
    private func kinds(_ sql: String) -> [SQLToken.Kind] {
        SQLTokenizer.tokens(sql).map(\.kind)
    }

    func test_tokens_roundTripTheText() {
        let sql = "SELECT \"a\", [b c], `d` FROM t -- trailing\n WHERE x = 'it''s' /* block */ AND y = ?1;"
        XCTAssertEqual(sql, SQLTokenizer.tokens(sql).map(\.text).joined())
    }

    func test_tokens_classifyEachKind() {
        XCTAssertEqual([.word, .whitespace, .identifier, .punctuation, .identifier, .punctuation, .identifier],
                       kinds("SELECT \"a\",[b],`c`"))
        XCTAssertEqual([.string, .whitespace, .string, .whitespace, .string], kinds("'a''b' x'00ff' X'AB'"))
        XCTAssertEqual([.number, .whitespace, .number, .whitespace, .number, .whitespace, .number],
                       kinds("1 2.5 .5 1e-3"))
        XCTAssertEqual([.parameter, .whitespace, .parameter, .whitespace, .parameter, .whitespace, .parameter,
                        .whitespace, .parameter], kinds("? ?12 :name @name $name"))
        XCTAssertEqual([.comment, .whitespace, .comment], kinds("-- line\n/* block */"))
        XCTAssertEqual([.punctuation, .punctuation, .punctuation, .punctuation], kinds(":(;-"))
    }

    func test_tokens_tolerateUnterminatedQuotesAndComments() {
        XCTAssertEqual([.string], kinds("'abc"))
        XCTAssertEqual([.identifier], kinds("\"abc"))
        XCTAssertEqual([.identifier], kinds("[abc"))
        XCTAssertEqual([.comment], kinds("/* abc"))
        XCTAssertEqual([.comment], kinds("/*/"))
    }

    func test_token_nameUnquotesAndLowercases() {
        let names = SQLTokenizer.tokens("Gallery \"GAL\"\"LERY\" [Tool Box] `a``b` 'text' 1").map(\.name)
        XCTAssertEqual(["gallery", nil, "gal\"lery", nil, "tool box", nil, "a`b", nil, nil, nil, nil], names)
    }

    func test_identifiers_ignoreStringsAndComments() {
        let sql = "CREATE TRIGGER t AFTER INSERT ON \"LABEL\" BEGIN SELECT 'GALLERY' FROM tool; -- map\n END"
        let identifiers = sqlIdentifiers(in: sql)
        XCTAssertTrue(identifiers.contains("label"))
        XCTAssertTrue(identifiers.contains("tool"))
        XCTAssertFalse(identifiers.contains("gallery"))
        XCTAssertFalse(identifiers.contains("map"))
        XCTAssertTrue(sqlMentions(sql, "Label"))
        XCTAssertFalse(sqlMentions(sql, "GALLERY"))
    }

    func test_strippingComments_keepsTokensApart() {
        XCTAssertEqual("SELECT 1 FROM t", strippingSQLComments("SELECT 1/* x */FROM t -- done"))
        XCTAssertEqual("SELECT '-- not a comment'", strippingSQLComments("  SELECT '-- not a comment'  "))
    }

    func test_split_separatesStatementsAndDropsComments() {
        let script = """
            -- first
            CREATE TABLE a (x TEXT DEFAULT 'a;b');
            INSERT INTO a VALUES ('1'); /* middle */
            INSERT INTO a VALUES ('2')
            """
        XCTAssertEqual([
            "CREATE TABLE a (x TEXT DEFAULT 'a;b');",
            "INSERT INTO a VALUES ('1');",
            "INSERT INTO a VALUES ('2')"
        ], splitSQLStatements(script))
    }

    func test_split_keepsATriggerBodyTogether() {
        let trigger = "CREATE TRIGGER t AFTER INSERT ON a BEGIN UPDATE a SET x = 1; DELETE FROM a WHERE x = 2; END;"
        XCTAssertEqual([trigger, "SELECT 1;"], splitSQLStatements(trigger + " SELECT 1;"))
    }

    func test_split_ignoresEmptyStatements() {
        XCTAssertEqual([], splitSQLStatements(""))
        XCTAssertEqual([], splitSQLStatements("  -- nothing\n ; "))
        XCTAssertEqual(["SELECT 1;"], splitSQLStatements("SELECT 1;;"))
    }

    func test_split_usesTheGivenCompletenessCheck() {
        XCTAssertEqual(["a; b;"], splitSQLStatements("a; b;") { $0.hasSuffix("b;") })
    }

    func test_placeholderCount_ignoresQuotedQuestionMarks() {
        XCTAssertEqual(2, sqlPlaceholderCount("SELECT '?', \"?\", ? /* ? */ WHERE a = ? -- ?"))
    }

    func test_inliningParameters_replacesPlaceholdersInOrder() {
        XCTAssertEqual("UPDATE t SET a = 5, b = 'x?' WHERE c = '?' AND d IS NULL",
                       inliningSQLParameters("UPDATE t SET a = ?, b = ? WHERE c = '?' AND d IS ?", [5, "x?", nil]))
    }

    func test_inliningParameters_refusesAMismatch() {
        XCTAssertNil(inliningSQLParameters("SELECT ?", []))
        XCTAssertNil(inliningSQLParameters("SELECT 1", [1]))
        struct Strange: Binding {}
        XCTAssertNil(inliningSQLParameters("SELECT ?", [Strange()]))
    }
}

class TopologicalSorterTests: XCTestCase {
    func test_staticOrder_putsPredecessorsFirst() throws {
        var sorter = TopologicalSorter<String>()
        sorter.add("D", ["B", "C"])
        sorter.add("C", ["A"])
        sorter.add("B", ["A"])
        XCTAssertEqual(["A", "C", "B", "D"], try sorter.staticOrder())
    }

    func test_staticOrder_keepsInsertionOrderAmongReadyNodes() throws {
        var sorter = TopologicalSorter<Int>()
        for node in [3, 1, 2] {
            sorter.add(node)
        }
        sorter.add(0, [2])
        XCTAssertEqual([3, 1, 2, 0], try sorter.staticOrder())
    }

    func test_staticOrder_countsARepeatedNodeOnce() throws {
        var sorter = TopologicalSorter<String>()
        sorter.add("a")
        sorter.add("b", ["a"])
        sorter.add("b", ["a"])
        XCTAssertEqual(["a", "b"], try sorter.staticOrder())
    }

    func test_prepare_reportsACycle() {
        var sorter = TopologicalSorter<String>()
        sorter.add("a", ["b"])
        sorter.add("b", ["c"])
        sorter.add("c", ["a"])
        sorter.add("d")
        XCTAssertThrowsError(try sorter.staticOrder()) { error in
            let cycle = (error as? TopologicalSorter<String>.CycleError)?.cycle ?? []
            XCTAssertEqual(4, cycle.count)
            XCTAssertEqual(cycle.first, cycle.last)
            XCTAssertEqual(Set(["a", "b", "c"]), Set(cycle))
            XCTAssertTrue("\(error)".hasPrefix("nodes are in a cycle"))
        }
    }

    func test_manualIteration_handsOutNodesOnce() throws {
        var sorter = TopologicalSorter<String>()
        sorter.add("b", ["a"])
        try sorter.prepare()
        try sorter.prepare()
        sorter.add("late")
        XCTAssertTrue(sorter.isActive)
        XCTAssertEqual(["a"], sorter.getReady())
        XCTAssertEqual([], sorter.getReady())
        sorter.done(["b", "unknown"])
        XCTAssertEqual([], sorter.getReady())
        sorter.done(["a"])
        sorter.done(["a"])
        XCTAssertEqual(["b"], sorter.getReady())
        sorter.done(["b"])
        XCTAssertFalse(sorter.isActive)
    }
}
