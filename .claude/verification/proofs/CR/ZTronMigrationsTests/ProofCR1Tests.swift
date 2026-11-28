import SQLite
import XCTest
@testable import ZTronMigrations

/// Django's `RunSQL` and `RunPython` call `router.allow_migrate(alias, app_label, **self.hints)`, so a
/// router's `model_name` parameter receives `hints={"model_name": ...}`. The Django documentation of
/// `allow_migrate` says `model_name` "is None for RunPython and RunSQL operations unless they
/// provide it using hints". `MigrationRouter.allowMigrate(database:app:model:hints:)` is the port.
final class ProofCR1Tests: MigrationTestCase {
    /// The router of Django's documentation: the pony model lives on database "other" only.
    private final class PonyRouter: MigrationRouter, @unchecked Sendable {
        private let lock = NSLock()
        private var asked = [String]()

        /// The `model` argument of every call, in order.
        var models: [String] {
            lock.lock()
            defer { lock.unlock() }
            return asked
        }

        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            lock.lock()
            asked.append(model ?? "nil")
            lock.unlock()
            return model == "pony" ? database == "other" : nil
        }
    }

    private func ponyMigrator(_ router: PonyRouter) -> Migrator {
        let migration = Migration("0001_initial")
            .createModel(Model("Pony").field("weight", Field(Int.self)))
            .runSQL("INSERT INTO \"library_pony\" (\"weight\") VALUES (1)", reverse: "", hints: ["model_name": "pony"])
        return Migrator().app("library", migration).router(router)
    }

    func test_CR1_routerReceivesTheModelNameHintOfRunSQL() {
        let router = PonyRouter()
        _ = try? ponyMigrator(router).migrate(db)
        XCTAssertEqual(["pony", "pony"], router.models,
                       "CR1: the router was asked about models \(router.models) for CreateModel and RunSQL(model_name=pony)")
    }

    func test_CR1_runSQLForAModelRoutedElsewhereIsSkipped() throws {
        var failure = "nothing"
        do {
            try ponyMigrator(PonyRouter()).migrate(db)
        } catch {
            failure = "\(error)"
        }
        let recorded = try history()
        let tables = try schemaTables()
        XCTAssertEqual("nothing", failure, "CR1: migrate on database 'default' threw: \(failure)")
        XCTAssertEqual(["library.0001_initial"], recorded, "CR1: history rows on 'default' are \(recorded)")
        XCTAssertEqual([], tables, "CR1: tables on 'default', where the router keeps no pony: \(tables)")
    }
}
