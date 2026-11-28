import XCTest
import SQLite
@testable import ZTronMigrations

// EO5: a RenameModel followed by a rename back to a differently cased name is dropped by the
// optimizer, so the model keeps its old spelling. RenameModel.reduce (Operations/ModelOperations.swift)
// compares the names lowercased. The deliberate difference in Index.md drops "the rename back";
// Django merges the two into RenameModel(oldName, rename.newName), which keeps the new spelling.
final class ProofEO5Tests: ModelOperationTestCase {
    func test_EO5_renameBackToAnotherSpellingKeepsTheNewSpelling() throws {
        let app = "eo5"
        let operations: [any MigrationOperation] = [
            RenameModel(oldName: "Pony", newName: "Horse"),
            RenameModel(oldName: "Horse", newName: "pony")
        ]
        let optimized = MigrationOptimizer.optimize(operations, app)
        let before = try makeState(app, pony())
        let expected = try makeState(app, after: operations, from: before)
        let actual = try makeState(app, after: optimized, from: before)
        XCTAssertEqual(expected.orderedModels.map(\.name), actual.orderedModels.map(\.name),
                       "EO5: optimized to \(optimized.map(\.description)); the model is named \(actual.orderedModels.map(\.name))")
        XCTAssertTrue(expected == actual, "EO5: the optimized list leaves another state")
    }
}
