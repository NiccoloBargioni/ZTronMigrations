import SQLite
import XCTest
@testable import ZTronMigrations

/// Django 6.1.3 `migrate app --prune`, when a registered squash still replaces the migrations to prune,
/// writes two NOTICE lines and returns normally: test_commands.MigrateTests
/// .test_prune_deleted_squashed_migrations_in_replaces calls the command without a CommandError.
final class ProofCR4Tests: MigrationTestCase {
    func test_CR4_pruneBlockedByASquashWritesDjangosNoticeAndReturns() throws {
        try Library.migrator.migrate(db)
        let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second")
            .createModel(Library.author))
        let output = BufferedOutput()
        var outcome = ""
        do {
            outcome = "returned \(try squashed.output(output).prune(db, "migrations"))"
        } catch {
            outcome = "threw \(error)"
        }
        let recorded = try history()
        XCTAssertEqual("returned []", outcome, "CR4: prune(db, \"migrations\") \(outcome)")
        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], recorded, "CR4: history is \(recorded)")
        // Django's output is the promise here, with 'manage.py migrate' shortened as CONTRIBUTING says.
        XCTAssertEqual(
            "Pruning migrations:\n" +
                "  Cannot use --prune because the following squashed migrations have their 'replaces' attributes " +
                "and may not be recorded as applied:\n" +
                "    migrations.0001_squashed_0002_second\n" +
                "  Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their " +
                "Migration classes.\n",
            output.text, "CR4: prune wrote \(output.text.debugDescription)"
        )
    }
}
