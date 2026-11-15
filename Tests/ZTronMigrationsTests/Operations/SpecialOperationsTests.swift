import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py (OperationTests), the parts that do
// not need a database:
//   test_separate_database_and_state, test_separate_database_and_state2  -> SeparateDatabaseAndStateTests
//   test_run_sql (description, state, reversibility, elidable reduction) -> RunSQLTests
//   test_run_sql_backward_reverse_sql_required                           -> RunSQLTests
//   test_run_python (description, state, reversibility, reduction)       -> RunSwiftTests
// The database halves of these tests are in SpecialOperationsDatabaseTests.swift.
// Not applicable: test_run_sql_params_invalid (PYTHON: a statement and its bindings are a typed pair
// here), test_run_python_invalid_reverse_code and the "can't use a string" part of test_run_python
// (PYTHON: the code is typed), the deconstruction assertions (the writer has its own tests).

class SeparateDatabaseAndStateTests: MigrationTestCase {
    private let app = "test_separatedatabaseandstate"

    func test_describe_namesTheCombination() {
        let operation = SeparateDatabaseAndState()
        XCTAssertEqual("Custom state/database change combination", operation.describe())
        XCTAssertEqual("? Custom state/database change combination", operation.formattedDescription())
        XCTAssertEqual(.mixed, operation.category)
        XCTAssertTrue(operation.reversible)
        XCTAssertTrue(operation.reducesToSQL)
        XCTAssertEqual(false, operation.atomic)
        XCTAssertFalse(operation.elidable)
        XCTAssertNil(operation.migrationNameFragment)
    }

    func test_stateForwards_appliesOnlyTheStateOperations() throws {
        let operation = SeparateDatabaseAndState(
            databaseOperations: [Probe(label: "db", model: probeModel("ILovePonies"))],
            stateOperations: [StubCreateModel(model: probeModel("SomethingElse"))]
        )
        var state = ProjectState()
        try operation.stateForwards(app, &state)
        XCTAssertEqual(["SomethingElse"], modelNames(state))
        XCTAssertEqual(1, try state.model(app, "somethingelse").fields.count)
    }

    func test_stateForwards_appliesTheStateOperationsInOrder() throws {
        let operation = SeparateDatabaseAndState(stateOperations: [
            StubCreateModel(model: probeModel("SomethingElse")),
            StubDeleteModel(name: "SomethingElse"),
            StubCreateModel(model: probeModel("SomethingCompletelyDifferent"))
        ])
        var state = ProjectState()
        try operation.stateForwards(app, &state)
        XCTAssertEqual(["SomethingCompletelyDifferent"], modelNames(state))
    }

    func test_databaseForwards_computesTheStatesFromTheDatabaseOperations() throws {
        let log = CallLog()
        let operation = SeparateDatabaseAndState(
            databaseOperations: [
                Probe(label: "one", model: probeModel("ILovePonies"), log: log),
                Probe(label: "two", model: probeModel("ILoveMorePonies"), log: log),
                Probe(label: "three", log: log)
            ],
            stateOperations: [StubCreateModel(model: probeModel("SomethingElse"))]
        )
        let from = ProjectState(models: [probeModel("Pony").with { $0.appLabel = app }])
        var to = from
        try operation.stateForwards(app, &to)
        try operation.databaseForwards(app, SchemaEditor(connection: db), from: from, to: to)
        XCTAssertEqual([
            "forwards one [Pony]->[Pony,ILovePonies]",
            "forwards two [Pony,ILovePonies]->[Pony,ILovePonies,ILoveMorePonies]",
            "forwards three [Pony,ILovePonies,ILoveMorePonies]->[Pony,ILovePonies,ILoveMorePonies]"
        ], log.all)
    }

    func test_databaseBackwards_runsTheDatabaseOperationsInReverseWithTheirStates() throws {
        let log = CallLog()
        let operation = SeparateDatabaseAndState(
            databaseOperations: [
                Probe(label: "one", model: probeModel("ILovePonies"), log: log),
                Probe(label: "two", model: probeModel("ILoveMorePonies"), log: log),
                Probe(label: "three", log: log)
            ],
            stateOperations: [StubCreateModel(model: probeModel("SomethingElse"))]
        )
        let before = ProjectState(models: [probeModel("Pony").with { $0.appLabel = app }])
        var after = before
        try operation.stateForwards(app, &after)
        try operation.databaseBackwards(app, SchemaEditor(connection: db), from: after, to: before)
        XCTAssertEqual([
            "backwards three [Pony,ILovePonies,ILoveMorePonies]->[Pony,ILovePonies,ILoveMorePonies]",
            "backwards two [Pony,ILovePonies,ILoveMorePonies]->[Pony,ILovePonies]",
            "backwards one [Pony,ILovePonies]->[Pony]"
        ], log.all)
    }

    func test_databaseBackwards_failsWhereAnInnerOperationCannotBeReversed() {
        let log = CallLog()
        let operation = SeparateDatabaseAndState(databaseOperations: [
            RunSQL(sql: .script("SELECT 1")),
            Probe(label: "last", log: log)
        ])
        XCTAssertTrue(operation.reversible)
        assertThrows("You cannot reverse this operation",
                     try operation.databaseBackwards(app, SchemaEditor(connection: db), from: ProjectState(),
                                                     to: ProjectState()))
        XCTAssertEqual(["backwards last []->[]"], log.all)
    }

    func test_validate_checksBothLists() {
        XCTAssertNoThrow(try SeparateDatabaseAndState(databaseOperations: [Probe(label: "a")]).validate())
        assertThrows("StubInvalid is not a valid operation.",
                     try SeparateDatabaseAndState(databaseOperations: [StubInvalid()]).validate())
        assertThrows("StubInvalid is not a valid operation.",
                     try SeparateDatabaseAndState(stateOperations: [StubInvalid()]).validate())
    }

    func test_description_listsBothListsLikeDjangosRepr() {
        XCTAssertEqual("<SeparateDatabaseAndState >", SeparateDatabaseAndState().description)
        let operation = SeparateDatabaseAndState(databaseOperations: [RunSQL(sql: .script("SELECT 1"))],
                                                 stateOperations: [Probe(label: "a"), Probe(label: "b")])
        XCTAssertEqual("<SeparateDatabaseAndState  database_operations=[<RunSQL 'SELECT 1'>], " +
                       "state_operations=[<Probe a>, <Probe b>]>", operation.description)
    }

    func test_reduce_followsTheElidableRule() {
        let operation = SeparateDatabaseAndState()
        guard case .blocked = operation.reduce(operation, app) else { return XCTFail("expected blocked") }
        guard case .replace(let kept) = operation.reduce(Probe(label: "gone", isElidable: true), app) else {
            return XCTFail("expected replace")
        }
        XCTAssertTrue(sameOperations([operation], kept))
    }
}

class RunSQLTests: MigrationTestCase {
    private let app = "test_runsql"

    func test_describe_isDjangos() {
        let operation = RunSQL(sql: .script("SELECT 1"))
        XCTAssertEqual("Raw SQL operation", operation.describe())
        XCTAssertEqual("s Raw SQL operation", operation.formattedDescription())
        XCTAssertEqual(.sql, operation.category)
        XCTAssertTrue(operation.reducesToSQL)
        XCTAssertEqual(false, operation.atomic)
        XCTAssertNil(operation.migrationNameFragment)
        XCTAssertTrue(operation.referencesModel("anything", app))
    }

    func test_stateForwards_appliesTheStateOperations() throws {
        let operation = RunSQL(sql: .script("CREATE TABLE i_love_ponies (id int)"),
                               stateOperations: [StubCreateModel(model: probeModel("SomethingElse"))])
        var state = ProjectState()
        try operation.stateForwards(app, &state)
        XCTAssertEqual(1, try state.model(app, "somethingelse").fields.count)
    }

    func test_stateForwards_doesNothingWithoutStateOperations() throws {
        let before = ProjectState(models: [probeModel("Pony").with { $0.appLabel = app }])
        var state = before
        try RunSQL(sql: .script("SELECT 1")).stateForwards(app, &state)
        XCTAssertEqual(before, state)
    }

    func test_reversible_needsReverseSQL() {
        XCTAssertFalse(RunSQL(sql: .script("SELECT 1")).reversible)
        XCTAssertTrue(RunSQL(sql: .script("SELECT 1"), reverseSQL: .noop).reversible)
        XCTAssertTrue(RunSQL(sql: .script("SELECT 1"), reverseSQL: .statements([SQLStatement("SELECT 2")])).reversible)
    }

    func test_databaseBackwards_requiresReverseSQL() {
        assertThrows("You cannot reverse this operation",
                     try RunSQL(sql: .noop).databaseBackwards(app, SchemaEditor(connection: db), from: ProjectState(),
                                                              to: ProjectState()))
        XCTAssertThrowsError(try RunSQL(sql: .noop).databaseBackwards(app, SchemaEditor(connection: db),
                                                                      from: ProjectState(), to: ProjectState())) {
            XCTAssertEqual(.irreversible("You cannot reverse this operation"), $0 as? MigrationError)
        }
    }

    func test_reduce_givesWayOnlyWhenElidable() {
        let operation = RunSQL(sql: .script("CREATE TABLE i_love_ponies (id int)"), reverseSQL: .script("DROP TABLE x"))
        guard case .blocked = operation.reduce(operation, app) else { return XCTFail("expected blocked") }
        let elidable = RunSQL(sql: .script("SELECT 1 FROM void;"), elidable: true)
        XCTAssertTrue(elidable.elidable)
        guard case .replace(let kept) = elidable.reduce(operation, app) else { return XCTFail("expected replace") }
        XCTAssertTrue(sameOperations([operation], kept))
        guard case .replace(let other) = operation.reduce(elidable, app) else { return XCTFail("expected replace") }
        XCTAssertTrue(sameOperations([operation], other))
    }

    func test_validate_checksTheStateOperations() {
        XCTAssertNoThrow(try RunSQL(sql: .script("SELECT 1"), stateOperations: [Probe(label: "a")]).validate())
        assertThrows("StubInvalid is not a valid operation.",
                     try RunSQL(sql: .script("SELECT 1"), stateOperations: [StubInvalid()]).validate())
    }

    func test_validate_takesSQLWithBindingsOneStatementAtATime() {
        let two = SQLStatement("UPDATE t SET a = ?; UPDATE t SET b = ?", [1, 2])
        XCTAssertNoThrow(try RunSQL(sql: .script("SELECT 1; SELECT 2"), reverseSQL: .noop).validate())
        XCTAssertNoThrow(try RunSQL(sql: .statements([SQLStatement("SELECT ?;", [1]), SQLStatement("", [])])).validate())
        assertThrows("You can only execute one statement at a time: UPDATE t SET a = ?; UPDATE t SET b = ?",
                     try RunSQL(sql: .statements([two])).validate())
        assertThrows("You can only execute one statement at a time: UPDATE t SET a = ?; UPDATE t SET b = ?",
                     try RunSQL(sql: .noop, reverseSQL: .statements([two])).validate())
    }

    func test_description_isDjangosReprOfThePositionalForm() {
        struct Strange: Binding {}
        XCTAssertEqual("<RunSQL 'DROP TABLE x'>", RunSQL(sql: .script("DROP TABLE x")).description)
        XCTAssertEqual("<RunSQL [('SELECT ?', [?])]>",
                       RunSQL(sql: .statements([SQLStatement("SELECT ?", [Strange()])])).description)
        XCTAssertEqual("<RunSQL \"SELECT 'a'\" reverse_sql=''>",
                       RunSQL(sql: .script("SELECT 'a'"), reverseSQL: .noop).description)
        XCTAssertEqual(
            "<RunSQL [('UPDATE t SET a = ? WHERE b = ?', [5, 'x']), ('SELECT 1', [])] reverse_sql='B', " +
                "state_operations=[<Probe a>], hints={'bar': '2', 'foo': '1'}, elidable=True>",
            RunSQL(sql: .statements([SQLStatement("UPDATE t SET a = ? WHERE b = ?", [5, "x"]), SQLStatement("SELECT 1")]),
                   reverseSQL: .script("B"), stateOperations: [Probe(label: "a")], hints: ["foo": "1", "bar": "2"],
                   elidable: true).description
        )
    }
}

// Ported from Django 6.1.3, tests/migrations/test_optimizer.py: test_optimize_elidable_operation,
// with the elidable operations Django's own squashes contain, RunSQL and RunPython, around
// operations that reduce with nothing.
class ElidableOptimizerTests: XCTestCase {
    func test_optimize_dropsElidableOperations() {
        let elidableSQL = RunSQL(sql: .script("UPDATE t SET a = 1"), reverseSQL: .noop, elidable: true)
        let elidableCode = RunSwift(code: MigrationCode("Backfill.ponies") { _ in }, reverseCode: .noop, elidable: true)
        let first = Probe(label: "first")
        let second = Probe(label: "second")
        let optimized = MigrationOptimizer.optimize([elidableSQL, first, elidableCode, second, elidableSQL], "app")
        XCTAssertTrue(sameOperations([first, second], optimized), "\(optimized)")
    }

    func test_optimize_keepsOperationsThatAreNotElidable() {
        let operations: [any MigrationOperation] = [
            RunSQL(sql: .script("UPDATE t SET a = 1")),
            Probe(label: "between"),
            RunSwift(code: MigrationCode("Backfill.ponies") { _ in }),
            SeparateDatabaseAndState(databaseOperations: [RunSQL(sql: .script("SELECT 1"), elidable: true)])
        ]
        XCTAssertTrue(sameOperations(operations, MigrationOptimizer.optimize(operations, "app")))
    }
}

class RunSwiftTests: MigrationTestCase {
    private let app = "test_runpython"
    private let code = MigrationCode("Backfill.ponies") { _ in }

    func test_describe_isDjangosWithSwiftForPython() {
        let operation = RunSwift(code: code, reverseCode: .noop)
        XCTAssertEqual("Raw Swift operation", operation.describe())
        XCTAssertEqual("p Raw Swift operation", operation.formattedDescription())
        XCTAssertEqual(.code, operation.category)
        XCTAssertFalse(operation.reducesToSQL)
        XCTAssertNil(operation.migrationNameFragment)
        XCTAssertTrue(operation.referencesModel("anything", app))
    }

    func test_stateForwards_doesNothing() throws {
        let before = ProjectState(models: [probeModel("Pony").with { $0.appLabel = app }])
        var state = before
        try RunSwift(code: code).stateForwards(app, &state)
        XCTAssertEqual(before, state)
    }

    func test_reversible_needsReverseCode() {
        XCTAssertFalse(RunSwift(code: code).reversible)
        XCTAssertTrue(RunSwift(code: code, reverseCode: .noop).reversible)
    }

    func test_atomic_isWhatWasGiven() {
        XCTAssertNil(RunSwift(code: code).atomic)
        XCTAssertEqual(true, RunSwift(code: code, atomic: true).atomic)
        XCTAssertEqual(false, RunSwift(code: code, atomic: false).atomic)
    }

    func test_databaseBackwards_requiresReverseCode() {
        XCTAssertThrowsError(try RunSwift(code: code).databaseBackwards(app, SchemaEditor(connection: db),
                                                                        from: ProjectState(), to: ProjectState())) {
            XCTAssertEqual(.irreversible("You cannot reverse this operation"), $0 as? MigrationError)
        }
    }

    func test_reduce_givesWayOnlyWhenElidable() {
        let operation = RunSwift(code: code)
        guard case .blocked = operation.reduce(operation, app) else { return XCTFail("expected blocked") }
        let elidable = RunSwift(code: code, elidable: true)
        XCTAssertTrue(elidable.elidable)
        guard case .replace(let kept) = elidable.reduce(operation, app) else { return XCTFail("expected replace") }
        XCTAssertTrue(sameOperations([operation], kept))
    }

    func test_description_showsTheCodeByName() {
        XCTAssertEqual("<RunSwift Backfill.ponies>", RunSwift(code: code).description)
        XCTAssertEqual("<RunSwift <closure>>", RunSwift(code: MigrationCode(anonymous: { _ in })).description)
        XCTAssertEqual(
            "<RunSwift Backfill.ponies reverse_code=MigrationCode.noop, atomic=False, hints={'foo': 'True'}, " +
                "elidable=True>",
            RunSwift(code: code, reverseCode: .noop, atomic: false, hints: ["foo": "True"], elidable: true).description
        )
        XCTAssertEqual("<RunSwift Backfill.ponies atomic=True>", RunSwift(code: code, atomic: true).description)
    }
}
