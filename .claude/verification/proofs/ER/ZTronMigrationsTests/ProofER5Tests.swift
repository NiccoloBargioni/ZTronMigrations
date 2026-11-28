import XCTest
import SQLite
@testable import ZTronMigrations

/// Django 6.1.3's `migrate app --prune` does not fail when a squash still lists a migration to prune:
/// it prints a notice, prunes nothing and returns normally (exit status 0). The port throws instead,
/// and the difference is not among the deliberate ones (Index.md "Differences from Django", design 3.5).
final class ProofER5Tests: MigrationTestCase {
    private func recorded() throws -> [String] {
        try db.prepare("SELECT app || '.' || name FROM ztron_migrations ORDER BY id").map { $0[0] as? String ?? "?" }
    }

    func test_ER5_pruneLeavesTheHistoryAloneWithANoticeInsteadOfThrowing() throws {
        let initial = Migration("0001_initial").createModel(Model("A").field("id", .auto()))
        try Migrator().app("a", initial, Migration("0002_gone").after("0001_initial")).migrate(db)
        let squash = Migration("0001_squashed_0002").replacing("0001_initial", "0002_gone")
            .createModel(Model("A").field("id", .auto()))
        let output = BufferedOutput()
        do {
            let pruned = try Migrator().app("a", initial, squash).output(output).prune(db, "a")
            XCTAssertEqual([], pruned, "ER5: prune deleted \(pruned) although a squash still lists them")
        } catch {
            XCTFail("ER5: prune threw \(error); Django prints a notice and returns normally")
        }
        XCTAssertEqual(["a.0001_initial", "a.0002_gone"], try recorded(), "ER5: the history changed")
        // Django's notice text is the promise here (design 3.4: "the same output text").
        XCTAssertTrue(output.text.contains("  Cannot use --prune because the following squashed migrations have their " +
                                           "'replaces' attributes and may not be recorded as applied:\n" +
                                           "    a.0001_squashed_0002\n"),
                      "ER5: Django's notice is missing from the output: \(output.text)")
    }
}
