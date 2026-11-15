import XCTest
import SQLite
@testable import ZTronMigrations

// Ports Django's `tests/backends/test_ddl_references.py`: TableTests, ColumnsTests, IndexNameTests,
// StatementTests and ExpressionsTests. ForeignKeyNameTests does not apply (BACKEND): SQLite writes
// foreign keys inline, so no deferred statement carries one. The `repr` tests are PYTHON.
class DeferredStatementTests: XCTestCase {
    private let lastName = SQLite.Expression<String>("last_name")

    private var statement: DeferredStatement {
        DeferredStatement(table: "table", name: .generated(suffix: "suffix"), columns: ["first_column", "second_column"])
    }

    private var expressions: DeferredStatement {
        DeferredStatement(table: "person", name: .fixed("person_idx"), expressions: [
            SQLFragment(SQLite.Expression<String>("first_name")), SQLFragment(lastName.desc),
            SQLFragment(lastName.uppercaseString)
        ])
    }

    // Django: TableTests.test_references_table and StatementTests.test_references_table
    func test_referencesTable_matchesTheTable() {
        XCTAssertTrue(statement.referencesTable("table"))
        XCTAssertFalse(statement.referencesTable("other"))
    }

    // Django: TableTests.test_rename_table_references and StatementTests.test_rename_table_references
    func test_renameTableReferences_renamesOnlyTheOldTable() {
        var renamed = statement
        renamed.renameTableReferences("other", "table")
        XCTAssertTrue(renamed.referencesTable("table"))
        XCTAssertFalse(renamed.referencesTable("other"))
        renamed.renameTableReferences("table", "other")
        XCTAssertFalse(renamed.referencesTable("table"))
        XCTAssertTrue(renamed.referencesTable("other"))
    }

    // Django: ColumnsTests.test_references_column and StatementTests.test_references_column
    func test_referencesColumn_matchesTableAndColumn() {
        XCTAssertTrue(statement.referencesColumn("table", "first_column"))
        XCTAssertFalse(statement.referencesColumn("table", "third_column"))
        XCTAssertFalse(statement.referencesColumn("other", "first_column"))
    }

    // Django: ColumnsTests.test_rename_column_references and StatementTests.test_rename_column_references
    func test_renameColumnReferences_renamesOnlyInTheTable() {
        var renamed = statement
        renamed.renameColumnReferences("other", "first_column", "third_column")
        XCTAssertTrue(renamed.referencesColumn("table", "first_column"))
        XCTAssertFalse(renamed.referencesColumn("table", "third_column"))
        XCTAssertFalse(renamed.referencesColumn("other", "third_column"))
        renamed.renameColumnReferences("table", "third_column", "first_column")
        XCTAssertTrue(renamed.referencesColumn("table", "first_column"))
        XCTAssertFalse(renamed.referencesColumn("table", "third_column"))
        renamed.renameColumnReferences("table", "first_column", "third_column")
        XCTAssertFalse(renamed.referencesColumn("table", "first_column"))
        XCTAssertTrue(renamed.referencesColumn("table", "third_column"))
        XCTAssertEqual(["third_column", "second_column"], renamed.columns)
    }

    // Django: StatementTests.test_references_index
    func test_referencesIndex_matchesTheRenderedName() {
        let fixed = DeferredStatement(table: "table", name: .fixed("index"), columns: ["a"])
        XCTAssertTrue(fixed.referencesIndex("table", "index"))
        XCTAssertFalse(fixed.referencesIndex("other", "index"))
        XCTAssertFalse(fixed.referencesIndex("table", "other"))
        XCTAssertTrue(statement.referencesIndex("table", statement.indexName))
    }

    // Django: IndexNameTests.test_str
    func test_indexName_isGeneratedFromTheTableAndColumnsOfTheMoment() {
        XCTAssertEqual(SchemaEditor.createIndexName("table", ["first_column", "second_column"], suffix: "suffix"),
                       statement.indexName)
        var renamed = statement
        renamed.renameTableReferences("table", "other")
        renamed.renameColumnReferences("other", "first_column", "third_column")
        XCTAssertEqual(SchemaEditor.createIndexName("other", ["third_column", "second_column"], suffix: "suffix"),
                       renamed.indexName)
        XCTAssertEqual("fixed", DeferredStatement(table: "table", name: .fixed("fixed")).indexName)
    }

    // Django: ColumnsTests.test_str and StatementTests.test_str
    func test_sql_rendersThroughTheIndexBuilder() throws {
        let name = SchemaEditor.createIndexName("table", ["first_column", "second_column"], suffix: "suffix")
        XCTAssertEqual("CREATE INDEX \"\(name)\" ON \"table\" (\"first_column\", \"second_column\")", try statement.sql())
        let position = SQLite.Expression<Int>("position")
        let partial = DeferredStatement(table: "t", name: .fixed("i"), columns: ["a", "b", "c"], descending: [false, true],
                                        condition: SQLFragment(position >= 0), unique: true)
        XCTAssertEqual("CREATE UNIQUE INDEX \"i\" ON \"t\" (\"a\", \"b\" DESC, \"c\") WHERE (\"position\" >= 0)",
                       try partial.sql())
    }

    // Django: ExpressionsTests.test_str
    func test_sql_rendersExpressions() throws {
        XCTAssertEqual("CREATE INDEX \"person_idx\" ON \"person\" (\"first_name\", \"last_name\" DESC, upper(\"last_name\"))",
                       try expressions.sql())
    }

    // Django: ExpressionsTests.test_references_table and test_rename_table_references
    func test_expressions_followTheTable() throws {
        var renamed = expressions
        XCTAssertTrue(renamed.referencesTable("person"))
        XCTAssertFalse(renamed.referencesTable("other"))
        renamed.renameTableReferences("person", "other")
        XCTAssertFalse(renamed.referencesTable("person"))
        XCTAssertTrue(try renamed.sql().contains("ON \"other\" ("))
    }

    // Django: ExpressionsTests.test_references_column and test_rename_column_references
    func test_expressions_followTheirColumns() throws {
        var renamed = expressions
        XCTAssertTrue(renamed.referencesColumn("person", "first_name"))
        XCTAssertTrue(renamed.referencesColumn("person", "LAST_NAME"))
        XCTAssertFalse(renamed.referencesColumn("person", "other"))
        XCTAssertFalse(renamed.referencesColumn("other", "first_name"))
        renamed.renameColumnReferences("person", "last_name", "other")
        XCTAssertTrue(renamed.referencesColumn("person", "other"))
        XCTAssertFalse(renamed.referencesColumn("person", "last_name"))
        XCTAssertEqual("CREATE INDEX \"person_idx\" ON \"person\" (\"first_name\", \"other\" DESC, upper(\"other\"))",
                       try renamed.sql())
    }

    func test_expressions_keepTheirBindingsWhenAColumnIsRenamed() throws {
        let price = SQLite.Expression<Int>("price")
        var renamed = DeferredStatement(table: "t", name: .fixed("i"), expressions: [SQLFragment(price + 5)],
                                        condition: SQLFragment(price > 1))
        renamed.renameColumnReferences("t", "price", "cost")
        // To Django the condition is text by now and stays as it is; here it follows the column.
        XCTAssertEqual("CREATE INDEX \"i\" ON \"t\" ((\"cost\" + 5)) WHERE (\"cost\" > 1)", try renamed.sql())
    }

    func test_sql_refusesWhatTheBuilderCannotRender() {
        let name = "The name or type 'what?' contains '?', which cannot be written into a schema statement."
        assertThrows(name, try DeferredStatement(table: "what?", name: .fixed("i"), columns: ["a"]).sql())
        assertThrows(name, try DeferredStatement(table: "t", name: .fixed("what?"), columns: ["a"]).sql())
        assertThrows(name, try DeferredStatement(table: "t", name: .fixed("i"), columns: ["what?"]).sql())
        let broken = SQLFragment(sql: "a = ?")
        let fragment = "The SQL fragment 'a = ?' must contain exactly one '?' per bound value, and only as a placeholder."
        assertThrows(fragment, try DeferredStatement(table: "t", name: .fixed("i"), expressions: [broken]).sql())
        assertThrows(fragment, try DeferredStatement(table: "t", name: .fixed("i"), columns: ["a"], condition: broken).sql())
    }
}
