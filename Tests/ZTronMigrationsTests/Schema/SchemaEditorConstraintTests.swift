import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorConstraintTests: SchemaTestCase {
    private let authorName = SQLite.Expression<String>("name")
    private let height = SQLite.Expression<Int?>("height")

    private func insert(_ sql: String) -> Bool {
        (try? db.run(sql)) != nil
    }

    /// Adds a constraint the way `AddConstraint` does, and returns the statements that ran.
    @discardableResult
    private func add(_ constraint: Constraint, to model: Model, _ others: Model...) throws -> [String] {
        let after = model.constraint(constraint)
        return try statements {
            try edit { try $0.addConstraint(after, constraint, in: ProjectState(models: [after] + others)) }
        }
    }

    /// Removes a constraint the way `RemoveConstraint` does, and returns the statements that ran.
    @discardableResult
    private func remove(_ constraint: Constraint, from model: Model, _ others: Model...) throws -> [String] {
        try statements {
            try edit { try $0.removeConstraint(model, constraint, in: ProjectState(models: [model] + others)) }
        }
    }

    /// Whether the table has a check constraint on exactly this column.
    private func hasCheck(_ table: String, _ column: String) throws -> Bool {
        try Introspection(db).constraints(table: table).contains { $0.check && $0.columns == [column] }
    }

    // Django: SchemaTests.test_check_constraints
    func test_alterField_removesAndAddsTheCheckOfAColumnType() throws {
        try create(author)
        XCTAssertTrue(try hasCheck("schema_author", "height"))
        let plain = author.with { $0.fields["height"] = .integer().null().blank() }
        try edit { editor in
            try editor.alterField(author, "height", from: .positiveInteger().null().blank(),
                                  to: .integer().null().blank(), in: state(plain))
        }
        XCTAssertFalse(try hasCheck("schema_author", "height"))
        XCTAssertTrue(insert("INSERT INTO schema_author (name, height) VALUES ('a', -1)"))
        try db.run("DELETE FROM schema_author")
        try edit { editor in
            try editor.alterField(plain, "height", from: .integer().null().blank(),
                                  to: .positiveInteger().null().blank(), in: state(author))
        }
        XCTAssertTrue(try hasCheck("schema_author", "height"))
        XCTAssertFalse(insert("INSERT INTO schema_author (name, height) VALUES ('a', -1)"))
    }

    // Django: SchemaTests.test_composed_check_constraint_with_fk
    func test_addConstraint_addsACheckByRemakingTheTable() throws {
        try create(author, book)
        try db.run("INSERT INTO schema_author (id, name) VALUES (1, 'a')")
        try db.run("INSERT INTO schema_book (author, title, pub_date) VALUES (1, 't', 'd')")
        let constraint = Constraint.check("author_gt_0", SQLite.Expression<Int>("author") > 0)
        let executed = try add(constraint, to: book, author)
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO ", "DROP TABLE \"", "ALTER TABLE ", "CREATE INDEX", "CREATE INDEX"],
                       executed.map { String($0.prefix(12)) })
        XCTAssertTrue(try sql(of: "schema_book").hasSuffix(", CONSTRAINT \"author_gt_0\" CHECK (\"author\" > 0))"))
        XCTAssertEqual(1, try rows("schema_book").count)
        XCTAssertFalse(insert("INSERT INTO schema_book (author, title, pub_date) VALUES (0, 't', 'd')"))
        try remove(constraint, from: book, author)
        XCTAssertFalse(try sql(of: "schema_book").contains("author_gt_0"))
        XCTAssertTrue(insert("INSERT INTO schema_book (author, title, pub_date) VALUES (0, 't', 'd')"))
    }

    // Django: SchemaTests.test_unique_constraint and test_composed_constraint_with_fk
    func test_addConstraint_addsAUniqueConstraintByRemakingTheTable() throws {
        try create(author, book)
        let constraint = Constraint.unique("book_author_title_uniq", "author", "title")
        try add(constraint, to: book, author)
        XCTAssertTrue(try sql(of: "schema_book").hasSuffix(
            ", CONSTRAINT \"book_author_title_uniq\" UNIQUE (\"author\", \"title\"))"
        ))
        XCTAssertEqual(["book_author_title_uniq"],
                       try Introspection(db).constraintNames(table: "schema_book", columns: ["author", "title"], unique: true))
        try remove(constraint, from: book, author)
        XCTAssertFalse(try sql(of: "schema_book").contains("book_author_title_uniq"))
        XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"], try indexNames("schema_book"))
    }

    // Django: SchemaTests.test_func_unique_constraint, test_composite_func_unique_constraint and
    // test_func_unique_constraint_collate
    func test_addConstraint_addsAUniqueConstraintOnExpressionsAsAnIndex() throws {
        try create(author)
        let constraint = Constraint.unique("func_upper_uq", expressions: [authorName.uppercaseString.desc])
        XCTAssertEqual(["CREATE UNIQUE INDEX \"func_upper_uq\" ON \"schema_author\" (upper(\"name\") DESC)"],
                       try add(constraint, to: author))
        XCTAssertTrue(insert("INSERT INTO schema_author (name) VALUES ('Andrew')"))
        XCTAssertFalse(insert("INSERT INTO schema_author (name) VALUES ('ANDREW')"))
        XCTAssertEqual(["DROP INDEX \"func_upper_uq\""], try remove(constraint, from: author))
        XCTAssertTrue(insert("INSERT INTO schema_author (name) VALUES ('ANDREW')"))
        try db.run("DELETE FROM schema_author")
        let composite = Constraint.unique("func_upper_lower_unq", expressions: [
            authorName.uppercaseString, authorName.lowercaseString, authorName.collate(.nocase)
        ])
        XCTAssertEqual(["CREATE UNIQUE INDEX \"func_upper_lower_unq\" ON \"schema_author\" (upper(\"name\"), " +
                "lower(\"name\"), (\"name\" COLLATE NOCASE))"], try add(composite, to: author))
    }

    // Django: SchemaTests.test_func_unique_constraint_partial
    func test_addConstraint_addsAConditionalUniqueConstraintAsAPartialIndex() throws {
        try create(author)
        let partial = Constraint.unique("func_upper_cond_weight_uq", expressions: [authorName.uppercaseString],
                                        where: height != nil)
        XCTAssertEqual(["CREATE UNIQUE INDEX \"func_upper_cond_weight_uq\" ON \"schema_author\" (upper(\"name\")) " +
                "WHERE (\"height\" IS NOT NULL)"], try add(partial, to: author))
        try remove(partial, from: author)
        let fields = Constraint.unique("name_tall_uq", ["name"], where: height > 180)
        XCTAssertEqual(["CREATE UNIQUE INDEX \"name_tall_uq\" ON \"schema_author\" (\"name\") WHERE (\"height\" > 180)"],
                       try add(fields, to: author))
        XCTAssertTrue(insert("INSERT INTO schema_author (name, height) VALUES ('a', 150), ('a', 150), ('a', 190)"))
        XCTAssertFalse(insert("INSERT INTO schema_author (name, height) VALUES ('a', 185)"))
        XCTAssertEqual(["DROP INDEX \"name_tall_uq\""], try remove(fields, from: author))
        XCTAssertTrue(SchemaEditor.isUniqueIndex(fields))
        XCTAssertFalse(SchemaEditor.isUniqueIndex(.unique("u", "name")))
        XCTAssertFalse(SchemaEditor.isUniqueIndex(.check("c", height > 0)))
    }

    func test_addConstraint_addsACompositeForeignKeyByRemakingTheTable() throws {
        let tool = model("Tool").field("name", .char(10)).field("tab", .char(10)).primaryKey("name", "tab")
        let gallery = model("Gallery").field("id", .auto()).field("tool", .char(10)).field("tab", .char(10))
        let constraint = Constraint.foreignKey("gallery_tool_fk", ["tool", "tab"], references: "schema.Tool", ["name", "tab"],
                                               onUpdate: .cascade, onDelete: .cascade)
        try create(tool, gallery)
        try db.run("INSERT INTO schema_tool VALUES ('hammer', 'main')")
        try db.run("INSERT INTO schema_gallery (tool, tab) VALUES ('hammer', 'main')")
        XCTAssertEqual(4, try add(constraint, to: gallery, tool).count)
        XCTAssertEqual(["tab -> schema_tool.tab", "tool -> schema_tool.name"], try foreignKeys("schema_gallery"))
        // The cascade works once foreign keys are enforced again.
        db.foreignKeys = true
        try db.run("UPDATE schema_tool SET name = 'saw'")
        XCTAssertEqual([["1", "'saw'", "'main'"]], try rows("schema_gallery"))
        try remove(constraint, from: gallery, tool)
        XCTAssertEqual([], try foreignKeys("schema_gallery"))
    }

    func test_addConstraint_refusesAForeignKeyThatExistingRowsViolate() throws {
        let tool = model("Tool").field("name", .char(10).primaryKey())
        let gallery = model("Gallery").field("id", .auto()).field("tool", .char(10))
        try create(tool, gallery)
        try db.run("INSERT INTO schema_gallery (tool) VALUES ('missing')")
        assertThrows(
            "The row in table 'schema_gallery' with primary key '1' has an invalid foreign key: schema_gallery.tool " +
                "contains a value 'missing' that does not have a corresponding value in schema_tool.name.",
            try add(.foreignKey("gallery_tool_fk", ["tool"], references: "Tool", ["name"]), to: gallery, tool)
        )
        XCTAssertEqual([], try foreignKeys("schema_gallery"))
    }

    // Django: SchemaTests.test_unique_name_quoting
    func test_alterUniqueTogether_quotesTheNamesOfTheTableAndTheIndex() throws {
        let renamed = model("TagUniqueRename").field("id", .auto()).field("title", .char(255)).field("slug2", .slug().unique())
        try edit { editor in
            try editor.createModel(renamed, in: state(renamed))
            try editor.alterDbTable(renamed, "schema_taguniquerename", "unique-table")
            // This fails if the unique index name isn't quoted.
            try editor.alterUniqueTogether(renamed.table("unique-table"), [], [["title", "slug2"]])
        }
        XCTAssertEqual([SchemaEditor.createIndexName("unique-table", ["title", "slug2"], suffix: "_uniq")],
                       try indexNames("unique-table"))
    }

    // Django: SchemaTests.test_remove_constraints_capital_letters
    func test_alterField_dropsIndexesWhoseNamesHaveCapitalLetters() throws {
        let camel = Field.bigInteger().null().column("CamelCase")
        let withCamel = author.field("CamelCase", camel)
        try create(author)
        try edit { editor in
            try editor.addField(author, "CamelCase", camel, in: state(withCamel))
            try editor.execute("CREATE INDEX \"CamelCaseIndex\" ON \"schema_author\" (\"CamelCase\")")
            XCTAssertTrue(try editor.constraintNames(withCamel).contains("CamelCaseIndex"))
            // The table is remade from the model, which does not know the index.
            try editor.alterField(withCamel, "CamelCase", from: camel.indexed(), to: camel, in: state(withCamel))
            XCTAssertFalse(try editor.constraintNames(withCamel).contains("CamelCaseIndex"))
        }
    }
}
