import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F04, F06, F22, F24 and F25: what the proofs do not pin.
final class RunningRegressionTests: MigrationTestCase {
    private struct Recorder: MigrationRouter {
        let asked: @Sendable (String?, [String: String]) -> Void

        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            asked(model, hints)
            return nil
        }
    }

    // F04
    func test_anExplicitModel_winsOverTheHint_andTheHintStaysAHint() {
        nonisolated(unsafe) var asked = [String]()
        let routing = MigrationRouting(routers: [Recorder { model, hints in
            asked.append("\(model ?? "nil") \(hints["model_name"] ?? "nil")")
        }])
        _ = routing.allowMigrate(app: "a", model: "pony", hints: ["model_name": "rider"])
        _ = routing.allowMigrate(app: "a", hints: ["model_name": "rider"])
        _ = routing.allowMigrate(app: "a", hints: ["other": "x"])
        XCTAssertEqual(["pony rider", "rider rider", "nil nil"], asked)
    }

    // F06
    func test_everyVerb_reportsWhatValidateReports() {
        let broken = Migrator().app(
            "library",
            Migration("0001_initial").createModel(Model("Author").field("name", .char(100))),
            Migration("0002_ghost").after("0001_initial").addField("Ghost", "name", .char(100))
        )
        let expected = MigrationError.invalid("No installed app with label 'library' has a model named 'ghost'.")
        let verbs: [(String, () throws -> Void)] = [
            ("status", { _ = try broken.status(self.db) }), ("show", { _ = try broken.show(self.db) }),
            ("showPlan", { _ = try broken.showPlan(self.db) }), ("sql", { _ = try broken.sql(self.db, "library", "0001") }),
            ("prune", { _ = try broken.prune(self.db, "library") }), ("migrate to", { _ = try broken.migrate(self.db, "library") })
        ]
        for (name, verb) in verbs {
            XCTAssertThrowsError(try verb(), name) { XCTAssertEqual(expected, $0 as? MigrationError, name) }
        }
        XCTAssertEqual([], try tableNames())
    }

    // F22
    func test_sqliteFolded_foldsTheLettersAToZOnly() {
        XCTAssertEqual("abc_z09", "ABC_z09".sqliteFolded)
        XCTAssertEqual("Ärger straße İ", "ÄRGER STRAßE İ".sqliteFolded)
        XCTAssertEqual("", "".sqliteFolded)
    }

    // F24
    func test_aViewWithTheHistoryTablesName_readsAsNoHistory_andCannotBecomeOne() throws {
        try db.run("CREATE VIEW ztron_migrations AS SELECT 1 AS id, 'a' AS app, 'b' AS name, 'c' AS applied")
        let migrator = Library.migrator
        XCTAssertEqual([.pending, .pending], try migrator.status(db).map(\.mark))
        XCTAssertThrowsError(try migrator.migrate(db)) { error in
            guard case .schemaMissing(let message)? = error as? MigrationError else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(message.hasPrefix("Unable to create the ztron_migrations table ("), message)
        }
        XCTAssertEqual([], try tableNames())
    }

    // F25
    func test_pruneBlockedByASquash_writesItsNoticesAtVerbosityZero() throws {
        try Library.migrator.migrate(db)
        let output = BufferedOutput()
        let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second").createModel(Library.author)).output(output, verbosity: 0)
        XCTAssertEqual([], try squashed.prune(db, "migrations"))
        XCTAssertTrue(output.text.hasPrefix("  Cannot use --prune because"), output.text)
        XCTAssertTrue(output.text.hasSuffix("their Migration classes.\n"), output.text)
    }
}
