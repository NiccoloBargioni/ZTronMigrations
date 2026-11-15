import XCTest
import SQLite
@testable import ZTronMigrations

// The ten field, index and constraint operations together: several in one schema editor session, each
// on the state the one before it left, and then backwards in reverse order (design Q8).

private typealias Fixtures = FieldOperationFixtures

class FieldOperationsRoundTripTests: FieldOperationTestCase {
    private let size = SQLite.Expression<Double>("size")

    /// A chain that touches every operation of the family and ends with the schema it began with.
    private var chain: [any MigrationOperation] {
        [
            AddField(modelName: "Pony", name: "height", field: .float().null()),
            AlterField(modelName: "Pony", name: "height", field: .float().default(1.5)),
            RenameField(modelName: "Pony", oldName: "height", newName: "size"),
            AddIndex(modelName: "Pony", index: Index("pony_size_idx", on: "size")),
            RenameIndex(modelName: "Pony", newName: "pony_size_index", oldName: "pony_size_idx"),
            AddConstraint(modelName: "Pony", constraint: .check("pony_size_positive", size > 0)),
            AlterConstraint(modelName: "Pony", name: "pony_size_positive",
                            constraint: .check("pony_size_positive", size > 0)),
            RemoveConstraint(modelName: "Pony", name: "pony_size_positive"),
            RemoveIndex(modelName: "Pony", name: "pony_size_index"),
            RemoveField(modelName: "Pony", name: "size")
        ]
    }

    func test_operations_buildOnEachOtherInOneSessionAndUndoEachOther() throws {
        let state = Fixtures.state("app", Fixtures.pony(), Fixtures.rider())
        try createTables(state)
        try db.run("INSERT INTO app_pony (id, pink, weight) VALUES (1, 3, 4.0)")
        try db.run("INSERT INTO app_rider (pony) VALUES (1)")
        let before = try schemaSnapshot()
        let rows = try self.rows("app_pony")
        // The first six operations leave a column, an index and a constraint behind.
        let building = Array(chain.prefix(6))
        let built = try applyAll(building, "app", to: state)
        XCTAssertEqual(["size"], try built.model("app", "pony").fields.names.suffix(1))
        XCTAssertEqual("1.5", try value("size", of: "app_pony"))
        XCTAssertTrue(try isNotNull("app_pony", "size"))
        XCTAssertEqual(["pony_size_index"], try indexNames("app_pony"))
        XCTAssertThrowsError(try db.run("INSERT INTO app_pony (pink, weight, size) VALUES (3, 5.0, -1.0)"))
        XCTAssertEqual(["friend -> app_rider.id", "pony -> app_pony.id"], try foreignKeys("app_rider"))
        // Backwards, last first, nothing of them is left.
        try unapplyAll(building, "app", from: state)
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertEqual(rows, try self.rows("app_pony"))
        XCTAssertEqual(1, try self.rows("app_rider").count)
    }

    func test_operations_thatCancelOutLeaveTheSchemaAsItWasBothWays() throws {
        let state = Fixtures.state("app", Fixtures.pony(), Fixtures.rider())
        try createTables(state)
        try db.run("INSERT INTO app_pony (id, pink, weight) VALUES (1, 3, 4.0)")
        let before = try schemaSnapshot()
        let rows = try self.rows("app_pony")
        let after = try applyAll(chain, "app", to: state)
        XCTAssertEqual(state, after)
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertEqual(rows, try self.rows("app_pony"))
        try unapplyAll(chain, "app", from: state)
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertEqual(rows, try self.rows("app_pony"))
    }

    func test_operations_leaveAnUnmanagedModelAlone() throws {
        // Django: Operation.allow_migrate_model, which rejects a model that is not managed.
        let state = Fixtures.state("app", Fixtures.pony().unmanaged())
        let after = try applyAll(chain, "app", to: state)
        XCTAssertEqual(state, after)
        try unapplyAll(chain, "app", from: state)
        XCTAssertEqual([], changes)
        XCTAssertEqual([], try tableNames())
    }

    func test_operations_optimizeAwayWhenTheyCancelOut() {
        // What the database shows is what the optimizer concludes: the chain amounts to nothing.
        assertOptimizesTo(chain, [], app: "app")
    }
}
