import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorAlterFieldTests: SchemaTestCase {
    private func insertAuthors() throws {
        try db.run("INSERT INTO schema_author (name, height) VALUES ('Andrew', 30), ('Andrea', NULL)")
    }

    /// The model after a field was replaced, the way the state does it: a renamed field moves to the end.
    private func altered(_ model: Model, _ name: String, to new: Field, as newName: String?) -> Model {
        model.with { model in
            if let newName, newName != name {
                model.fields[name] = nil
                model.fields[newName] = new
            } else {
                model.fields[name] = new
            }
        }
    }

    /// Alters a field the way `AlterField` and `RenameField` do, and returns the statements that ran.
    @discardableResult
    private func alter(_ model: Model, _ name: String, to new: Field, as newName: String? = nil,
                       _ others: Model...) throws -> [String] {
        let old = try XCTUnwrap(model.effectiveFields[name])
        let before = ProjectState(models: [model] + others)
        let after = ProjectState(models: [altered(model, name, to: new, as: newName)] + others)
        return try statements {
            try edit { try $0.alterField(model, name, from: old, to: new, newName: newName, in: after, before: before) }
        }
    }

    private func values(_ table: String, _ column: String) throws -> [String] {
        try db.prepare("SELECT \(quoteName(column)) FROM \(quoteName(table)) ORDER BY rowid").map { quoteValue($0[0]) ?? "?" }
    }

    // MARK: - Type and nullability

    // Django: SchemaTests.test_alter
    func test_alterField_changesTypeAndNullabilityByRemakingTheTable() throws {
        try create(author)
        try insertAuthors()
        let executed = try alter(author, "name", to: .text().null())
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO ", "DROP TABLE \"", "ALTER TABLE "], executed.map { String($0.prefix(12)) })
        XCTAssertEqual("INSERT INTO \"new__schema_author\" (\"id\", \"height\", \"weight\", \"name\") " +
            "SELECT \"id\", \"height\", \"weight\", \"name\" FROM \"schema_author\"", executed[1])
        XCTAssertEqual(Column(name: "name", type: "text", notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0),
                       try column("schema_author", "name"))
        XCTAssertEqual(["'Andrew'", "'Andrea'"], try values("schema_author", "name"))
        // An altered field moves to the end, as it does in the dictionary Django rebuilds the table from.
        XCTAssertEqual(["id", "height", "weight", "name"], try columnNames("schema_author"))
        // Change nullability again.
        try alter(altered(author, "name", to: .text().null(), as: nil), "name", to: .text())
        XCTAssertTrue(try column("schema_author", "name").notNull)
    }

    // Django: SchemaTests.test_alter_text_field
    func test_alterField_doesNothingForAChangeTheDatabaseCannotSee() throws {
        let note = model("Note").field("id", .auto()).field("info", .text())
        try create(note, author, book)
        XCTAssertEqual([], try alter(note, "info", to: .text().blank()))
        XCTAssertEqual([], try alter(note, "info", to: .text().column("info")))
        // Django: SchemaTests.test_alter_field_fk_attributes_noop
        XCTAssertEqual([], try alter(book, "author", to: .foreignKey("schema.author", "id").onDelete(.cascade).blank(),
                                     author))
        // Django: SchemaTests.test_db_default_equivalent_sql_noop
        let stamped = model("Stamped").field("id", .auto()).field("n", .integer().dbDefault(7))
        try create(stamped)
        XCTAssertEqual([], try alter(stamped, "n", to: .integer().dbDefault(Int64(7))))
        XCTAssertEqual(4, try alter(stamped, "n", to: .integer().dbDefault(8)).count)
    }

    // Django: SchemaTests.test_alter_text_field_to_not_null_with_default_value
    func test_alterField_replacesNullsWithTheDefaultWhenAColumnBecomesNotNull() throws {
        let note = model("Note").field("id", .auto()).field("address", .text().blank().null())
        try create(note)
        try db.run("INSERT INTO schema_note (address) VALUES (NULL), ('here')")
        let executed = try alter(note, "address", to: .text().blank().default(""))
        XCTAssertEqual("INSERT INTO \"new__schema_note\" (\"id\", \"address\") SELECT \"id\", coalesce(\"address\", '') " +
            "FROM \"schema_note\"", executed[1])
        XCTAssertEqual(["''", "'here'"], try values("schema_note", "address"))
        XCTAssertEqual(Column(name: "address", type: "text", notNull: true, defaultValue: nil, primaryKey: 0, hidden: 0),
                       try column("schema_note", "address"))
    }

    // Django: SchemaTests.test_alter_null_to_not_null, test_alter_null_to_not_null_keeping_default and
    // test_alter_field_default_dropped
    func test_alterField_backfillsNullsOfANumericColumn() throws {
        try create(author)
        try insertAuthors()
        try alter(author, "height", to: .positiveInteger().default(42))
        XCTAssertEqual(["30", "42"], try values("schema_author", "height"))
        XCTAssertEqual(Column(name: "height", type: "integer unsigned", notNull: true, defaultValue: nil, primaryKey: 0,
                              hidden: 0), try column("schema_author", "height"))
    }

    func test_alterField_backfillsNullsWithTheDatabaseDefault() throws {
        try create(author)
        try insertAuthors()
        let executed = try alter(author, "weight", to: .integer().dbDefault(70))
        XCTAssertTrue(executed[1].contains("coalesce(\"weight\", 70)"))
        XCTAssertEqual(["70", "70"], try values("schema_author", "weight"))
        XCTAssertEqual("70", try column("schema_author", "weight").defaultValue)
        let expression = SQLite.Expression<Void>("1 + ?", [1])
        let again = try alter(author, "height", to: .positiveInteger().dbDefault(expression: expression))
        XCTAssertTrue(again[1].contains("coalesce(\"height\", (1 + 1))"))
        XCTAssertEqual(["30", "2"], try values("schema_author", "height"))
    }

    // Django: SchemaTests.test_alter_charfield_to_null and test_alter_textfield_to_null
    func test_alterField_makesAColumnNullable() throws {
        try create(author)
        try alter(author, "name", to: .char(255).null())
        XCTAssertFalse(try column("schema_author", "name").notNull)
    }

    // Django: SchemaTests.test_alter_textual_field_keep_null_status and test_alter_numeric_field_keep_null_status
    func test_alterField_keepsTheNullStatusWhenTheTypeChanges() throws {
        let note = model("Note").field("id", .auto()).field("info", .text()).field("count", .integer())
        try create(note)
        try alter(note, "info", to: .char(50))
        try alter(altered(note, "info", to: .char(50), as: nil), "count", to: .bigInteger())
        XCTAssertEqual(["bigint", "integer", "varchar(50)"],
                       try columns("schema_note").filter(\.notNull).map(\.type).sorted())
        XCTAssertThrowsError(try db.run("INSERT INTO schema_note (info, count) VALUES (NULL, 1)"))
    }

    // MARK: - Primary keys

    // Django: SchemaTests.test_alter_auto_field_to_integer_field and test_alter_implicit_id_to_explicit
    func test_alterField_changesAnAutomaticKey() throws {
        try create(author)
        try insertAuthors()
        try alter(author, "id", to: .integer().primaryKey())
        XCTAssertTrue(try sql(of: "schema_author").hasSuffix("\"id\" integer PRIMARY KEY NOT NULL)"))
        XCTAssertEqual(["1", "2"], try values("schema_author", "id"))
        let implicit = model("Implicit").field("name", .text())
        try create(implicit)
        XCTAssertEqual(4, try alter(implicit, "id", to: .auto()).count)
        XCTAssertEqual("CREATE TABLE \"schema_implicit\" (\"name\" text NOT NULL, " +
            "\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL)", try sql(of: "schema_implicit"))
    }

    // Django: SchemaTests.test_alter_auto_field_to_char_field
    func test_alterField_remakesTheTablesThatReferToAKeyWhoseTypeChanges() throws {
        let review = model("Review").field("id", .auto()).field("book", .foreignKey("Book"))
        let chained = model("Chained").field("book", .oneToOne("Book").primaryKey())
        let follower = model("Follower").field("id", .auto()).field("chained", .foreignKey("Chained"))
        let keyedBook = book.with { $0.fields["id"] = .auto() }
        try create(author, keyedBook, review, chained, follower)
        try insertAuthors()
        try db.run("INSERT INTO schema_book (author, title, pub_date) VALUES (1, 't', 'd')")
        let executed = try alter(author, "id", to: .char(50).primaryKey(), keyedBook, review, chained, follower)
        XCTAssertEqual(["schema_author", "schema_book"],
                       executed.filter { $0.hasPrefix("DROP TABLE") }.map { String($0.dropFirst(12).dropLast()) })
        XCTAssertEqual("varchar(50)", try column("schema_author", "id").type)
        XCTAssertEqual("varchar(50)", try column("schema_book", "author").type)
        XCTAssertEqual(["'1'"], try values("schema_book", "author"))
        XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"], try indexes("schema_book").keys.sorted())
        // A key to a key follows: the type of Book.id changes next.
        let retyped = try alter(keyedBook, "id", to: .char(20).primaryKey(), author, review, chained, follower)
        XCTAssertEqual(["schema_book", "schema_review", "schema_chained", "schema_follower"],
                       retyped.filter { $0.hasPrefix("DROP TABLE") }.map { String($0.dropFirst(12).dropLast()) })
        XCTAssertEqual("varchar(20)", try column("schema_follower", "chained").type)
    }

    func test_alterField_remakesTheTablesThatReferToAColumnThroughAConstraint() throws {
        let tool = model("Tool").field("name", .char(10)).field("tab", .char(10)).primaryKey("name", "tab")
        let gallery = model("Gallery").field("id", .auto()).field("tool", .char(10)).field("tab", .char(10))
            .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"])
        try create(tool, gallery)
        let executed = try alter(tool, "name", to: .char(20), gallery)
        XCTAssertEqual(["schema_tool", "schema_gallery"],
                       executed.filter { $0.hasPrefix("DROP TABLE") }.map { String($0.dropFirst(12).dropLast()) })
        XCTAssertEqual(["tab -> schema_tool.tab", "tool -> schema_tool.name"], try foreignKeys("schema_gallery"))
    }

    // Django: SchemaTests.test_alter_not_unique_field_to_primary_key
    func test_alterField_movesThePrimaryKeyToAnotherColumn() throws {
        try create(author)
        try insertAuthors()
        try db.run("UPDATE schema_author SET weight = id * 10")
        let state = state(author)
        try edit { editor in
            try editor.removeField(author, "id", in: state)
        }
        let keyless = author.with { $0.fields["id"] = nil }
        try alter(keyless, "weight", to: .integer().primaryKey())
        XCTAssertEqual(["weight"], try columns("schema_author").filter { $0.primaryKey > 0 }.map(\.name))
        XCTAssertEqual(["10", "20"], try values("schema_author", "weight"))
    }

    // Django: SchemaTests.test_alter_int_pk_to_autofield_pk, test_alter_int_pk_to_bigautofield_pk,
    // test_alter_smallint_pk_to_smallautofield_pk, test_alter_autofield_pk_to_bigautofield_pk and
    // test_alter_autofield_pk_to_smallautofield_pk
    func test_alterField_turnsAnIntegerKeyIntoAnAutomaticOne() throws {
        let integerKey = model("IntegerPK").field("i", .integer().primaryKey()).field("j", .integer().unique())
        try create(integerKey)
        try db.run("INSERT INTO schema_integerpk VALUES (5, 1)")
        for (index, field) in [Field.auto(), .bigAuto(), .smallAuto()].enumerated() {
            let current = index == 0 ? integerKey : integerKey.with { $0.fields["i"] = [Field.auto(), .bigAuto()][index - 1] }
            XCTAssertEqual(4, try alter(current, "i", to: field).count)
            XCTAssertTrue(try sql(of: "schema_integerpk").contains("\"i\" integer PRIMARY KEY AUTOINCREMENT NOT NULL"))
        }
        try db.run("INSERT INTO schema_integerpk (j) VALUES (2)")
        XCTAssertEqual(["5", "6"], try values("schema_integerpk", "i"))
    }

    // Django: SchemaTests.test_alter_int_pk_to_int_unique
    func test_alterField_givesTheTableAnAutomaticKeyWhenItsKeyBecomesAColumn() throws {
        let integerKey = model("IntegerPK").field("i", .integer().primaryKey()).field("j", .integer().unique())
            .table("INTEGERPK")
        try create(integerKey)
        try alter(integerKey, "i", to: .integer().unique())
        // The primary key constraint is gone. SQLite gets `id`, as Django's test expects.
        XCTAssertEqual(["id"], try columns("INTEGERPK").filter { $0.primaryKey > 0 }.map(\.name))
        // The model requires a new primary key.
        let transitional = integerKey.with { $0.fields["i"] = .integer().unique() }
        try alter(transitional, "j", to: .integer().primaryKey())
        XCTAssertEqual(["j"], try columns("INTEGERPK").filter { $0.primaryKey > 0 }.map(\.name))
        XCTAssertEqual(["i", "j"], try columnNames("INTEGERPK"))
        // Ensure the unique constraint works.
        try db.run("INSERT INTO INTEGERPK (i, j) VALUES (1, 1)")
        XCTAssertThrowsError(try db.run("INSERT INTO INTEGERPK (i, j) VALUES (1, 2)"))
    }

    // Django: SchemaTests.test_alter_pk_with_self_referential_field
    func test_alterField_renamesAKeyThatTheTableRefersToItself() throws {
        try create(node)
        XCTAssertEqual(["ALTER TABLE \"schema_node\" RENAME COLUMN \"node_id\" TO \"id\""],
                       try alter(node, "node_id", to: .auto(), as: "id"))
        XCTAssertEqual(["parent -> schema_node.id"], try foreignKeys("schema_node"))
    }

    func test_alterField_remakesATableWithAKeyToItself() throws {
        try create(node)
        try db.run("INSERT INTO schema_node (node_id, parent) VALUES (1, NULL), (2, 1)")
        let executed = try alter(node, "node_id", to: .bigAuto().comment("the key"))
        XCTAssertTrue(executed[0].contains("\"parent\" bigint REFERENCES \"schema_node\" (\"node_id\")"),
                      "the new table refers to the table's final name, not to new__schema_node")
        XCTAssertEqual(["parent -> schema_node.node_id"], try foreignKeys("schema_node"))
        XCTAssertEqual([["NULL", "1"], ["1", "2"]], try rows("schema_node"))
    }

    // MARK: - Relations

    // Django: SchemaTests.test_alter_fk
    func test_alterField_repointsAForeignKey() throws {
        try create(author, book, tag)
        try alter(book, "author", to: .foreignKey("Tag").onDelete(.cascade), author, tag)
        XCTAssertEqual(["author -> schema_tag.id"], try foreignKeys("schema_book"))
        XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"], try indexes("schema_book").keys.sorted())
    }

    // Django: SchemaTests.test_alter_to_fk
    func test_alterField_turnsAnIntegerIntoAForeignKey() throws {
        let localBook = model("LocalBook").field("id", .auto()).field("author", .integer()).field("title", .char(100))
        try create(author, localBook)
        XCTAssertEqual([], try foreignKeys("schema_localbook"))
        try alter(localBook, "author", to: .foreignKey("Author").onDelete(.cascade), author)
        XCTAssertEqual(["author -> schema_author.id"], try foreignKeys("schema_localbook"))
    }

    // Django: SchemaTests.test_alter_o2o_to_fk, test_alter_fk_to_o2o, test_alter_field_fk_to_o2o,
    // test_alter_field_o2o_to_fk, test_alter_field_fk_keeps_index, test_alter_field_o2o_keeps_unique,
    // test_fk_alter_on_delete and test_fk_alter_on_delete_db_level
    func test_alterField_swapsTheIndexOfAForeignKeyForTheUniquenessOfAOneToOne() throws {
        try create(author, book)
        let oneToOne = Field.oneToOne("Author").onDelete(.cascade)
        try alter(book, "author", to: oneToOne, author)
        XCTAssertTrue(try sql(of: "schema_book").contains("\"author\" integer NOT NULL UNIQUE REFERENCES"))
        XCTAssertEqual(["schema_book_title_2dfb2dff"], Array(try indexes("schema_book").keys))
        let unique = book.with { $0.fields["author"] = oneToOne }
        // The uniqueness stays when only the action changes.
        try alter(unique, "author", to: oneToOne.onDelete(.restrict), author)
        XCTAssertTrue(try sql(of: "schema_book").contains("UNIQUE REFERENCES \"schema_author\" (\"id\") ON DELETE RESTRICT"))
        // The unique constraint is replaced with an index for the foreign key.
        try alter(unique.with { $0.fields["author"] = oneToOne.onDelete(.restrict) }, "author",
                  to: .foreignKey("Author").onDelete(.cascade), author)
        XCTAssertFalse(try sql(of: "schema_book").contains("UNIQUE"))
        XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"], try indexes("schema_book").keys.sorted())
    }

    func test_alterField_comparesRelationsByTheTableTheyPointAt() throws {
        let person = model("Person").field("id", .auto()).table("schema_author")
        try create(author, book)
        // The model was renamed but its table was not: nothing to do.
        let renamedTarget = Field.foreignKey("Person").onDelete(.cascade)
        let after = ProjectState(models: [person, book.with { $0.fields["author"] = renamedTarget }])
        XCTAssertEqual([], try statements {
            try edit { editor in
                try editor.alterField(book, "author", from: try XCTUnwrap(book.fields["author"]), to: renamedTarget,
                                      in: after, before: state(author, book))
            }
        })
        // The table of the target changed with its name: the reference is written again.
        let moved = ProjectState(models: [person.table("schema_person"), book.with { $0.fields["author"] = renamedTarget }])
        try edit { try $0.alterDbTable(author, "schema_author", "schema_person") }
        let executed = try statements {
            try edit { editor in
                try editor.alterField(book, "author", from: try XCTUnwrap(book.fields["author"]), to: renamedTarget,
                                      in: moved, before: state(author, book))
            }
        }
        XCTAssertTrue(executed[0].contains("REFERENCES \"schema_person\" (\"id\")"))
        // A relation that cannot be resolved is compared by the name of its target.
        let alone = state(book)
        let editor = SchemaEditor(connection: db)
        let ghost = Field.foreignKey("Ghost")
        XCTAssertFalse(editor.fieldShouldBeAltered(book, from: ("f", ghost, alone), to: ("f", .foreignKey("schema.ghost"), alone)))
        XCTAssertTrue(editor.fieldShouldBeAltered(book, from: ("f", ghost, alone), to: ("f", .foreignKey("Phantom"), alone)))
        assertThrows("Related model 'Author' cannot be resolved", try alter(book, "author", to: .foreignKey("Phantom")))
    }

    // Django: SchemaTests.test_no_db_constraint_added_during_primary_key_change
    func test_alterField_addsNoConstraintToAnUnconstrainedRelationWhenItsTargetChanges() throws {
        let plain = model("Author").field("id", .auto())
        let bookWeak = model("BookWeak").field("id", .auto())
            .field("author", .foreignKey("Author").unconstrained().onDelete(.cascade))
        try create(plain, bookWeak)
        XCTAssertEqual([], try foreignKeys("schema_bookweak"))
        // The declared type of both automatic keys is the same, so the other table is left alone.
        let executed = try alter(plain, "id", to: .bigAuto(), bookWeak)
        XCTAssertFalse(executed.contains { $0.contains("schema_bookweak") })
        // A new type remakes the table that refers to the key, still without a constraint.
        try alter(plain.with { $0.fields["id"] = .bigAuto() }, "id", to: .char(20).primaryKey(), bookWeak)
        XCTAssertEqual("varchar(20)", try column("schema_bookweak", "author").type)
        XCTAssertEqual([], try foreignKeys("schema_bookweak"))
    }

    // Django: SchemaTests.test_char_field_with_db_index_to_fk and test_text_field_with_db_index_to_fk
    func test_alterField_turnsAnIndexedColumnIntoAForeignKey() throws {
        let indexed = model("AuthorCharFieldWithIndex").field("id", .auto()).field("char_field", .char(31).indexed())
            .field("text_field", .text().indexed())
        try create(author, indexed)
        try alter(indexed, "char_field", to: .foreignKey("Author").onDelete(.cascade).blank(), author)
        let step = altered(indexed, "char_field", to: .foreignKey("Author").onDelete(.cascade).blank(), as: nil)
        try alter(step, "text_field", to: .foreignKey("Author").onDelete(.cascade).blank(), author)
        XCTAssertEqual(["char_field -> schema_author.id", "text_field -> schema_author.id"],
                       try foreignKeys("schema_authorcharfieldwithindex"))
        XCTAssertEqual(2, try indexNames("schema_authorcharfieldwithindex").count)
    }

    // Django: SchemaTests.test_char_field_pk_to_auto_field
    func test_alterField_turnsATextKeyIntoAnAutomaticOne() throws {
        let foo = model("Foo").field("id", .char(255).primaryKey())
        try create(foo)
        try alter(foo, "id", to: .auto())
        XCTAssertEqual("CREATE TABLE \"schema_foo\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL)",
                       try sql(of: "schema_foo"))
    }

    // MARK: - Renames

    // Django: SchemaTests.test_rename and test_rename_keep_null_status
    func test_alterField_renamesAColumnWithAlterTable() throws {
        try create(author)
        try insertAuthors()
        XCTAssertEqual(["ALTER TABLE \"schema_author\" RENAME COLUMN \"name\" TO \"display_name\""],
                       try alter(author, "name", to: .char(255), as: "display_name"))
        XCTAssertEqual(["id", "display_name", "height", "weight"], try columnNames("schema_author"))
        XCTAssertTrue(try column("schema_author", "display_name").notNull)
        XCTAssertEqual(["ALTER TABLE \"schema_author\" RENAME COLUMN \"height\" TO \"tall\""],
                       try alter(author, "height", to: .positiveInteger().null().column("tall")))
        XCTAssertTrue(try sql(of: "schema_author").contains("CHECK (\"tall\" >= 0)"))
    }

    // Django: SchemaTests.test_unique
    func test_alterField_keepsTheUniquenessOfARenamedColumn() throws {
        try create(tag)
        XCTAssertEqual(1, try alter(tag, "slug", to: .slug().unique(), as: "slug2").count)
        try db.run("INSERT INTO schema_tag (title, slug2) VALUES ('a', 'x')")
        XCTAssertThrowsError(try db.run("INSERT INTO schema_tag (title, slug2) VALUES ('b', 'x')"))
    }

    // Django: SchemaTests.test_rename_keep_db_default
    func test_alterField_keepsTheDatabaseDefaultOfARenamedColumn() throws {
        let stamped = model("Stamped").field("id", .auto()).field("birth_year", .integer().dbDefault(1985))
        try create(stamped)
        XCTAssertEqual(1, try alter(stamped, "birth_year", to: .integer().dbDefault(1985), as: "renamed_year").count)
        XCTAssertEqual("1985", try column("schema_stamped", "renamed_year").defaultValue)
    }

    // Django: SchemaTests.test_rename_referenced_field
    func test_alterField_renamesAColumnThatAnotherTableRefersTo() throws {
        let uniqueAuthor = model("Author").field("id", .auto()).field("name", .char(255).unique())
        let book = model("Book").field("id", .auto()).field("author", .foreignKey("Author", "name").onDelete(.cascade))
        try create(uniqueAuthor, book)
        XCTAssertEqual(1, try alter(uniqueAuthor, "name", to: .char(255).unique(), as: "renamed", book).count)
        // Ensure the foreign key reference was updated.
        XCTAssertEqual(["author -> schema_author.renamed"], try foreignKeys("schema_book"))
    }

    // Django: SchemaTests.test_referenced_field_without_constraint_rename_inside_atomic_block
    func test_alterField_renamesAColumnReferredToWithoutAConstraint() throws {
        let foo = model("Foo").field("id", .auto()).field("field", .char(255).unique())
        let bar = model("Bar").field("id", .auto()).field("foo", .foreignKey("Foo", "field").unconstrained())
        try create(foo, bar)
        XCTAssertNoThrow(try alter(foo, "field", to: .char(255).unique(), as: "renamed", bar))
        // Django: SchemaTests.test_referenced_table_without_constraint_rename_inside_atomic_block
        XCTAssertNoThrow(try edit { try $0.alterDbTable(foo, "schema_foo", "renamed_table") })
    }

    // Django: SchemaTests.test_rename_column_renames_deferred_sql_references, which Django skips on SQLite
    func test_alterField_renamesTheColumnInPendingStatements() throws {
        let lower = Index("book_lower_idx", expressions: SQLite.Expression<String>("title").lowercaseString)
        let indexed = book.index(lower).index(Index("book_title_idx", on: "-title"))
        let state = state(author, indexed)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(indexed, in: state)
            try editor.alterField(indexed, "title", from: .char(100).indexed(), to: .char(100).indexed(),
                                  newName: "renamed", in: state)
            XCTAssertFalse(editor.deferredSQL.contains { $0.referencesColumn("schema_book", "title") })
        }
        XCTAssertEqual([
            "book_lower_idx": "CREATE INDEX \"book_lower_idx\" ON \"schema_book\" (lower(\"renamed\"))",
            "book_title_idx": "CREATE INDEX \"book_title_idx\" ON \"schema_book\" (\"renamed\" DESC)",
            "schema_book_author_45583b1f": "CREATE INDEX \"schema_book_author_45583b1f\" ON \"schema_book\" (\"author\")",
            SchemaEditor.createIndexName("schema_book", ["renamed"]):
                "CREATE INDEX \"\(SchemaEditor.createIndexName("schema_book", ["renamed"]))\" ON \"schema_book\" (\"renamed\")"
        ], try indexes("schema_book"))
    }

    func test_alterField_remakesWhenARenameComesWithAnotherChange() throws {
        let together = book.uniqueTogether("author", "title").index(Index("book_author_idx", on: "-author"))
            .foreignKey("book_self_fk", ["author"], references: "self", ["id"])
            .constraint(.unique("book_author_uniq", ["author", "pub_date"]))
        try create(author, together)
        try db.run("INSERT INTO schema_author (id, name) VALUES (1, 'a')")
        try db.run("INSERT INTO schema_book (id, author, title, pub_date) VALUES (1, 1, 't', 'd')")
        // A foreign key cannot be renamed in place: the table is remade and its options follow the rename.
        let executed = try alter(together, "author", to: .foreignKey("Author").onDelete(.cascade), as: "writer", author)
        XCTAssertTrue(executed[1].hasSuffix("SELECT \"id\", \"title\", \"pub_date\", \"author\" FROM \"schema_book\""))
        let definition = try sql(of: "schema_book")
        XCTAssertTrue(definition.contains("CONSTRAINT \"book_self_fk\" FOREIGN KEY (\"writer\") REFERENCES \"schema_book\" (\"id\")"))
        XCTAssertTrue(definition.contains("CONSTRAINT \"book_author_uniq\" UNIQUE (\"writer\", \"pub_date\")"))
        XCTAssertEqual([
            "book_author_idx", SchemaEditor.createIndexName("schema_book", ["title"]),
            SchemaEditor.createIndexName("schema_book", ["writer"]),
            SchemaEditor.createIndexName("schema_book", ["writer", "title"], suffix: "_uniq")
        ].sorted(), try indexes("schema_book").keys.sorted())
        XCTAssertEqual("CREATE INDEX \"book_author_idx\" ON \"schema_book\" (\"writer\" DESC)",
                       try indexes("schema_book")["book_author_idx"])
        XCTAssertEqual([["1", "'t'", "'d'", "1"]], try rows("schema_book"))
    }
}
