import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// CO1: `CreateModel.reduce` absorbs a `RenameField` of its own model without rewriting the foreign
// keys of that same model that point at the renamed field ("self" references). Design section 8.3,
// gate Q9: "the state after `optimize(operations)` equals the state after `operations`, and the two
// resulting databases have equal schema snapshots". The doc comment of `renamingField` promises the
// same: "so that the state after the merged operation is the state after the two it replaces".
final class ProofCO1Tests: XCTestCase {
    private static let app = "a"
    private static let nodeKey = ModelKey("a", "Node")

    /// A tree whose parent link points at a unique `code` field instead of the primary key.
    private static let fieldNode = Model("Node")
        .field("code", Field(String.self).unique())
        .field("parent", Field.foreignKey("self", "code").null())

    /// The same link written as a foreign key constraint.
    private static let constraintNode = Model("Node")
        .field("code", Field(String.self).unique())
        .field("parent_code", Field(String.self).null())
        .foreignKey("node_parent_fk", ["parent_code"], references: "self", ["code"])

    private func operations(_ model: Model) -> [any MigrationOperation] {
        [CreateModel(model: model), RenameField(modelName: "Node", oldName: "code", newName: "key")]
    }

    private func state(after operations: [any MigrationOperation]) throws -> ProjectState {
        var state = ProjectState()
        for operation in operations {
            try operation.stateForwards(Self.app, &state)
        }
        return state
    }

    func test_CO1_mergedRenameKeepsTheSelfForeignKeyFieldTarget() throws {
        let original = operations(Self.fieldNode)
        let optimized = MigrationOptimizer.optimize(original, Self.app)
        XCTAssertEqual(1, optimized.count, "CO1: the rename was expected to be absorbed into the CreateModel")
        let expected = try XCTUnwrap(try state(after: original).models[Self.nodeKey])
        let actual = try XCTUnwrap(try state(after: optimized).models[Self.nodeKey])
        XCTAssertEqual("key", expected.fields["parent"]?.relation?.toField, "CO1: the unmerged operations point parent at key")
        XCTAssertEqual("key", actual.fields["parent"]?.relation?.toField,
                       "CO1: the merged CreateModel still points parent at the renamed field 'code'")
        XCTAssertTrue(expected.hasSameState(as: actual), "CO1: optimize changed the state the operations leave")
    }

    func test_CO1_mergedRenameKeepsTheSelfForeignKeyConstraintTarget() throws {
        let original = operations(Self.constraintNode)
        let optimized = MigrationOptimizer.optimize(original, Self.app)
        XCTAssertEqual(1, optimized.count, "CO1: the rename was expected to be absorbed into the CreateModel")
        let expected = try XCTUnwrap(try state(after: original).models[Self.nodeKey])
        let actual = try XCTUnwrap(try state(after: optimized).models[Self.nodeKey])
        XCTAssertEqual(["key"], expected.constraints.first?.foreignKey?.toFields, "CO1: the unmerged constraint references key")
        XCTAssertEqual(["key"], actual.constraints.first?.foreignKey?.toFields,
                       "CO1: the merged constraint still references the renamed field 'code'")
        XCTAssertTrue(expected.hasSameState(as: actual), "CO1: optimize changed the state the operations leave")
    }

    func test_CO1_squashOfAHistoryThatMigratesSucceeds() throws {
        let migrator = Migrator().app(
            Self.app,
            Migration("0001_initial").initial().createModel(Self.fieldNode),
            Migration("0002_rename").after("0001_initial").renameField("Node", "code", to: "key")
        )
        XCTAssertNoThrow(try migrator.validate(), "CO1: the history is valid")
        XCTAssertNoThrow(try migrator.migrate(try Connection()), "CO1: the history itself migrates")
        let author = migrator.authoring().writing(Self.app, to: URL(fileURLWithPath: "/unused"), extending: "Schema")
            .files(MemoryFiles()).output(BufferedOutput()).withoutHeader()
        XCTAssertNoThrow(try author.squash(Self.app, through: "0002"), "CO1: squashing a history that migrates must not fail")
    }
}
