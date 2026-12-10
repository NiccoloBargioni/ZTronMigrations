import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_operations.py: the state side of test_add_constraint,
// test_remove_constraint and test_alter_constraint. The database side is in
// ConstraintOperationsDatabaseTests.swift.
//
// Django's AlterConstraint test changes `violation_error_message`, which is ORM validation and not
// ported; here the replaced constraint differs in its condition instead.

private typealias Fixtures = FieldOperationFixtures

class AddConstraintTests: FieldOperationTestCase {
    private let greaterThanTwo = Constraint.check("test_add_constraint_pony_pink_gt_2", Fixtures.pink > 2)
    private let lessThanHundred = Constraint.check("test_add_constraint_pony_pink_lt_100", Fixtures.pink < 100)

    func test_addConstraint_describesItself() {
        let operation = AddConstraint(modelName: "Pony", constraint: greaterThanTwo)
        XCTAssertEqual("Create constraint test_add_constraint_pony_pink_gt_2 on model Pony", operation.describe())
        XCTAssertEqual("+ Create constraint test_add_constraint_pony_pink_gt_2 on model Pony",
                       operation.formattedDescription())
        XCTAssertEqual("pony_test_add_constraint_pony_pink_gt_2", operation.migrationNameFragment)
        XCTAssertEqual("pony_uq", AddConstraint(modelName: "PONY", constraint: .unique("UQ", "pink"))
            .migrationNameFragment)
        XCTAssertEqual(.addition, operation.category)
    }

    func test_addConstraint_addsTheConstraintToTheState() throws {
        let state = Fixtures.state("test_addconstraint", Fixtures.pony())
        var newState = try forwards(AddConstraint(modelName: "Pony", constraint: greaterThanTwo),
                                    "test_addconstraint", state)
        XCTAssertEqual([greaterThanTwo], try newState.model("test_addconstraint", "pony").constraints)
        // Add another one.
        newState = try forwards(AddConstraint(modelName: "Pony", constraint: lessThanHundred),
                                "test_addconstraint", newState)
        XCTAssertEqual([greaterThanTwo, lessThanHundred], try newState.model("test_addconstraint", "pony").constraints)
        XCTAssertEqual([], try state.model("test_addconstraint", "pony").constraints)
    }

    func test_addConstraint_registersAForeignKeyAsARelation() throws {
        let key = Constraint.foreignKey("rider_pony_fk", ["pony"], references: "Pony", ["id"])
        let rider = Model("Rider").field("id", .auto()).field("pony", .integer())
        let state = Fixtures.state("app", Fixtures.pony(), rider)
        let newState = try forwards(AddConstraint(modelName: "Rider", constraint: key), "app", state)
        let references = newState.relations[ModelKey("app", "pony")][ModelKey("app", "rider")]
        XCTAssertEqual(key, references?.constraints["rider_pony_fk"])
    }

    func test_addConstraint_needsItsModel() {
        var state = ProjectState()
        assertThrows("No installed app with label 'app' has a model named 'pony'.",
                     try AddConstraint(modelName: "Pony", constraint: greaterThanTwo).stateForwards("app", &state))
    }

    // §2.3: the operation throws the first issue of its constraint, before its own checks.
    func test_addConstraint_throwsTheFirstIssueOfItsConstraint() {
        var constraint = Constraint.foreignKey("fk", [], references: "Pony", [])
        constraint.issues = ["first", "second"]
        assertThrows("first", try AddConstraint(modelName: "Pony", constraint: constraint).validate())
    }

    // §4.y: a typed constraint's issues reach validate().
    func test_addConstraint_throwsTheIssueOfATypedConstraint() {
        let pink = SQLite.Expression<Int>("pink")
        assertThrows("'\"Pony\".\"pink\"' does not name a field of constraint 'u': a field is named by its column, " +
                        "SQLite.Expression<V>(name), bare.",
                     try AddConstraint(modelName: "Pony", constraint: .unique("u", Table("Pony")[pink])).validate())
        assertThrows("The SQL of constraint 'c' is the bound value 'pink > 2', not an expression: a Swift value passed as " +
                        "SQL is bound, not parsed. Write it with the SQLite.swift DSL.",
                     try AddConstraint(modelName: "Pony", constraint: .check("c", "pink > 2")).validate())
        assertThrows("'SELECT * FROM \"Pony\" AS \"p\"' does not name a model: a model is named by a plain Table(name), " +
                        "without a database, an alias or a clause.",
                     try AddConstraint(modelName: "Pony", constraint: .foreignKey("fk", [pink], references: Table("Pony").alias("p"),
                                                                                  [pink])).validate())
        XCTAssertNoThrow(try AddConstraint(modelName: "Pony", constraint: .unique("u", pink)).validate())
    }

    func test_addConstraint_validatesItsFragments() {
        XCTAssertNoThrow(try AddConstraint(modelName: "Pony", constraint: greaterThanTwo).validate())
        let broken = SQLite.Expression<Bool>("\"pink\" > ? AND \"pink\" < ?", [2])
        assertThrows(
            "The SQL fragment '\"pink\" > ? AND \"pink\" < ?' of model Pony must contain exactly one '?' per " +
                "bound value, and only as a placeholder.",
            try AddConstraint(modelName: "Pony", constraint: .check("c", broken)).validate()
        )
        XCTAssertThrowsError(try AddConstraint(modelName: "Pony",
                                               constraint: .unique("u", ["pink"], where: broken)).validate())
        XCTAssertThrowsError(try AddConstraint(modelName: "Pony",
                                               constraint: .unique("u", expressions: [broken])).validate())
    }

    func test_addConstraint_validatesTheArityOfAForeignKey() {
        XCTAssertNoThrow(try AddConstraint(
            modelName: "Rider", constraint: .foreignKey("fk", ["a", "b"], references: "Pony", ["c", "d"])
        ).validate())
        assertThrows(
            "The foreign key constraint 'fk' of model Rider names 2 column(s) and references 1; both sides need " +
                "the same number, and at least one.",
            try AddConstraint(modelName: "Rider",
                              constraint: .foreignKey("fk", ["a", "b"], references: "Pony", ["c"])).validate()
        )
        XCTAssertThrowsError(try AddConstraint(modelName: "Rider",
                                               constraint: .foreignKey("fk", [], references: "Pony", [])).validate())
    }

    func test_addConstraint_mayReferToAnything() {
        let operation = AddConstraint(modelName: "Pony", constraint: greaterThanTwo)
        XCTAssertTrue(operation.referencesModel("Whatever", "migrations"))
        XCTAssertTrue(operation.referencesField("Whatever", "whatever", "migrations"))
    }

    func test_addConstraint_cancelsWithItsRemoval() {
        let operation = AddConstraint(modelName: "Pony", constraint: greaterThanTwo)
        XCTAssertEqual(0, replacement(operation, RemoveConstraint(modelName: "pony",
                                                                  name: "test_add_constraint_pony_pink_gt_2"))?.count)
        XCTAssertNil(replacement(operation, RemoveConstraint(modelName: "Pony", name: "other_name")))
        XCTAssertNil(replacement(operation, RemoveConstraint(modelName: "Rider",
                                                             name: "test_add_constraint_pony_pink_gt_2")))
        XCTAssertTrue(blocks(operation, RemoveConstraint(modelName: "Pony", name: "other_name")))
    }

    func test_addConstraint_takesTheConstraintOfALaterAlteration() {
        let operation = AddConstraint(modelName: "Pony", constraint: greaterThanTwo)
        let altered = Constraint.check("test_add_constraint_pony_pink_gt_2", Fixtures.pink > 3)
        let alter = AlterConstraint(modelName: "PONY", name: "test_add_constraint_pony_pink_gt_2", constraint: altered)
        XCTAssertTrue(sameOperations([AddConstraint(modelName: "Pony", constraint: altered)],
                                     replacement(operation, alter) ?? []))
        XCTAssertNil(replacement(operation, AlterConstraint(modelName: "Pony", name: "other", constraint: altered)))
        XCTAssertNil(replacement(operation, AlterConstraint(modelName: "Rider",
                                                            name: "test_add_constraint_pony_pink_gt_2",
                                                            constraint: altered)))
        XCTAssertTrue(sameOperations([operation], replacement(operation, Fixtures.Elidable()) ?? []))
    }
}

class RemoveConstraintTests: FieldOperationTestCase {
    private let greaterThanTwo = Constraint.check("test_remove_constraint_pony_pink_gt_2", Fixtures.pink > 2)
    private let lessThanHundred = Constraint.check("test_remove_constraint_pony_pink_lt_100", Fixtures.pink < 100)
    private let operation = RemoveConstraint(modelName: "Pony", name: "test_remove_constraint_pony_pink_gt_2")

    func test_removeConstraint_describesItself() {
        XCTAssertEqual("Remove constraint test_remove_constraint_pony_pink_gt_2 from model Pony", operation.describe())
        XCTAssertEqual("- Remove constraint test_remove_constraint_pony_pink_gt_2 from model Pony",
                       operation.formattedDescription())
        XCTAssertEqual("remove_pony_test_remove_constraint_pony_pink_gt_2", operation.migrationNameFragment)
        XCTAssertEqual("remove_pony_uq", RemoveConstraint(modelName: "PONY", name: "UQ").migrationNameFragment)
        XCTAssertEqual(.removal, operation.category)
        XCTAssertNoThrow(try operation.validate())
    }

    func test_removeConstraint_removesTheConstraintFromTheState() throws {
        let pony = Fixtures.pony().constraint(greaterThanTwo).constraint(lessThanHundred)
        var newState = try forwards(operation, "test_removeconstraint", Fixtures.state("test_removeconstraint", pony))
        XCTAssertEqual([lessThanHundred], try newState.model("test_removeconstraint", "pony").constraints)
        // Remove the other one.
        newState = try forwards(RemoveConstraint(modelName: "Pony", name: "test_remove_constraint_pony_pink_lt_100"),
                                "test_removeconstraint", newState)
        XCTAssertEqual([], try newState.model("test_removeconstraint", "pony").constraints)
    }

    func test_removeConstraint_reducesOnlyByTheElidableRule() {
        XCTAssertTrue(blocks(operation, RemoveConstraint(modelName: "Pony", name: "other")))
        XCTAssertTrue(blocks(operation, AddConstraint(modelName: "Pony", constraint: greaterThanTwo)))
        XCTAssertTrue(sameOperations([operation], replacement(operation, Fixtures.Elidable()) ?? []))
        XCTAssertTrue(operation.referencesModel("Whatever", "migrations"))
    }
}

class AlterConstraintTests: FieldOperationTestCase {
    private let constraintName = "test_alter_constraint_pony_fields_uq"

    private var original: Constraint {
        .unique(constraintName, "pink")
    }

    private var altered: Constraint {
        .unique(constraintName, "pink", "weight")
    }

    func test_alterConstraint_throwsTheFirstIssueOfItsConstraint() {
        var constraint = altered
        constraint.issues = ["first", "second"]
        assertThrows("first", try AlterConstraint(modelName: "Pony", name: constraintName, constraint: constraint).validate())
        XCTAssertNoThrow(try AlterConstraint(modelName: "Pony", name: constraintName, constraint: altered).validate())
    }

    // §4.y: a typed constraint's issues reach validate().
    func test_alterConstraint_throwsTheIssueOfATypedConstraint() {
        let pink = SQLite.Expression<Int>("pink")
        assertThrows("'abs(\"pink\")' does not name a field of constraint 'test_alter_constraint_pony_fields_uq': a field is " +
                        "named by its column, SQLite.Expression<V>(name), bare.",
                     try AlterConstraint(modelName: "Pony", name: constraintName,
                                         constraint: .unique(constraintName, pink.absoluteValue)).validate())
    }

    func test_alterConstraint_describesItself() {
        let operation = AlterConstraint(modelName: "Pony", name: constraintName, constraint: altered)
        XCTAssertEqual("Alter constraint test_alter_constraint_pony_fields_uq on Pony", operation.describe())
        XCTAssertEqual("~ Alter constraint test_alter_constraint_pony_fields_uq on Pony",
                       operation.formattedDescription())
        XCTAssertEqual("alter_pony_test_alter_constraint_pony_fields_uq", operation.migrationNameFragment)
        // The fragment uses the name of the new constraint, as in Django.
        XCTAssertEqual("alter_pony_renamed", AlterConstraint(modelName: "Pony", name: constraintName,
                                                             constraint: .unique("RENAMED", "pink")).migrationNameFragment)
        XCTAssertEqual(.alteration, operation.category)
    }

    func test_alterConstraint_replacesTheConstraintInTheState() throws {
        let state = Fixtures.state("test_alterconstraint", Fixtures.pony().constraint(original))
        let operation = AlterConstraint(modelName: "Pony", name: constraintName, constraint: altered)
        let newState = try forwards(operation, "test_alterconstraint", state)
        XCTAssertEqual([original], try state.model("test_alterconstraint", "pony").constraints)
        XCTAssertEqual([altered], try newState.model("test_alterconstraint", "pony").constraints)
    }

    func test_alterConstraint_validatesTheNewConstraint() {
        XCTAssertNoThrow(try AlterConstraint(modelName: "Pony", name: constraintName, constraint: altered).validate())
        XCTAssertThrowsError(try AlterConstraint(
            modelName: "Pony", name: constraintName, constraint: .foreignKey("fk", ["a"], references: "Pony", [])
        ).validate())
    }

    func test_alterConstraint_givesWayToALaterAlterationOrRemoval() {
        let operation = AlterConstraint(modelName: "Pony", name: constraintName, constraint: altered)
        let later = AlterConstraint(modelName: "pony", name: constraintName, constraint: original)
        XCTAssertTrue(sameOperations([later], replacement(operation, later) ?? []))
        let remove = RemoveConstraint(modelName: "Pony", name: constraintName)
        XCTAssertTrue(sameOperations([remove], replacement(operation, remove) ?? []))
        XCTAssertNil(replacement(operation, AlterConstraint(modelName: "Pony", name: "other", constraint: original)))
        XCTAssertNil(replacement(operation, RemoveConstraint(modelName: "Rider", name: constraintName)))
        XCTAssertNil(replacement(operation, AlterConstraint(modelName: "Rider", name: constraintName, constraint: original)))
        XCTAssertNil(replacement(operation, RemoveConstraint(modelName: "Pony", name: "other")))
        XCTAssertTrue(sameOperations([operation], replacement(operation, Fixtures.Elidable()) ?? []))
    }
}
