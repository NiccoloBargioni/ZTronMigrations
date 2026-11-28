import XCTest
import SQLite
@testable import ZTronMigrations

// EO2: the optimizer moves an operation on a field past the AddField of a generated column that
// uses the field's column, when the field names its column with `column(_:)`.
// `Field.referencesLocally` (Operations/FieldOperations.swift) looks for the field's NAME in the
// generated column's SQL, which names COLUMNS. Django's FieldOperation.references_field reads the
// expression's field references (F("x")), which name the field whatever its db_column.
final class ProofEO2Tests: ModelOperationTestCase {
    private let app = "eo2"

    private let operations: [any MigrationOperation] = [
        AddField(modelName: "Gauge", name: "level", field: .integer().default(1).column("lvl")),
        AddField(modelName: "Gauge", name: "double", field: .generated(SQLite.Expression<Int>("lvl") * 2, as: .integer())),
        AlterField(modelName: "Gauge", name: "level", field: .integer().default(1).column("level_value"))
    ]

    private func gauge() -> Model {
        Model("Gauge").field("id", .auto())
    }

    func test_EO2_optimizedListLeavesTheSameState() throws {
        let optimized = MigrationOptimizer.optimize(operations, app)
        let before = try makeState(app, gauge())
        let expected = try makeState(app, after: operations, from: before).models[ModelKey(app, "gauge")]
        let actual = try makeState(app, after: optimized, from: before).models[ModelKey(app, "gauge")]
        let expectedSQL = expected?.fields["double"]?.generated?.expression.sql ?? "nil"
        let actualSQL = actual?.fields["double"]?.generated?.expression.sql ?? "nil"
        XCTAssertEqual(expectedSQL, actualSQL,
                       "EO2: optimized to \(optimized.map(\.description)); the generated column reads \(actualSQL)")
    }

    func test_EO2_optimizedListStillApplies() throws {
        let optimized = MigrationOptimizer.optimize(operations, app)
        let created = try apply(app, [CreateModel(model: gauge())])
        XCTAssertNoThrow(try apply(app, operations, to: created), "EO2: the list as written does not apply")
        db = try Connection()
        let createdAgain = try apply(app, [CreateModel(model: gauge())])
        XCTAssertNoThrow(try apply(app, optimized, to: createdAgain),
                         "EO2: the optimized list \(optimized.map(\.description)) does not apply")
    }
}
