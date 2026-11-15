import XCTest
import SQLite
@testable import ZTronMigrations

// The tests of this directory port Django's `tests/schema/tests.py` (class SchemaTests, 226 tests),
// `tests/backends/test_ddl_references.py` and `tests/backends/sqlite/tests.py` (class SchemaTests) as
// far as they apply to SQLite and to what this package ports. Each ported test names its Django
// counterpart in a comment. The others are not applicable, for one of these reasons:
//
// ORM (many-to-many tables, model inheritance, proxies, lookups and transforms inside expressions,
// Python-side defaults and choices): test_fk_to_proxy, test_m2m_db_constraint*, test_m2m*,
// test_m2m_create*, test_m2m_through*, test_m2m_repoint*, test_m2m_rename*, test_unique_and_reverse_m2m,
// test_add_field_default_transform, test_add_generated_field_with_kt_model, test_add_generated_field_contains,
// test_alter_field_choices_noop, test_add_textfield_unhashable_default, test_fk_alter_on_delete_python_level_noop,
// test_func_index_lookups, test_func_unique_constraint_lookups, test_func_index_json_key_transform*,
// test_func_index_f_decimalfield, test_func_index_multiple_wrapper_references,
// test_func_index_invalid_topmost_expressions, test_func_index_nonexistent_field,
// test_func_unique_constraint_nonexistent_field, test_check_constraint_timedelta_param,
// test_check_constraint_exact_jsonfield, test_composed_func_transform_index_with_fk, test_add_foreign_object,
// test_db_default_output_field_resolving, test_db_comments_from_abstract_model.
//
// BACKEND (features SQLite lacks, behaviour of other databases, or tests Django skips on SQLite):
// test_alter_array_field*, test_db_collation_arrayfield, test_add_binaryfield_mediumblob,
// test_alter_fk_checks_deferred_constraints, test_alter_null_with_default_value_deferred_constraints,
// test_alter_char_field_decrease_length, test_alter_field_with_custom_db_type, test_alter_text_field_to_*_field,
// test_unique_with_deterministic_collation_charfield, test_relation_to_deterministic_collation_charfield,
// test_alter_serial_auto_field_to_bigautofield, test_rename_field_with_check_to_truncated_name,
// test_unique_no_unnecessary_fk_drops, test_remove_ignored_unique_constraint_not_create_fk_index,
// test_func_unique_constraint_covering, test_func_unique_constraint_unsupported,
// test_func_unique_constraint_nondeterministic, test_unique_constraint*nulls_distinct*, test_func_index_cast,
// test_func_index_unsupported, test_func_index_nondeterministic, test_unsupported_transactional_ddl_disallowed,
// test_foreign_key_index_long_names_regression, test_add_foreign_key_long_names,
// test_add_foreign_key_quoted_db_table, test_creation_with_db_table_double_quotes,
// test_namespaced_db_table_foreign_key_reference, test_alter_field_default_doesnt_perform_queries,
// test_add_db_comment*, test_alter_db_comment*, test_alter_field_type_preserve_comment, test_db_comment_table,
// test_ci_cs_db_collation, test_add_datefield_and_datetimefield_use_effective_default (auto_now),
// test_inline_fk and test_add_inline_fk* (they assert the absence of inline keys on other backends; the
// inline key itself is covered below), test_alter_auto_field_quoted_db_column,
// test_alter_primary_key_quoted_db_table (identifiers are always quoted by the library here).
//
// PYTHON: test_add_field_durationfield_with_default (timedelta), test_alter_text_field_to_not_null_with_default_value
// is ported; nothing else falls under this reason.

class SchemaEditorTableTests: SchemaTestCase {
    // Django: SchemaTests.test_creation_deletion
    func test_createModel_createsAndDeleteModelDropsTheTable() throws {
        try create(author)
        XCTAssertEqual(["schema_author"], try tableNames())
        XCTAssertEqual(["id", "name", "height", "weight"], try columnNames("schema_author"))
        try db.run("INSERT INTO schema_author (name) VALUES ('Andrew')")
        try edit { try $0.deleteModel(author) }
        XCTAssertEqual([], try tableNames())
    }

    // Django: backends.sqlite.tests.SchemaTests.test_autoincrement
    func test_createModel_writesDjangosColumnsInTheBuildersClauseOrder() throws {
        XCTAssertEqual([
            "CREATE TABLE \"schema_author\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"name\" varchar(255) NOT NULL, \"height\" integer unsigned CHECK (\"height\" >= 0), " +
                "\"weight\" integer)"
        ], try statements { try create(author) })
        XCTAssertEqual(Column(name: "id", type: "integer", notNull: true, defaultValue: nil, primaryKey: 1, hidden: 0),
                       try column("schema_author", "id"))
        XCTAssertEqual(Column(name: "height", type: "integer unsigned", notNull: false, defaultValue: nil,
                              primaryKey: 0, hidden: 0), try column("schema_author", "height"))
    }

    // Django: SchemaTests.test_fk and test_inline_fk
    func test_createModel_writesTheForeignKeyInline() throws {
        let executed = try statements { try create(author, book) }
        XCTAssertEqual(
            "CREATE TABLE \"schema_book\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"author\" integer NOT NULL REFERENCES \"schema_author\" (\"id\") ON DELETE CASCADE " +
                "DEFERRABLE INITIALLY DEFERRED, \"title\" varchar(100) NOT NULL, \"pub_date\" datetime NOT NULL)",
            executed[1]
        )
        XCTAssertEqual(["author -> schema_author.id"], try foreignKeys("schema_book"))
    }

    // Django: SchemaTests.test_fk_db_constraint
    func test_createModel_writesNoForeignKeyForAnUnconstrainedRelation() throws {
        let tagged = model("Tagged").field("id", .auto()).field("tag", .foreignKey("Tag").unconstrained())
        try create(tag, tagged)
        XCTAssertEqual([], try foreignKeys("schema_tagged"))
        XCTAssertEqual("integer", try column("schema_tagged", "tag").type)
    }

    // Django: SchemaTests.test_create_model_db_on_delete
    func test_createModel_writesTheActionsAndTheDeferralOfAForeignKey() throws {
        let child = model("Child")
            .field("id", .auto())
            .field("parent", .foreignKey("Author").onDelete(.setNull).onUpdate(.cascade).deferrable(nil).null())
            .field("other", .foreignKey("Author", "name").deferrable(.initiallyImmediate).indexed(false))
        let unique = author.with { $0.fields["name"] = .char(255).unique() }
        XCTAssertEqual(
            "CREATE TABLE \"schema_child\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"parent\" integer REFERENCES \"schema_author\" (\"id\") ON UPDATE CASCADE ON DELETE SET NULL, " +
                "\"other\" varchar(255) NOT NULL REFERENCES \"schema_author\" (\"name\") " +
                "DEFERRABLE INITIALLY IMMEDIATE)",
            try statements { try create(unique, child) }[1]
        )
    }

    func test_createModel_defersTheIndexesOfItsFieldsToTheEndOfTheSession() throws {
        let state = state(author, book)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
            XCTAssertEqual([:], try indexes("schema_book"))
            XCTAssertEqual(["schema_book_author_45583b1f", "schema_book_title_2dfb2dff"],
                           editor.deferredSQL.map(\.indexName))
        }
        XCTAssertEqual([
            "schema_book_author_45583b1f": "CREATE INDEX \"schema_book_author_45583b1f\" ON \"schema_book\" (\"author\")",
            "schema_book_title_2dfb2dff": "CREATE INDEX \"schema_book_title_2dfb2dff\" ON \"schema_book\" (\"title\")"
        ], try indexes("schema_book"))
    }

    func test_createModel_givesAModelWithoutAKeyAnAutomaticOne() throws {
        try create(model("Plain").field("name", .text()))
        XCTAssertEqual(
            "CREATE TABLE \"schema_plain\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, \"name\" text NOT NULL)",
            try sql(of: "schema_plain")
        )
    }

    func test_createModel_writesACompositePrimaryKeyAsATableConstraint() throws {
        let gallery = model("Gallery")
            .field("name", Field(String.self))
            .field("tool", Field(String.self))
            .field("position", Field(Int.self))
            .primaryKey("name", "tool")
            .table("GALLERY")
        try create(gallery)
        XCTAssertEqual(
            "CREATE TABLE \"GALLERY\" (\"name\" TEXT NOT NULL, \"tool\" TEXT NOT NULL, \"position\" INTEGER NOT NULL, " +
                "PRIMARY KEY (\"name\", \"tool\"))",
            try sql(of: "GALLERY")
        )
        XCTAssertEqual([1, 2, 0], try columns("GALLERY").map(\.primaryKey))
    }

    func test_createModel_addsTheOrderColumn() throws {
        let answer = model("Answer").field("id", .auto()).field("question", .foreignKey("Author"))
            .orderWithRespectTo("question")
        try create(author, answer)
        XCTAssertEqual(["id", "question", "_order"], try columnNames("schema_answer"))
        XCTAssertEqual(Column(name: "_order", type: "integer", notNull: true, defaultValue: nil, primaryKey: 0, hidden: 0),
                       try column("schema_answer", "_order"))
    }

    func test_createModel_declaresEveryFieldKindWithDjangosType() throws {
        let fields: [(String, Field, String)] = [
            ("a", .bigInteger(), "bigint"), ("b", .smallInteger(), "smallint"), ("c", .boolean(), "bool"),
            ("d", .float(), "real"), ("e", .decimal(), "decimal"), ("f", .char(), "varchar"), ("g", .slug(), "varchar(50)"),
            ("h", .text(), "text"), ("i", .json(), "text"), ("j", .binary(), "blob"), ("k", .uuid(), "char(32)"),
            ("l", .date(), "date"), ("m", .dateTime(), "datetime"), ("n", .time(), "time"), ("o", .duration(), "bigint"),
            ("p", .positiveBigInteger(), "bigint unsigned"), ("q", .positiveSmallInteger(), "smallint unsigned"),
            ("r", Field(Double.self), "real"), ("s", Field(sql: "numeric(10, 2)"), "numeric(10, 2)")
        ]
        var everything = model("Everything").field("id", .bigAuto())
        for (name, field, _) in fields {
            everything = everything.field(name, field)
        }
        try create(everything)
        XCTAssertEqual(["integer"] + fields.map(\.2), try columns("schema_everything").map(\.type))
        let definition = try sql(of: "schema_everything")
        XCTAssertTrue(definition.contains("\"i\" text NOT NULL CHECK (JSON_VALID(\"i\") OR \"i\" IS NULL)"))
        XCTAssertTrue(definition.contains("\"p\" bigint unsigned NOT NULL CHECK (\"p\" >= 0)"))
        XCTAssertEqual(["schema_everything_g_" + namesDigest(["schema_everything", "g"], length: 8)],
                       Array(try indexes("schema_everything").keys))
    }

    func test_createModel_takesTheTypeOfAForeignKeyFromItsTarget() throws {
        let big = model("Big").field("id", .bigAuto())
        let small = model("Small").field("id", .smallAuto())
        let positive = model("Positive").field("code", .positiveInteger().primaryKey())
        let named = model("Named").field("name", .char(40).primaryKey())
        let pointer = model("Pointer").field("id", .auto())
            .field("big", .foreignKey("Big")).field("small", .foreignKey("Small"))
            .field("positive", .foreignKey("Positive")).field("named", .oneToOne("Named"))
            .field("chained", .foreignKey("Chain"))
        let chain = model("Chain").field("pointer", .oneToOne("Named").primaryKey())
        try create(big, small, positive, named, chain, pointer)
        XCTAssertEqual(["integer", "bigint", "smallint", "integer", "varchar(40)", "varchar(40)"],
                       try columns("schema_pointer").map(\.type))
        XCTAssertTrue(try sql(of: "schema_pointer").contains(
            "\"named\" varchar(40) NOT NULL UNIQUE REFERENCES \"schema_named\" (\"name\") DEFERRABLE INITIALLY DEFERRED"
        ))
    }

    func test_createModel_writesGeneratedColumns() throws {
        let name = SQLite.Expression<String>("name")
        let area = model("Area")
            .field("id", .auto())
            .field("name", .text())
            .field("upper", .generated(name.uppercaseString, as: .text(), stored: true))
            .field("length", .generated(name.length, as: .integer()))
        try create(area)
        XCTAssertEqual(
            "CREATE TABLE \"schema_area\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, \"name\" text NOT NULL, " +
                "\"upper\" text GENERATED ALWAYS AS (upper(\"name\")) STORED, " +
                "\"length\" integer GENERATED ALWAYS AS (length(\"name\")) VIRTUAL)",
            try sql(of: "schema_area")
        )
        XCTAssertEqual([0, 0, 3, 2], try columns("schema_area").map(\.hidden))
        try db.run("INSERT INTO schema_area (name) VALUES ('abc')")
        XCTAssertEqual([["1", "'abc'", "'ABC'", "3"]], try rows("schema_area"))
    }

    // Django: SchemaTests.test_db_collation_charfield and test_db_collation_textfield
    func test_createModel_writesDatabaseDefaultsAndCollations() throws {
        let stamped = model("Stamped")
            .field("id", .auto())
            .field("count", .integer().dbDefault(7))
            .field("label", .char(10).dbDefault("it's").collate("nocase"))
            .field("at", .dateTime().dbDefault(expression: SQLite.Expression<Void>(literal: "CURRENT_TIMESTAMP")))
            .field("custom", .text().collate("my collation"))
            .field("exact", .text().collate("Binary"))
        try db.createCollation("my collation") { $0.compare($1) }
        try create(stamped)
        XCTAssertEqual(
            "CREATE TABLE \"schema_stamped\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"count\" integer NOT NULL DEFAULT (7), \"label\" varchar(10) NOT NULL DEFAULT ('it''s') COLLATE NOCASE, " +
                "\"at\" datetime NOT NULL DEFAULT (CURRENT_TIMESTAMP), \"custom\" text NOT NULL COLLATE \"my collation\", " +
                "\"exact\" text NOT NULL COLLATE BINARY)",
            try sql(of: "schema_stamped")
        )
        try db.run("INSERT INTO schema_stamped (custom, exact) VALUES ('x', 'y')")
        XCTAssertEqual("7", try rows("schema_stamped").first?[1])
        XCTAssertEqual("'it''s'", try rows("schema_stamped").first?[2])
    }

    // Django: SchemaTests.test_check_constraints
    func test_createModel_writesNamedCheckConstraints() throws {
        let height = SQLite.Expression<Int>("height")
        let constrained = author.check("height_gte_10", height >= 10).check("height_lt_300", height < 300)
        try create(constrained)
        XCTAssertTrue(try sql(of: "schema_author").hasSuffix(
            "\"weight\" integer, CONSTRAINT \"height_gte_10\" CHECK (\"height\" >= 10), " +
                "CONSTRAINT \"height_lt_300\" CHECK (\"height\" < 300))"
        ))
        XCTAssertThrowsError(try db.run("INSERT INTO schema_author (name, height) VALUES ('x', 5)"))
        XCTAssertNoThrow(try db.run("INSERT INTO schema_author (name, height) VALUES ('x', 50)"))
    }

    // Django: SchemaTests.test_unique_constraint
    func test_createModel_writesAUniqueConstraintInlineOrAsAnIndex() throws {
        let weight = SQLite.Expression<Int?>("weight")
        let name = SQLite.Expression<String>("name")
        let constrained = author
            .unique("author_name_height_uniq", "name", "height")
            .constraint(.unique("author_heavy_uniq", ["name"], where: weight > 100))
            .constraint(.unique("author_lower_uniq", expressions: [name.lowercaseString]))
        let executed = try statements { try create(constrained) }
        XCTAssertTrue(executed[0].hasSuffix(", CONSTRAINT \"author_name_height_uniq\" UNIQUE (\"name\", \"height\"))"))
        XCTAssertEqual([
            "CREATE UNIQUE INDEX \"author_heavy_uniq\" ON \"schema_author\" (\"name\") WHERE (\"weight\" > 100)",
            "CREATE UNIQUE INDEX \"author_lower_uniq\" ON \"schema_author\" (lower(\"name\"))"
        ], Array(executed.dropFirst()))
    }

    func test_createModel_writesACompositeForeignKeyConstraint() throws {
        let tool = model("Tool").field("name", Field(String.self)).field("tab", Field(String.self))
            .primaryKey("name", "tab").table("TOOL")
        let gallery = model("Gallery").field("name", Field(String.self).primaryKey())
            .field("tool", Field(String.self)).field("tab", Field(String.self)).table("GALLERY")
            .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"], onUpdate: .cascade,
                        onDelete: .cascade, deferrable: .initiallyDeferred)
            .foreignKey("gallery_self_fk", ["tool"], references: "self", ["name"])
        try create(tool, gallery)
        XCTAssertEqual(
            "CREATE TABLE \"GALLERY\" (\"name\" TEXT PRIMARY KEY NOT NULL, \"tool\" TEXT NOT NULL, \"tab\" TEXT NOT NULL, " +
                "CONSTRAINT \"gallery_tool_fk\" FOREIGN KEY (\"tool\", \"tab\") REFERENCES \"TOOL\" (\"name\", \"tab\") " +
                "ON UPDATE CASCADE ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED, " +
                "CONSTRAINT \"gallery_self_fk\" FOREIGN KEY (\"tool\") REFERENCES \"GALLERY\" (\"name\"))",
            try sql(of: "GALLERY")
        )
    }

    func test_createModel_refusesAMalformedForeignKeyConstraint() throws {
        let tool = model("Tool").field("name", Field(String.self).primaryKey())
        let uneven = model("Uneven").field("a", .text()).foreignKey("fk", ["a"], references: "Tool", [])
        let missing = model("Missing").field("a", .text()).foreignKey("fk", ["a"], references: "Nowhere", ["name"])
        let unknown = model("Unknown").field("a", .text()).foreignKey("fk", ["b"], references: "Tool", ["name"])
        assertThrows("The foreign key constraint 'fk' of schema.Uneven must name as many referenced fields as " +
            "referencing fields, and at least one.", try create(tool, uneven))
        assertThrows("Related model 'Nowhere' cannot be resolved", try create(tool, missing))
        assertThrows("Unknown has no field named 'b'", try create(tool, unknown))
        XCTAssertEqual([], try tableNames())
    }

    // Django: SchemaTests.test_unique_together
    func test_createModel_defersUniqueTogetherAsAUniqueIndex() throws {
        try create(tag.uniqueTogether("title", "slug"))
        XCTAssertEqual(
            "CREATE UNIQUE INDEX \"schema_tag_title_slug_c2a2fb9f_uniq\" ON \"schema_tag\" (\"title\", \"slug\")",
            try indexes("schema_tag")["schema_tag_title_slug_c2a2fb9f_uniq"]
        )
        try db.run("INSERT INTO schema_tag (title, slug) VALUES ('a', 'b')")
        XCTAssertThrowsError(try db.run("INSERT INTO schema_tag (title, slug) VALUES ('a', 'b')"))
    }

    // Django: SchemaTests.test_indexes, test_order_index and test_func_index
    func test_createModel_createsItsDeclaredIndexes() throws {
        let weight = SQLite.Expression<Int?>("weight")
        let name = SQLite.Expression<String>("name")
        let indexed = author
            .index(Index("author_name_height_idx", on: "name", "-height"))
            .index(Index("author_heavy_idx", on: "name").where(weight > 100))
            .index(Index("author_lower_idx", expressions: name.lowercaseString))
        try create(indexed)
        XCTAssertEqual([
            "author_name_height_idx": "CREATE INDEX \"author_name_height_idx\" ON \"schema_author\" (\"name\", \"height\" DESC)",
            "author_heavy_idx": "CREATE INDEX \"author_heavy_idx\" ON \"schema_author\" (\"name\") WHERE (\"weight\" > 100)",
            "author_lower_idx": "CREATE INDEX \"author_lower_idx\" ON \"schema_author\" (lower(\"name\"))"
        ], try indexes("schema_author"))
    }

    func test_createModel_givesAnUnmanagedOrSwappedModelNoIndexes() throws {
        let routing = MigrationRouting(swappables: ["SLOT": "other.Model"])
        let state = state(author, book)
        try db.schemaEditor(routing: routing) { editor in
            try editor.createModel(book.unmanaged().table("unmanaged_book"), in: state)
            try editor.createModel(book.swappable("SLOT").table("swapped_book"), in: state)
            XCTAssertEqual([], editor.deferredSQL)
        }
        XCTAssertEqual(["swapped_book", "unmanaged_book"], try tableNames())
    }

    func test_createModel_writesTableOptions() throws {
        let keyed = model("Keyed").field("code", Field(String.self).primaryKey()).field("n", Field(Int.self))
        XCTAssertEqual(["CREATE TABLE \"schema_keyed\" (\"code\" TEXT PRIMARY KEY NOT NULL, \"n\" INTEGER NOT NULL) " +
                "WITHOUT ROWID, STRICT"], try statements { try create(keyed.withoutRowid().strict()) })
        XCTAssertThrowsError(try db.run("INSERT INTO schema_keyed VALUES ('a', 'not a number')"))
    }

    func test_createModel_refusesStrictBelowSQLite337() throws {
        let strict = model("Strict").field("code", Field(String.self).primaryKey()).strict()
        let old = SchemaEditor(connection: db, version: SQLiteVersion(major: 3, minor: 36, point: 9))
        assertThrows("STRICT tables need SQLite 3.37 or later (found 3.36.9).",
                     try old.run { try $0.createModel(strict, in: self.state(strict)) })
        let current = SchemaEditor(connection: db, version: SQLiteVersion(major: 3, minor: 37))
        XCTAssertNoThrow(try current.run { try $0.createModel(strict, in: self.state(strict)) })
        XCTAssertTrue(SchemaFeature.strictTables.isSupported(by: SQLiteVersion(major: 3, minor: 37)))
        XCTAssertFalse(SchemaFeature.strictTables.isSupported(by: SQLiteVersion(major: 3, minor: 36, point: 9)))
    }

    func test_createModel_refusesWhatTheBuildersCannotRender() throws {
        let message = "The name or type 'what?' contains '?', which cannot be written into a schema statement."
        assertThrows(message, try create(model("M").table("what?").field("a", .text())))
        assertThrows(message, try create(model("M").field("what?", .text())))
        assertThrows(message, try create(model("M").field("a", Field(sql: "what?"))))
        assertThrows(message, try create(model("M").field("a", .text().collate("what?"))))
        assertThrows(message, try create(model("M").field("a", .text()).check("what?", SQLite.Expression<Bool>("1", []))))
        let broken = SQLite.Expression<Bool>("\"a\" = '?'", [])
        let fragment = "The SQL fragment '\"a\" = \\'?\\'' must contain exactly one '?' per bound value, and only as a " +
            "placeholder."
        assertThrows(fragment, try create(model("M").field("a", .text()).check("c", broken)))
        assertThrows(fragment, try create(model("M").field("a", .text().dbDefault(expression: broken))))
        assertThrows(fragment, try create(model("M").field("a", .text()).field("g", .generated(broken, as: .text()))))
        XCTAssertEqual([], try tableNames())
    }

    func test_createModel_reportsARelationThatCannotBeResolved() throws {
        assertThrows("Related model 'Author' cannot be resolved", try create(book))
        let wrongField = model("Wrong").field("id", .auto()).field("author", .foreignKey("Author", "nickname"))
        assertThrows("Author has no field named 'nickname'", try create(author, wrongField))
    }

    // Django: SchemaTests.test_creation_deletion_reserved_names
    func test_createModel_quotesReservedNames() throws {
        let thing = model("Thing").field("when", .char(1).primaryKey()).table("select")
        try create(thing)
        XCTAssertEqual(["select"], try tableNames())
        XCTAssertEqual(["when"], try columnNames("select"))
        try edit { try $0.deleteModel(thing) }
        XCTAssertEqual([], try tableNames())
    }

    func test_deleteModel_dropsThePendingStatementsOfTheTable() throws {
        let state = state(author, book)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
            XCTAssertEqual(2, editor.deferredSQL.count)
            try editor.deleteModel(book)
            XCTAssertEqual([], editor.deferredSQL)
        }
        XCTAssertEqual(["schema_author"], try tableNames())
    }

    // Django: SchemaTests.test_db_table
    func test_alterDbTable_renamesTheTable() throws {
        try create(author)
        XCTAssertEqual(["ALTER TABLE \"schema_author\" RENAME TO \"schema_otherauthor\""],
                       try statements { try edit { try $0.alterDbTable(author, "schema_author", "schema_otherauthor") } })
        XCTAssertEqual(["schema_otherauthor"], try tableNames())
    }

    func test_alterDbTable_rewritesTheViewsAndTriggersThatReferToTheTable() throws {
        try create(author)
        try db.run("INSERT INTO schema_author (name) VALUES ('Andrew')")
        try db.execute("""
            CREATE VIEW author_names AS SELECT name FROM schema_author;
            CREATE TABLE log (message TEXT);
            CREATE TRIGGER log_weighs AFTER INSERT ON log BEGIN
                UPDATE schema_author SET weight = 80 WHERE name = NEW.message;
            END;
            """)
        // The session switches legacy_alter_table off, so SQLite rewrites the references itself.
        db.legacyAlterTable = true
        try edit { try $0.alterDbTable(author, "schema_author", "schema_person") }
        XCTAssertEqual("Andrew", try db.scalar("SELECT name FROM author_names") as? String)
        try db.run("INSERT INTO log VALUES ('Andrew')")
        XCTAssertEqual(80, try db.scalar("SELECT weight FROM schema_person") as? Int64)
        XCTAssertTrue(db.legacyAlterTable)
    }

    // Django: SchemaTests.test_alter_db_table_case
    func test_alterDbTable_ignoresAChangeOfCaseOnly() throws {
        try create(author)
        XCTAssertEqual([], try statements {
            try edit { editor in
                try editor.alterDbTable(author, "schema_author", "SCHEMA_AUTHOR")
                try editor.alterDbTable(author, "schema_author", "schema_author")
                try editor.alterDbTableComment(author, nil, "a comment")
            }
        })
    }

    // Django: SchemaTests.test_rename_table_renames_deferred_sql_references
    func test_alterDbTable_renamesTheTableInPendingStatements() throws {
        let state = state(author, book)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
            try editor.alterDbTable(book, "schema_book", "schema_renamed_book")
            XCTAssertEqual(2, editor.deferredSQL.count)
            XCTAssertFalse(editor.deferredSQL.contains { $0.referencesTable("schema_book") })
        }
        // The names of the indexes are generated from the table's final name.
        XCTAssertEqual([SchemaEditor.createIndexName("schema_renamed_book", ["author"]),
                        SchemaEditor.createIndexName("schema_renamed_book", ["title"])],
                       try indexes("schema_renamed_book").keys.sorted())
    }
}
