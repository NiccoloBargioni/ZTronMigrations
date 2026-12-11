import XCTest
import SQLite
@testable import ZTronMigrations

private let position = SQLite.Expression<Int>("position")

/// Each verb of the chain appends exactly the operation it names, on a migration and on a bare list.
class OperationVerbsTests: XCTestCase {
    private func only<T>(_ chain: Operations, as type: T.Type = T.self, file: StaticString = #filePath,
                         line: UInt = #line) -> T? {
        XCTAssertEqual(1, chain.list.count, file: file, line: line)
        let operation = chain.list.first as? T
        XCTAssertNotNil(operation, file: file, line: line)
        return operation
    }

    func test_verbs_chainOnMigrationsAndLists() {
        let migration = Migration("0001").deleteModel("A").deleteModel("B")
        XCTAssertEqual(2, migration.operations.list.count)
        XCTAssertEqual(DeleteModel(name: "B"), migration.operations.list.last as? DeleteModel)
        XCTAssertEqual(1, Operations().deleteModel("A").list.count)
    }

    func test_modelVerbs_appendModelOperations() {
        let model = Model("Gallery").field("name", Field(String.self))
        XCTAssertEqual(CreateModel(model: model), only(Operations().createModel(model)))
        XCTAssertEqual(DeleteModel(name: "Gallery"), only(Operations().deleteModel("Gallery")))
        XCTAssertEqual(RenameModel(oldName: "Gallery", newName: "Album"),
                       only(Operations().renameModel("Gallery", to: "Album")))
        XCTAssertEqual(AlterModelTable(name: "Gallery", table: "GALLERY"),
                       only(Operations().alterModelTable("Gallery", to: "GALLERY")))
        XCTAssertEqual(AlterModelTable(name: "Gallery", table: nil),
                       only(Operations().alterModelTable("Gallery", to: nil)))
        XCTAssertEqual(AlterModelTableComment(name: "Gallery", tableComment: "pictures"),
                       only(Operations().alterModelTableComment("Gallery", to: "pictures")))
        XCTAssertEqual(AlterUniqueTogether(name: "Gallery", uniqueTogether: [["a", "b"]]),
                       only(Operations().alterUniqueTogether("Gallery", [["a", "b"]])))
        XCTAssertEqual(AlterIndexTogether(name: "Gallery", indexTogether: []),
                       only(Operations().alterIndexTogether("Gallery", [])))
        XCTAssertEqual(AlterOrderWithRespectTo(name: "Gallery", orderWithRespectTo: "tool"),
                       only(Operations().alterOrderWithRespectTo("Gallery", "tool")))
        XCTAssertEqual(AlterModelOptions(name: "Gallery", options: ["managed": false, "ordering": ["name"]]),
                       only(Operations().alterModelOptions("Gallery", ["managed": false, "ordering": ["name"]])))
    }

    func test_fieldVerbs_appendFieldOperations() {
        let field = Field(Double.self).null()
        XCTAssertEqual(AddField(modelName: "Gallery", name: "rating", field: field),
                       only(Operations().addField("Gallery", "rating", field)))
        XCTAssertEqual(AddField(modelName: "Gallery", name: "rating", field: field, preserveDefault: false),
                       only(Operations().addField("Gallery", "rating", field, preserveDefault: false)))
        XCTAssertEqual(RemoveField(modelName: "Gallery", name: "rating"),
                       only(Operations().removeField("Gallery", "rating")))
        XCTAssertEqual(AlterField(modelName: "Gallery", name: "rating", field: field),
                       only(Operations().alterField("Gallery", "rating", field)))
        XCTAssertEqual(AlterField(modelName: "Gallery", name: "rating", field: field, preserveDefault: false),
                       only(Operations().alterField("Gallery", "rating", field, preserveDefault: false)))
        XCTAssertEqual(RenameField(modelName: "Gallery", oldName: "position", newName: "ordinal"),
                       only(Operations().renameField("Gallery", "position", to: "ordinal")))
    }

    func test_indexAndConstraintVerbs_appendTheirOperations() {
        let index = Index("gallery_tool_idx", on: "tool")
        let constraint = Constraint.check("gallery_position_gte_0", position >= 0)
        XCTAssertEqual(AddIndex(modelName: "Gallery", index: index), only(Operations().addIndex("Gallery", index)))
        XCTAssertEqual(RemoveIndex(modelName: "Gallery", name: "gallery_tool_idx"),
                       only(Operations().removeIndex("Gallery", "gallery_tool_idx")))
        XCTAssertEqual(RenameIndex(modelName: "Gallery", newName: "new", oldName: "old"),
                       only(Operations().renameIndex("Gallery", "old", to: "new")))
        XCTAssertEqual(RenameIndex(modelName: "Gallery", newName: "new", oldFields: ["a", "b"]),
                       only(Operations().renameIndex("Gallery", fields: ["a", "b"], to: "new")))
        XCTAssertEqual(AddConstraint(modelName: "Gallery", constraint: constraint),
                       only(Operations().addConstraint("Gallery", constraint)))
        XCTAssertEqual(RemoveConstraint(modelName: "Gallery", name: "gallery_position_gte_0"),
                       only(Operations().removeConstraint("Gallery", "gallery_position_gte_0")))
        XCTAssertEqual(AlterConstraint(modelName: "Gallery", name: "gallery_position_gte_0", constraint: constraint),
                       only(Operations().alterConstraint("Gallery", "gallery_position_gte_0", constraint)))
    }

    func test_separate_takesTwoLists() {
        let operation: SeparateDatabaseAndState? = only(Operations().separate(
            database: Operations().runSQL("SELECT 1"),
            state: Operations().deleteModel("A").deleteModel("B")
        ))
        XCTAssertEqual(1, operation?.databaseOperations.count)
        XCTAssertEqual(2, operation?.stateOperations.count)
        XCTAssertEqual(SeparateDatabaseAndState(), only(Operations().separate()))
        XCTAssertNotEqual(operation, SeparateDatabaseAndState())
    }

    func test_runSQL_takesAScriptOrAStatementWithBindings() {
        XCTAssertEqual(RunSQL(sql: .script("SELECT 1")), only(Operations().runSQL("SELECT 1")))
        XCTAssertEqual(
            RunSQL(sql: .script("A"), reverseSQL: .noop, stateOperations: [DeleteModel(name: "M")],
                   hints: ["target": "replica"], elidable: true),
            only(Operations().runSQL("A", reverse: "", state: Operations().deleteModel("M"),
                                     hints: ["target": "replica"], elidable: true))
        )
        XCTAssertEqual(RunSQL(sql: .statements([SQLStatement("UPDATE t SET a = ?", [5])]), reverseSQL: .script("B")),
                       only(Operations().runSQL("UPDATE t SET a = ?", [5], reverse: "B")))
        XCTAssertNotEqual(RunSQL(sql: .statements([SQLStatement("UPDATE t SET a = ?", [5])])),
                          RunSQL(sql: .statements([SQLStatement("UPDATE t SET a = ?", [6])])))
        XCTAssertNotEqual(RunSQL(sql: .statements([SQLStatement("A", [5])])),
                          RunSQL(sql: .statements([SQLStatement("A", [5, 6])])))
        XCTAssertNotEqual(RunSQL(sql: .script("A")), RunSQL(sql: .script("A"), stateOperations: [DeleteModel(name: "M")]))
        XCTAssertTrue(RunSQL(sql: .script("A"), elidable: true).elidable)
        XCTAssertFalse(RunSQL(sql: .script("A")).elidable)
    }

    func test_runSwift_takesNamedCodeOrAClosure() {
        let code = MigrationCode("Backfill.ordinals") { _ in }
        XCTAssertEqual(RunSwift(code: code), only(Operations().runSwift(code)))
        XCTAssertEqual(
            RunSwift(code: code, reverseCode: .noop, atomic: true, hints: ["a": "b"], elidable: true),
            only(Operations().runSwift(code, reverse: .noop, atomic: true, hints: ["a": "b"], elidable: true))
        )
        let anonymous: RunSwift? = only(Operations().runSwift(reverse: .noop, atomic: false) { _ in })
        XCTAssertNil(anonymous?.code.reference)
        XCTAssertEqual(.noop, anonymous?.reverseCode)
        XCTAssertEqual(false, anonymous?.atomic)
        XCTAssertNotEqual(anonymous, anonymous)
        XCTAssertNil(RunSwift(code: code).atomic)
        XCTAssertTrue(RunSwift(code: code, elidable: true).elidable)
        XCTAssertEqual("MigrationCode.noop", MigrationCode.noop.reference)
    }

    func test_triggerAndViewVerbs_appendExtensionOperations() {
        XCTAssertEqual(CreateTrigger(name: "t", model: "Label", sql: "CREATE TRIGGER t", dependsOn: ["VisualMedia"]),
                       only(Operations().createTrigger("t", on: "Label", "CREATE TRIGGER t", dependsOn: ["VisualMedia"])))
        XCTAssertEqual(CreateTrigger(name: "t", model: "Label", sql: "CREATE TRIGGER t"),
                       only(Operations().createTrigger("t", on: "Label", "CREATE TRIGGER t")))
        XCTAssertEqual(DeleteTrigger(name: "t"), only(Operations().deleteTrigger("t")))
        XCTAssertEqual(CreateView(name: "v", sql: "CREATE VIEW v", dependsOn: ["Gallery"]),
                       only(Operations().createView("v", "CREATE VIEW v", dependsOn: ["Gallery"])))
        XCTAssertEqual(CreateView(name: "v", sql: "CREATE VIEW v"), only(Operations().createView("v", "CREATE VIEW v")))
        XCTAssertEqual(DeleteView(name: "v"), only(Operations().deleteView("v")))
    }
}

class MigrationOptimizerTests: XCTestCase {
    /// An operation whose reduction with its neighbours is scripted by name.
    private struct Scripted: MigrationOperation, Equatable {
        var label: String

        /// `a+b` merges `a` followed by `b` into `ab`; `a>b` lets `a` be optimized through by `b`.
        var rules: Set<String> = []

        func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

        func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

        func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

        func describe() -> String { label }

        func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
            let other = operation.describe()
            if rules.contains("\(label)+\(other)") {
                return .replace([Scripted(label: label + other, rules: rules)])
            }
            if rules.contains("\(label)-\(other)") {
                return .replace([])
            }
            return rules.contains("\(label)>\(other)") ? .optimizeThrough : .blocked
        }
    }

    private func optimize(_ labels: [String], _ rules: Set<String>) -> (labels: [String], iterations: Int) {
        var optimizer = MigrationOptimizer()
        let result = optimizer.optimize(labels.map { Scripted(label: $0, rules: rules) }, "app")
        return (result.map { $0.describe() }, optimizer.iterations)
    }

    func test_optimize_leavesUnrelatedOperationsAlone() {
        let (labels, iterations) = optimize(["a", "b", "c"], [])
        XCTAssertEqual(["a", "b", "c"], labels)
        XCTAssertEqual(1, iterations)
        XCTAssertEqual([], optimize([], []).labels)
    }

    func test_optimize_mergesNeighbours() {
        let (labels, iterations) = optimize(["a", "b", "c"], ["a+b"])
        XCTAssertEqual(["ab", "c"], labels)
        XCTAssertEqual(2, iterations)
    }

    func test_optimize_cancelsAPair() {
        XCTAssertEqual(["c"], optimize(["a", "b", "c"], ["a-b"]).labels)
    }

    func test_optimize_reducesOnTheRightThroughOperationsThatAllowIt() {
        // a can pass b, so a and c merge where c stands and b moves in front.
        XCTAssertEqual(["b", "ac"], optimize(["a", "b", "c"], ["a>b", "a+c"]).labels)
    }

    func test_optimize_reducesOnTheLeftWhenTheInBetweenOperationsAllowIt() {
        // a cannot pass b, but b can be optimized through by c, so the merge lands where a stands.
        XCTAssertEqual(["ac", "b"], optimize(["a", "b", "c"], ["a+c", "b>c"]).labels)
    }

    func test_optimize_givesUpWhenNeitherSideWorks() {
        XCTAssertEqual(["a", "b", "c"], optimize(["a", "b", "c"], ["a+c"]).labels)
    }

    func test_optimize_keepsGoingAfterABlockedPair() {
        // a and c cannot meet, but b and c still merge.
        XCTAssertEqual(["a", "bc"], optimize(["a", "b", "c"], ["a+c", "b+c"]).labels)
    }

    func test_optimize_repeatsUntilNothingChanges() {
        let (labels, iterations) = optimize(["a", "b", "c", "d"], ["a+b", "ab+c", "abc+d"])
        XCTAssertEqual(["abcd"], labels)
        XCTAssertEqual(4, iterations)
    }

    func test_optimize_isAvailableWithoutAnInstance() {
        let result = MigrationOptimizer.optimize([Scripted(label: "a", rules: ["a-b"]), Scripted(label: "b")], "app")
        XCTAssertTrue(result.isEmpty)
    }

    func test_reduction_knowsWhetherItOptimizesThrough() {
        XCTAssertTrue(Reduction.optimizeThrough.isOptimizeThrough)
        XCTAssertFalse(Reduction.blocked.isOptimizeThrough)
        XCTAssertFalse(Reduction.replace([]).isOptimizeThrough)
    }

    // §2.3: how a typed verb ends.
    func test_appendingUnless_appendsTheOperationsWithoutAnIssue() {
        let chain = Operations().deleteModel("A")
            .appending([DeleteModel(name: "B"), DeleteModel(name: "C")], unless: [])
        XCTAssertTrue(sameOperations([DeleteModel(name: "A"), DeleteModel(name: "B"), DeleteModel(name: "C")], chain.list))
    }

    func test_appendingUnless_appendsOneInvalidDeclarationWithoutEvaluatingTheOperations() {
        var evaluated = false
        func operations() -> [any MigrationOperation] {
            evaluated = true
            return [DeleteModel(name: "B"), DeleteModel(name: "C")]
        }
        let migration = Migration("0001").deleteModel("A").appending(operations(), unless: ["first", "second"])
        XCTAssertFalse(evaluated)
        XCTAssertTrue(sameOperations([DeleteModel(name: "A"), InvalidDeclaration("first")], migration.operations.list))
    }

    func test_invalidDeclaration_failsEveryStepAndBlocksTheOptimizer() throws {
        let invalid = InvalidDeclaration("first")
        XCTAssertFalse(invalid.reversible)
        XCTAssertEqual("Invalid declaration: first", invalid.describe())
        XCTAssertEqual(invalid, InvalidDeclaration("first"))
        XCTAssertNotEqual(invalid, InvalidDeclaration("second"))
        XCTAssertTrue(invalid.referencesModel("Gallery", "ztron"))
        assertThrows("first", try invalid.validate())
        var state = ProjectState()
        assertThrows("first", try invalid.stateForwards("ztron", &state))
        let editor = SchemaEditor(connection: try Connection())
        assertThrows("first", try invalid.databaseForwards("ztron", editor, from: state, to: state))
        assertThrows("first", try invalid.databaseBackwards("ztron", editor, from: state, to: state))
        guard case .blocked = invalid.reduce(DeleteModel(name: "Gallery"), "ztron") else {
            return XCTFail("an invalid declaration must block")
        }
        guard case .blocked = DeleteModel(name: "Gallery").reduce(invalid, "ztron") else {
            return XCTFail("an invalid declaration must block")
        }
    }
}
