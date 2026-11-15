import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the database side of
// test_add_constraint, test_add_constraint_percent_escaping, test_add_or_constraint,
// test_add_constraint_combinable, test_remove_constraint, test_alter_constraint,
// test_add_partial_unique_constraint, test_remove_partial_unique_constraint,
// test_add_func_unique_constraint and test_remove_func_unique_constraint.
//
// Not ported, by reason:
//   BACKEND  test_add_deferred_unique_constraint, test_remove_deferred_unique_constraint,
//            test_add_covering_unique_constraint, test_remove_covering_unique_constraint: SQLite has
//            neither deferrable unique constraints nor covering indexes, and `Constraint` cannot
//            declare them

private typealias Fixtures = FieldOperationFixtures

private let swappedOut = MigrationRouting(swappables: ["TEST_SWAP_MODEL": "migrations.SomeFakeModel"])

class AddConstraintDatabaseTests: FieldOperationTestCase {
    func test_addConstraint_addsChecksAndRemovesThemAgain() throws {
        // Django: test_add_constraint
        let app = "test_addconstraint"
        let table = "test_addconstraint_pony"
        let greaterThan = AddConstraint(modelName: "Pony",
                                        constraint: .check("test_add_constraint_pony_pink_gt_2", Fixtures.pink > 2))
        let lessThan = AddConstraint(modelName: "Pony",
                                     constraint: .check("test_add_constraint_pony_pink_lt_100", Fixtures.pink < 100))
        let state = Fixtures.state(app, Fixtures.pony())
        let withOne = try forwards(greaterThan, app, state)
        let withBoth = try forwards(lessThan, app, withOne)
        XCTAssertEqual(1, try withOne.model(app, "pony").constraints.count)
        XCTAssertEqual(2, try withBoth.model(app, "pony").constraints.count)
        try createTables(state)
        let before = try schemaSnapshot()
        // Test the database alteration
        try apply(greaterThan, app, from: state, to: withOne)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)")
        try db.run("DELETE FROM \(table)")
        // Add another one.
        try apply(lessThan, app, from: withOne, to: withBoth)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)"))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (50, 1.0)")
        // Test reversal
        try unapply(lessThan, app, from: withBoth, to: withOne)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)"))
        try unapply(greaterThan, app, from: withOne, to: state)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)")
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertEqual(3, try rows(table).count)
    }

    func test_addConstraint_keepsPercentSignsInACheck() throws {
        // Django: test_add_constraint_percent_escaping
        let app = "add_constraint_string_quoting"
        let table = "add_constraint_string_quoting_author"
        let name = SQLite.Expression<String>("name")
        let surname = SQLite.Expression<String>("surname")
        let rebate = SQLite.Expression<String>("rebate")
        let author = Model("Author").field("id", .auto()).field("name", .char(100))
            .field("surname", .char(100).default("")).field("rebate", .char(100))
        var state = Fixtures.state(app, author)
        try createTables(state)
        // "%" generated in startswith lookup should be escaped in a way that is considered a leading wildcard.
        let startsWith = AddConstraint(modelName: "Author", constraint: .check("name_constraint", name.like("Albert%")))
        state = try applyAll([startsWith], app, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (name, surname, rebate) VALUES ('Artur', '', '')"))
        // Literal "%" should be escaped in a way that is not a considered a wildcard.
        let endsWith = AddConstraint(modelName: "Author",
                                     constraint: .check("rebate_constraint", rebate.like("%\\%", escape: "\\")))
        state = try applyAll([endsWith], app, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (name, surname, rebate) VALUES ('Albert', '', '10$')"))
        try db.run("INSERT INTO \(table) (name, surname, rebate) VALUES ('Albert', '', '10%')")
        // Right-hand-side baked "%" literals should not be used for parameters interpolation.
        let rightHandSide = AddConstraint(modelName: "Author",
                                          constraint: .check("name_constraint_rhs", !surname.like(name + "%")))
        state = try applyAll([rightHandSide], app, to: state)
        XCTAssertThrowsError(
            try db.run("INSERT INTO \(table) (name, surname, rebate) VALUES ('Albert', 'Alberto', '10%')")
        )
        XCTAssertEqual(3, try state.model(app, "author").constraints.count)
        XCTAssertEqual([["1", "'Albert'", "''", "'10%'"]], try rows(table))
    }

    func test_addConstraint_addsACheckWithAlternatives() throws {
        // Django: test_add_or_constraint
        let app = "test_addorconstraint"
        let table = "test_addorconstraint_pony"
        let condition = (Fixtures.pink > 2 && Fixtures.weight > 2) || Fixtures.weight < 0
        let operation = AddConstraint(modelName: "Pony", constraint: .check("add_constraint_or", condition))
        let state = Fixtures.state(app, Fixtures.pony())
        try createTables(state)
        try apply(operation, app, from: state, to: try forwards(operation, app, state))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (2, 3.0)"))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)"))
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, -1.0), (1, -1.0), (3, 3.0)")
    }

    func test_addConstraint_addsACheckThatComputes() throws {
        // Django: test_add_constraint_combinable
        let app = "test_addconstraint_combinable"
        let table = "test_addconstraint_combinable_book"
        let read = SQLite.Expression<Int>("read")
        let unread = SQLite.Expression<Int>("unread")
        let book = Model("Book").field("id", .auto()).field("read", .positiveInteger())
            .field("unread", .positiveInteger())
        let operation = AddConstraint(modelName: "Book",
                                      constraint: .check("test_addconstraint_combinable_sum_100", read == 100 - unread))
        let state = Fixtures.state(app, book)
        try createTables(state)
        try apply(operation, app, from: state, to: try forwards(operation, app, state))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (read, unread) VALUES (70, 10)"))
        try db.run("INSERT INTO \(table) (read, unread) VALUES (70, 30)")
    }

    func test_addConstraint_addsAPartialUniqueConstraintAsAnIndex() throws {
        // Django: test_add_partial_unique_constraint
        let app = "test_addpartialuniqueconstraint"
        let table = "test_addpartialuniqueconstraint_pony"
        let name = "test_constraint_pony_pink_for_weight_gt_5_uniq"
        let operation = AddConstraint(modelName: "Pony",
                                      constraint: .unique(name, ["pink"], where: Fixtures.weight > 5))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(1, try newState.model(app, "pony").constraints.count)
        try createTables(state)
        let before = try schemaSnapshot()
        // Test the database alteration
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(
            ["CREATE UNIQUE INDEX \"\(name)\" ON \"\(table)\" (\"pink\") WHERE (\"weight\" > 5.0)"],
            changes
        )
        // Test constraint works
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 4.0), (1, 4.0), (1, 6.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 7.0)"))
        // Test reversal
        resetTrace()
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual(["DROP INDEX \"\(name)\""], changes)
        // Test constraint doesn't work
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 7.0)")
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addConstraint_addsAUniqueConstraintOnAnExpressionAsAnIndex() throws {
        // Django: test_add_func_unique_constraint
        let app = "test_adfuncuc"
        let table = "test_adfuncuc_pony"
        let name = "test_adfuncuc_pony_abs_uq"
        let operation = AddConstraint(modelName: "Pony",
                                      constraint: .unique(name, expressions: [Fixtures.weight.absoluteValue]))
        let state = Fixtures.state(app, Fixtures.pony())
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(1, try newState.model(app, "pony").constraints.count)
        try createTables(state)
        XCTAssertFalse(try indexNames(table).contains(name))
        // Add constraint.
        try apply(operation, app, from: state, to: newState)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 4.0)")
        XCTAssertTrue(try indexNames(table).contains(name))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, -4.0)"))
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertFalse(try indexNames(table).contains(name))
        // Constraint doesn't work.
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, -4.0)")
    }

    func test_addConstraint_addsAUniqueConstraintToTheTable() throws {
        let operation = AddConstraint(modelName: "Pony", constraint: .unique("pony_pink_weight_uniq", "pink", "weight"))
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        let before = try schemaSnapshot()
        try db.run("INSERT INTO app_pony (pink, weight) VALUES (1, 1.0)")
        // The constraint is part of the table's definition, so the table is remade and keeps its rows.
        try apply(operation, "app", from: state, to: newState)
        XCTAssertTrue(try hasIndex("app_pony", on: ["pink", "weight"]))
        XCTAssertEqual("1.0", try value("weight", of: "app_pony"))
        XCTAssertThrowsError(try db.run("INSERT INTO app_pony (pink, weight) VALUES (1, 1.0)"))
        try unapply(operation, "app", from: newState, to: state)
        try db.run("INSERT INTO app_pony (pink, weight) VALUES (1, 1.0)")
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addConstraint_addsAForeignKeyOverSeveralColumns() throws {
        let release = Model("Release").field("version", .integer()).field("name", .char(20))
            .primaryKey("version", "name")
        let stock = Model("Stock").field("id", .auto()).field("release_version", .integer())
            .field("release_name", .char(20))
        let foreignKey = Constraint.foreignKey("stock_release_fk", ["release_version", "release_name"],
                                               references: "Release", ["version", "name"], onDelete: .cascade)
        let operation = AddConstraint(modelName: "Stock", constraint: foreignKey)
        let state = Fixtures.state("app", release, stock)
        let newState = try forwards(operation, "app", state)
        try createTables(state)
        let before = try schemaSnapshot()
        try db.run("INSERT INTO app_release (version, name) VALUES (1, 'one')")
        try db.run("INSERT INTO app_stock (release_version, release_name) VALUES (1, 'one')")
        try apply(operation, "app", from: state, to: newState)
        XCTAssertEqual(["release_name -> app_release.name", "release_version -> app_release.version"],
                       try foreignKeys("app_stock"))
        XCTAssertEqual(1, try rows("app_stock").count)
        try db.run("PRAGMA foreign_keys = ON")
        XCTAssertThrowsError(try db.run("INSERT INTO app_stock (release_version, release_name) VALUES (2, 'two')"))
        // Reversal: the key goes, the rows stay.
        try unapply(operation, "app", from: newState, to: state)
        XCTAssertEqual([], try foreignKeys("app_stock"))
        try db.run("INSERT INTO app_stock (release_version, release_name) VALUES (2, 'two')")
        XCTAssertEqual(2, try rows("app_stock").count)
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_addConstraint_ignoresASwappedOutModel() throws {
        let operation = AddConstraint(modelName: "Pony", constraint: .check("pink_gt_2", Fixtures.pink > 2))
        let state = Fixtures.state("app", Fixtures.pony())
        let newState = try forwards(operation, "app", state)
        try apply(operation, "app", from: state, to: newState, routing: swappedOut)
        try unapply(operation, "app", from: newState, to: state, routing: swappedOut)
        XCTAssertEqual([], changes)
    }
}

class RemoveConstraintDatabaseTests: FieldOperationTestCase {
    func test_removeConstraint_removesChecksAndRestoresThem() throws {
        // Django: test_remove_constraint
        let app = "test_removeconstraint"
        let table = "test_removeconstraint_pony"
        let pony = Fixtures.pony()
            .check("test_remove_constraint_pony_pink_gt_2", Fixtures.pink > 2)
            .check("test_remove_constraint_pony_pink_lt_100", Fixtures.pink < 100)
        let greaterThan = RemoveConstraint(modelName: "Pony", name: "test_remove_constraint_pony_pink_gt_2")
        let lessThan = RemoveConstraint(modelName: "Pony", name: "test_remove_constraint_pony_pink_lt_100")
        let state = Fixtures.state(app, pony)
        let withOne = try forwards(greaterThan, app, state)
        let withNone = try forwards(lessThan, app, withOne)
        XCTAssertEqual(1, try withOne.model(app, "pony").constraints.count)
        XCTAssertEqual(0, try withNone.model(app, "pony").constraints.count)
        try createTables(state)
        let before = try schemaSnapshot()
        // Test database alteration
        try apply(greaterThan, app, from: state, to: withOne)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)"))
        // Remove the other one.
        try apply(lessThan, app, from: withOne, to: withNone)
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)")
        try db.run("DELETE FROM \(table)")
        // Test reversal
        try unapply(lessThan, app, from: withNone, to: withOne)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (100, 1.0)"))
        try unapply(greaterThan, app, from: withOne, to: state)
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 1.0)"))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_removeConstraint_removesAPartialUniqueConstraint() throws {
        // Django: test_remove_partial_unique_constraint
        let app = "test_removepartialuniqueconstraint"
        let table = "test_removepartialuniqueconstraint_pony"
        let name = "test_constraint_pony_pink_for_weight_gt_5_uniq"
        let operation = RemoveConstraint(modelName: "Pony", name: name)
        let state = Fixtures.state(app, Fixtures.pony().constraint(.unique(name, ["pink"], where: Fixtures.weight > 5)))
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(0, try newState.model(app, "pony").constraints.count)
        try createTables(state)
        let before = try schemaSnapshot()
        // Test database alteration
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(["DROP INDEX \"\(name)\""], changes)
        // Test constraint doesn't work
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 4.0), (1, 4.0), (1, 6.0), (1, 7.0)")
        try db.run("DELETE FROM \(table) WHERE weight = 7.0")
        // Test reversal
        try unapply(operation, app, from: newState, to: state)
        // Test constraint works
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 7.0)"))
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_removeConstraint_removesAUniqueConstraintOnAnExpression() throws {
        // Django: test_remove_func_unique_constraint
        let app = "test_rmfuncuc"
        let table = "test_rmfuncuc_pony"
        let name = "test_rmfuncuc_pony_abs_uq"
        let operation = RemoveConstraint(modelName: "Pony", name: name)
        let constraint = Constraint.unique(name, expressions: [Fixtures.weight.absoluteValue])
        let state = Fixtures.state(app, Fixtures.pony().constraint(constraint))
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(0, try newState.model(app, "pony").constraints.count)
        try createTables(state)
        XCTAssertTrue(try indexNames(table).contains(name))
        // Remove constraint.
        try apply(operation, app, from: state, to: newState)
        XCTAssertFalse(try indexNames(table).contains(name))
        // Constraint doesn't work.
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, 4.0), (1, -4.0)")
        try db.run("DELETE FROM \(table) WHERE weight = -4.0")
        // Reversal.
        try unapply(operation, app, from: newState, to: state)
        XCTAssertTrue(try indexNames(table).contains(name))
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (1, -4.0)"))
    }

    func test_removeConstraint_ignoresASwappedOutModel() throws {
        let operation = RemoveConstraint(modelName: "Pony", name: "pink_gt_2")
        let state = Fixtures.state("app", Fixtures.pony().check("pink_gt_2", Fixtures.pink > 2))
        let newState = try forwards(operation, "app", state)
        try apply(operation, "app", from: state, to: newState, routing: swappedOut)
        try unapply(operation, "app", from: newState, to: state, routing: swappedOut)
        XCTAssertEqual([], changes)
    }

    func test_removeConstraint_needsTheConstraintInTheStateItLooksAt() throws {
        let operation = RemoveConstraint(modelName: "Pony", name: "pink_gt_2")
        let with = Fixtures.state("app", Fixtures.pony().check("pink_gt_2", Fixtures.pink > 2))
        let without = Fixtures.state("app", Fixtures.pony())
        try createTables(with)
        // Forwards the constraint comes from the state before, backwards from the state it is restored in.
        assertThrows("No constraint named pink_gt_2 on model Pony",
                     try apply(operation, "app", from: without, to: without))
        assertThrows("No constraint named pink_gt_2 on model Pony",
                     try unapply(operation, "app", from: with, to: without))
        XCTAssertEqual([], changes)
    }
}

class AlterConstraintDatabaseTests: FieldOperationTestCase {
    func test_alterConstraint_leavesTheDatabaseAlone() throws {
        // Django: test_alter_constraint
        let app = "test_alterconstraint"
        let table = "test_alterconstraint_pony"
        let name = "test_alter_constraint_pony_fields_uq"
        let operation = AlterConstraint(modelName: "Pony", name: name, constraint: .check(name, Fixtures.pink > 5))
        let state = Fixtures.state(app, Fixtures.pony().check(name, Fixtures.pink > 2))
        let newState = try forwards(operation, app, state)
        XCTAssertEqual(Constraint.check(name, Fixtures.pink > 2), try state.model(app, "pony").constraints.first)
        XCTAssertEqual(Constraint.check(name, Fixtures.pink > 5), try newState.model(app, "pony").constraints.first)
        try createTables(state)
        let before = try schemaSnapshot()
        // Neither direction runs a query of its own.
        let idle = try idleSession()
        try apply(operation, app, from: state, to: newState)
        XCTAssertEqual(idle, executed)
        resetTrace()
        try unapply(operation, app, from: newState, to: state)
        XCTAssertEqual(idle, executed)
        XCTAssertEqual(before, try schemaSnapshot())
        // The table still has the constraint it was created with.
        try db.run("INSERT INTO \(table) (pink, weight) VALUES (3, 1.0)")
        XCTAssertThrowsError(try db.run("INSERT INTO \(table) (pink, weight) VALUES (2, 1.0)"))
    }
}
