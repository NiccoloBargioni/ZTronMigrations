import XCTest
import SQLite
@testable import ZTronMigrations

/// Alterations of what surrounds a column: its index, its uniqueness, its collation, its expression.
class SchemaEditorAlterOptionTests: SchemaTestCase {
    /// `schema.BookWithoutAuthor`
    private var bookWithoutAuthor: Model {
        model("BookWithoutAuthor").field("id", .auto()).field("title", .char(100).indexed()).field("pub_date", .dateTime())
            .table("schema_book")
    }

    /// Alters a field in place the way `AlterField` does, and returns the model after the change.
    @discardableResult
    private func alter(_ model: Model, _ name: String, to new: Field, _ others: Model...) throws -> Model {
        let old = try XCTUnwrap(model.effectiveFields[name])
        let after = model.with { $0.fields[name] = new }
        try edit { editor in
            try editor.alterField(model, name, from: old, to: new, in: ProjectState(models: [after] + others),
                                  before: ProjectState(models: [model] + others))
        }
        return after
    }

    /// The collation written into a column's definition, in upper case.
    private func collation(_ table: String, _ column: String) throws -> String? {
        let definition = try sql(of: table)
        guard let start = definition.range(of: "\"\(column)\" ") else {
            return nil
        }
        let rest = definition[start.upperBound...]
        let end = rest.range(of: ", \"")?.lowerBound ?? rest.endIndex
        let words = rest[..<end].split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ")")) }
        return words.firstIndex(of: "COLLATE").map { words[$0 + 1].uppercased() }
    }

    // MARK: - Indexes and uniqueness

    // Django: SchemaTests.test_alter_field_add_index_to_charfield, test_alter_field_add_index_to_textfield and
    // test_alter_field_add_index_to_integerfield
    func test_alterField_addsAndRemovesTheIndexOfAColumn() throws {
        try create(author)
        var current = try alter(author, "name", to: .char(255).indexed())
        XCTAssertEqual(["schema_author_name_1fbc5617"], Array(try indexes("schema_author").keys))
        current = try alter(current, "name", to: .char(255))
        XCTAssertEqual([:], try indexes("schema_author"))
        current = try alter(current, "weight", to: .integer().null().indexed())
        XCTAssertEqual([SchemaEditor.createIndexName("schema_author", ["weight"])], Array(try indexes("schema_author").keys))
        current = try alter(current, "weight", to: .integer().null())
        XCTAssertEqual([:], try indexes("schema_author"))
    }

    // Django: SchemaTests.test_alter_field_add_unique_to_charfield and test_unique
    func test_alterField_addsAndRemovesTheUniquenessOfAColumn() throws {
        try create(author)
        let unique = try alter(author, "name", to: .char(255).unique())
        try db.run("INSERT INTO schema_author (name) VALUES ('a')")
        XCTAssertThrowsError(try db.run("INSERT INTO schema_author (name) VALUES ('a')"))
        try alter(unique, "name", to: .char(255))
        XCTAssertNoThrow(try db.run("INSERT INTO schema_author (name) VALUES ('a')"))
    }

    // Django: SchemaTests.test_alter_field_add_unique_to_charfield_with_db_index,
    // test_alter_field_remove_unique_and_db_index_from_charfield, test_alter_field_swap_unique_and_db_index_with_charfield
    // and test_alter_field_add_db_index_to_charfield_with_unique
    func test_alterField_tradesAnIndexForUniqueness() throws {
        try create(bookWithoutAuthor)
        XCTAssertEqual(["schema_book_title_2dfb2dff"], Array(try indexes("schema_book").keys))
        // A unique column needs no index of its own.
        var current = try alter(bookWithoutAuthor, "title", to: .char(100).indexed().unique())
        XCTAssertEqual([:], try indexes("schema_book"))
        XCTAssertTrue(try sql(of: "schema_book").contains("\"title\" varchar(100) NOT NULL UNIQUE"))
        // Swap the uniqueness back for the index.
        current = try alter(current, "title", to: .char(100).indexed())
        XCTAssertEqual(["schema_book_title_2dfb2dff"], Array(try indexes("schema_book").keys))
        XCTAssertFalse(try sql(of: "schema_book").contains("UNIQUE"))
        // Remove both.
        current = try alter(current, "title", to: .char(100).unique())
        current = try alter(current, "title", to: .char(100))
        XCTAssertEqual([:], try indexes("schema_book"))
        XCTAssertFalse(try sql(of: "schema_book").contains("UNIQUE"))
        // Adding an index to a unique column changes nothing in the database.
        try create(tag)
        try alter(tag, "slug", to: .slug().unique().indexed())
        XCTAssertEqual([:], try indexes("schema_tag"))
    }

    // Django: SchemaTests.test_indexed_charfield_to_textfield
    func test_alterField_keepsTheIndexWhenTheTypeChanges() throws {
        try create(bookWithoutAuthor)
        try alter(bookWithoutAuthor, "title", to: .text().indexed())
        XCTAssertEqual(["schema_book_title_2dfb2dff"], Array(try indexes("schema_book").keys))
        XCTAssertEqual("text", try column("schema_book", "title").type)
    }

    // Django: SchemaTests.test_remove_field_unique_does_not_remove_meta_constraints and
    // test_remove_field_check_does_not_remove_meta_constraints
    func test_alterField_leavesDeclaredConstraintsAlone() throws {
        let height = SQLite.Expression<Int?>("height")
        let constrained = author.with { $0.fields["name"] = .char(255).unique() }
            .unique("author_name_uniq", "name").check("author_height_check", height >= 0)
        try create(constrained)
        try alter(constrained, "name", to: .char(255))
        let definition = try sql(of: "schema_author")
        XCTAssertFalse(definition.contains("NOT NULL UNIQUE"))
        XCTAssertTrue(definition.contains("CONSTRAINT \"author_name_uniq\" UNIQUE (\"name\")"))
        XCTAssertTrue(definition.contains("CONSTRAINT \"author_height_check\" CHECK (\"height\" >= 0)"))
    }

    // Django: SchemaTests.test_primary_key and test_alter_primary_key_the_same_name
    func test_alterField_changesThePrimaryKey() throws {
        try create(tag)
        let keyless = tag.with { $0.fields["id"] = nil }
        try edit { editor in
            try editor.removeField(tag, "id", in: state(tag))
            try editor.alterField(keyless, "slug", from: .slug().unique(), to: .slug().primaryKey(), in: state(keyless))
        }
        XCTAssertEqual(["slug"], try columns("schema_tag").filter { $0.primaryKey > 0 }.map(\.name))
        XCTAssertEqual(["title", "slug"], try columnNames("schema_tag"))
        let thing = model("Thing").field("when", .char(1).primaryKey())
        try create(thing)
        let wider = try alter(thing, "when", to: .char(2).primaryKey())
        try alter(wider, "when", to: .char(1).primaryKey())
        XCTAssertEqual(Column(name: "when", type: "varchar(1)", notNull: true, defaultValue: nil, primaryKey: 1, hidden: 0),
                       try column("schema_thing", "when"))
    }

    // MARK: - Collations

    // Django: SchemaTests.test_alter_field_db_collation, test_alter_field_type_preserve_db_collation and
    // test_alter_field_type_and_db_collation
    func test_alterField_changesTheCollation() throws {
        try create(author)
        var current = try alter(author, "name", to: .char(255).collate("nocase"))
        XCTAssertEqual("NOCASE", try collation("schema_author", "name"))
        // The collation survives a change of type.
        current = try alter(current, "name", to: .text().collate("nocase"))
        XCTAssertEqual("NOCASE", try collation("schema_author", "name"))
        XCTAssertEqual("text", try column("schema_author", "name").type)
        // Type and collation change together.
        current = try alter(current, "name", to: .char(255).collate("rtrim"))
        XCTAssertEqual("RTRIM", try collation("schema_author", "name"))
        current = try alter(current, "name", to: .char(255))
        XCTAssertNil(try collation("schema_author", "name"))
    }

    // Django: SchemaTests.test_alter_primary_key_db_collation
    func test_alterField_changesTheCollationOfAPrimaryKey() throws {
        let thing = model("Thing").field("when", .char(1).primaryKey())
        try create(thing)
        let collated = try alter(thing, "when", to: .char(1).collate("nocase").primaryKey())
        XCTAssertEqual("NOCASE", try collation("schema_thing", "when"))
        XCTAssertEqual(1, try column("schema_thing", "when").primaryKey)
        try alter(collated, "when", to: .char(1).primaryKey())
        XCTAssertNil(try collation("schema_thing", "when"))
        XCTAssertEqual(1, try column("schema_thing", "when").primaryKey)
    }

    // Django: SchemaTests.test_unique_with_collation_charfield and test_relation_to_collation_charfield
    func test_alterField_handsACollationOnToTheColumnsThatReferToIt() throws {
        let plain = model("CiCharModel").field("id", .auto()).field("field", .char(16).unique())
        let relation = model("RelationModel").field("id", .auto())
            .field("field", .oneToOne("CiCharModel", "field").onDelete(.cascade))
        try create(plain, relation)
        XCTAssertNil(try collation("schema_relationmodel", "field"))
        // The table that refers to the column is remade with the new collation.
        try alter(plain, "field", to: .char(16).unique().collate("nocase"), relation)
        XCTAssertEqual("NOCASE", try collation("schema_cicharmodel", "field"))
        XCTAssertEqual("NOCASE", try collation("schema_relationmodel", "field"))
        try db.run("INSERT INTO schema_cicharmodel (field) VALUES ('ANDREW')")
        XCTAssertThrowsError(try db.run("INSERT INTO schema_cicharmodel (field) VALUES ('andrew')"))
        // A relation that states its own collation keeps it.
        let own = model("Own").field("id", .auto())
            .field("field", Field(String.self).collate("rtrim").references("CiCharModel", "field"))
        let collated = plain.with { $0.fields["field"] = .char(16).unique().collate("nocase") }
        try edit { try $0.createModel(own, in: state(collated, own)) }
        XCTAssertEqual("RTRIM", try collation("schema_own", "field"))
    }

    // MARK: - Generated columns

    // Django: SchemaTests.test_alter_generated_field
    func test_alterField_addsAnIndexToAGeneratedColumn() throws {
        let number = SQLite.Expression<Int>("number")
        let generated = Field.generated(number, as: .integer(), stored: true)
        let indexedModel = model("GeneratedFieldIndexedModel").field("id", .auto())
            .field("number", .integer().default(1)).field("generated", generated)
        try create(indexedModel)
        try db.run("INSERT INTO schema_generatedfieldindexedmodel (number) VALUES (5)")
        try alter(indexedModel, "generated", to: generated.indexed())
        XCTAssertEqual([SchemaEditor.createIndexName("schema_generatedfieldindexedmodel", ["generated"])],
                       Array(try indexes("schema_generatedfieldindexedmodel").keys))
        XCTAssertEqual([["1", "5", "5"]], try rows("schema_generatedfieldindexedmodel"))
    }

    func test_alterField_renamesAGeneratedColumn() throws {
        let number = SQLite.Expression<Int>("number")
        let generated = Field.generated(number, as: .integer(), stored: true)
        let computed = model("Computed").field("id", .auto()).field("number", .integer()).field("generated", generated)
        try create(computed)
        resetTrace()
        try edit { editor in
            try editor.alterField(computed, "generated", from: generated, to: generated, newName: "copy",
                                  in: state(computed))
        }
        XCTAssertEqual(["ALTER TABLE \"schema_computed\" RENAME COLUMN \"generated\" TO \"copy\""], statements)
        XCTAssertEqual(["id", "number", "copy"], try columnNames("schema_computed"))
    }

    func test_alterField_refusesToModifyAGeneratedColumn() throws {
        let number = SQLite.Expression<Int>("number")
        let generated = Field.generated(number, as: .integer(), stored: true)
        let computed = model("Computed").field("id", .auto()).field("number", .integer()).field("generated", generated)
        try create(computed)
        let message = "Modifying GeneratedFields is not supported - the field schema.Computed.generated must be " +
            "removed and re-added with the new definition."
        assertThrows(message, try alter(computed, "generated", to: .generated(number + 1, as: .integer(), stored: true)))
        assertThrows(message, try alter(computed, "generated", to: .generated(number, as: .integer(), stored: false)))
        assertThrows(message, try alter(computed, "generated", to: .integer()))
        assertThrows("Modifying GeneratedFields is not supported - the field schema.Computed.number must be removed " +
            "and re-added with the new definition.", try alter(computed, "number", to: generated))
        XCTAssertEqual([0, 0, 3], try columns("schema_computed").map(\.hidden))
    }

    // MARK: - Composite primary keys

    func test_alterField_doesNothingForACompositePrimaryKey() throws {
        let gallery = model("Gallery").field("name", .text()).field("tool", .text()).field("tab", .text())
            .primaryKey("name", "tool")
        try create(gallery)
        resetTrace()
        try alter(gallery, "pk", to: .compositePrimaryKey(["name", "tool", "tab"]))
        XCTAssertEqual([], statements)
        // The key changes when a member column is altered, which remakes the table from the new state.
        let rekeyed = gallery.with { $0.fields["pk"] = .compositePrimaryKey(["name", "tool", "tab"]) }
        try edit { editor in
            try editor.alterField(rekeyed, "tab", from: .text(), to: .char(10), in: state(rekeyed))
        }
        XCTAssertEqual([1, 2, 3], try columns("schema_gallery").sorted { $0.primaryKey < $1.primaryKey }.map(\.primaryKey))
        XCTAssertTrue(try sql(of: "schema_gallery").hasSuffix("PRIMARY KEY (\"name\", \"tool\", \"tab\"))"))
        assertThrows(
            "Cannot alter field schema.Gallery.pk into schema.Gallery.pk - they do not properly define db_type " +
                "(are you using a badly-written custom field?)",
            try alter(gallery, "pk", to: .text())
        )
    }
}
