import XCTest
import SQLite
@testable import ZTronMigrations

// Ported from Django 6.1.3, tests/migrations/test_optimizer.py: every case whose reductions involve
// only field, index and constraint operations.
//
//   test_alter_alter_field, test_add_field_rename_field, test_alter_field_rename_field,
//   test_add_field_alter_field, test_add_field_delete_field, test_alter_field_delete_field,
//   test_rename_index, test_add_rename_index, test_add_remove_index, test_add_remove_constraint,
//   test_multiple_alter_constraints, test_alter_remove_constraint, test_add_alter_constraint
//
// test_swapping_fields_names is ported without its CreateModel and RunPython, which belong to other
// operations; the three renames are what the test is about. Left for integration, because they need
// the reductions of the model operations: the full test_swapping_fields_names and
// test_optimize_through_fields.
//
// Django's constraint cases vary `violation_error_message`, which is ORM validation and not ported;
// here the constraints differ in their condition instead.

private typealias Fixtures = FieldOperationFixtures

class FieldOperationsOptimizerTests: FieldOperationTestCase {
    func test_single_fieldOperationIsLeftAloneInOnePass() {
        // Django: test_single, with an operation of this family.
        assertOptimizesTo([RemoveField(modelName: "Foo", name: "age")], [RemoveField(modelName: "Foo", name: "age")],
                          exact: 1)
    }

    func test_alterAlterField_collapsesIntoTheSecond() {
        // Django: test_alter_alter_field
        let first = AlterField(modelName: "Foo", name: "name", field: .integer())
        let second = AlterField(modelName: "Foo", name: "name", field: .integer().comment("help"))
        assertOptimizesTo([first, second], [second])
    }

    func test_addFieldRenameField_optimizesIntoAddField() {
        // Django: test_add_field_rename_field
        assertOptimizesTo(
            [
                AddField(modelName: "Foo", name: "name", field: .char(255)),
                RenameField(modelName: "Foo", oldName: "name", newName: "title")
            ],
            [AddField(modelName: "Foo", name: "title", field: .char(255))]
        )
    }

    func test_alterFieldRenameField_movesTheRenameInFrontAndMergesTheRenames() {
        // Django: test_alter_field_rename_field
        assertOptimizesTo(
            [
                AlterField(modelName: "Foo", name: "name", field: .char(255)),
                RenameField(modelName: "Foo", oldName: "name", newName: "title"),
                RenameField(modelName: "Foo", oldName: "title", newName: "nom")
            ],
            [
                RenameField(modelName: "Foo", oldName: "name", newName: "nom"),
                AlterField(modelName: "Foo", name: "nom", field: .char(255))
            ]
        )
    }

    func test_swappingFieldNames_doesNotOptimize() {
        // Django: test_swapping_fields_names
        assertDoesNotOptimize([
            RenameField(modelName: "MyModel", oldName: "field_a", newName: "field_c"),
            RenameField(modelName: "MyModel", oldName: "field_b", newName: "field_a"),
            RenameField(modelName: "MyModel", oldName: "field_c", newName: "field_b")
        ])
    }

    func test_addFieldAlterField_optimizesIntoAddField() {
        // Django: test_add_field_alter_field
        assertOptimizesTo(
            [
                AddField(modelName: "Foo", name: "age", field: .integer()),
                AlterField(modelName: "Foo", name: "age", field: .float().default(2.4))
            ],
            [AddField(modelName: "Foo", name: "age", field: .float().default(2.4))]
        )
    }

    func test_addFieldDeleteField_cancel() {
        // Django: test_add_field_delete_field
        assertOptimizesTo(
            [
                AddField(modelName: "Foo", name: "age", field: .integer()),
                RemoveField(modelName: "Foo", name: "age")
            ],
            []
        )
    }

    func test_alterFieldDeleteField_leavesTheRemoval() {
        // Django: test_alter_field_delete_field
        assertOptimizesTo(
            [
                AlterField(modelName: "Foo", name: "age", field: .integer()),
                RemoveField(modelName: "Foo", name: "age")
            ],
            [RemoveField(modelName: "Foo", name: "age")]
        )
    }

    func test_fieldOperations_reduceAcrossUnrelatedFieldOperations() {
        // The right reduction: the unrelated operation in between moves in front.
        assertOptimizesTo(
            [
                AddField(modelName: "Foo", name: "age", field: .integer()),
                AddField(modelName: "Bar", name: "width", field: .integer()),
                RemoveField(modelName: "Foo", name: "age")
            ],
            [AddField(modelName: "Bar", name: "width", field: .integer())]
        )
        // The left reduction: an operation in between that refers to the field stops the pair from
        // meeting on the right, and the pair then meets on the left if that operation can pass the
        // right operand. This is Django's loop, which asks nothing else of the operations in between.
        assertOptimizesTo(
            [
                AddField(modelName: "Foo", name: "age", field: .integer()),
                AddField(modelName: "Bar", name: "foo", field: .foreignKey("Foo", "age")),
                RemoveField(modelName: "Foo", name: "age")
            ],
            [AddField(modelName: "Bar", name: "foo", field: .foreignKey("Foo", "age"))]
        )
        // Neither side works when the right operand refers to the field of the operation in between.
        assertDoesNotOptimize([
            AddField(modelName: "Foo", name: "age", field: .integer()),
            RenameField(modelName: "Foo", oldName: "years", newName: "age"),
            RemoveField(modelName: "Foo", name: "age")
        ])
    }

    func test_fieldOperations_dropElidableNeighbours() {
        assertOptimizesTo(
            [
                Fixtures.Elidable(),
                AddField(modelName: "Foo", name: "age", field: .integer()),
                Fixtures.Elidable(),
                RenameField(modelName: "Foo", oldName: "age", newName: "years"),
                Fixtures.Elidable()
            ],
            [AddField(modelName: "Foo", name: "years", field: .integer())]
        )
    }

    func test_renameIndex_mergesAChain() {
        // Django: test_rename_index
        assertOptimizesTo(
            [
                RenameIndex(modelName: "Pony", newName: "mid_name", oldFields: ["weight", "pink"]),
                RenameIndex(modelName: "Pony", newName: "new_name", oldName: "mid_name")
            ],
            [RenameIndex(modelName: "Pony", newName: "new_name", oldFields: ["weight", "pink"])]
        )
        assertOptimizesTo(
            [
                RenameIndex(modelName: "Pony", newName: "mid_name", oldName: "old_name"),
                RenameIndex(modelName: "Pony", newName: "new_name", oldName: "mid_name")
            ],
            [RenameIndex(modelName: "Pony", newName: "new_name", oldName: "old_name")]
        )
        assertDoesNotOptimize([
            RenameIndex(modelName: "Pony", newName: "mid_name", oldName: "old_name"),
            RenameIndex(modelName: "Pony", newName: "new_name", oldFields: ["weight", "pink"])
        ])
    }

    func test_addRenameIndex_optimizesIntoAddIndex() {
        // Django: test_add_rename_index
        let weight = Fixtures.weight
        let indexes = [
            Index("mid_name", on: "weight", "pink"),
            Index("mid_name", expressions: weight.absoluteValue),
            Index("mid_name", expressions: weight.absoluteValue).where(weight > 0)
        ]
        for index in indexes {
            var renamed = index
            renamed.name = "new_name"
            assertOptimizesTo(
                [
                    AddIndex(modelName: "Pony", index: index),
                    RenameIndex(modelName: "Pony", newName: "new_name", oldName: "mid_name")
                ],
                [AddIndex(modelName: "Pony", index: renamed)]
            )
            assertDoesNotOptimize([
                AddIndex(modelName: "Pony", index: index),
                RenameIndex(modelName: "Pony", newName: "new_name", oldName: "other_name")
            ])
        }
    }

    func test_addRemoveIndex_cancel() {
        // Django: test_add_remove_index
        assertOptimizesTo(
            [
                AddIndex(modelName: "Pony", index: Index("idx_pony_weight_pink", on: "weight", "pink")),
                RemoveIndex(modelName: "Pony", name: "idx_pony_weight_pink")
            ],
            []
        )
    }

    func test_addRemoveConstraint_cancel() {
        // Django: test_add_remove_constraint
        let greaterThanTwo = Constraint.check("constraint_pony_pink_gt_2", Fixtures.pink > 2)
        assertOptimizesTo(
            [
                AddConstraint(modelName: "Pony", constraint: greaterThanTwo),
                RemoveConstraint(modelName: "Pony", name: greaterThanTwo.name)
            ],
            []
        )
        assertDoesNotOptimize([
            AddConstraint(modelName: "Pony", constraint: greaterThanTwo),
            RemoveConstraint(modelName: "Pony", name: "other_name")
        ])
    }

    func test_multipleAlterConstraints_collapseIntoTheLast() {
        // Django: test_multiple_alter_constraints
        let added = Constraint.check("pink_gt_2", Fixtures.pink > 2)
        let altered = Constraint.check("pink_gt_2", Fixtures.pink >= 3)
        assertOptimizesTo(
            [
                AlterConstraint(modelName: "Pony", name: "pink_gt_2", constraint: added),
                AlterConstraint(modelName: "Pony", name: "pink_gt_2", constraint: altered)
            ],
            [AlterConstraint(modelName: "Pony", name: "pink_gt_2", constraint: altered)]
        )
        let other = Constraint.check("pink_gt_3", Fixtures.weight > 3)
        assertDoesNotOptimize([
            AlterConstraint(modelName: "Pony", name: "pink_gt_2", constraint: added),
            AlterConstraint(modelName: "Pony", name: "pink_gt_3", constraint: other)
        ])
    }

    func test_alterRemoveConstraint_leavesTheRemoval() {
        // Django: test_alter_remove_constraint
        assertOptimizesTo(
            [
                AlterConstraint(modelName: "Pony", name: "pink_gt_2",
                                constraint: .check("pink_gt_2", Fixtures.pink > 2)),
                RemoveConstraint(modelName: "Pony", name: "pink_gt_2")
            ],
            [RemoveConstraint(modelName: "Pony", name: "pink_gt_2")]
        )
    }

    func test_addAlterConstraint_optimizesIntoAddConstraint() {
        // Django: test_add_alter_constraint
        let constraint = Constraint.check("pink_gt_2", Fixtures.pink > 2)
        let altered = Constraint.check("pink_gt_2", Fixtures.pink >= 3)
        assertOptimizesTo(
            [
                AddConstraint(modelName: "Pony", constraint: constraint),
                AlterConstraint(modelName: "Pony", name: "pink_gt_2", constraint: altered)
            ],
            [AddConstraint(modelName: "Pony", constraint: altered)]
        )
    }

    func test_indexOperations_blockFieldOperations() {
        // An index or constraint operation may refer to any field, so field operations around it stay put.
        assertDoesNotOptimize([
            AddField(modelName: "Pony", name: "age", field: .integer()),
            AddIndex(modelName: "Pony", index: Index("pony_weight_idx", on: "weight")),
            RemoveField(modelName: "Pony", name: "age")
        ])
        assertDoesNotOptimize([
            AddField(modelName: "Pony", name: "age", field: .integer()),
            RemoveConstraint(modelName: "Rider", name: "c"),
            RemoveField(modelName: "Pony", name: "age")
        ])
    }
}
