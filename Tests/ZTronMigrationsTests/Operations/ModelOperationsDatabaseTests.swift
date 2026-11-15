import XCTest
import SQLite
@testable import ZTronMigrations

// Ports the database side of Django's tests/migrations/test_operations.py for CreateModel,
// DeleteModel and RenameModel, and the CreateModel cases of tests/migrations/test_multidb.py. The
// cases that are not ported are listed, with their reason codes, at the top of CreateModelTests.swift
// and ModelOperationsTests.swift.
class CreateModelDatabaseTests: ModelOperationTestCase {
    private let pink = SQLite.Expression<Int>("pink")
    private let weight = SQLite.Expression<Double>("weight")
    private let price = SQLite.Expression<Int?>("price")
    private let authorName = SQLite.Expression<String>("name")

    // Django: test_create_model
    func test_createModel_createsAndDropsTheTable() throws {
        let operation = CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(1)))
        let projectState = ProjectState()
        let newState = try makeState("test_crmo", after: [operation])
        XCTAssertEqual([], try tableNames())
        try forwards(operation, "test_crmo", from: projectState, to: newState)
        XCTAssertEqual(["test_crmo_pony"], try tableNames())
        XCTAssertEqual(["id", "pink"], try columnNames("test_crmo_pony"))
        // And test reversal.
        try backwards(operation, "test_crmo", from: newState, to: projectState)
        XCTAssertEqual([], try tableNames())
    }

    func test_createModel_backwardsRestoresTheSchema() throws {
        // Another table first: SQLite keeps its sqlite_sequence table once a key auto-increments.
        let projectState = try apply("test_crmo", [CreateModel(model: pony())])
        let snapshot = try schemaSnapshot()
        let operation = CreateModel(model: rider().indexTogether("pony", "friend").uniqueTogether("pony", "friend"))
        let newState = try makeState("test_crmo", after: [operation], from: projectState)
        try forwards(operation, "test_crmo", from: projectState, to: newState)
        XCTAssertEqual(["test_crmo_pony", "test_crmo_rider"], try tableNames())
        XCTAssertEqual(4, try indexNames("test_crmo_rider").count)
        // The schema is what it was (design gate Q8).
        try backwards(operation, "test_crmo", from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    // Django: test_create_model_with_unique_after
    func test_createModel_canBeFollowedByAlterUniqueTogetherInOneSession() throws {
        let rider = Model("Rider").field("id", .auto()).field("number", .integer().default(1))
            .field("pony", .foreignKey("test_crmoua.Pony"))
        try apply("test_crmoua", [
            CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(1))),
            CreateModel(model: rider),
            AlterUniqueTogether(name: "Rider", uniqueTogether: [["number", "pony"]])
        ])
        XCTAssertEqual(["test_crmoua_pony", "test_crmoua_rider"], try tableNames())
        XCTAssertEqual([["number", "pony"]], try indexedColumns("test_crmoua_rider", unique: true))
    }

    // Django: test_create_fk_models_to_pk_field_db_collation
    func test_createModel_givesAForeignKeyTheCollationOfTheKeyItPointsAt() throws {
        let app = "test_cfkmtopkfdbc"
        let projectState = try apply(app, [CreateModel(model: Model("Pony").field("id", .char(10).primaryKey().collate("NOCASE")))])
        // ForeignKey.
        let rider = CreateModel(model: Model("Rider").field("id", .auto()).field("pony", .foreignKey("Pony")))
        var newState = try makeState(app, after: [rider], from: projectState)
        try forwards(rider, app, from: projectState, to: newState)
        XCTAssertTrue(try tableSQL("\(app)_rider").uppercased().contains("NOCASE"))
        try backwards(rider, app, from: newState, to: projectState)
        // OneToOneField.
        let shetland = CreateModel(model: Model("ShetlandPony").field("pony", .oneToOne("Pony").primaryKey())
            .field("cuteness", .integer().default(1)))
        newState = try makeState(app, after: [shetland], from: projectState)
        try forwards(shetland, app, from: projectState, to: newState)
        XCTAssertTrue(try tableSQL("\(app)_shetlandpony").uppercased().contains("NOCASE"))
        try backwards(shetland, app, from: newState, to: projectState)
        XCTAssertEqual(["\(app)_pony"], try tableNames())
    }

    // Django: test_create_model_inheritance
    func test_createModel_createsTheTableOfAModelThatInherits() throws {
        let projectState = try apply("test_crmoih", [CreateModel(model: pony())])
        let operation = CreateModel(model: shetlandPony("test_crmoih"))
        let newState = try makeState("test_crmoih", after: [operation], from: projectState)
        try forwards(operation, "test_crmoih", from: projectState, to: newState)
        XCTAssertEqual(["test_crmoih_pony", "test_crmoih_shetlandpony"], try tableNames())
        XCTAssertEqual(["pony_ptr -> test_crmoih_pony.id"], try foreignKeys("test_crmoih_shetlandpony"))
        try backwards(operation, "test_crmoih", from: newState, to: projectState)
        XCTAssertEqual(["test_crmoih_pony"], try tableNames())
    }

    // Django: test_create_unmanaged_model
    func test_createModel_ignoresAnUnmanagedModel() throws {
        let projectState = try apply("test_crummo", [CreateModel(model: pony())])
        let operation = CreateModel(model: Model("UnmanagedPony").field("id", .auto()).unmanaged())
        let newState = try makeState("test_crummo", after: [operation], from: projectState)
        XCTAssertEqual([], try statements(of: operation, "test_crummo", from: projectState, to: newState))
        XCTAssertEqual(["test_crummo_pony"], try tableNames())
        XCTAssertEqual([], try statements(of: operation, "test_crummo", from: newState, to: projectState, backwards: true))
        XCTAssertEqual(["test_crummo_pony"], try tableNames())
    }

    // Django: SwappableOperationTests.test_create_ignore_swapped
    func test_createModel_ignoresASwappedModel() throws {
        let routing = Migrator().swappable("TEST_SWAP_MODEL", "migrations.SomeFakeModel").routing
        let operation = CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(1))
            .swappable("TEST_SWAP_MODEL"))
        let projectState = ProjectState()
        let newState = try makeState("test_crigsw", after: [operation])
        XCTAssertEqual(2, try newState.model("test_crigsw", "pony").fields.count)
        try forwards(operation, "test_crigsw", from: projectState, to: newState, routing: routing)
        XCTAssertEqual([], try tableNames())
        try backwards(operation, "test_crigsw", from: newState, to: projectState, routing: routing)
        XCTAssertEqual([], try tableNames())
        // Without the setting the model is not swapped out and gets its table.
        try forwards(operation, "test_crigsw", from: projectState, to: newState)
        XCTAssertEqual(["test_crigsw_pony"], try tableNames())
    }

    func test_createModel_ignoresAModelRoutedElsewhere() throws {
        struct Elsewhere: MigrationRouter {
            func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
                model == "pony" ? false : nil
            }
        }
        let routing = Migrator().router(Elsewhere()).routing
        let operation = CreateModel(model: Model("Pony").field("id", .auto()))
        try forwards(operation, "test_crmo", from: ProjectState(), to: makeState("test_crmo", after: [operation]),
                     routing: routing)
        XCTAssertEqual([], try tableNames())
    }

    /// A router with one answer for everything. Django's tests/migrations/test_multidb.py has three:
    /// `AgnosticRouter` (`nil`), `MigrateNothingRouter` (`false`) and `MigrateEverythingRouter` (`true`).
    private struct FixedRouter: MigrationRouter {
        var answer: Bool?

        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            answer
        }
    }

    // Django: MultiDBOperationTests._test_create_model
    private func assertCreateModel(_ app: String, routers: [Bool?], runs shouldRun: Bool,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let routing = routers.reduce(Migrator()) { $0.router(FixedRouter(answer: $1)) }.routing
        let operation = CreateModel(model: Model("Pony").field("id", .auto()))
        let newState = try makeState(app, after: [operation])
        XCTAssertEqual([], try tableNames(), file: file, line: line)
        try forwards(operation, app, from: ProjectState(), to: newState, routing: routing)
        XCTAssertEqual(shouldRun ? ["\(app)_pony"] : [], try tableNames(), file: file, line: line)
        // And test reversal.
        try backwards(operation, app, from: newState, to: ProjectState(), routing: routing)
        XCTAssertEqual([], try tableNames(), file: file, line: line)
    }

    // Django: MultiDBOperationTests.test_create_model, test_create_model2 and test_create_model3
    func test_createModel_honorsARouter() throws {
        try assertCreateModel("test_mltdb_crmo", routers: [nil], runs: true)
        try assertCreateModel("test_mltdb_crmo2", routers: [false], runs: false)
        try assertCreateModel("test_mltdb_crmo3", routers: [true], runs: true)
    }

    // Django: MultiDBOperationTests.test_create_model4
    func test_createModel_asksTheRoutersInOrder() throws {
        try assertCreateModel("test_mltdb_crmo4", routers: [nil, nil], runs: true)
        try assertCreateModel("test_mltdb_crmo4", routers: [false, true], runs: false)
        try assertCreateModel("test_mltdb_crmo4", routers: [true, false], runs: true)
    }

    // Django: test_create_model_with_constraint
    func test_createModel_createsCheckConstraints() throws {
        let operation = CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(3))
            .check("test_constraint_pony_pink_gt_2", pink > 2))
        let newState = try makeState("test_crmo", after: [operation])
        try forwards(operation, "test_crmo", from: ProjectState(), to: newState)
        assertViolatesConstraint("INSERT INTO test_crmo_pony (id, pink) VALUES (1, 1)")
        try db.run("INSERT INTO test_crmo_pony (id, pink) VALUES (1, 3)")
        try backwards(operation, "test_crmo", from: newState, to: ProjectState())
        XCTAssertEqual([], try tableNames())
    }

    // Django: test_create_model_with_boolean_expression_in_check_constraint
    func test_createModel_createsCheckConstraintsFromBooleanExpressions() throws {
        let app = "test_crmobechc"
        let operation = CreateModel(model: Model("Product").field("id", .auto()).field("price", .integer().null())
            .check("\(app)_price_lt_1000_raw", SQLite.Expression<Bool?>("price < ?", [1000]))
            .check("\(app)_price_neq_500_wrap", price > 500 || price < 500))
        try forwards(operation, app, from: ProjectState(), to: makeState(app, after: [operation]))
        assertViolatesConstraint("INSERT INTO \(app)_product (id, price) VALUES (1, 1000)")
        try db.run("INSERT INTO \(app)_product (id, price) VALUES (1, 999)")
        assertViolatesConstraint("INSERT INTO \(app)_product (id, price) VALUES (2, 500)")
        try db.run("INSERT INTO \(app)_product (id, price) VALUES (2, 499)")
    }

    // Django: test_create_model_with_partial_unique_constraint
    func test_createModel_createsPartialUniqueConstraints() throws {
        let operation = CreateModel(model: Model("Pony").field("id", .auto()).field("pink", .integer().default(3))
            .field("weight", .float())
            .constraint(.unique("test_constraint_pony_pink_for_weight_gt_5_uniq", ["pink"], where: weight > 5)))
        let newState = try makeState("test_crmo", after: [operation])
        XCTAssertEqual(1, try newState.model("test_crmo", "pony").constraints.count)
        try forwards(operation, "test_crmo", from: ProjectState(), to: newState)
        // Test constraint works.
        try db.run("INSERT INTO test_crmo_pony (pink, weight) VALUES (1, 4.0)")
        try db.run("INSERT INTO test_crmo_pony (pink, weight) VALUES (1, 4.0)")
        try db.run("INSERT INTO test_crmo_pony (pink, weight) VALUES (1, 6.0)")
        assertViolatesConstraint("INSERT INTO test_crmo_pony (pink, weight) VALUES (1, 7.0)")
        try backwards(operation, "test_crmo", from: newState, to: ProjectState())
        XCTAssertEqual([], try tableNames())
    }

    // Django: test_create_model_constraint_percent_escaping
    func test_createModel_keepsWildcardsAndQuestionMarksInConstraintLiterals() throws {
        let app = "add_constraint_string_quoting"
        let checks: [(Expressible, valid: String, invalid: String)] = [
            (authorName.like("Albert%"), "Alberta", "Artur"),
            (authorName == "%", "%", "Albert"),
            (authorName != "what?", "what", "what?")
        ]
        for (check, valid, invalid) in checks {
            let operation = CreateModel(model: Model("Author").field("id", .auto()).field("name", .char(100))
                .check("constraint", check))
            let state = try makeState(app, after: [operation])
            try forwards(operation, app, from: ProjectState(), to: state)
            try db.run("INSERT INTO \(app)_author (name) VALUES (?)", valid)
            XCTAssertThrowsError(try db.run("INSERT INTO \(app)_author (name) VALUES (?)", invalid))
            try forwards(DeleteModel(name: "Author"), app, from: state, to: ProjectState())
        }
    }

    func test_createModel_createsTheIndexTogetherIndexesItself() throws {
        let operation = CreateModel(model: pony().indexTogether("pink", "weight"))
        let newState = try makeState("test_crmoit", after: [operation])
        try forwards(operation, "test_crmoit", from: ProjectState(), to: newState)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_crmoit_pony", unique: false))
    }

    func test_createModel_reportsAStateWithoutItsModel() {
        let operation = CreateModel(model: Model("Pony").field("id", .auto()))
        assertThrows("No installed app with label 'test_crmo' has a model named 'Pony'.",
                     try forwards(operation, "test_crmo", from: ProjectState(), to: ProjectState()))
        assertThrows("No installed app with label 'test_crmo' has a model named 'Pony'.",
                     try backwards(operation, "test_crmo", from: ProjectState(), to: ProjectState()))
    }

    /// The `sql` column of `sqlite_master` for a table.
    private func tableSQL(_ table: String) throws -> String {
        (try db.scalar("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?", table) as? String) ?? ""
    }
}

class DeleteModelDatabaseTests: ModelOperationTestCase {
    // Django: test_delete_model
    func test_deleteModel_dropsAndRecreatesTheTable() throws {
        let projectState = try apply("test_dlmo", [CreateModel(model: pony())])
        let snapshot = try schemaSnapshot()
        let operation = DeleteModel(name: "Pony")
        let newState = try makeState("test_dlmo", after: [operation], from: projectState)
        XCTAssertEqual(["test_dlmo_pony"], try tableNames())
        try forwards(operation, "test_dlmo", from: projectState, to: newState)
        XCTAssertEqual([], try tableNames())
        // And test reversal: the schema is what it was (design gate Q8).
        try backwards(operation, "test_dlmo", from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    func test_deleteModel_bringsTheIndexTogetherIndexesBack() throws {
        let projectState = try apply("test_dlmoit", [CreateModel(model: pony().indexTogether("pink", "weight"))])
        let snapshot = try schemaSnapshot()
        let operation = DeleteModel(name: "Pony")
        let newState = try makeState("test_dlmoit", after: [operation], from: projectState)
        try forwards(operation, "test_dlmoit", from: projectState, to: newState)
        XCTAssertEqual([], try tableNames())
        // Django creates the table alone; the schema here is what it was (design gate Q8).
        try backwards(operation, "test_dlmoit", from: newState, to: projectState)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("test_dlmoit_pony", unique: false))
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    // Django: test_delete_mti_model
    func test_deleteModel_dropsOnlyTheChildOfAnInheritedModel() throws {
        let projectState = try apply("test_dlmtimo", [CreateModel(model: pony()), CreateModel(model: shetlandPony("test_dlmtimo"))])
        let operation = DeleteModel(name: "ShetlandPony")
        let newState = try makeState("test_dlmtimo", after: [operation], from: projectState)
        XCTAssertEqual(["pony_ptr", "cuteness"], try columnNames("test_dlmtimo_shetlandpony"))
        try forwards(operation, "test_dlmtimo", from: projectState, to: newState)
        XCTAssertEqual(["test_dlmtimo_pony"], try tableNames())
        try backwards(operation, "test_dlmtimo", from: newState, to: projectState)
        XCTAssertEqual(["test_dlmtimo_pony", "test_dlmtimo_shetlandpony"], try tableNames())
        XCTAssertEqual(["pony_ptr", "cuteness"], try columnNames("test_dlmtimo_shetlandpony"))
    }

    // Django: SwappableOperationTests.test_delete_ignore_swapped
    func test_deleteModel_ignoresASwappedModel() throws {
        let routing = Migrator().swappable("TEST_SWAP_MODEL", "migrations.SomeFakeModel").routing
        let projectState = try makeState("test_dligsw", pony().swappable("TEST_SWAP_MODEL"))
        let operation = DeleteModel(name: "Pony")
        let newState = try makeState("test_dligsw", after: [operation], from: projectState)
        try forwards(operation, "test_dligsw", from: projectState, to: newState, routing: routing)
        XCTAssertEqual([], try tableNames())
        try backwards(operation, "test_dligsw", from: newState, to: projectState, routing: routing)
        XCTAssertEqual([], try tableNames())
    }

    func test_deleteModel_reportsAStateWithoutItsModel() {
        assertThrows("No installed app with label 'test_dlmo' has a model named 'Pony'.",
                     try forwards(DeleteModel(name: "Pony"), "test_dlmo", from: ProjectState(), to: ProjectState()))
        assertThrows("No installed app with label 'test_dlmo' has a model named 'Pony'.",
                     try backwards(DeleteModel(name: "Pony"), "test_dlmo", from: ProjectState(), to: ProjectState()))
    }
}

class RenameModelDatabaseTests: ModelOperationTestCase {
    // Django: test_rename_model
    func test_renameModel_renamesTheTableAndRepointsForeignKeys() throws {
        let projectState = try apply("test_rnmo", [CreateModel(model: pony()), CreateModel(model: rider())])
        let snapshot = try schemaSnapshot()
        try db.run("INSERT INTO test_rnmo_pony (id, pink, weight) VALUES (1, 3, 1.5)")
        try db.run("INSERT INTO test_rnmo_rider (id, pony) VALUES (7, 1)")
        let operation = RenameModel(oldName: "Pony", newName: "Horse")
        XCTAssertEqual(["test_rnmo_pony", "test_rnmo_rider"], try tableNames())
        XCTAssertEqual(["friend -> test_rnmo_rider.id", "pony -> test_rnmo_pony.id"], try foreignKeys("test_rnmo_rider"))
        // Migrate forwards.
        let newState = try apply("test_rnmo", [operation], to: projectState)
        XCTAssertEqual(["test_rnmo_horse", "test_rnmo_rider"], try tableNames())
        XCTAssertEqual(["friend -> test_rnmo_rider.id", "pony -> test_rnmo_horse.id"], try foreignKeys("test_rnmo_rider"))
        XCTAssertEqual([["7", "1", "NULL"]], try rows("test_rnmo_rider"))
        XCTAssertEqual(1, try rows("test_rnmo_horse").count)
        // Migrate backwards: the schema is what it was (design gate Q8), and so are the rows.
        try backwards(operation, "test_rnmo", from: newState, to: projectState)
        XCTAssertEqual(["test_rnmo_pony", "test_rnmo_rider"], try tableNames())
        XCTAssertEqual(["friend -> test_rnmo_rider.id", "pony -> test_rnmo_pony.id"], try foreignKeys("test_rnmo_rider"))
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual([["7", "1", "NULL"]], try rows("test_rnmo_rider"))
    }

    // Django: test_rename_model_with_self_referential_fk
    func test_renameModel_repointsASelfReferentialForeignKey() throws {
        let projectState = try apply("test_rmwsrf", [CreateModel(model: pony()), CreateModel(model: rider())])
        let operation = RenameModel(oldName: "Rider", newName: "HorseRider")
        let newState = try makeState("test_rmwsrf", after: [operation], from: projectState)
        XCTAssertEqual(["friend -> test_rmwsrf_rider.id", "pony -> test_rmwsrf_pony.id"], try foreignKeys("test_rmwsrf_rider"))
        try forwards(operation, "test_rmwsrf", from: projectState, to: newState)
        XCTAssertEqual(["test_rmwsrf_horserider", "test_rmwsrf_pony"], try tableNames())
        XCTAssertEqual(["friend -> test_rmwsrf_horserider.id", "pony -> test_rmwsrf_pony.id"],
                       try foreignKeys("test_rmwsrf_horserider"))
        // And test reversal.
        try backwards(operation, "test_rmwsrf", from: newState, to: projectState)
        XCTAssertEqual(["test_rmwsrf_pony", "test_rmwsrf_rider"], try tableNames())
        XCTAssertEqual(["friend -> test_rmwsrf_rider.id", "pony -> test_rmwsrf_pony.id"], try foreignKeys("test_rmwsrf_rider"))
    }

    // Django: test_rename_model_with_self_referential_fk_collect_sql
    func test_renameModel_collectsSQLWithoutTouchingTheRenamedTable() throws {
        let app = "test_rmwsrfcs"
        let projectState = try apply(app, [CreateModel(model: pony()), CreateModel(model: rider())])
        let operation = RenameModel(oldName: "Rider", newName: "HorseRider")
        let newState = try makeState(app, after: [operation], from: projectState)
        // Forwards: only the old table exists, so the renamed table can't be introspected.
        var collected = try db.schemaEditor(collectSQL: true) { editor -> String in
            try operation.databaseForwards(app, editor, from: projectState, to: newState)
            return editor.collectedSQL.joined(separator: "\n")
        }
        XCTAssertTrue(collected.contains(quoteName("\(app)_horserider")))
        XCTAssertTrue(collected.contains(quoteName("friend")))
        XCTAssertEqual(["\(app)_pony", "\(app)_rider"], try tableNames())
        // Backwards: apply the rename for real so the renamed table exists, then collect the reverse SQL.
        try forwards(operation, app, from: projectState, to: newState)
        collected = try db.schemaEditor(collectSQL: true) { editor -> String in
            try operation.databaseBackwards(app, editor, from: newState, to: projectState)
            return editor.collectedSQL.joined(separator: "\n")
        }
        XCTAssertTrue(collected.contains(quoteName("\(app)_rider")))
        XCTAssertTrue(collected.contains(quoteName("friend")))
        XCTAssertEqual(["\(app)_horserider", "\(app)_pony"], try tableNames())
    }

    // Django: test_rename_model_with_superclass_fk
    func test_renameModel_leavesForeignKeysToTheSuperclassAlone() throws {
        let projectState = try apply("test_rmwsc", [CreateModel(model: pony()), CreateModel(model: rider()),
                                                    CreateModel(model: shetlandPony("test_rmwsc"))])
        let operation = RenameModel(oldName: "ShetlandPony", newName: "LittleHorse")
        let newState = try makeState("test_rmwsc", after: [operation], from: projectState)
        XCTAssertEqual(["friend -> test_rmwsc_rider.id", "pony -> test_rmwsc_pony.id"], try foreignKeys("test_rmwsc_rider"))
        try forwards(operation, "test_rmwsc", from: projectState, to: newState)
        // Now we have a little horse table, not shetland pony.
        XCTAssertEqual(["test_rmwsc_littlehorse", "test_rmwsc_pony", "test_rmwsc_rider"], try tableNames())
        // But the foreign keys still point at pony, not little horse.
        XCTAssertEqual(["friend -> test_rmwsc_rider.id", "pony -> test_rmwsc_pony.id"], try foreignKeys("test_rmwsc_rider"))
    }

    // Django: test_rename_model_no_relations_with_db_table_noop
    func test_renameModel_issuesNothingWhenTheTableKeepsItsName() throws {
        let app = "test_rmwdbtnoop"
        let projectState = try apply(app, [CreateModel(model: pony().table("my_pony"))])
        let operation = RenameModel(oldName: "Pony", newName: "LittleHorse")
        let newState = try makeState(app, after: [operation], from: projectState)
        XCTAssertEqual([], try statements(of: operation, app, from: projectState, to: newState))
    }

    // Django: test_rename_model_with_db_table_and_fk_noop
    func test_renameModel_issuesNothingWhenAReferencedTableKeepsItsName() throws {
        let app = "test_rmwdbtfk"
        let projectState = try apply(app, [CreateModel(model: pony().table("my_pony")), CreateModel(model: rider())])
        let operation = RenameModel(oldName: "Pony", newName: "LittleHorse")
        let newState = try makeState(app, after: [operation], from: projectState)
        XCTAssertEqual([], try statements(of: operation, app, from: projectState, to: newState))
    }

    func test_renameModel_repointsCompositeForeignKeyConstraints() throws {
        let tool = Model("Tool").field("name", Field(String.self)).field("tab", Field(String.self)).primaryKey("name", "tab")
        let gallery = Model("Gallery")
            .field("id", .auto())
            .field("tool", Field(String.self))
            .field("tab", Field(String.self))
            .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"], onUpdate: .cascade)
        let projectState = try apply("ztron", [CreateModel(model: tool), CreateModel(model: gallery)])
        let snapshot = try schemaSnapshot()
        try db.run("INSERT INTO ztron_tool (name, tab) VALUES ('wrench', 'main')")
        try db.run("INSERT INTO ztron_gallery (id, tool, tab) VALUES (1, 'wrench', 'main')")
        XCTAssertEqual(["tab -> ztron_tool.tab", "tool -> ztron_tool.name"], try foreignKeys("ztron_gallery"))
        let operation = RenameModel(oldName: "Tool", newName: "Instrument")
        let newState = try apply("ztron", [operation], to: projectState)
        XCTAssertEqual(["ztron_gallery", "ztron_instrument"], try tableNames())
        XCTAssertEqual(["tab -> ztron_instrument.tab", "tool -> ztron_instrument.name"], try foreignKeys("ztron_gallery"))
        XCTAssertEqual([["1", "'wrench'", "'main'"]], try rows("ztron_gallery"))
        try backwards(operation, "ztron", from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual([["1", "'wrench'", "'main'"]], try rows("ztron_gallery"))
    }

    func test_renameModel_followsForeignKeysFromOtherApps() throws {
        var state = try apply("ztron", [CreateModel(model: Model("Tool").field("id", .auto()))])
        state = try apply("guides", [CreateModel(model: Model("Walkthrough").field("id", .auto())
            .field("tool", .foreignKey("ztron.Tool")))], to: state)
        try apply("ztron", [RenameModel(oldName: "Tool", newName: "Instrument")], to: state)
        XCTAssertEqual(["tool -> ztron_instrument.id"], try foreignKeys("guides_walkthrough"))
    }

    func test_renameModel_buildsATableWithSeveralReferencesOnce() throws {
        let tool = Model("Tool").field("id", .auto()).field("code", .char(8).unique())
        let loan = Model("Loan")
            .field("id", .auto())
            .field("tool", .foreignKey("Tool"))
            .field("spare", .foreignKey("Tool").null())
            .field("code", .char(8))
            .foreignKey("loan_code_fk", ["code"], references: "Tool", ["code"])
        let projectState = try apply("ztron", [CreateModel(model: tool), CreateModel(model: loan)])
        let snapshot = try schemaSnapshot()
        let operation = RenameModel(oldName: "Tool", newName: "Instrument")
        let newState = try makeState("ztron", after: [operation], from: projectState)
        let issued = try statements(of: operation, "ztron", from: projectState, to: newState)
        XCTAssertEqual(1, issued.filter { $0.hasPrefix("CREATE TABLE") }.count)
        XCTAssertEqual(["code -> ztron_instrument.code", "spare -> ztron_instrument.id", "tool -> ztron_instrument.id"],
                       try foreignKeys("ztron_loan"))
        XCTAssertEqual(["id", "tool", "spare", "code"], try columnNames("ztron_loan"))
        try backwards(operation, "ztron", from: newState, to: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
    }

    func test_renameModel_runsInTheSessionThatCreatedTheModels() throws {
        try apply("test_rnmoss", [
            CreateModel(model: pony()),
            CreateModel(model: rider().uniqueTogether("pony", "friend")),
            RenameModel(oldName: "Pony", newName: "Horse")
        ])
        XCTAssertEqual(["test_rnmoss_horse", "test_rnmoss_rider"], try tableNames())
        XCTAssertEqual(["friend -> test_rnmoss_rider.id", "pony -> test_rnmoss_horse.id"],
                       try foreignKeys("test_rnmoss_rider"))
        // What the creation of the table left pending ran, once: two field indexes and the unique one.
        XCTAssertEqual(3, try indexNames("test_rnmoss_rider").count)
        XCTAssertEqual([["pony", "friend"]], try indexedColumns("test_rnmoss_rider", unique: true))
    }

    func test_renameModel_leavesTheTablesOfModelsThatAreNotMigratedAlone() throws {
        let legacy = Model("Legacy").field("id", .auto()).field("pony", .foreignKey("Pony")).unmanaged()
        let projectState = try apply("test_rnmoum", [CreateModel(model: pony()), CreateModel(model: legacy)])
        XCTAssertEqual(["test_rnmoum_pony"], try tableNames())
        // Django would alter the field of the unmanaged model, whose table it never created.
        let newState = try apply("test_rnmoum", [RenameModel(oldName: "Pony", newName: "Horse")], to: projectState)
        XCTAssertEqual(["test_rnmoum_horse"], try tableNames())
        XCTAssertEqual("test_rnmoum.Horse", try newState.model("test_rnmoum", "legacy").fields["pony"]?.relation?.to)
    }

    func test_renameModel_ignoresASwappedModel() throws {
        let routing = Migrator().swappable("TEST_SWAP_MODEL", "migrations.SomeFakeModel").routing
        let projectState = try makeState("test_rnsw", pony().swappable("TEST_SWAP_MODEL"))
        let operation = RenameModel(oldName: "Pony", newName: "Horse")
        let newState = try makeState("test_rnsw", after: [operation], from: projectState)
        try forwards(operation, "test_rnsw", from: projectState, to: newState, routing: routing)
        try backwards(operation, "test_rnsw", from: newState, to: projectState, routing: routing)
        XCTAssertEqual([], try tableNames())
    }

    func test_renameModel_reportsAStateWithoutItsModel() throws {
        let projectState = try makeState("test_rnmo", pony())
        let operation = RenameModel(oldName: "Pony", newName: "Horse")
        assertThrows("No installed app with label 'test_rnmo' has a model named 'Horse'.",
                     try forwards(operation, "test_rnmo", from: projectState, to: projectState))
    }
}

class ModelOperationSequenceDatabaseTests: ModelOperationTestCase {
    private let operations: [any MigrationOperation] = [
        AlterUniqueTogether(name: "Rider", uniqueTogether: [["pony", "friend"]]),
        AlterIndexTogether(name: "Pony", indexTogether: [["pink", "weight"]]),
        AlterOrderWithRespectTo(name: "Rider", orderWithRespectTo: "pony"),
        RenameModel(oldName: "Pony", newName: "Horse"),
        AlterModelTable(name: "Horse", table: "horses"),
        AlterModelOptions(name: "Horse", options: ["verbose_name": "Steed"]),
        AlterModelTableComment(name: "Rider", tableComment: "Who rides")
    ]

    /// What the database looks like after `operations`.
    private func assertApplied(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(["horses", "test_seq_rider"], try tableNames(), file: file, line: line)
        XCTAssertEqual(["id", "pony", "friend", "_order"], try columnNames("test_seq_rider"), file: file, line: line)
        XCTAssertEqual(["friend -> test_seq_rider.id", "pony -> horses.id"], try foreignKeys("test_seq_rider"),
                       file: file, line: line)
        XCTAssertEqual([["pony", "friend"]], try indexedColumns("test_seq_rider", unique: true), file: file, line: line)
        XCTAssertEqual([["pink", "weight"]], try indexedColumns("horses", unique: false), file: file, line: line)
        XCTAssertEqual([["1", "1", "NULL", "0"]], try rows("test_seq_rider"), file: file, line: line)
    }

    func test_operations_applyAndUnapplyInOneSessionEach() throws {
        let projectState = try apply("test_seq", [CreateModel(model: pony()), CreateModel(model: rider())])
        let snapshot = try schemaSnapshot()
        try db.run("INSERT INTO test_seq_pony (id, pink, weight) VALUES (1, 3, 50)")
        try db.run("INSERT INTO test_seq_rider (id, pony) VALUES (1, 1)")
        try apply("test_seq", operations, to: projectState)
        try assertApplied()
        // The schema is what it was (design gate Q8), and so are the rows.
        try unapply("test_seq", operations, from: projectState)
        XCTAssertEqual(snapshot, try schemaSnapshot())
        XCTAssertEqual([["1", "1", "NULL"]], try rows("test_seq_rider"))
        XCTAssertEqual(1, try rows("test_seq_pony").count)
    }

    func test_operations_applyInTheSessionThatCreatesTheModels() throws {
        let creations: [any MigrationOperation] = [CreateModel(model: pony()), CreateModel(model: rider())]
        try apply("test_seq", creations + operations)
        try db.run("INSERT INTO horses (id, pink, weight) VALUES (1, 3, 50)")
        try db.run("INSERT INTO test_seq_rider (id, pony, _order) VALUES (1, 1, 0)")
        try assertApplied()
        // And everything goes away again, in one session.
        try unapply("test_seq", creations + operations, from: ProjectState())
        XCTAssertEqual([], try tableNames())
    }
}
