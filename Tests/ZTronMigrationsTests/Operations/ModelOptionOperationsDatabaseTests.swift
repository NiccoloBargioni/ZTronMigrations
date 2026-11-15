import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the database side of Django's tests/migrations/test_operations.py for the operations that
// change one option of a model. The cases that are not ported are listed, with their reason codes,
// at the top of ModelOptionOperationsTests.swift.
class AlterModelTableDatabaseTests: ModelOperationTestCase {
    // Django: test_alter_model_table
    func test_alterModelTable_renamesTheTableAndBack() throws {
        let projectState = try apply("test_almota", [CreateModel(model: pony()), CreateModel(model: rider())])
        let snapshot = try schemaSnapshot()
        try db.run("INSERT INTO test_almota_pony (id, pink, weight) VALUES (1, 3, 1.5)")
        try db.run("INSERT INTO test_almota_rider (id, pony) VALUES (7, 1)")
        let operation = AlterModelTable(name: "Pony", table: "test_almota_pony_2")
        let newState = try makeState("test_almota", after: [operation], from: projectState)
        XCTAssertEqual(["test_almota_pony", "test_almota_rider"], try tableNames())
        try forwards(operation, "test_almota", from: projectState, to: newState)
        XCTAssertEqual(["test_almota_pony_2", "test_almota_rider"], try tableNames())
        // The foreign keys to the table follow it.
        XCTAssertEqual(["friend -> test_almota_rider.id", "pony -> test_almota_pony_2.id"],
                       try foreignKeys("test_almota_rider"))
        XCTAssertEqual(1, try rows("test_almota_pony_2").count)
        // And test reversal: the schema is what it was (design gate Q8), and so are the rows.
        try backwards(operation, "test_almota", from: newState, to: projectState)
        XCTAssertEqual(["test_almota_pony", "test_almota_rider"], try tableNames())
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual(1, try rows("test_almota_pony").count)
        XCTAssertEqual([["7", "1", "NULL"]], try rows("test_almota_rider"))
    }

    // Django: test_alter_model_table_none
    func test_alterModelTable_goesBackToTheDefaultName() throws {
        let projectState = try apply("test_almota", [CreateModel(model: pony().table("ponies"))])
        let operation = AlterModelTable(name: "Pony", table: nil)
        let newState = try makeState("test_almota", after: [operation], from: projectState)
        XCTAssertEqual(["ponies"], try tableNames())
        try forwards(operation, "test_almota", from: projectState, to: newState)
        XCTAssertEqual(["test_almota_pony"], try tableNames())
        try backwards(operation, "test_almota", from: newState, to: projectState)
        XCTAssertEqual(["ponies"], try tableNames())
    }

    // Django: test_alter_model_table_noop
    func test_alterModelTable_issuesNothingWhenTheNameIsTheSame() throws {
        let projectState = try apply("test_almota", [CreateModel(model: pony())])
        let operation = AlterModelTable(name: "Pony", table: "test_almota_pony")
        let newState = try makeState("test_almota", after: [operation], from: projectState)
        XCTAssertEqual("test_almota_pony", try newState.model("test_almota", "pony").dbTable)
        XCTAssertEqual([], try statements(of: operation, "test_almota", from: projectState, to: newState))
        XCTAssertEqual([], try statements(of: operation, "test_almota", from: newState, to: projectState, backwards: true))
        XCTAssertEqual(["test_almota_pony"], try tableNames())
    }

    // Django: test_alter_model_table_comment, on a database without table comments
    func test_alterModelTableComment_issuesNothing() throws {
        let projectState = try apply("test_almotaco", [CreateModel(model: pony())])
        let snapshot = try schemaSnapshot()
        let operation = AlterModelTableComment(name: "Pony", tableComment: "Custom pony comment")
        let newState = try makeState("test_almotaco", after: [operation], from: projectState)
        XCTAssertEqual("Custom pony comment", try newState.model("test_almotaco", "pony").dbTableComment)
        XCTAssertEqual([], try statements(of: operation, "test_almotaco", from: projectState, to: newState))
        XCTAssertEqual([], try statements(of: operation, "test_almotaco", from: newState, to: projectState,
                                          backwards: true))
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    func test_alterModelTable_reportsAStateWithoutItsModel() {
        assertThrows("No installed app with label 'test_almota' has a model named 'Pony'.",
                     try forwards(AlterModelTable(name: "Pony", table: "ponies"), "test_almota", from: ProjectState(),
                                  to: ProjectState()))
        assertThrows("No installed app with label 'test_almota' has a model named 'Pony'.",
                     try forwards(AlterModelTableComment(name: "Pony", tableComment: nil), "test_almota",
                                  from: ProjectState(), to: ProjectState()))
    }
}

class AlterTogetherDatabaseTests: ModelOperationTestCase {
    /// Django's three-field `Pony` of the together tests.
    private func smallPony() -> Model {
        Model("Pony").field("id", .auto()).field("pink", .integer().default(3)).field("weight", .float())
    }

    // Django: test_alter_unique_together
    func test_alterUniqueTogether_makesTheFieldsUniqueAndBack() throws {
        let projectState = try apply("test_alunto", [CreateModel(model: pony())])
        let snapshot = try schemaSnapshot()
        let operation = AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        let newState = try makeState("test_alunto", after: [operation], from: projectState)
        let insert = "INSERT INTO test_alunto_pony (pink, weight) VALUES (1, 1)"
        // Make sure we can insert duplicate rows.
        try db.run(insert)
        try db.run(insert)
        try db.run("DELETE FROM test_alunto_pony")
        // Test the database alteration.
        try forwards(operation, "test_alunto", from: projectState, to: newState)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_alunto_pony", unique: true))
        try db.run(insert)
        assertViolatesConstraint(insert)
        try db.run("DELETE FROM test_alunto_pony")
        // And test reversal: the schema is what it was (design gate Q8).
        try backwards(operation, "test_alunto", from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
        try db.run(insert)
        try db.run(insert)
    }

    // Django: test_alter_unique_together_deferred
    func test_alterUniqueTogether_replacesAConstraintThatIsStillPending() throws {
        try apply("test_aluntod", [
            CreateModel(model: smallPony().uniqueTogether("pink")),
            AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        ])
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_aluntod_pony", unique: true))
    }

    // Django: test_alter_unique_together_deferred_overlapping_columns
    func test_alterUniqueTogether_dropsOnlyThePendingConstraintOnItsColumns() throws {
        try apply("test_aluntodoc", [
            CreateModel(model: smallPony().uniqueTogether("pink", "weight").uniqueTogether("pink")),
            AlterUniqueTogether(name: "Pony", uniqueTogether: [["pink", "weight"]])
        ])
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_aluntodoc_pony", unique: true))
    }

    // Django: test_remove_unique_together_on_pk_field
    func test_alterUniqueTogether_removesTheConstraintOnAPrimaryKeyField() throws {
        let app = "test_rutopkf"
        let projectState = try apply(app, [CreateModel(model: Model("Pony").field("id", .auto()).uniqueTogether("id"))])
        XCTAssertEqual(["\(app)_pony_id_fb61f881_uniq"], try indexNames("\(app)_pony"))
        try apply(app, [AlterUniqueTogether(name: "Pony", uniqueTogether: [])], to: projectState)
        XCTAssertEqual([], try indexNames("\(app)_pony"))
        // The primary key is still there.
        try db.run("INSERT INTO \(app)_pony (id) VALUES (1)")
        assertViolatesConstraint("INSERT INTO \(app)_pony (id) VALUES (1)")
    }

    // Django: test_remove_unique_together_on_unique_field
    func test_alterUniqueTogether_removesTheConstraintOnAUniqueField() throws {
        let app = "test_rutouf"
        let model = Model("Pony").field("id", .auto()).field("name", .char(30).unique()).uniqueTogether("name")
        let projectState = try apply(app, [CreateModel(model: model)])
        XCTAssertEqual(["\(app)_pony_name_694f3b9f_uniq"], try indexNames("\(app)_pony"))
        XCTAssertEqual([["name"], ["name"]], try indexedColumns("\(app)_pony", unique: true))
        try apply(app, [AlterUniqueTogether(name: "Pony", uniqueTogether: [])], to: projectState)
        XCTAssertEqual([], try indexNames("\(app)_pony"))
        // The field's own constraint is still there.
        XCTAssertEqual([["name"]], try indexedColumns("\(app)_pony", unique: true))
    }

    // Django: test_alter_index_together
    func test_alterIndexTogether_createsTheIndexAndDropsIt() throws {
        let projectState = try apply("test_alinto", [CreateModel(model: pony())])
        let snapshot = try schemaSnapshot()
        let operation = AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]])
        let newState = try makeState("test_alinto", after: [operation], from: projectState)
        // Make sure there's no matching index.
        XCTAssertEqual([], try indexedColumns("test_alinto_pony", unique: false))
        // Test the database alteration.
        try forwards(operation, "test_alinto", from: projectState, to: newState)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_alinto_pony", unique: false))
        // And test reversal: the schema is what it was (design gate Q8).
        try backwards(operation, "test_alinto", from: newState, to: projectState)
        XCTAssertEqual([], try indexedColumns("test_alinto_pony", unique: false))
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    // Django: test_alter_index_together_remove_with_unique_together
    func test_alterIndexTogether_leavesAUniqueTogetherOnTheSameFieldsAlone() throws {
        let app = "test_alintoremove_wunto"
        var projectState = try apply(app, [CreateModel(model: pony().uniqueTogether("pink", "weight"))])
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("\(app)_pony", unique: true))
        // Add index together.
        projectState = try apply(app, [AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]])],
                                 to: projectState)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("\(app)_pony", unique: false))
        // Remove index together.
        try apply(app, [AlterIndexTogether(name: "Pony", indexTogether: [])], to: projectState)
        XCTAssertEqual([], try indexedColumns("\(app)_pony", unique: false))
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("\(app)_pony", unique: true))
    }

    // Django: test_alter_index_together_deferred_overlapping_columns
    func test_alterIndexTogether_leavesAPendingUniqueTogetherOnTheSameFieldsAlone() throws {
        try apply("test_alintodoc", [
            CreateModel(model: smallPony().uniqueTogether("pink").indexTogether("pink")),
            AlterIndexTogether(name: "Pony", indexTogether: [])
        ])
        XCTAssertEqual([], try indexedColumns("test_alintodoc_pony", unique: false))
        XCTAssertEqual([["pink"]], try indexedColumns("test_alintodoc_pony", unique: true))
    }

    func test_alterTogether_reportsAStateWithoutItsModel() {
        assertThrows("No installed app with label 'test_alunto' has a model named 'Pony'.",
                     try forwards(AlterUniqueTogether(name: "Pony", uniqueTogether: []), "test_alunto",
                                  from: ProjectState(), to: ProjectState()))
        assertThrows("No installed app with label 'test_alinto' has a model named 'Pony'.",
                     try backwards(AlterIndexTogether(name: "Pony", indexTogether: []), "test_alinto",
                                   from: ProjectState(), to: ProjectState()))
    }
}

class AlterOrderWithRespectToDatabaseTests: ModelOperationTestCase {
    // Django: test_alter_order_with_respect_to
    func test_alterOrderWithRespectTo_addsTheOrderColumnAndRemovesIt() throws {
        let app = "test_alorwrtto"
        let projectState = try apply(app, [CreateModel(model: pony()), CreateModel(model: rider())])
        let snapshot = try schemaSnapshot()
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony")
        let newState = try makeState(app, after: [operation], from: projectState)
        // Make sure there's no matching column.
        XCTAssertEqual(["id", "pony", "friend"], try columnNames("\(app)_rider"))
        // Create some rows before alteration.
        try db.run("INSERT INTO \(app)_pony (id, pink, weight) VALUES (1, 3, 50)")
        try db.run("INSERT INTO \(app)_rider (id, pony, friend) VALUES (1, 1, 1)")
        try db.run("INSERT INTO \(app)_rider (id, pony, friend) VALUES (2, 1, 2)")
        // Test the database alteration.
        try forwards(operation, app, from: projectState, to: newState)
        XCTAssertEqual(["id", "pony", "friend", "_order"], try columnNames("\(app)_rider"))
        // Check for correct value in rows.
        XCTAssertEqual([["1", "1", "1", "0"], ["2", "1", "2", "0"]], try rows("\(app)_rider"))
        // And test reversal: the schema is what it was (design gate Q8), and so are the rows.
        try backwards(operation, app, from: newState, to: projectState)
        XCTAssertEqual(["id", "pony", "friend"], try columnNames("\(app)_rider"))
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual([["1", "1", "1"], ["2", "1", "2"]], try rows("\(app)_rider"))
    }

    func test_alterOrderWithRespectTo_removesTheOrderColumnAndAddsItBack() throws {
        let app = "test_alorwrtto"
        let projectState = try apply(app, [CreateModel(model: pony()),
                                           CreateModel(model: rider().orderWithRespectTo("pony"))])
        let snapshot = try schemaSnapshot()
        XCTAssertEqual(["id", "pony", "friend", "_order"], try columnNames("\(app)_rider"))
        try db.run("INSERT INTO \(app)_pony (id, pink, weight) VALUES (1, 3, 50)")
        try db.run("INSERT INTO \(app)_rider (id, pony, _order) VALUES (1, 1, 4)")
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: nil)
        let newState = try makeState(app, after: [operation], from: projectState)
        try forwards(operation, app, from: projectState, to: newState)
        XCTAssertEqual(["id", "pony", "friend"], try columnNames("\(app)_rider"))
        // The column comes back, and the order it held is gone, as in Django.
        try backwards(operation, app, from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual([["1", "1", "NULL", "0"]], try rows("\(app)_rider"))
    }

    func test_alterOrderWithRespectTo_fillsAnOrderFieldWithoutDefaultWithZero() throws {
        let app = "test_alorwrtto"
        let projectState = try apply(app, [CreateModel(model: pony()), CreateModel(model: rider())])
        try db.run("INSERT INTO \(app)_pony (id, pink, weight) VALUES (1, 3, 50)")
        try db.run("INSERT INTO \(app)_rider (id, pony) VALUES (1, 1)")
        // A model that declares the field itself, without the default the generated one has.
        let newState = try makeState(app, pony(), rider().field("_order", .integer()).orderWithRespectTo("pony"))
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony")
        try forwards(operation, app, from: projectState, to: newState)
        XCTAssertEqual([["1", "1", "NULL", "0"]], try rows("\(app)_rider"))
    }

    func test_alterOrderWithRespectTo_leavesTheColumnAloneWhenTheFieldChanges() throws {
        let app = "test_alorwrtto"
        let projectState = try apply(app, [CreateModel(model: pony()),
                                           CreateModel(model: rider().orderWithRespectTo("pony"))])
        let operation = AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "friend")
        let newState = try makeState(app, after: [operation], from: projectState)
        XCTAssertEqual("friend", try newState.model(app, "rider").orderWithRespectTo)
        XCTAssertEqual([], try statements(of: operation, app, from: projectState, to: newState))
        XCTAssertEqual([], try statements(of: operation, app, from: newState, to: projectState, backwards: true))
    }

    func test_alterOrderWithRespectTo_reportsAStateWithoutItsModel() {
        assertThrows("No installed app with label 'test_alorwrtto' has a model named 'Rider'.",
                     try forwards(AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony"), "test_alorwrtto",
                                  from: ProjectState(), to: ProjectState()))
    }
}

class ModelOptionRoutingTests: ModelOperationTestCase {
    private let operations: [any MigrationOperation] = [
        AlterModelTable(name: "Rider", table: "riders"),
        AlterModelTableComment(name: "Rider", tableComment: "Who rides"),
        AlterUniqueTogether(name: "Rider", uniqueTogether: [["pony", "friend"]]),
        AlterIndexTogether(name: "Rider", indexTogether: [["pony", "friend"]]),
        AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony"),
        AlterModelOptions(name: "Rider", options: ["verbose_name": "Jockey"])
    ]

    /// Asserts that no operation issues a statement for `Rider`, forwards or backwards.
    private func assertIssueNothing(_ app: String, from projectState: ProjectState,
                                    routing: MigrationRouting = MigrationRouting()) throws {
        for operation in operations {
            let newState = try makeState(app, after: [operation], from: projectState)
            XCTAssertNotEqual(projectState, newState, operation.describe())
            resetTrace()
            try forwards(operation, app, from: projectState, to: newState, routing: routing)
            try backwards(operation, app, from: newState, to: projectState, routing: routing)
            XCTAssertEqual([], schemaStatements, operation.describe())
        }
    }

    /// The statements seen so far that change the schema or the rows.
    private var schemaStatements: [String] {
        executed.filter { statement in
            ["CREATE ", "ALTER ", "DROP ", "INSERT ", "UPDATE "].contains { statement.hasPrefix($0) }
        }
    }

    func test_optionOperations_ignoreAnUnmanagedModel() throws {
        try assertIssueNothing("test_opunmo", from: makeState("test_opunmo", pony(), rider().unmanaged()))
    }

    // Django: SwappableOperationTests, for the option operations
    func test_optionOperations_ignoreASwappedModel() throws {
        let routing = Migrator().swappable("TEST_SWAP_MODEL", "migrations.SomeFakeModel").routing
        try assertIssueNothing("test_opswmo", from: makeState("test_opswmo", pony(), rider().swappable("TEST_SWAP_MODEL")),
                               routing: routing)
    }

    func test_optionOperations_ignoreAModelRoutedElsewhere() throws {
        struct Elsewhere: MigrationRouter {
            func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
                model == "rider" ? false : nil
            }
        }
        try assertIssueNothing("test_oprout", from: makeState("test_oprout", pony(), rider()),
                               routing: Migrator().router(Elsewhere()).routing)
    }
}
