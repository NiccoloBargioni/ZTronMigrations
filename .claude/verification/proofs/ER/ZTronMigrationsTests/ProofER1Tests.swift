import XCTest
import SQLite
@testable import ZTronMigrations

/// `fakeInitial()` must run an initial migration that creates no table it can detect exactly as a
/// plain `migrate` does. Django's `detect_soft_applied` answers "not applied" for it, and the
/// migration then runs normally and is recorded.
final class ProofER1Tests: MigrationTestCase {
    /// Keeps the models of the `audit` app off this database, as a router of a second database file would.
    private struct AuditElsewhere: MigrationRouter {
        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            app == "audit" ? false : nil
        }
    }

    private let note = Model("Note").field("id", .auto()).field("body", .text())

    private func objects(_ type: String) throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = ? ORDER BY name", type).map { $0[0] as? String ?? "?" }
    }

    private func recorded() throws -> [String] {
        try db.prepare("SELECT app || '.' || name FROM ztron_migrations ORDER BY id").map { $0[0] as? String ?? "?" }
    }

    func test_ER1_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView() throws {
        let migrator = Migrator()
            .app("notes", Migration("0001_initial").initial().createModel(note))
            .app("reports", Migration("0001_initial").after("notes", "0001_initial")
                .createView("summary", "CREATE VIEW \"summary\" AS SELECT count(*) AS \"n\" FROM \"notes_note\""))
        do {
            try migrator.fakeInitial().migrate(db)
        } catch {
            XCTFail("ER1: fakeInitial().migrate threw \(error); migrate() without the mode succeeds on the same input")
        }
        XCTAssertEqual(["summary"], try objects("view"), "ER1: the view of reports.0001_initial was not created")
        XCTAssertEqual(["notes.0001_initial", "reports.0001_initial"], try recorded(),
                       "ER1: the history does not record both migrations")
    }

    func test_ER1_fakeInitialRunsAnInitialMigrationWhoseModelIsRoutedElsewhere() throws {
        let entry = Model("Entry").field("id", .auto())
        let migrator = Migrator()
            .app("audit", Migration("0001_initial").initial().createModel(entry)
                .createTrigger("entry_guard", on: "Entry",
                               "CREATE TRIGGER \"entry_guard\" BEFORE DELETE ON \"audit_entry\" BEGIN SELECT 1; END"))
            .router(AuditElsewhere())
        do {
            try migrator.fakeInitial().migrate(db)
        } catch {
            XCTFail("ER1: fakeInitial().migrate threw \(error); migrate() without the mode succeeds on the same input")
        }
        XCTAssertEqual(["audit.0001_initial"], try recorded(), "ER1: audit.0001_initial was not recorded")
        XCTAssertEqual([], try objects("table").filter { $0.hasPrefix("audit_") },
                       "ER1: the routed-away model got a table on this database")
    }
}
