import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F01, F02, F03, F13, F14 and F15: what the proofs do not pin.
final class F01RegressionTests: MigrationTestCase {
    private let guardSQL = "CREATE TRIGGER author_guard BEFORE INSERT ON app_author WHEN NEW.name = '' " +
        "BEGIN SELECT RAISE(ABORT, 'x'); END"
    private let author = Model("Author").field("id", .auto()).field("name", .char(10))

    func test_deleteModel_takesOnlyItsOwnTriggersOutOfTheState() throws {
        var state = ProjectState()
        let other = "CREATE TRIGGER book_guard BEFORE INSERT ON app_book BEGIN SELECT 1; END"
        for operation: any MigrationOperation in [
            CreateModel(model: author), CreateModel(model: Model("Book").field("id", .auto())),
            CreateTrigger(name: "author_guard", model: "Author", sql: guardSQL),
            CreateTrigger(name: "book_guard", model: "app.Book", sql: other, dependsOn: ["Author"]),
            DeleteModel(name: "Author")
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual(["book_guard"], state.triggers.map(\.name))
    }

    func test_deleteTrigger_afterTheDeleteModelThatTookIt_isReportedByValidate() {
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(author)
                                          .createTrigger("author_guard", on: "Author", guardSQL),
                                      Migration("0002_delete").after("0001_initial").deleteModel("Author")
                                          .deleteTrigger("author_guard"))
        XCTAssertThrowsError(try migrator.validate()) { error in
            XCTAssertEqual(MigrationError.invalid("App 'app' has no trigger named 'author_guard'."), error as? MigrationError)
        }
    }

    func test_unapplyingDeleteModel_bringsTheTriggerBackAsARenameLeftIt() throws {
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(author)
                                          .createTrigger("author_guard", on: "Author", guardSQL),
                                      Migration("0002_title").after("0001_initial").renameField("Author", "name", to: "title"),
                                      Migration("0003_delete").after("0002_title").deleteModel("Author"))
        try migrator.migrate(db)
        try migrator.migrate(db, "app", to: "0002")
        XCTAssertThrowsError(try db.run("INSERT INTO app_author (title) VALUES ('')"))
        XCTAssertNoThrow(try db.run("INSERT INTO app_author (title) VALUES ('Ann')"))
        try db.run("DELETE FROM app_author")
        XCTAssertNoThrow(try migrator.migrate(db, "app", to: "zero"))
        XCTAssertEqual([], try tableNames().filter { $0 != "ztron_migrations" })
    }
}

final class F02RegressionTests: MigrationTestCase {
    func test_droppingTheAutomaticKey_keepsATriggerThatDoesNotUseIt() throws {
        let writer = Model("Writer").field("name", .char(50)).field("weight", .integer().null())
        let stamp = "CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN " +
            "UPDATE app_writer SET weight = 0 WHERE name = NEW.name; END"
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(writer),
                                      Migration("0002_stamp").after("0001_initial").createTrigger("writer_stamp", on: "Writer", stamp),
                                      Migration("0003_key").after("0002_stamp").alterField("Writer", "name", .char(50).primaryKey()))
        try migrator.migrate(db)
        XCTAssertEqual(["weight", "name"], try columnNames("app_writer"))
        try db.run("INSERT INTO app_writer (name) VALUES ('Ann')")
        XCTAssertEqual([["0", "'Ann'"]], try rows("app_writer"))
    }
}

final class F03RegressionTests: XCTestCase {
    private typealias Renamer = SchemaObjectRenamer

    private let tables = [
        Renamer.Table(name: "gallery", columns: ["id", "name"]),
        Renamer.Table(name: "log", columns: ["id", "name"])
    ]

    private func rewrite(_ sql: String, type: String = "trigger", name: String, _ alter: String) -> String? {
        Renamer.rewrite([Renamer.Object(type: type, name: name, sql: sql)], tables: tables, alter: alter)[0]
    }

    func test_onlyWhatSQLiteResolvesToTheColumnIsRenamed() {
        // `log` has a column called `name` too; a rename by tokens would rewrite both.
        let sql = "CREATE TRIGGER t AFTER INSERT ON gallery BEGIN INSERT INTO log (name) VALUES (NEW.name); END"
        XCTAssertEqual("CREATE TRIGGER t AFTER INSERT ON gallery BEGIN INSERT INTO log (name) VALUES (NEW.\"title\"); END",
                       rewrite(sql, name: "t", "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\""))
    }

    func test_aStatementThatDoesNotMentionTheColumnIsLeftAlone() {
        let sql = "CREATE TRIGGER t AFTER INSERT ON gallery FOR EACH ROW BEGIN INSERT INTO log (name) VALUES ('x'); END"
        XCTAssertNil(rewrite(sql, name: "t", "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\""))
    }

    func test_whatStandsBeforeTheNameAndAfterTheEndIsKept() {
        let sql = "CREATE  VIEW IF NOT EXISTS names AS SELECT name FROM gallery ;"
        XCTAssertEqual("CREATE  VIEW IF NOT EXISTS names AS SELECT name FROM \"pictures\" ;",
                       rewrite(sql, type: "view", name: "names", "ALTER TABLE \"gallery\" RENAME TO \"pictures\""))
    }

    func test_aStatementSQLiteCannotResolveIsLeftAloneAndTheOthersAreRewritten() {
        let objects = [
            Renamer.Object(type: "view", name: "lost", sql: "CREATE VIEW lost AS SELECT name FROM elsewhere"),
            Renamer.Object(type: "view", name: "names", sql: "CREATE VIEW names AS SELECT name FROM gallery")
        ]
        let rewritten = Renamer.rewrite(objects, tables: tables, alter: "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\"")
        XCTAssertEqual([nil, "CREATE VIEW names AS SELECT \"title\" FROM gallery"], rewritten)
    }

    func test_aRenameThatCannotRun_changesNothing() {
        let sql = "CREATE VIEW names AS SELECT name FROM gallery"
        XCTAssertNil(rewrite(sql, type: "view", name: "names", "ALTER TABLE \"missing\" RENAME TO \"pictures\""))
        XCTAssertNil(rewrite("not a statement", type: "view", name: "names", "ALTER TABLE \"gallery\" RENAME TO \"pictures\""))
    }

    func test_renameModel_pointsTriggersAndViewsAtTheNewName() throws {
        var state = ProjectState()
        let trigger = "CREATE TRIGGER t AFTER INSERT ON app_author BEGIN SELECT 1; END"
        for operation: any MigrationOperation in [
            CreateModel(model: Model("Author").field("id", .auto())),
            CreateModel(model: Model("Book").field("id", .auto())),
            CreateTrigger(name: "t", model: "Author", sql: trigger, dependsOn: ["app.Author", "Book"]),
            CreateView(name: "v", sql: "CREATE VIEW v AS SELECT id FROM app_author", dependsOn: ["Author"]),
            RenameModel(oldName: "Author", newName: "Writer")
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual("Writer", state.triggers[0].model)
        XCTAssertEqual(["app.Writer", "Book"], state.triggers[0].dependsOn)
        XCTAssertEqual("CREATE TRIGGER t AFTER INSERT ON \"app_writer\" BEGIN SELECT 1; END", state.triggers[0].sql)
        XCTAssertEqual(["Writer"], state.views[0].dependsOn)
        XCTAssertEqual("CREATE VIEW v AS SELECT id FROM \"app_writer\"", state.views[0].sql)
    }

    func test_alterField_thatMovesTheColumn_takesTheViewAlong() throws {
        var state = ProjectState()
        for operation: any MigrationOperation in [
            CreateModel(model: Model("Author").field("id", .auto()).field("name", .char(10))),
            CreateView(name: "v", sql: "CREATE VIEW v AS SELECT name FROM app_author"),
            AlterField(modelName: "Author", name: "name", field: .char(10).column("full_name"))
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual("CREATE VIEW v AS SELECT \"full_name\" FROM app_author", state.views[0].sql)
    }
}

final class F14RegressionTests: MigrationTestCase {
    private func booking(trigger: String) -> Migrator {
        let booking = Model("Booking").field("id", .auto()).field("start", .integer())
            .field("end", .integer().null().indexed())
        return Migrator().app("app",
                              Migration("0001_initial").initial().createModel(booking),
                              Migration("0002_check").after("0001_initial").createTrigger("booking_check", on: "Booking", trigger),
                              Migration("0003_no_end").after("0002_check").removeField("Booking", "end"))
    }

    func test_anUnquotedReferenceToAColumnNamedLikeAKeyword_isStillRefused() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking WHEN NEW.end < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let migrator = booking(trigger: trigger)
        try migrator.migrate(db, "app", to: "0002")
        let before = try schemaSnapshot()
        XCTAssertThrowsError(try migrator.migrate(db)) { error in
            XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "trigger booking_check", column: "end"),
                           error as? MigrationError)
        }
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_sqlmigrate_agreesWithMigrate_andLeavesTheDatabaseAlone() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking FOR EACH ROW WHEN NEW.start < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let migrator = booking(trigger: trigger)
        try migrator.migrate(db, "app", to: "0002")
        let before = try schemaSnapshot()
        let script = try migrator.sql(db, "app", "0003")
        XCTAssertTrue(script.contains("DROP TRIGGER \"booking_check\""), script)
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertFalse(db.isInTransaction)
    }

    // F13 and F14 together
    func test_sqlmigrate_afterACollectedRename_stillAsksAboutTheColumn_andPutsTheTriggerOnTheNewName() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking WHEN NEW.start < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let booking = Model("Booking").field("id", .auto()).field("start", .integer())
            .field("end", .integer().null().indexed())
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(booking)
                                          .createTrigger("booking_check", on: "Booking", trigger),
                                      Migration("0002_move").after("0001_initial").alterModelTable("Booking", to: "bookings")
                                          .removeField("Booking", "end"))
        try migrator.migrate(db, "app", to: "0001")
        let script = try migrator.sql(db, "app", "0002")
        XCTAssertTrue(script.contains("CREATE TRIGGER booking_check BEFORE INSERT ON \"bookings\" WHEN NEW.start < 0"), script)
        XCTAssertNoThrow(try migrator.migrate(db))
        XCTAssertEqual(["bookings"], try db.prepare("SELECT tbl_name FROM sqlite_master WHERE type = 'trigger'")
            .compactMap { $0[0] as? String })
    }

    func test_whenSQLiteCannotBeAsked_anyMentionOfTheNameCounts() throws {
        let object = Introspection.SchemaObject(type: "trigger", name: "t", table: "missing",
                                                sql: "CREATE TRIGGER t AFTER INSERT ON missing FOR EACH ROW BEGIN SELECT 1; END")
        try db.schemaEditor { editor in
            XCTAssertThrowsError(try editor.requireNoRewrite(of: [object], for: ["row"], in: "missing")) { error in
                XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "trigger t", column: "row"),
                               error as? MigrationError)
            }
            XCTAssertNoThrow(try editor.requireNoRewrite(of: [object], for: ["weight", "has?mark"], in: "missing"))
            XCTAssertNoThrow(try editor.requireNoRewrite(of: [], for: ["row"], in: "missing"))
        }
    }
}

final class F15RegressionTests: XCTestCase {
    private func words(_ sql: String) -> [String] {
        SQLTokenizer.tokens(sql).filter { $0.kind == .word || $0.kind == .identifier }.map(\.text)
    }

    func test_everyCharacterOutsideASCII_isPartOfAName() {
        XCTAssertEqual(["SELECT", "col·leccions", "FROM", "t"], words("SELECT col·leccions FROM t"))
        // A no-break space and an Arabic digit are not a space and not a digit for SQLite.
        XCTAssertEqual(["a\u{A0}b"], words("a\u{A0}b"))
        XCTAssertEqual(["\u{663}abc"], words("\u{663}abc"))
        XCTAssertEqual(["€", "x"], words("€ + x"))
    }

    func test_aQuoteFollowedByACombiningMark_stillClosesTheName() {
        XCTAssertEqual(["\"a\"", "\u{301}", "b"], words("\"a\"\u{301}, b"))
        XCTAssertEqual("a\"b", SQLTokenizer.tokens("\"a\"\"b\"")[0].name)
        XCTAssertEqual("a b", SQLTokenizer.tokens("[A b]")[0].name)
    }

    func test_plainSQL_isReadAsBefore() {
        let sql = "SELECT a1, \"b c\", [d], `e`, 'f''g', x'00', 1.5e-3, ?2, :n -- c\r\n/* d */ FROM t WHERE a$b <> .5;"
        let kinds = SQLTokenizer.tokens(sql).filter { $0.kind != .whitespace }.map { "\($0.kind):\($0.text)" }
        XCTAssertEqual([
            "word:SELECT", "word:a1", "punctuation:,", "identifier:\"b c\"", "punctuation:,", "identifier:[d]", "punctuation:,",
            "identifier:`e`", "punctuation:,", "string:'f''g'", "punctuation:,", "string:x'00'", "punctuation:,",
            "number:1.5e-3", "punctuation:,", "parameter:?2", "punctuation:,", "parameter::n", "comment:-- c",
            "comment:/* d */", "word:FROM", "word:t", "word:WHERE", "word:a$b", "punctuation:<", "punctuation:>",
            "number:.5", "punctuation:;"
        ], kinds)
        XCTAssertEqual(sql, SQLTokenizer.tokens(sql).map(\.text).joined())
    }
}
