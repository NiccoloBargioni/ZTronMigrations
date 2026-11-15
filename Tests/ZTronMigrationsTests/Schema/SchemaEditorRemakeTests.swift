import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorRemakeTests: SchemaTestCase {
    /// Remakes the author table by changing the type of `weight`, and returns the statements that ran.
    @discardableResult
    private func remakeAuthor() throws -> [String] {
        let after = author.with { $0.fields["weight"] = .bigInteger().null().blank() }
        return try statements {
            try edit { editor in
                try editor.alterField(author, "weight", from: .integer().null().blank(),
                                      to: .bigInteger().null().blank(), in: state(after))
            }
        }
    }

    private func kinds(_ statements: [String]) -> [String] {
        statements.map { $0.split(separator: " ").prefix(2).joined(separator: " ") }
    }

    // MARK: - The procedure

    // Design 8.2, P7
    func test_remake_issuesExactlyOneStatementPerStep() throws {
        var wide = model("Wide").field("id", .auto())
        for index in 1...7 {
            wide = wide.field("c\(index)", index <= 3 ? .integer().indexed() : .text())
        }
        try create(wide)
        try db.transaction {
            for row in 0..<500 {
                try db.run("INSERT INTO schema_wide (c1, c2, c3, c4, c5, c6, c7) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           row, row * 2, row * 3, "a\(row)", "b", "c", "d")
            }
        }
        let checksum = try db.scalar("SELECT sum(c1 + c2 + c3 + length(c4)) FROM schema_wide") as? Int64
        resetTrace()
        try edit { editor in
            try editor.alterField(wide, "c7", from: .text(), to: .char(10),
                                  in: state(wide.with { $0.fields["c7"] = .char(10) }))
        }
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO", "DROP TABLE", "ALTER TABLE", "CREATE INDEX", "CREATE INDEX",
                        "CREATE INDEX"], kinds(statements))
        XCTAssertTrue(statements[1].contains(" SELECT "))
        // No row is read into Swift: nothing but the copy reads the table.
        XCTAssertEqual([], executed.filter { $0.hasPrefix("SELECT") && $0.contains("schema_wide") })
        XCTAssertEqual(500, try db.scalar("SELECT count(*) FROM schema_wide") as? Int64)
        XCTAssertEqual(checksum, try db.scalar("SELECT sum(c1 + c2 + c3 + length(c4)) FROM schema_wide") as? Int64)
        XCTAssertEqual(3, try indexNames("schema_wide").count)
    }

    // Design 8.2, P6
    func test_createModel_createsFiftyTablesAndIndexesInOneTransaction() throws {
        let models = (0..<50).map { model("Table\($0)").field("id", .auto()).field("name", .char(50).indexed()) }
        let state = ProjectState(models: models)
        resetTrace()
        try edit { editor in
            for model in models {
                try editor.createModel(model, in: state)
            }
        }
        XCTAssertEqual(1, executed(startingWith: "BEGIN").count)
        XCTAssertEqual(1, executed(startingWith: "COMMIT").count)
        XCTAssertEqual(50, executed(startingWith: "CREATE TABLE").count)
        XCTAssertEqual(50, executed(startingWith: "CREATE INDEX").count)
        XCTAssertLessThanOrEqual(executed.count, 50 + 50 + 30)
    }

    func test_remake_carriesTheTableOptionsAndDeclaredIndexesButNotIndexTogether() throws {
        let keyed = model("Keyed").field("code", Field(String.self).primaryKey()).field("a", Field(Int.self))
            .field("b", Field(Int.self)).withoutRowid().strict().index(Index("keyed_a_idx", on: "a")).indexTogether("a", "b")
        try create(keyed)
        try edit { try $0.alterIndexTogether(keyed, [], [["a", "b"]]) }
        XCTAssertEqual(["keyed_a_idx", SchemaEditor.createIndexName("schema_keyed", ["a", "b"], suffix: "_idx")],
                       try indexNames("schema_keyed"))
        try edit { editor in
            try editor.alterField(keyed, "b", from: Field(Int.self), to: Field(Int.self).null(),
                                  in: state(keyed.with { $0.fields["b"] = Field(Int.self).null() }))
        }
        XCTAssertTrue(try sql(of: "schema_keyed").hasSuffix("WITHOUT ROWID, STRICT"))
        // As in Django, a remake recreates the indexes of the model, and index_together is not one of them.
        XCTAssertEqual(["keyed_a_idx"], try indexNames("schema_keyed"))
    }

    func test_remake_dropsADeclaredIndexOnTheFieldItRemoves() throws {
        let indexed = tag.index(Index("tag_slug_idx", on: "-slug")).index(Index("tag_title_idx", on: "title"))
        try create(indexed)
        try edit { try $0.removeField(indexed, "slug", in: state(indexed)) }
        XCTAssertEqual(["tag_title_idx"], try indexNames("schema_tag"))
    }

    func test_remake_runsEveryPendingStatementOfTheSession() throws {
        let state = state(author, book)
        try edit { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
            XCTAssertEqual(2, editor.deferredSQL.count)
            try editor.addField(author, "nickname", .char(10).default("x"), in: state)
            // The remake of the author table ran the pending indexes of the book table as well.
            XCTAssertEqual([], editor.deferredSQL)
            XCTAssertEqual(2, try indexNames("schema_book").count)
            XCTAssertEqual(["schema_author", "schema_book"], editor.affectedTables.sorted())
        }
    }

    func test_remake_collectsItsStatementsWithoutExecutingThem() throws {
        try create(author)
        try db.execute("CREATE VIEW author_names AS SELECT name FROM schema_author")
        resetTrace()
        let statements = try collected { editor in
            try editor.alterField(author, "weight", from: .integer().null().blank(), to: .bigInteger().null().blank(),
                                  in: state(author.with { $0.fields["weight"] = .bigInteger().null().blank() }))
        }
        XCTAssertEqual([
            "CREATE TABLE \"new__schema_author\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"name\" varchar(255) NOT NULL, \"height\" integer unsigned CHECK (\"height\" >= 0), \"weight\" bigint);",
            "INSERT INTO \"new__schema_author\" (\"id\", \"name\", \"height\", \"weight\") " +
                "SELECT \"id\", \"name\", \"height\", \"weight\" FROM \"schema_author\";",
            "DROP VIEW \"author_names\";",
            "DROP TABLE \"schema_author\";",
            "ALTER TABLE \"new__schema_author\" RENAME TO \"schema_author\";",
            "CREATE VIEW author_names AS SELECT name FROM schema_author;"
        ], statements)
        XCTAssertEqual([], self.statements)
        XCTAssertEqual("integer", try column("schema_author", "weight").type)
    }

    func test_remake_whileCollectingKeepsLookingAtTheTableThatExists() throws {
        try create(tag)
        try edit { try $0.alterIndexTogether(tag, [], [["slug", "title"]]) }
        _ = try collected { editor in
            try editor.alterDbTable(tag, "schema_tag", "schema_label")
            let label = tag.table("schema_label")
            try editor.alterField(label, "title", from: .char(255), to: .text(),
                                  in: state(label.with { $0.fields["title"] = .text() }))
            XCTAssertEqual(["schema_label": "schema_tag"], editor.collectedTableRenames)
            // The index is still found, on the table as the database has it.
            XCTAssertEqual(["schema_tag_slug_title_9c7a1732_idx"],
                           try editor.constraintNames(label, columns: ["slug", "title"], index: true))
        }
    }

    func test_remake_toleratesAModelThatAlreadyHoldsTheNewField() throws {
        try create(author)
        try db.run("INSERT INTO schema_author (name) VALUES ('Andrew')")
        let surname = Field.char(30).default("Godwin")
        let after = author.field("surname", surname)
        let executed = try statements { try edit { try $0.addField(after, "surname", surname, in: state(after)) } }
        XCTAssertTrue(executed[1].hasSuffix("SELECT \"id\", \"name\", \"height\", \"weight\", 'Godwin' FROM \"schema_author\""))
        XCTAssertEqual([["1", "'Andrew'", "NULL", "NULL", "'Godwin'"]], try rows("schema_author"))
    }

    func test_remake_doesNotNeedTheStateToHoldTheModel() throws {
        try create(tag)
        let constraint = Constraint.unique("tag_title_uniq", "title")
        try edit { try $0.addConstraint(tag.constraint(constraint), constraint, in: ProjectState()) }
        XCTAssertTrue(try sql(of: "schema_tag").hasSuffix("CONSTRAINT \"tag_title_uniq\" UNIQUE (\"title\"))"))
    }

    func test_referencingModels_followsKeysToKeysAndStopsAtACycle() {
        let first = model("First").field("id", .auto()).field("x", .oneToOne("Second", "y"))
        let second = model("Second").field("id", .auto()).field("y", .oneToOne("First", "x"))
        let third = model("Third").field("id", .auto()).field("z", .foreignKey("Second", "y"))
        let x = Field.oneToOne("Second", "y")
        XCTAssertEqual(["Second", "Third"],
                       SchemaEditor.referencingModels(first, "x", x, in: state(first, second, third)).map(\.name))
        XCTAssertEqual([], SchemaEditor.referencingModels(first, "id", .auto(), in: state(first, second, third)).map(\.name))
    }

    // MARK: - Dependent triggers and views

    /// What SQLite does when nothing takes the dependent objects down: the reason for the handling.
    func test_sqlite_refusesTheRenameWhileAViewRefersToTheDroppedTable() throws {
        db.legacyAlterTable = false
        try db.execute("""
            CREATE TABLE t (a);
            CREATE VIEW v AS SELECT a FROM t;
            CREATE TABLE new__t (a);
            DROP TABLE t;
            """)
        XCTAssertThrowsError(try db.execute("ALTER TABLE new__t RENAME TO t")) { error in
            XCTAssertTrue("\(error)".contains("error in view v"), "\(error)")
        }
    }

    func test_remake_keepsAViewThatSelectsFromTheTable() throws {
        try create(author)
        try db.run("INSERT INTO schema_author (name) VALUES ('Andrew')")
        try db.execute("CREATE VIEW author_names AS SELECT name FROM schema_author")
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO", "DROP VIEW", "DROP TABLE", "ALTER TABLE", "CREATE VIEW"],
                       kinds(try remakeAuthor()))
        XCTAssertEqual("Andrew", try db.scalar("SELECT name FROM author_names") as? String)
        XCTAssertEqual("bigint", try column("schema_author", "weight").type)
    }

    func test_remake_keepsATriggerOnAnotherTableThatMentionsTheTable() throws {
        try create(author)
        try db.run("INSERT INTO schema_author (name) VALUES ('Andrew')")
        try db.execute("""
            CREATE TABLE log (message TEXT);
            CREATE TRIGGER log_weighs AFTER INSERT ON log BEGIN
                UPDATE "schema_author" SET weight = 80 WHERE name = NEW.message;
            END;
            """)
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO", "DROP TRIGGER", "DROP TABLE", "ALTER TABLE", "CREATE TRIGGER"],
                       kinds(try remakeAuthor()))
        try db.run("INSERT INTO log VALUES ('Andrew')")
        XCTAssertEqual(80, try db.scalar("SELECT weight FROM schema_author") as? Int64)
    }

    func test_remake_keepsTheTriggersOfTheTableItself() throws {
        try create(author)
        try db.execute("""
            CREATE TRIGGER author_guard BEFORE INSERT ON schema_author WHEN NEW.name = '' BEGIN
                SELECT RAISE(ABORT, 'empty name');
            END;
            """)
        try remakeAuthor()
        XCTAssertEqual(["author_guard"], try triggersAndViews())
        XCTAssertThrowsError(try db.run("INSERT INTO schema_author (name) VALUES ('')")) { error in
            XCTAssertTrue("\(error)".contains("empty name"), "\(error)")
        }
    }

    func test_remake_takesDownWhatDependsOnADependentViewAndLeavesTheRestAlone() throws {
        try create(author)
        try db.execute("""
            CREATE TABLE log (message TEXT);
            CREATE VIEW unrelated AS SELECT 1 AS one;
            CREATE VIEW names AS SELECT id, name FROM schema_author;
            CREATE TRIGGER other AFTER INSERT ON log BEGIN SELECT 1; END;
            CREATE VIEW shouting AS SELECT upper(name) AS name FROM names;
            CREATE TRIGGER names_insert INSTEAD OF INSERT ON names BEGIN
                INSERT INTO schema_author (name) VALUES (NEW.name);
            END;
            """)
        let executed = try remakeAuthor()
        XCTAssertEqual(["CREATE TABLE", "INSERT INTO", "DROP TRIGGER", "DROP VIEW", "DROP VIEW", "DROP TABLE",
                        "ALTER TABLE", "CREATE VIEW", "CREATE VIEW", "CREATE TRIGGER"], kinds(executed))
        XCTAssertEqual(["DROP TRIGGER \"names_insert\"", "DROP VIEW \"names\"", "DROP VIEW \"shouting\""],
                       Array(executed[2...4]))
        XCTAssertTrue(executed[7].hasPrefix("CREATE VIEW names") && executed[8].hasPrefix("CREATE VIEW shouting"))
        XCTAssertEqual(["names", "names_insert", "other", "shouting", "unrelated"], try triggersAndViews())
        try db.run("INSERT INTO names (name) VALUES ('andrew')")
        XCTAssertEqual("ANDREW", try db.scalar("SELECT name FROM shouting") as? String)
    }

    func test_remake_refusesWhenADependentObjectMentionsAColumnThatGoesAway() throws {
        try create(author, book)
        try db.execute("""
            CREATE VIEW heavy AS SELECT name FROM schema_author WHERE "weight" > 100;
            CREATE TRIGGER book_titles AFTER INSERT ON schema_book BEGIN
                UPDATE schema_book SET title = upper(NEW.title) WHERE id = NEW.id;
            END;
            """)
        let snapshot = try schemaSnapshot()
        // A rename that comes with another change remakes the table.
        XCTAssertThrowsError(try edit { editor in
            try editor.alterField(author, "weight", from: .integer().null().blank(), to: .bigInteger().null(),
                                  newName: "mass", in: state(author))
        }) { error in
            XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "view heavy", column: "weight"),
                           error as? MigrationError)
        }
        // So does the removal of an indexed column.
        assertThrows(
            "trigger book_titles refers to column 'title', which this migration renames or removes. Delete it " +
                "before the change and create it again afterwards.",
            try edit { try $0.removeField(book, "title", in: state(author, book)) }
        )
        XCTAssertEqual(snapshot, try schemaSnapshot())
        // A change that keeps the column leaves the object alone.
        XCTAssertNoThrow(try remakeAuthor())
        XCTAssertEqual(["book_titles", "heavy"], try triggersAndViews())
    }
}
