import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA5: optimize finds a migration that a squash replaces, optimizes it, and then fails on the rehearsal
// state, which asks the replaced graph for the migration's node. Django's optimizemigration finds the
// migration among the migrations on disk (get_migration_by_prefix) and rewrites its file.
final class ProofEA5Tests: XCTestCase {
    func test_EA5_optimizeRewritesAMigrationThatASquashReplaces() {
        let files = MemoryFiles()
        let book = Model("Book").field("id", .auto())
        let migrator = Migrator().app(
            "library",
            Migration("0001_initial").initial().createModel(book),
            Migration("0002_scratch").after("0001_initial")
                .addField("Book", "scratch", .integer().null()).removeField("Book", "scratch"),
            Migration("0001_squashed_0002_scratch").initial().replacing("0001_initial", "0002_scratch").createModel(book)
        )
        let author = migrator.authoring().writing("library", to: URL(fileURLWithPath: "/unused"), extending: "Library")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader()
        do {
            let optimized = try author.optimize("library", "0002")
            XCTAssertTrue(optimized, "EA5: optimize(\"library\", \"0002\") found nothing to optimize")
        } catch {
            XCTFail("EA5: optimize(\"library\", \"0002\") threw: \(error)")
        }
        XCTAssertNotNil(files.read("0002_scratch.swift", app: "library"), "EA5: files written: \(files.names)")
    }
}
