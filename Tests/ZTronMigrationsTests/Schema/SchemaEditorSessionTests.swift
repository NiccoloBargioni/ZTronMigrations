import XCTest
import SQLite
@testable import ZTronMigrations

class SchemaEditorSessionTests: SchemaTestCase {
    private struct SomeError: Error {}

    /// The statements seen so far that open, close or undo a transaction.
    private var transactionControl: [String] {
        executed.filter { statement in
            ["BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "RELEASE"].contains { statement.hasPrefix($0) }
        }
    }

    // MARK: - Pragmas

    func test_session_switchesBothPragmasOffAndPutsThemBack() throws {
        for (foreignKeys, legacyAlterTable) in [(true, true), (false, false), (true, false), (false, true)] {
            db.foreignKeys = foreignKeys
            db.legacyAlterTable = legacyAlterTable
            try edit { _ in
                XCTAssertFalse(db.foreignKeys)
                XCTAssertFalse(db.legacyAlterTable)
            }
            XCTAssertEqual(foreignKeys, db.foreignKeys)
            XCTAssertEqual(legacyAlterTable, db.legacyAlterTable)
        }
    }

    func test_session_putsThePragmasBackAfterAnError() throws {
        db.foreignKeys = true
        db.legacyAlterTable = true
        XCTAssertThrowsError(try edit { _ in throw SomeError() })
        XCTAssertTrue(db.foreignKeys)
        XCTAssertTrue(db.legacyAlterTable)
    }

    // Django: backends.sqlite.tests.SchemaTests.test_disable_constraint_checking_failure_disallowed
    func test_session_refusesToStartInATransactionWithForeignKeysOn() throws {
        db.foreignKeys = true
        try db.transaction {
            assertThrows(
                "SQLite schema editor cannot be used while foreign key constraint checks are enabled. Make sure " +
                    "to disable them before entering a transaction.atomic() context because SQLite does not " +
                    "support disabling them in the middle of a multi-statement transaction.",
                try self.edit { _ in XCTFail("the block must not run") }
            )
            XCTAssertTrue(db.isInTransaction)
        }
        XCTAssertTrue(db.foreignKeys)
    }

    func test_session_refusesASQLiteThatIsTooOld() throws {
        let editor = SchemaEditor(connection: db, version: SQLiteVersion(major: 3, minor: 34, point: 1))
        assertThrows("SQLite 3.35 or later is required (found 3.34.1).", try editor.run { _ in })
        XCTAssertEqual([], transactionControl)
        XCTAssertNoThrow(try SchemaEditor(connection: db, version: SQLiteVersion(major: 3, minor: 35)).run { _ in })
    }

    // MARK: - Transactions

    func test_session_isOneTransaction() throws {
        try create(author, book)
        XCTAssertEqual(["BEGIN", "COMMIT"], transactionControl)
        XCTAssertFalse(db.isInTransaction)
    }

    // Django: backends.sqlite.tests.SchemaTests.test_constraint_checks_disabled_atomic_allowed
    func test_session_usesASavepointInsideATransaction() throws {
        db.foreignKeys = false
        try db.transaction {
            try self.create(self.author)
            XCTAssertTrue(db.isInTransaction)
            XCTAssertThrowsError(try self.edit { editor in
                try editor.createModel(self.tag, in: self.state(self.tag))
                throw SomeError()
            })
            XCTAssertTrue(db.isInTransaction)
        }
        XCTAssertEqual(["schema_author"], try tableNames())
        XCTAssertEqual([
            "BEGIN DEFERRED TRANSACTION", "SAVEPOINT ztron_schema_editor", "RELEASE SAVEPOINT ztron_schema_editor",
            "SAVEPOINT ztron_schema_editor", "ROLLBACK TO SAVEPOINT ztron_schema_editor",
            "RELEASE SAVEPOINT ztron_schema_editor", "COMMIT TRANSACTION"
        ], transactionControl)
    }

    // Django: SchemaTests.test_context_manager_exit
    func test_session_rollsBackAndRethrowsTheErrorOfTheBlock() throws {
        XCTAssertThrowsError(try edit { editor in
            try editor.createModel(author, in: state(author))
            throw SomeError()
        }) { error in
            XCTAssertTrue(error is SomeError)
        }
        XCTAssertFalse(db.isInTransaction)
        XCTAssertEqual([], try tableNames())
        XCTAssertEqual(["BEGIN", "ROLLBACK"], transactionControl)
    }

    func test_session_rethrowsTheBlocksErrorWhenSQLiteAlreadyRolledBack() throws {
        XCTAssertThrowsError(try edit { editor in
            try editor.createModel(author, in: state(author))
            // What SQLite does by itself on a full disk or a RAISE(ROLLBACK).
            try db.execute("ROLLBACK")
            throw SomeError()
        }) { error in
            XCTAssertTrue(error is SomeError, "the failure of the second ROLLBACK must not replace the error")
        }
        XCTAssertFalse(db.isInTransaction)
    }

    func test_session_withoutAtomicKeepsWhatRanBeforeTheError() throws {
        XCTAssertThrowsError(try edit(atomic: false) { editor in
            XCTAssertFalse(editor.atomicMigration)
            try editor.createModel(author, in: state(author))
            XCTAssertFalse(db.isInTransaction)
            throw SomeError()
        })
        XCTAssertEqual(["schema_author"], try tableNames())
        XCTAssertEqual([], transactionControl)
    }

    func test_session_runsDeferredStatementsAndBeforeCommitInsideTheTransaction() throws {
        let state = state(author, book)
        try db.schemaEditor(beforeCommit: { try self.db.run("CREATE TABLE history (id INTEGER)") }, { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
        })
        let order = executed.filter { !$0.hasPrefix("PRAGMA") || $0 == "PRAGMA foreign_key_check" }
            .filter { !$0.hasPrefix("SELECT") }.map { String($0.prefix(22)) }
        XCTAssertEqual(["BEGIN", "CREATE TABLE \"schema_a", "CREATE TABLE \"schema_b", "PRAGMA foreign_key_che",
                        "CREATE INDEX \"schema_b", "CREATE INDEX \"schema_b", "CREATE TABLE history (", "COMMIT"], order)
    }

    func test_session_rollsBackWhenBeforeCommitThrows() throws {
        XCTAssertThrowsError(try db.schemaEditor(beforeCommit: { throw SomeError() }, { editor in
            try editor.createModel(self.author, in: self.state(self.author))
        }))
        XCTAssertEqual([], try tableNames())
        XCTAssertFalse(db.isInTransaction)
    }

    func test_session_startsWithNoPendingStatements() throws {
        let editor = SchemaEditor(connection: db)
        editor.deferredSQL = [DeferredStatement(table: "missing", name: .fixed("i"), columns: ["a"])]
        XCTAssertNoThrow(try editor.run { _ in })
    }

    // MARK: - Foreign key check

    func test_session_reportsARowThatViolatesAForeignKeyWithDjangosMessage() throws {
        try create(author, book)
        assertThrows(
            "The row in table 'schema_book' with primary key '7' has an invalid foreign key: schema_book.author " +
                "contains a value '99' that does not have a corresponding value in schema_author.id.",
            try edit { editor in
                try editor.execute("INSERT INTO schema_book (id, author, title, pub_date) VALUES (?, ?, ?, ?)",
                                   [7, 99, "t", "2026-01-01"])
            }
        )
        XCTAssertEqual([], try rows("schema_book"))
        XCTAssertFalse(db.isInTransaction)
    }

    func test_session_reportsAViolationOfACompositeKey() throws {
        try db.execute("""
            CREATE TABLE tool (name TEXT, tab TEXT, PRIMARY KEY (name, tab));
            CREATE TABLE gallery (code TEXT PRIMARY KEY, tool TEXT, tab TEXT, other TEXT REFERENCES gallery,
                FOREIGN KEY (tool, tab) REFERENCES tool (name, tab));
            INSERT INTO gallery VALUES ('g', 'hammer', 'main', NULL);
            """)
        assertThrows(
            "The row in table 'gallery' with primary key 'g' has an invalid foreign key: gallery.tool, tab " +
                "contains a value 'hammer, main' that does not have a corresponding value in tool.name, tab.",
            try edit { _ in }
        )
    }

    func test_session_reportsAViolationWithoutARowid() throws {
        try db.execute("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (code TEXT PRIMARY KEY, parent INTEGER REFERENCES parent) WITHOUT ROWID;
            CREATE TABLE loose (parent INTEGER REFERENCES parent);
            INSERT INTO child VALUES ('c', 5);
            """)
        assertThrows(
            "A row in table 'child' has an invalid foreign key: child.parent contains a value that does not have " +
                "a corresponding value in parent.id.",
            try edit { _ in }
        )
        try db.execute("DELETE FROM child; INSERT INTO loose VALUES (6)")
        assertThrows(
            "The row in table 'loose' with primary key '1' has an invalid foreign key: loose.parent contains a " +
                "value '6' that does not have a corresponding value in parent.id.",
            try edit { _ in }
        )
        try db.execute("DELETE FROM loose; INSERT INTO loose VALUES (NULL)")
        XCTAssertNoThrow(try edit { _ in })
    }

    func test_session_writesTheValuesOfAViolationTheWayPythonDoes() throws {
        try db.execute("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (code TEXT PRIMARY KEY, parent REFERENCES parent (id));
            INSERT INTO child VALUES (NULL, X'6162');
            """)
        assertThrows(
            "The row in table 'child' with primary key 'None' has an invalid foreign key: child.parent contains a " +
                "value 'b'ab'' that does not have a corresponding value in parent.id.",
            try edit { _ in }
        )
        try db.execute("DELETE FROM child; INSERT INTO child VALUES ('k', 1.5)")
        assertThrows(
            "The row in table 'child' with primary key 'k' has an invalid foreign key: child.parent contains a " +
                "value '1.5' that does not have a corresponding value in parent.id.",
            try edit { _ in }
        )
    }

    func test_pythonString_writesValuesTheWayPythonsStrDoes() {
        XCTAssertEqual("None", SchemaEditor.pythonString(nil))
        XCTAssertEqual("text", SchemaEditor.pythonString("text"))
        XCTAssertEqual("7", SchemaEditor.pythonString(Int64(7)))
        XCTAssertEqual("1.5", SchemaEditor.pythonString(1.5))
        XCTAssertEqual("b'ab'", SchemaEditor.pythonString(Blob(bytes: [0x61, 0x62])))
        XCTAssertEqual("b\"it's\"", SchemaEditor.pythonString(Blob(bytes: Array("it's".utf8))))
        XCTAssertEqual("b'\\\\\\'\"\\n\\r\\t\\x00\\xffa'",
                       SchemaEditor.pythonString(Blob(bytes: [0x5C, 0x27, 0x22, 0x0A, 0x0D, 0x09, 0x00, 0xFF, 0x61])))
    }

    func test_foreignKeyCheck_affectedTablesLooksOnlyAtWhatTheSessionTouched() throws {
        try db.execute("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE broken (parent INTEGER REFERENCES parent);
            INSERT INTO broken VALUES (9);
            """)
        let full = "The row in table 'broken' with primary key '1' has an invalid foreign key: broken.parent contains " +
            "a value '9' that does not have a corresponding value in parent.id."
        // The whole database is checked by default, as in Django.
        assertThrows(full, try db.schemaEditor { try $0.createModel(self.author, in: self.state(self.author)) })
        // The opt-in scope leaves tables alone that the session neither touched nor refer to one it touched.
        XCTAssertNoThrow(try db.schemaEditor(foreignKeyCheck: .affectedTables) { editor in
            try editor.createModel(self.author, in: self.state(self.author))
            XCTAssertEqual(["schema_author"], editor.affectedTables)
        })
        resetTrace()
        XCTAssertNoThrow(try db.schemaEditor(foreignKeyCheck: .affectedTables) { _ in })
        XCTAssertEqual([], executed(startingWith: "PRAGMA foreign_key_check"))
        // A table that refers to an affected table is checked.
        assertThrows(full, try db.schemaEditor(foreignKeyCheck: .affectedTables) { $0.noteAffected("PARENT") })
        // Arbitrary SQL may have touched anything.
        assertThrows(full, try db.schemaEditor(foreignKeyCheck: .affectedTables) { $0.noteArbitrarySQL() })
        resetTrace()
        XCTAssertNoThrow(try db.schemaEditor(foreignKeyCheck: .affectedTables) { editor in
            try editor.deleteModel(self.author)
        })
        XCTAssertEqual([], executed(startingWith: "PRAGMA foreign_key_check"))
    }

    // MARK: - execute

    func test_execute_bindsValues() throws {
        try create(author)
        try edit { editor in
            try editor.execute("INSERT INTO schema_author (name, height, weight) VALUES (?, ?, ?)", ["it's", nil, 7])
            try editor.execute("INSERT INTO schema_author (name) VALUES ('plain')")
            try editor.execute("INSERT INTO schema_author (name) VALUES ('empty')", [])
        }
        XCTAssertEqual([["1", "'it''s'", "NULL", "7"], ["2", "'plain'", "NULL", "NULL"], ["3", "'empty'", "NULL", "NULL"]],
                       try rows("schema_author"))
    }

    func test_execute_refusesBindingsThatDoNotMatch() throws {
        struct Strange: Binding {}
        try create(author)
        try edit { editor in
            assertThrows("1 values expected, 0 passed to: INSERT INTO schema_author (name) VALUES (?)",
                         try editor.execute("INSERT INTO schema_author (name) VALUES (?)"))
            assertThrows("1 values expected, 2 passed to: INSERT INTO schema_author (name) VALUES (?)",
                         try editor.execute("INSERT INTO schema_author (name) VALUES (?)", ["a", "b"]))
            assertThrows("A value of a type SQLite cannot bind was passed to: INSERT INTO schema_author (name) VALUES (?)",
                         try editor.execute("INSERT INTO schema_author (name) VALUES (?)", [Strange()]))
            XCTAssertThrowsError(try editor.execute("NOT SQL")) { XCTAssertTrue($0 is SQLite.Result) }
        }
        XCTAssertEqual([], try rows("schema_author"))
    }

    func test_execute_collectsInsteadOfExecuting() throws {
        struct Strange: Binding {}
        try create(author)
        resetTrace()
        let statements = try collected { editor in
            XCTAssertTrue(editor.collectSQL)
            try editor.execute("INSERT INTO schema_author (name, height) VALUES (?, ?)", ["it's", nil])
            try editor.execute("DELETE FROM schema_author;  ")
            try editor.execute("SELECT '?'")
            try editor.execute("SELECT 1", [])
            assertThrows("1 values expected, 0 passed to: SELECT ?", try editor.execute("SELECT ?", []))
            assertThrows("A value of a type SQLite cannot bind was passed to: SELECT ?",
                         try editor.execute("SELECT ?", [Strange()]))
            try editor.atomically { try editor.execute("SELECT 2") }
        }
        XCTAssertEqual(["INSERT INTO schema_author (name, height) VALUES ('it''s', NULL);", "DELETE FROM schema_author;  ",
                        "SELECT '?';", "SELECT 1;", "SELECT 2;"], statements)
        XCTAssertEqual([], self.statements)
        XCTAssertEqual([], transactionControl)
    }

    func test_collecting_defersIndexesToTheEndAndTouchesNothing() throws {
        let state = state(author, book)
        let statements = try collected { editor in
            try editor.createModel(author, in: state)
            try editor.createModel(book, in: state)
        }
        XCTAssertEqual(4, statements.count)
        XCTAssertTrue(statements[0].hasPrefix("CREATE TABLE \"schema_author\" (") && statements[0].hasSuffix(");"))
        XCTAssertEqual("CREATE INDEX \"schema_book_title_2dfb2dff\" ON \"schema_book\" (\"title\");", statements[3])
        XCTAssertEqual([], try tableNames())
    }

    // MARK: - atomically

    func test_atomically_opensATransactionOfItsOwn() throws {
        try edit(atomic: false) { editor in
            try editor.atomically { try editor.createModel(author, in: state(author)) }
            XCTAssertThrowsError(try editor.atomically {
                try editor.createModel(tag, in: state(tag))
                throw SomeError()
            })
            XCTAssertEqual(7, try editor.atomically { 7 })
        }
        XCTAssertEqual(["schema_author"], try tableNames())
        XCTAssertEqual(["BEGIN", "COMMIT", "BEGIN", "ROLLBACK", "BEGIN", "COMMIT"], transactionControl)
    }

    func test_atomically_nestsAsASavepoint() throws {
        try edit { editor in
            try editor.atomically { try editor.createModel(author, in: state(author)) }
            XCTAssertThrowsError(try editor.atomically {
                try editor.createModel(tag, in: state(tag))
                throw SomeError()
            })
        }
        XCTAssertEqual(["schema_author"], try tableNames())
        XCTAssertEqual(["BEGIN", "SAVEPOINT ztron_schema_editor", "RELEASE SAVEPOINT ztron_schema_editor",
                        "SAVEPOINT ztron_schema_editor", "ROLLBACK TO SAVEPOINT ztron_schema_editor",
                        "RELEASE SAVEPOINT ztron_schema_editor", "COMMIT"], transactionControl)
    }
}
