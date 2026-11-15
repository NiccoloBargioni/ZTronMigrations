import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorAddFieldTests: SchemaTestCase {
    private func insertAuthors() throws {
        try db.run("INSERT INTO schema_author (name, height) VALUES ('Andrew', 30), ('Andrea', NULL)")
    }

    /// Adds a field to a model the way `AddField` does, and returns the statements that ran.
    @discardableResult
    private func add(_ name: String, _ field: Field, to model: Model, _ others: Model...) throws -> [String] {
        let after = ProjectState(models: [model.with { $0.fields[name] = field }] + others)
        return try statements { try edit { try $0.addField(model, name, field, in: after) } }
    }

    /// Removes a field from a model the way `RemoveField` does, and returns the statements that ran.
    @discardableResult
    private func remove(_ name: String, from model: Model, _ others: Model...) throws -> [String] {
        let before = ProjectState(models: [model] + others)
        return try statements { try edit { try $0.removeField(model, name, in: before) } }
    }

    private func values(_ table: String, _ column: String) throws -> [String] {
        try db.prepare("SELECT \(quoteName(column)) FROM \(quoteName(table)) ORDER BY rowid").map { quoteValue($0[0]) ?? "?" }
    }

    // MARK: - addField

    // Django: SchemaTests.test_add_field
    func test_addField_addsANullableColumnWithAlterTable() throws {
        try create(author)
        try insertAuthors()
        XCTAssertEqual(["ALTER TABLE \"schema_author\" ADD COLUMN \"age\" integer"],
                       try add("age", .integer().null(), to: author))
        XCTAssertEqual(Column(name: "age", type: "integer", notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0),
                       try column("schema_author", "age"))
        XCTAssertEqual(["NULL", "NULL"], try values("schema_author", "age"))
    }

    // Django: SchemaTests.test_add_field_temp_default and test_add_field_default_dropped
    func test_addField_backfillsANotNullColumnAndDropsTheDefault() throws {
        try create(author)
        try insertAuthors()
        let executed = try add("surname", .char(30).default("Godwin"), to: author)
        XCTAssertEqual(4, executed.count, "a remake: create, copy, drop, rename")
        XCTAssertEqual(
            "INSERT INTO \"new__schema_author\" (\"id\", \"name\", \"height\", \"weight\", \"surname\") " +
                "SELECT \"id\", \"name\", \"height\", \"weight\", 'Godwin' FROM \"schema_author\"",
            executed[1]
        )
        XCTAssertEqual(Column(name: "surname", type: "varchar(30)", notNull: true, defaultValue: nil, primaryKey: 0,
                              hidden: 0), try column("schema_author", "surname"))
        XCTAssertEqual(["'Godwin'", "'Godwin'"], try values("schema_author", "surname"))
        XCTAssertEqual(["'Andrew'", "'Andrea'"], try values("schema_author", "name"))
    }

    // Django: SchemaTests.test_add_field_temp_default_boolean
    func test_addField_backfillsABoolean() throws {
        try create(author)
        try insertAuthors()
        try add("awesome", .boolean().default(false), to: author)
        XCTAssertEqual(["0", "0"], try values("schema_author", "awesome"))
        XCTAssertEqual("bool", try column("schema_author", "awesome").type)
    }

    func test_addField_backfillsWithACallableDefault() throws {
        try create(author)
        try insertAuthors()
        try add("joined", .date().default("Defaults.today") { "2026-11-15" }, to: author)
        XCTAssertEqual(["'2026-11-15'", "'2026-11-15'"], try values("schema_author", "joined"))
    }

    // Django: SchemaTests.test_add_field_use_effective_default and test_add_field_binary
    func test_addField_backfillsABlankColumnWithAnEmptyValue() throws {
        try create(author)
        try insertAuthors()
        try add("surname", .char(15).blank(), to: author)
        try add("bits", .binary().blank(), to: author.field("surname", .char(15).blank()))
        XCTAssertEqual(["''", "''"], try values("schema_author", "surname"))
        XCTAssertEqual(["X''", "X''"], try values("schema_author", "bits"))
        XCTAssertNil(SchemaEditor.effectiveDefault(.char(15)))
        XCTAssertNil(SchemaEditor.effectiveDefault(.integer().blank()))
        XCTAssertNil(SchemaEditor.effectiveDefault(.char(15).blank().null()))
        XCTAssertEqual("X''", quoteValue(SchemaEditor.effectiveDefault(Field(Blob.self).blank())))
    }

    // Django: SchemaTests.test_add_field_default_nullable and test_add_textfield_default_nullable
    func test_addField_backfillsANullableColumnThatHasADefault() throws {
        try create(author)
        try insertAuthors()
        let executed = try add("surname", .char(15).blank().null().default("surname default"), to: author)
        XCTAssertEqual(4, executed.count)
        XCTAssertEqual(["'surname default'", "'surname default'"], try values("schema_author", "surname"))
        XCTAssertEqual(Column(name: "surname", type: "varchar(15)", notNull: false, defaultValue: nil, primaryKey: 0,
                              hidden: 0), try column("schema_author", "surname"))
    }

    // Django: SchemaTests.test_add_field_both_defaults_preserves_db_default
    func test_addField_prefersTheDatabaseDefaultForExistingRows() throws {
        try create(author)
        try insertAuthors()
        try add("birth_year", .integer().default(1985).dbDefault(1988), to: author)
        XCTAssertEqual("1988", try column("schema_author", "birth_year").defaultValue)
        XCTAssertEqual(["1988", "1988"], try values("schema_author", "birth_year"))
    }

    // Django: SchemaTests.test_add_text_field_with_db_default
    func test_addField_addsALiteralDatabaseDefaultWithAlterTable() throws {
        try create(author)
        try insertAuthors()
        XCTAssertEqual(["ALTER TABLE \"schema_author\" ADD COLUMN \"description\" text DEFAULT ('foo')"],
                       try add("description", .text().null().dbDefault("foo"), to: author))
        XCTAssertEqual("'foo'", try column("schema_author", "description").defaultValue)
        XCTAssertEqual(["'foo'", "'foo'"], try values("schema_author", "description"))
    }

    func test_addField_remakesForADatabaseDefaultThatIsNotConstant() throws {
        try create(author)
        try insertAuthors()
        let now = SQLite.Expression<Void>(literal: "CURRENT_DATE")
        let executed = try add("joined", .date().null().dbDefault(expression: now), to: author)
        XCTAssertEqual(4, executed.count)
        XCTAssertEqual("CURRENT_DATE", try column("schema_author", "joined").defaultValue)
        XCTAssertEqual(2, try values("schema_author", "joined").filter { $0 != "NULL" }.count)
    }

    // Django: SchemaTests.test_add_field_o2o_nullable
    func test_addField_remakesForAUniqueColumn() throws {
        let note = model("Note").field("id", .auto()).field("info", .text())
        try create(author, note)
        try insertAuthors()
        let executed = try add("note", .oneToOne("Note").null(), to: author, note)
        XCTAssertEqual(4, executed.count)
        XCTAssertTrue(executed[0].hasSuffix(
            "\"note\" integer UNIQUE REFERENCES \"schema_note\" (\"id\") DEFERRABLE INITIALLY DEFERRED)"
        ))
        XCTAssertFalse(try column("schema_author", "note").notNull)
        XCTAssertEqual(["note -> schema_note.id"], try foreignKeys("schema_author"))
    }

    func test_addField_addsANullableForeignKeyWithAlterTableAndDefersItsIndex() throws {
        try create(author, tag)
        XCTAssertEqual([
            "ALTER TABLE \"schema_author\" ADD COLUMN \"tag\" integer REFERENCES \"schema_tag\" (\"id\") " +
                "ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED",
            "CREATE INDEX \"schema_author_tag_\(namesDigest(["schema_author", "tag"], length: 8))\" " +
                "ON \"schema_author\" (\"tag\")"
        ], try add("tag", .foreignKey("Tag").null().onDelete(.setNull), to: author, tag))
    }

    // Django: SchemaTests.test_add_indexed_charfield
    func test_addField_createsTheIndexOfAnIndexedColumn() throws {
        try create(author)
        try add("nom_de_plume", .char(255).indexed(), to: author)
        XCTAssertEqual(["schema_author_nom_de_plume_7570a851"], Array(try indexes("schema_author").keys))
    }

    // Django: SchemaTests.test_add_unique_charfield
    func test_addField_writesUniqueIntoTheRemadeTable() throws {
        try create(author)
        try add("nom_de_plume", .char(255).unique(), to: author)
        XCTAssertTrue(try sql(of: "schema_author").hasSuffix("\"nom_de_plume\" varchar(255) NOT NULL UNIQUE)"))
        XCTAssertEqual([:], try indexes("schema_author"))
    }

    // Django: SchemaTests.test_add_field_db_collation
    func test_addField_writesTheCollation() throws {
        try create(author)
        XCTAssertEqual(["ALTER TABLE \"schema_author\" ADD COLUMN \"alias\" varchar(255) COLLATE NOCASE"],
                       try add("alias", .char(255).null().collate("nocase"), to: author))
    }

    // Django: SchemaTests.test_add_generated_field and test_add_generated_boolean_field
    func test_addField_addsGeneratedColumns() throws {
        let name = SQLite.Expression<String>("name")
        try create(author)
        try insertAuthors()
        let stored = Field.generated(name.uppercaseString, as: .char(255), stored: true)
        let executed = try add("shout", stored, to: author)
        XCTAssertEqual(4, executed.count, "a generated column is NOT NULL to Django, so the table is remade")
        XCTAssertEqual("INSERT INTO \"new__schema_author\" (\"id\", \"name\", \"height\", \"weight\") " +
            "SELECT \"id\", \"name\", \"height\", \"weight\" FROM \"schema_author\"", executed[1])
        XCTAssertEqual(["'ANDREW'", "'ANDREA'"], try values("schema_author", "shout"))
        let virtual = Field.generated(name.length, as: .integer()).null()
        XCTAssertEqual(["ALTER TABLE \"schema_author\" ADD COLUMN \"size\" integer GENERATED ALWAYS AS " +
                "(length(\"name\")) VIRTUAL"], try add("size", virtual, to: author.field("shout", stored)))
        XCTAssertEqual(["6", "6"], try values("schema_author", "size"))
    }

    // Django: SchemaTests.test_add_auto_field
    func test_addField_replacesTheAutomaticKeyWithANewPrimaryKey() throws {
        let plain = model("AddAutoFieldModel").field("name", .char(255))
        try create(plain)
        try db.run("INSERT INTO schema_addautofieldmodel (name) VALUES ('first'), ('second')")
        XCTAssertEqual(["id", "name"], try columnNames("schema_addautofieldmodel"))
        let executed = try add("key", .auto().column("pk"), to: plain)
        XCTAssertEqual("INSERT INTO \"new__schema_addautofieldmodel\" (\"name\", \"pk\") SELECT \"name\", NULL " +
            "FROM \"schema_addautofieldmodel\"", executed[1])
        XCTAssertEqual(["name", "pk"], try columnNames("schema_addautofieldmodel"))
        XCTAssertEqual(["1", "2"], try values("schema_addautofieldmodel", "pk"))
        try db.run("INSERT INTO schema_addautofieldmodel (name) VALUES ('test')")
        XCTAssertEqual(["1", "2", "3"], try values("schema_addautofieldmodel", "pk"))
    }

    func test_addField_keepsADeclaredKeyAsAColumnWhenANewKeyArrives() throws {
        let keyed = model("Keyed").field("code", .char(10).primaryKey()).field("n", .integer())
        try create(keyed)
        try db.run("INSERT INTO schema_keyed VALUES ('a', 1)")
        try add("id", .auto(), to: keyed)
        XCTAssertEqual("CREATE TABLE \"schema_keyed\" (\"code\" varchar(10) NOT NULL, \"n\" integer NOT NULL, " +
            "\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL)", try sql(of: "schema_keyed"))
        XCTAssertEqual([["'a'", "1", "1"]], try rows("schema_keyed"))
    }

    func test_addField_doesNothingForACompositePrimaryKey() throws {
        try create(author)
        XCTAssertEqual([], try add("pk", .compositePrimaryKey(["id", "name"]), to: author))
    }

    // MARK: - removeField

    // Django: SchemaTests.test_remove_field
    func test_removeField_dropsAPlainColumnWithAlterTable() throws {
        try create(author)
        try insertAuthors()
        XCTAssertEqual(["ALTER TABLE \"schema_author\" DROP COLUMN \"name\""], try remove("name", from: author))
        XCTAssertEqual(["id", "height", "weight"], try columnNames("schema_author"))
        XCTAssertEqual(2, try rows("schema_author").count)
    }

    // Django: SchemaTests.test_remove_indexed_field
    func test_removeField_remakesForAnIndexedColumn() throws {
        try create(author, book)
        let executed = try remove("title", from: book, author)
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO ", "DROP TABLE \"", "ALTER TABLE ", "CREATE INDEX"],
                       executed.map { String($0.prefix(12)) })
        XCTAssertEqual(["id", "author", "pub_date"], try columnNames("schema_book"))
        XCTAssertEqual(["schema_book_author_45583b1f"], Array(try indexes("schema_book").keys))
    }

    func test_removeField_remakesForAUniqueColumnOrAForeignKey() throws {
        try create(author, book, tag)
        XCTAssertEqual(4, try remove("slug", from: tag).count)
        XCTAssertEqual(["id", "title"], try columnNames("schema_tag"))
        XCTAssertEqual(5, try remove("author", from: book, author).count)
        XCTAssertEqual([], try foreignKeys("schema_book"))
        let loose = model("Loose").field("id", .auto()).field("tag", .foreignKey("Tag").unconstrained().indexed(false))
        try edit { try $0.createModel(loose, in: state(tag, loose)) }
        XCTAssertEqual(["ALTER TABLE \"schema_loose\" DROP COLUMN \"tag\""], try remove("tag", from: loose, tag))
    }

    func test_removeField_leavesATableWithoutAKeyWhenItsIdGoes() throws {
        try create(author)
        try insertAuthors()
        try remove("id", from: author)
        XCTAssertEqual("CREATE TABLE \"schema_author\" (\"name\" varchar(255) NOT NULL, \"height\" integer unsigned " +
            "CHECK (\"height\" >= 0), \"weight\" integer)", try sql(of: "schema_author"))
        XCTAssertEqual(2, try rows("schema_author").count)
    }

    func test_removeField_givesTheTableTheAutomaticKeyWhenAnotherKeyGoes() throws {
        let keyed = model("Keyed").field("code", .char(10).primaryKey()).field("n", .integer())
        try create(keyed)
        try db.run("INSERT INTO schema_keyed VALUES ('a', 1), ('b', 2)")
        try remove("code", from: keyed)
        XCTAssertEqual("CREATE TABLE \"schema_keyed\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
            "\"n\" integer NOT NULL)", try sql(of: "schema_keyed"))
        XCTAssertEqual([["1", "1"], ["2", "2"]], try rows("schema_keyed"))
    }

    // Django: SchemaTests.test_add_field_remove_field
    func test_removeField_dropsThePendingStatementsOfTheColumn() throws {
        let plain = model("Plain").field("id", .auto()).field("code", .char(10))
        let state = state(tag, plain)
        try edit { editor in
            // Create a table with a unique constraint on the slug field, then remove the column.
            try editor.createModel(tag, in: state)
            try editor.removeField(tag, "slug", in: state)
            XCTAssertEqual([], editor.deferredSQL)
            // A pending index on a column that is dropped directly goes away with it.
            try editor.createModel(plain, in: state)
            editor.deferredSQL.append(editor.fieldIndexStatement("schema_plain", "code"))
            editor.deferredSQL.append(editor.fieldIndexStatement("schema_plain", "id"))
            try editor.removeField(plain, "code", in: state)
            XCTAssertEqual([["id"]], editor.deferredSQL.map(\.columns))
        }
        XCTAssertEqual(["id", "title"], try columnNames("schema_tag"))
    }

    func test_removeField_doesNothingForACompositePrimaryKeyAndRefusesAnUnknownField() throws {
        let gallery = model("Gallery").field("name", .text()).field("tool", .text()).primaryKey("name", "tool")
        try create(gallery)
        XCTAssertEqual([], try remove("pk", from: gallery))
        assertThrows("Gallery has no field named 'missing'", try remove("missing", from: gallery))
    }
}
