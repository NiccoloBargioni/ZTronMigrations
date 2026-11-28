import XCTest
import SQLite
@testable import ZTronMigrations

/// `migrate(_:_:to:)` documents its result as "The steps that ran, in order". The executor applies a
/// forwards plan in the order of the full plan (Django: `_migrate_all_forwards`), which is the order of
/// the `.started` events and of the history rows. The returned steps must follow that order.
final class ProofER2Tests: MigrationTestCase {
    private final class StartedSteps: MigrationObserver, @unchecked Sendable {
        private let lock = NSLock()
        private var started = [String]()

        func migrator(_ migrator: Migrator, did event: MigrationEvent) {
            guard case .started(let step, _) = event else {
                return
            }
            lock.lock()
            defer { lock.unlock() }
            started.append(step.key.description)
        }

        var steps: [String] {
            lock.lock()
            defer { lock.unlock() }
            return started
        }
    }

    func test_ER2_migrateReturnsTheStepsInTheOrderTheyRan() throws {
        let observer = StartedSteps()
        let migrator = Migrator()
            .app("a", Migration("0001_initial").createModel(Model("A").field("id", .auto())),
                 Migration("0002_x").after("0001_initial").addField("A", "x", .integer().default(0)))
            .app("b", Migration("0001_initial").after("a", "0002_x").after("c", "0001_initial")
                .createModel(Model("B").field("id", .auto())))
            .app("c", Migration("0001_initial").createModel(Model("C").field("id", .auto())))
            .observer(observer)
        let returned = try migrator.migrate(db, "b", to: "0001_initial").map(\.key.description)
        let recorded = try db.prepare("SELECT app || '.' || name FROM ztron_migrations ORDER BY id")
            .map { $0[0] as? String ?? "?" }
        XCTAssertEqual(observer.steps, recorded, "ER2: the steps did not start in the order they were recorded")
        XCTAssertEqual(recorded, returned, "ER2: migrate returned \(returned), but the steps ran as \(recorded)")
    }
}
