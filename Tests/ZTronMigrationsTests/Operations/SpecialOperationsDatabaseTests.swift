import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, the database halves of:
//   tests/migrations/test_operations.py
//     test_run_sql, test_run_sql_params, test_run_sql_noop,
//     test_run_sql_add_missing_semicolon_on_collect_sql                 -> RunSQLDatabaseTests
//     test_run_python, test_run_python_noop                             -> RunSwiftDatabaseTests
//     test_separate_database_and_state                                  -> SeparateDatabaseAndStateDatabaseTests
//     test_run_python_atomic                                            -> MigrationApplyTests (MigrationRunningTests.swift)
//   tests/migrations/test_multidb.py
//     test_run_sql_migrate_nothing_router, ..._foo_router_without_hints, ..._foo_router_with_hints,
//     test_run_python_migrate_nothing_router, ..._foo_router_without_hints, ..._foo_router_with_hints
// Not applicable: test_run_python_related_assignment and the model-inheritance part of test_run_python
// (ORM: they test rendered model classes). test_separate_database_and_state2, whose database operations
// are CreateModel and DeleteModel, is in OperationsIntegrationTests.

/// A database with Django's `Pony` test table, and the state that describes it.
class PonyTestCase: MigrationTestCase {
    let app = "test_app"

    var state: ProjectState {
        let pony = Model("Pony")
            .field("id", .auto())
            .field("pink", .integer().default(3))
            .field("weight", .float())
            .with { $0.appLabel = app }
        return ProjectState(models: [pony])
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try db.execute("""
            CREATE TABLE "test_app_pony" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL,
                "pink" integer NOT NULL DEFAULT 3, "weight" real NOT NULL)
            """)
    }

    func count(_ sql: String) throws -> Int64 {
        try XCTUnwrap(db.scalar(sql) as? Int64)
    }

    var ponies: Int64 {
        (try? count("SELECT count(*) FROM test_app_pony")) ?? -1
    }

    /// Runs one database call of an operation in a session of its own.
    func runOperation(_ operation: any MigrationOperation, backwards: Bool = false,
                      routing: MigrationRouting = MigrationRouting(),
                      foreignKeyCheck: ForeignKeyCheck = .full) throws {
        try db.schemaEditor(routing: routing, foreignKeyCheck: foreignKeyCheck) { editor in
            if backwards {
                try operation.databaseBackwards(app, editor, from: state, to: state)
            } else {
                try operation.databaseForwards(app, editor, from: state, to: state)
            }
        }
    }

    /// The SQL one database call of an operation would run.
    func collect(_ operation: any MigrationOperation, backwards: Bool = false) throws -> [String] {
        try db.schemaEditor(collectSQL: true) { editor in
            if backwards {
                try operation.databaseBackwards(app, editor, from: state, to: state)
            } else {
                try operation.databaseForwards(app, editor, from: state, to: state)
            }
            return editor.collectedSQL
        }
    }
}

class RunSQLDatabaseTests: PonyTestCase {
    private let script = RunSQL(
        // A multi-line script with a comment, and two statements on one line, to test splitting.
        sql: .script("""
            CREATE TABLE i_love_ponies (id int, special_thing varchar(15));
            INSERT INTO i_love_ponies (id, special_thing) VALUES (1, 'i love ponies'); -- this is magic!
            INSERT INTO i_love_ponies (id, special_thing) VALUES (2, 'i love django');
            UPDATE i_love_ponies SET special_thing = 'Ponies' WHERE special_thing LIKE '%ponies';\
            UPDATE i_love_ponies SET special_thing = 'Django' WHERE special_thing LIKE '%django';
            """),
        reverseSQL: .script("DELETE FROM i_love_ponies WHERE special_thing LIKE '%Django%';" +
            "DELETE FROM i_love_ponies WHERE special_thing LIKE '%Ponies%';" +
            "DROP TABLE i_love_ponies")
    )

    func test_databaseForwards_runsEveryStatementOfAScript() throws {
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
        try runOperation(script)
        XCTAssertTrue(try tableNames().contains("i_love_ponies"))
        XCTAssertEqual(2, try count("SELECT COUNT(*) FROM i_love_ponies"))
        XCTAssertEqual(1, try count("SELECT COUNT(*) FROM i_love_ponies WHERE special_thing = 'Django'"))
        XCTAssertEqual(1, try count("SELECT COUNT(*) FROM i_love_ponies WHERE special_thing = 'Ponies'"))
    }

    func test_databaseBackwards_runsTheReverseScript() throws {
        try runOperation(script)
        XCTAssertTrue(script.reversible)
        try runOperation(script, backwards: true)
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
    }

    func test_collect_listsTheStatementsOneByOneWithoutComments() throws {
        XCTAssertEqual([
            "CREATE TABLE i_love_ponies (id int, special_thing varchar(15));",
            "INSERT INTO i_love_ponies (id, special_thing) VALUES (1, 'i love ponies');",
            "INSERT INTO i_love_ponies (id, special_thing) VALUES (2, 'i love django');",
            "UPDATE i_love_ponies SET special_thing = 'Ponies' WHERE special_thing LIKE '%ponies';",
            "UPDATE i_love_ponies SET special_thing = 'Django' WHERE special_thing LIKE '%django';"
        ], try collect(script))
        XCTAssertEqual([
            "DELETE FROM i_love_ponies WHERE special_thing LIKE '%Django%';",
            "DELETE FROM i_love_ponies WHERE special_thing LIKE '%Ponies%';",
            "DROP TABLE i_love_ponies;"
        ], try collect(script, backwards: true))
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
    }

    func test_collect_addsAMissingSemicolonOnce() throws {
        for sql in ["INSERT INTO test_app_pony (pink, weight) VALUES (1, 1);\n",
                    "INSERT INTO test_app_pony (pink, weight) VALUES (1, 1)\n"] {
            let collected = try collect(RunSQL(sql: .script(sql), reverseSQL: .noop)).joined(separator: "\n")
            XCTAssertEqual(1, collected.filter { $0 == ";" }.count, sql)
        }
        XCTAssertEqual(0, ponies)
    }

    func test_statements_runWithTheirBindings() throws {
        let table = RunSQL(sql: .statements([SQLStatement("CREATE TABLE i_love_ponies (id int, special_thing varchar(15));")]),
                           reverseSQL: .statements([SQLStatement("DROP TABLE i_love_ponies")]))
        let rows = RunSQL(
            sql: .statements([
                SQLStatement("INSERT INTO i_love_ponies (id, special_thing) VALUES (1, 'Django');"),
                SQLStatement("INSERT INTO i_love_ponies (id, special_thing) VALUES (2, ?);", ["Ponies"]),
                SQLStatement("INSERT INTO i_love_ponies (id, special_thing) VALUES (?, ?);", [3, "Python"])
            ]),
            reverseSQL: .statements([
                SQLStatement("DELETE FROM i_love_ponies WHERE special_thing = 'Django';"),
                SQLStatement("DELETE FROM i_love_ponies WHERE special_thing = 'Ponies';"),
                SQLStatement("DELETE FROM i_love_ponies WHERE id = ? OR special_thing = ?;", [3, "Python"])
            ])
        )
        try runOperation(table)
        try runOperation(rows)
        XCTAssertEqual(3, try count("SELECT COUNT(*) FROM i_love_ponies"))
        XCTAssertEqual(1, try count("SELECT COUNT(*) FROM i_love_ponies WHERE id = 3 AND special_thing = 'Python'"))
        try runOperation(rows, backwards: true)
        XCTAssertEqual(0, try count("SELECT COUNT(*) FROM i_love_ponies"))
        try runOperation(table, backwards: true)
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
    }

    func test_statements_areCollectedWithTheirBindingsInlined() throws {
        let operation = RunSQL(sql: .statements([
            SQLStatement("INSERT INTO test_app_pony (pink, weight) VALUES (?, ?)", [7, 1.5])
        ]))
        XCTAssertEqual(["INSERT INTO test_app_pony (pink, weight) VALUES (7, 1.5);"], try collect(operation))
    }

    func test_statements_refuseAWrongNumberOfBindings() {
        let operation = RunSQL(sql: .statements([
            SQLStatement("INSERT INTO test_app_pony (pink, weight) VALUES (?, ?)", [7])
        ]))
        XCTAssertThrowsError(try runOperation(operation)) { error in
            guard case .binding? = error as? MigrationError else {
                return XCTFail("expected MigrationError.binding, got \(error)")
            }
        }
        XCTAssertEqual(0, ponies)
    }

    func test_statements_refuseTwoStatementsInOneText() {
        let operation = RunSQL(sql: .statements([
            SQLStatement("INSERT INTO test_app_pony (pink, weight) VALUES (?, 1); DELETE FROM test_app_pony", [7])
        ]))
        assertThrows("You can only execute one statement at a time: INSERT INTO test_app_pony (pink, weight) " +
                     "VALUES (?, 1); DELETE FROM test_app_pony", try runOperation(operation))
        XCTAssertEqual(0, ponies)
    }

    func test_script_refusesAPlaceholderBecauseItHasNoBindings() {
        XCTAssertThrowsError(try runOperation(RunSQL(sql: .script("INSERT INTO test_app_pony (pink, weight) VALUES (?, 1)")))) {
            guard case .binding? = $0 as? MigrationError else {
                return XCTFail("expected MigrationError.binding, got \($0)")
            }
        }
    }

    /// A history whose second migration runs typed statements: the guide's `GALLERY` and one row.
    private var typedHistory: Migrator {
        let galleries = Table("GALLERY"), title = SQLite.Expression<String>("title")
        return Migrator().app(
            "ztron",
            Migration("0001_initial").initial()
                .createModel(Model("Gallery").table("GALLERY").field("id", .auto()).field("title", Field(String.self))),
            Migration("0002_welcome").after("0001_initial")
                .runSQL(statements: galleries.insert(title <- "Welcome"), galleries.insert(title <- "it's"),
                        reverse: [galleries.filter(title == "Welcome" || title == "it's").delete()])
        )
    }

    // §6.1: typed statements migrate with their values bound, and their reverse unapplies them.
    func test_runSQL_runsTypedStatementsAndTheirReverse() throws {
        _ = try typedHistory.migrate(db)
        XCTAssertEqual(["'Welcome'", "'it''s'"], try rows("GALLERY", orderBy: "id").map { $0[1] })
        _ = try typedHistory.migrate(db, "ztron", to: "0001_initial")
        XCTAssertEqual([], try rows("GALLERY"))
    }

    // §6.1: sqlmigrate shows typed statements with their values inlined, in both directions.
    func test_runSQL_collectsTypedStatementsWithTheirValues() throws {
        let forwards = try typedHistory.sql(db, "ztron", "0002_welcome")
        XCTAssertTrue(forwards.contains("INSERT INTO \"GALLERY\" (\"title\") VALUES ('Welcome');"), forwards)
        XCTAssertTrue(forwards.contains("INSERT INTO \"GALLERY\" (\"title\") VALUES ('it''s');"), forwards)
        let backwards = try typedHistory.sql(db, "ztron", "0002_welcome", backwards: true)
        XCTAssertTrue(backwards.contains("DELETE FROM \"GALLERY\" WHERE ((\"title\" = 'Welcome') OR (\"title\" = 'it''s'));"),
                      backwards)
    }

    func test_noop_runsNothingInEitherDirection() throws {
        let operation = RunSQL(sql: .noop, reverseSQL: .noop)
        XCTAssertEqual([], try collect(operation))
        XCTAssertEqual([], try collect(operation, backwards: true))
        try runOperation(operation)
        try runOperation(operation, backwards: true)
        XCTAssertEqual(0, ponies)
    }

    func test_databaseBackwards_withoutReverseSQLRunsNothing() {
        let operation = RunSQL(sql: .script("INSERT INTO test_app_pony (pink, weight) VALUES (1, 1)"))
        assertThrows("You cannot reverse this operation", try runOperation(operation, backwards: true))
        XCTAssertEqual(0, ponies)
    }

    private let insert = """
        INSERT INTO test_app_pony (pink, weight) VALUES (1, 3.55);
        INSERT INTO test_app_pony (pink, weight) VALUES (3, 5.0);
        """

    func test_router_thatMigratesNothingSkipsTheSQL() throws {
        try runOperation(RunSQL(sql: .script(insert)), routing: MigrationRouting(routers: [MigrateNothingRouter()]))
        XCTAssertEqual(0, ponies)
    }

    func test_router_isNotSatisfiedWithoutHints() throws {
        try runOperation(RunSQL(sql: .script(insert)), routing: MigrationRouting(routers: [MigrateWhenFooRouter()]))
        XCTAssertEqual(0, ponies)
    }

    func test_router_seesTheHints() throws {
        let routing = MigrationRouting(routers: [MigrateWhenFooRouter()])
        try runOperation(RunSQL(sql: .script(insert), hints: ["foo": "True"]), routing: routing)
        XCTAssertEqual(2, ponies)
    }

    func test_router_isAskedBeforeTheReverseSQLToo() throws {
        let operation = RunSQL(sql: .noop, reverseSQL: .script(insert))
        try runOperation(operation, backwards: true, routing: MigrationRouting(routers: [MigrateNothingRouter()]))
        XCTAssertEqual(0, ponies)
        try runOperation(operation, backwards: true)
        XCTAssertEqual(2, ponies)
    }

    func test_foreignKeyCheck_coversTheWholeDatabaseAfterRawSQL() throws {
        try db.execute("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES parent (id));
            """)
        // The editor did not build this statement, so it cannot tell which tables it touched.
        let operation = RunSQL(sql: .script("INSERT INTO child VALUES (1, 99)"))
        XCTAssertThrowsError(try runOperation(operation, foreignKeyCheck: .affectedTables)) { error in
            guard case .integrity? = error as? MigrationError else {
                return XCTFail("expected MigrationError.integrity, got \(error)")
            }
        }
        XCTAssertEqual(0, try count("SELECT count(*) FROM child"))
        // The same statement from an operation that does not say so slips through the narrow check.
        try runOperation(Probe(label: "silent", statement: "INSERT INTO child VALUES (1, 99)"), foreignKeyCheck: .affectedTables)
        XCTAssertEqual(1, try count("SELECT count(*) FROM child"))
    }
}

class RunSwiftDatabaseTests: PonyTestCase {
    private struct Hated: Error, Equatable {}

    private static let createPonies = MigrationCode("Ponies.create") { context in
        let pony = try context.table("Pony")
        let pink: SQLite.Expression<Int> = try context.column("Pony", "pink")
        let weight: SQLite.Expression<Double> = try context.column("Pony", "weight")
        _ = try context.connection.run(pony.insert(pink <- 1, weight <- 3.55))
        _ = try context.connection.run(pony.insert(weight <- 5))
    }

    private static let deletePonies = MigrationCode("Ponies.delete") { context in
        let pony = try context.table("Pony")
        let weight: SQLite.Expression<Double> = try context.column("Pony", "weight")
        _ = try context.connection.run(pony.filter(weight == 3.55 || weight == 5).delete())
    }

    func test_databaseForwards_runsTheCodeWithTheHistoricalSchema() throws {
        let operation = RunSwift(code: Self.createPonies, reverseCode: Self.deletePonies)
        XCTAssertEqual(0, ponies)
        try runOperation(operation)
        XCTAssertEqual(2, ponies)
        XCTAssertEqual(1, try count("SELECT count(*) FROM test_app_pony WHERE pink = 1 AND weight = 3.55"))
        XCTAssertEqual(1, try count("SELECT count(*) FROM test_app_pony WHERE pink = 3 AND weight = 5"))
    }

    func test_databaseBackwards_runsTheReverseCode() throws {
        let operation = RunSwift(code: Self.createPonies, reverseCode: Self.deletePonies)
        try runOperation(operation)
        XCTAssertTrue(operation.reversible)
        try runOperation(operation, backwards: true)
        XCTAssertEqual(0, ponies)
    }

    func test_databaseBackwards_withoutReverseCodeRunsNothing() throws {
        let operation = RunSwift(code: Self.createPonies)
        XCTAssertFalse(operation.reversible)
        try runOperation(operation)
        assertThrows("You cannot reverse this operation", try runOperation(operation, backwards: true))
        XCTAssertEqual(2, ponies)
    }

    func test_code_getsTheFromStateInBothDirections() throws {
        let seen = CallLog()
        let code = MigrationCode("Ponies.look") { context in
            seen.record(context.appLabel + ":" + modelNames(context.state).joined(separator: ","))
        }
        let operation = RunSwift(code: code, reverseCode: code)
        let with = state
        try db.schemaEditor { editor in
            try operation.databaseForwards(app, editor, from: with, to: ProjectState())
            try operation.databaseBackwards(app, editor, from: with, to: ProjectState())
        }
        XCTAssertEqual(["test_app:Pony", "test_app:Pony"], seen.all)
    }

    func test_code_errorsPassThroughAndRollTheSessionBack() {
        let code = MigrationCode("Ponies.hate") { context in
            _ = try context.connection.run("INSERT INTO test_app_pony (pink, weight) VALUES (1, 3.55)")
            throw Hated()
        }
        XCTAssertThrowsError(try runOperation(RunSwift(code: code))) { error in
            XCTAssertEqual(Hated(), error as? Hated)
        }
        XCTAssertEqual(0, ponies)
    }

    func test_noop_runsInBothDirections() throws {
        let operation = RunSwift(code: .noop, reverseCode: .noop)
        try runOperation(operation)
        try runOperation(operation, backwards: true)
        XCTAssertEqual(0, ponies)
    }

    func test_context_executeIsCollectedWhenTheEditorCollects() throws {
        let code = MigrationCode("Ponies.execute") { context in
            try context.execute("INSERT INTO test_app_pony (pink, weight) VALUES (?, ?)", [1, 3.55])
        }
        XCTAssertEqual(["INSERT INTO test_app_pony (pink, weight) VALUES (1, 3.55);"], try collect(RunSwift(code: code)))
        XCTAssertEqual(0, ponies)
        try runOperation(RunSwift(code: code))
        XCTAssertEqual(1, ponies)
    }

    func test_router_thatMigratesNothingSkipsTheCode() throws {
        try runOperation(RunSwift(code: Self.createPonies), routing: MigrationRouting(routers: [MigrateNothingRouter()]))
        XCTAssertEqual(0, ponies)
    }

    func test_router_isNotSatisfiedWithoutHints() throws {
        try runOperation(RunSwift(code: Self.createPonies), routing: MigrationRouting(routers: [MigrateWhenFooRouter()]))
        XCTAssertEqual(0, ponies)
    }

    func test_router_seesTheHints() throws {
        let routing = MigrationRouting(routers: [MigrateWhenFooRouter()])
        try runOperation(RunSwift(code: Self.createPonies, hints: ["foo": "True"]), routing: routing)
        XCTAssertEqual(2, ponies)
    }

    func test_router_isAskedBeforeTheReverseCodeToo() throws {
        let operation = RunSwift(code: .noop, reverseCode: Self.createPonies)
        try runOperation(operation, backwards: true, routing: MigrationRouting(routers: [MigrateNothingRouter()]))
        XCTAssertEqual(0, ponies)
    }

    func test_foreignKeyCheck_coversTheWholeDatabaseAfterCodeButNotAfterNoop() throws {
        try db.execute("""
            CREATE TABLE parent (id INTEGER PRIMARY KEY);
            CREATE TABLE child (id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES parent (id));
            INSERT INTO child VALUES (1, 99);
            """)
        // The violation is already there. Doing nothing does not make the session look for it.
        try runOperation(RunSwift(code: .noop), foreignKeyCheck: .affectedTables)
        // Code may have changed any row, so afterwards the whole database is checked.
        let idle = MigrationCode("Ponies.idle") { _ in }
        XCTAssertThrowsError(try runOperation(RunSwift(code: idle), foreignKeyCheck: .affectedTables)) { error in
            guard case .integrity? = error as? MigrationError else {
                return XCTFail("expected MigrationError.integrity, got \(error)")
            }
        }
    }
}

class SeparateDatabaseAndStateDatabaseTests: PonyTestCase {
    func test_databaseForwardsAndBackwards_runOnlyTheDatabaseOperations() throws {
        let operation = SeparateDatabaseAndState(
            databaseOperations: [RunSQL(sql: .script("CREATE TABLE i_love_ponies (id int, special_thing int);"),
                                        reverseSQL: .script("DROP TABLE i_love_ponies;"))],
            stateOperations: [StubCreateModel(model: probeModel("SomethingElse"))]
        )
        var newState = state
        try operation.stateForwards(app, &newState)
        XCTAssertEqual(1, try newState.model(app, "somethingelse").fields.count)
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
        try db.schemaEditor { editor in
            try operation.databaseForwards(app, editor, from: state, to: newState)
        }
        XCTAssertTrue(try tableNames().contains("i_love_ponies"))
        XCTAssertFalse(try tableNames().contains("test_app_somethingelse"))
        XCTAssertTrue(operation.reversible)
        try db.schemaEditor { editor in
            try operation.databaseBackwards(app, editor, from: newState, to: state)
        }
        XCTAssertFalse(try tableNames().contains("i_love_ponies"))
    }

    func test_collect_listsTheStatementsOfTheDatabaseOperations() throws {
        let operation = SeparateDatabaseAndState(databaseOperations: [
            RunSQL(sql: .script("CREATE TABLE a (x int); CREATE TABLE b (y int)"), reverseSQL: .script("DROP TABLE a")),
            RunSQL(sql: .script("CREATE TABLE c (z int)"), reverseSQL: .noop)
        ])
        XCTAssertEqual(["CREATE TABLE a (x int);", "CREATE TABLE b (y int);", "CREATE TABLE c (z int);"],
                       try collect(operation))
        XCTAssertEqual(["DROP TABLE a;"], try collect(operation, backwards: true))
    }
}
