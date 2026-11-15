import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorIndexTests: SchemaTestCase {
    private let authorName = SQLite.Expression<String>("name")
    private let weight = SQLite.Expression<Int?>("weight")
    private let height = SQLite.Expression<Int?>("height")

    private func insert(_ sql: String) -> Bool {
        (try? db.run(sql)) != nil
    }

    // MARK: - Indexes

    // Django: SchemaTests.test_add_remove_index
    func test_addIndex_createsAndRemoveIndexDropsAnIndex() throws {
        try create(author)
        let index = Index("author_title_idx", on: "name")
        XCTAssertEqual(["CREATE INDEX \"author_title_idx\" ON \"schema_author\" (\"name\")"],
                       try statements { try edit { try $0.addIndex(author, index) } })
        XCTAssertEqual(["author_title_idx"], try indexNames("schema_author"))
        XCTAssertEqual(["DROP INDEX \"author_title_idx\""], try statements { try edit { try $0.removeIndex(author, index) } })
        XCTAssertEqual([], try indexNames("schema_author"))
    }

    // Django: SchemaTests.test_order_index
    func test_addIndex_writesTheOrderOfEachColumn() throws {
        try create(author)
        try edit { try $0.addIndex(author, Index("author_name_idx", on: "name", "-weight")) }
        XCTAssertEqual("CREATE INDEX \"author_name_idx\" ON \"schema_author\" (\"name\", \"weight\" DESC)",
                       try indexes("schema_author")["author_name_idx"])
    }

    // Django: SchemaTests.test_func_index, test_func_index_f, test_composite_func_index, test_func_index_calc and
    // test_func_index_collate
    func test_addIndex_indexesExpressions() throws {
        try create(author)
        let lower = Index("func_lower_idx", expressions: authorName.lowercaseString)
        let composite = Index("func_lower_upper_idx", expressions: authorName.lowercaseString, authorName.uppercaseString)
        let calculated = Index("func_calc_idx", expressions: height / (weight + 5)).where(weight > 0)
        let collated = Index("func_collate_idx", expressions: authorName.collate(.nocase))
        try edit { editor in
            for index in [lower, composite, calculated, collated] {
                try editor.addIndex(author, index)
            }
        }
        XCTAssertEqual([
            "func_lower_idx": "CREATE INDEX \"func_lower_idx\" ON \"schema_author\" (lower(\"name\"))",
            "func_lower_upper_idx": "CREATE INDEX \"func_lower_upper_idx\" ON \"schema_author\" " +
                "(lower(\"name\"), upper(\"name\"))",
            "func_calc_idx": "CREATE INDEX \"func_calc_idx\" ON \"schema_author\" ((\"height\" / (\"weight\" + 5))) " +
                "WHERE (\"weight\" > 0)",
            "func_collate_idx": "CREATE INDEX \"func_collate_idx\" ON \"schema_author\" ((\"name\" COLLATE NOCASE))"
        ], try indexes("schema_author"))
        try edit { try $0.removeIndex(author, lower) }
        XCTAssertNil(try indexes("schema_author")["func_lower_idx"])
    }

    // Django: SchemaTests.test_text_field_with_db_index
    func test_createModel_indexesATextColumn() throws {
        let withText = model("AuthorTextFieldWithIndex").field("id", .auto()).field("text_field", .text().indexed())
        try create(withText)
        XCTAssertEqual([SchemaEditor.createIndexName("schema_authortextfieldwithindex", ["text_field"])],
                       try indexNames("schema_authortextfieldwithindex"))
    }

    // Django: SchemaTests.test_remove_db_index_doesnt_remove_custom_indexes
    func test_alterField_keepsADeclaredIndexWhenTheColumnsOwnIndexGoes() throws {
        let indexed = model("AuthorWithIndexedName").field("id", .auto()).field("name", .char(255).indexed())
            .index(Index("author_name_idx", on: "name"))
        try create(indexed)
        XCTAssertEqual(["author_name_idx", "schema_authorwithindexedname_name_f6c14245"],
                       try indexNames("schema_authorwithindexedname"))
        let plain = indexed.with { $0.fields["name"] = .char(255) }
        try edit { editor in
            try editor.alterField(indexed, "name", from: .char(255).indexed(), to: .char(255), in: state(plain))
        }
        XCTAssertEqual(["author_name_idx"], try indexNames("schema_authorwithindexedname"))
    }

    func test_renameIndex_dropsTheIndexAndCreatesItAgain() throws {
        try create(author)
        let old = Index("old_idx", on: "name")
        try edit { try $0.addIndex(author, old) }
        XCTAssertEqual(["DROP INDEX \"old_idx\"", "CREATE INDEX \"new_idx\" ON \"schema_author\" (\"name\")"],
                       try statements { try edit { try $0.renameIndex(author, old, Index("new_idx", on: "name")) } })
    }

    func test_removeIndex_dropsThePendingStatementOfTheIndex() throws {
        let index = Index("author_name_idx", on: "name")
        let indexed = author.index(index)
        XCTAssertThrowsError(try edit { editor in
            try editor.createModel(indexed, in: state(indexed))
            XCTAssertEqual(["author_name_idx"], editor.deferredSQL.map(\.indexName))
            defer { XCTAssertEqual([], editor.deferredSQL) }
            // As in Django, the DROP still runs, and fails for an index that was never created.
            try editor.removeIndex(indexed, index)
        }) { error in
            XCTAssertTrue("\(error)".contains("no such index"), "\(error)")
        }
    }

    func test_addIndex_refusesAFieldTheModelDoesNotHave() throws {
        try create(author)
        assertThrows("Author has no field named 'missing'",
                     try edit { try $0.addIndex(author, Index("i", on: "missing")) })
        assertThrows("The name or type 'what?' contains '?', which cannot be written into a schema statement.",
                     try edit { try $0.addIndex(author, Index("what?", on: "name")) })
        assertThrows("The name or type 'what?' contains '?', which cannot be written into a schema statement.",
                     try edit { try $0.removeIndex(author, Index("what?", on: "name")) })
    }

    // Django: SchemaTests.test_composed_index_with_fk, test_composed_desc_index_with_fk,
    // test_composed_func_index_with_fk and test_composed_desc_func_index_with_fk
    func test_addIndex_composesAnIndexWithAForeignKey() throws {
        try create(author, book)
        let title = SQLite.Expression<String>("title")
        for index in [Index("book_author_title_idx", on: "author", "title"),
                      Index("book_title_author_idx", on: "-title", "author"),
                      Index("book_author_title_idx", expressions: SQLite.Expression<Int>("author"), title.lowercaseString),
                      Index("book_author_title_idx", expressions: SQLite.Expression<Int>("author").desc, title)] {
            try edit { try $0.addIndex(book, index) }
            XCTAssertTrue(try indexNames("schema_book").contains(index.name))
            try edit { try $0.removeIndex(book, index) }
            XCTAssertFalse(try indexNames("schema_book").contains(index.name))
        }
    }

    // MARK: - unique_together

    // Django: SchemaTests.test_unique_together
    func test_alterUniqueTogether_addsAndRemovesTheUniqueIndex() throws {
        try create(tag)
        XCTAssertEqual(
            ["CREATE UNIQUE INDEX \"schema_tag_title_slug_c2a2fb9f_uniq\" ON \"schema_tag\" (\"title\", \"slug\")"],
            try statements { try edit { try $0.alterUniqueTogether(tag, [], [["title", "slug"], ["title", "slug"]]) } }
        )
        XCTAssertTrue(insert("INSERT INTO schema_tag (title, slug) VALUES ('a', 'x')"))
        XCTAssertFalse(insert("INSERT INTO schema_tag (title, slug) VALUES ('a', 'x')"))
        // Alter it back.
        XCTAssertEqual(["DROP INDEX \"schema_tag_title_slug_c2a2fb9f_uniq\""],
                       try statements { try edit { try $0.alterUniqueTogether(tag, [["title", "slug"]], []) } })
        // Nothing changes when both sides are the same.
        XCTAssertEqual([], try statements {
            try edit { try $0.alterUniqueTogether(tag, [["title", "slug"]], [["title", "slug"]]) }
        })
    }

    // Django: SchemaTests.test_unique_together_with_fk and test_unique_together_with_fk_with_existing_index
    func test_alterUniqueTogether_includesAForeignKey() throws {
        let bookWithoutAuthor = book.with { $0.fields["author"] = nil }
        let state = state(author, book)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(bookWithoutAuthor, in: state)
            try editor.addField(bookWithoutAuthor, "author", .foreignKey("Author").onDelete(.cascade), in: state)
        }
        try edit { try $0.alterUniqueTogether(book, [], [["author", "title"]]) }
        XCTAssertTrue(try indexNames("schema_book").contains(
            SchemaEditor.createIndexName("schema_book", ["author", "title"], suffix: "_uniq")
        ))
        try edit { try $0.alterUniqueTogether(book, [["author", "title"]], []) }
        XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"], try indexNames("schema_book"))
    }

    // Django: SchemaTests.test_remove_unique_together_does_not_remove_meta_constraints
    func test_alterUniqueTogether_leavesADeclaredConstraintOnTheSameColumns() throws {
        let together = model("AuthorWithUniqueNameAndBirthday").field("id", .auto()).field("name", .char(255))
            .field("birthday", .date()).uniqueTogether("name", "birthday")
        let constraint = Constraint.unique("author_name_birthday_uniq", "name", "birthday")
        let constrained = together.constraint(constraint)
        let table = "schema_authorwithuniquenameandbirthday"
        let generated = SchemaEditor.createIndexName(table, ["name", "birthday"], suffix: "_uniq")
        try create(together)
        // Add the custom unique constraint.
        try edit { try $0.addConstraint(constrained, constraint, in: state(constrained)) }
        XCTAssertTrue(try sql(of: table).contains("CONSTRAINT \"author_name_birthday_uniq\" UNIQUE (\"name\", \"birthday\")"))
        XCTAssertEqual([generated], try indexNames(table))
        // Remove unique together: the declared constraint stays.
        try edit { try $0.alterUniqueTogether(constrained, [["name", "birthday"]], []) }
        XCTAssertEqual([], try indexNames(table))
        XCTAssertTrue(try sql(of: table).contains("CONSTRAINT \"author_name_birthday_uniq\""))
        // Re-add unique together.
        try edit { try $0.alterUniqueTogether(constrained, [], [["name", "birthday"]]) }
        XCTAssertEqual([generated], try indexNames(table))
        // Drop the unique constraint.
        try edit { try $0.removeConstraint(together, constraint, in: state(together)) }
        XCTAssertFalse(try sql(of: table).contains("author_name_birthday_uniq"))
        XCTAssertEqual([generated], try indexNames(table))
    }

    func test_alterUniqueTogether_cancelsAStatementThatIsStillPending() throws {
        let together = tag.uniqueTogether("title", "slug")
        let executed = try statements {
            try edit { editor in
                try editor.createModel(together, in: state(together))
                XCTAssertEqual(1, editor.deferredSQL.count)
                try editor.alterUniqueTogether(tag, [["title", "slug"]], [])
                XCTAssertEqual([], editor.deferredSQL)
            }
        }
        XCTAssertEqual(1, executed.count, "only the CREATE TABLE ran")
        XCTAssertEqual([], try indexNames("schema_tag"))
    }

    func test_alterUniqueTogether_looksTheIndexUpByItsColumns() throws {
        try create(tag)
        assertThrows("Found wrong number (0) of constraints for schema_tag(title, slug)",
                     try edit { try $0.alterUniqueTogether(tag, [["title", "slug"]], []) })
        // Two indexes cover the columns and neither has the default name.
        try db.execute("""
            CREATE UNIQUE INDEX first_uniq ON schema_tag (title, slug);
            CREATE UNIQUE INDEX second_uniq ON schema_tag (title, slug);
            """)
        assertThrows("Found wrong number (2) of constraints for schema_tag(title, slug)",
                     try edit { try $0.alterUniqueTogether(tag, [["title", "slug"]], []) })
        // The one named like a unique_together is the one to drop.
        try edit { try $0.alterUniqueTogether(tag, [], [["title", "slug"]]) }
        try edit { try $0.alterUniqueTogether(tag, [["title", "slug"]], []) }
        XCTAssertEqual(["first_uniq", "second_uniq"], try indexNames("schema_tag"))
        // A declared index or constraint of that name is never the one.
        let declared = tag.index(Index("first_uniq", on: "title", "slug")).unique("second_uniq", "title", "slug")
        assertThrows("Found wrong number (0) of constraints for schema_tag(title, slug)",
                     try edit { try $0.alterUniqueTogether(declared, [["title", "slug"]], []) })
    }

    // MARK: - index_together

    // Django: SchemaTests.test_index_together
    func test_alterIndexTogether_addsAndRemovesTheIndex() throws {
        try create(tag)
        XCTAssertEqual(["CREATE INDEX \"schema_tag_slug_title_9c7a1732_idx\" ON \"schema_tag\" (\"slug\", \"title\")"],
                       try statements { try edit { try $0.alterIndexTogether(tag, [], [["slug", "title"]]) } })
        // Alter it back.
        XCTAssertEqual(["DROP INDEX \"schema_tag_slug_title_9c7a1732_idx\""],
                       try statements { try edit { try $0.alterIndexTogether(tag, [["slug", "title"]], []) } })
        assertThrows("Found wrong number (0) of constraints for schema_tag(slug, title)",
                     try edit { try $0.alterIndexTogether(tag, [["slug", "title"]], []) })
    }

    func test_constraintNames_findsAnIndexByItsColumns() throws {
        try create(tag)
        try edit { try $0.alterIndexTogether(tag, [], [["slug", "title"]]) }
        try edit { editor in
            XCTAssertEqual(["schema_tag_slug_title_9c7a1732_idx"],
                           try editor.constraintNames(tag, columns: ["slug", "title"], unique: false, index: true))
            XCTAssertEqual([], try editor.constraintNames(tag, columns: ["title", "slug"], index: true))
            XCTAssertEqual(["__primary__"], try editor.constraintNames(tag, primaryKey: true))
        }
        // While SQL is only collected, a renamed table is looked up under the name it still has.
        _ = try collected { editor in
            try editor.alterDbTable(tag, "schema_tag", "schema_label")
            try editor.alterDbTable(tag, "schema_label", "schema_marker")
            XCTAssertEqual(["schema_marker": "schema_tag"], editor.collectedTableRenames)
            XCTAssertEqual(["schema_tag_slug_title_9c7a1732_idx"],
                           try editor.constraintNames(tag.table("schema_marker"), columns: ["slug", "title"], index: true))
        }
    }

    // MARK: - Names

    // Django: SchemaTests.test_namespaced_db_table_create_index_name and BaseDatabaseSchemaEditor._create_index_name
    func test_createIndexName_isDjangosBitForBit() {
        XCTAssertEqual("schema_book_title_2dfb2dff", SchemaEditor.createIndexName("schema_book", ["title"]))
        XCTAssertEqual("schema_tag_title_slug_c2a2fb9f_uniq",
                       SchemaEditor.createIndexName("schema_tag", ["title", "slug"], suffix: "_uniq"))
        XCTAssertEqual("table_author_double_quoted_name_3e5e4921",
                       SchemaEditor.createIndexName("\"table_author_double_quoted\"", ["name"]))
        // A namespace is not part of the name.
        XCTAssertEqual("table_c_05c58cb1", SchemaEditor.createIndexName("\"SCHEMA\".\"table\"", ["c"]))
        XCTAssertEqual(SchemaEditor.createIndexName("table", ["c"]), SchemaEditor.createIndexName("\"SCHEMA\".\"table\"", ["c"]))
        let long = String(repeating: "a", count: 120)
        let columns = [String(repeating: "b", count: 120)]
        XCTAssertEqual(String(repeating: "a", count: 92) + "_" + String(repeating: "b", count: 92) + "_37331082_uniq",
                       SchemaEditor.createIndexName(long, columns, suffix: "_uniq"))
        // A name that would start with an underscore or a digit gets a D in front and loses its last character.
        XCTAssertEqual("D_" + String(repeating: "a", count: 91) + "_" + String(repeating: "b", count: 92) + "_ca599053_uni",
                       SchemaEditor.createIndexName("_" + long, columns, suffix: "_uniq"))
        XCTAssertEqual("D1" + String(repeating: "a", count: 65) + "_" + String(repeating: "b", count: 66) + "_8a1b644a" +
            String(repeating: "x", count: 57), SchemaEditor.createIndexName("1" + long, columns,
                                                                           suffix: String(repeating: "x", count: 80)))
    }

    func test_identifiers_splitAndStripLikeDjango() {
        XCTAssertEqual("", SchemaEditor.splitIdentifier("table").namespace)
        XCTAssertEqual("table", SchemaEditor.splitIdentifier("\"table\"").name)
        XCTAssertEqual("SCHEMA", SchemaEditor.splitIdentifier("\"SCHEMA\".\"table\"").namespace)
        XCTAssertEqual("table", SchemaEditor.splitIdentifier("\"SCHEMA\".\"table\"").name)
        XCTAssertEqual("USER\".\"TABLE", SchemaEditor.stripQuotes("\"USER\".\"TABLE\""))
        XCTAssertEqual("table", SchemaEditor.stripQuotes("table"))
        XCTAssertEqual("\"table", SchemaEditor.stripQuotes("\"table"))
    }
}
