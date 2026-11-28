import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA3: squash rehearses the squashed migration on the state before the first migration it squashes.
// When a later migration of the run depends on another app, that state lacks the other app's models,
// so a squash Django writes (squashmigrations does not rehearse) is refused here.
final class ProofEA3Tests: XCTestCase {
    /// App `a` adds a foreign key to `b.Category` in its second migration, which depends on `b.0001_initial`.
    private var history: Migrator {
        Migrator()
            .app("b", Migration("0001_initial").initial()
                .createModel(Model("Category").field("id", .auto()).field("label", .text())))
            .app(
                "a",
                Migration("0001_initial").initial()
                    .createModel(Model("Book").field("id", .auto()).field("title", .text())),
                Migration("0002_book_category").after("0001_initial").after("b", "0001_initial")
                    .addField("Book", "category", .foreignKey("b.Category").null())
            )
    }

    private func author(_ files: MemoryFiles) -> MigrationAuthor {
        history.authoring().writing("a", to: URL(fileURLWithPath: "/unused"), extending: "A")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader()
    }

    private func assertSquashWritten(_ author: MigrationAuthor, _ files: MemoryFiles, _ label: String) {
        do {
            let key = try author.squash("a", through: "0002")
            XCTAssertEqual(MigrationKey("a", "0001_squashed_0002_book_category"), key, "EA3: \(label) squash returned \(key)")
        } catch {
            XCTFail("EA3: \(label) squash(\"a\", through: \"0002\") threw instead of writing the squash: \(error)")
        }
        let source = files.read("0001_squashed_0002_book_category.swift", app: "a") ?? "<nothing>"
        XCTAssertTrue(source.contains(".after(\"b\", \"0001_initial\")"),
                      "EA3: \(label) files written: \(files.names); squash source: \(source)")
    }

    func test_EA3_optimizedSquashOfARunThatDependsOnAnotherAppIsWritten() {
        let files = MemoryFiles()
        assertSquashWritten(author(files), files, "optimized")
    }

    func test_EA3_unoptimizedSquashOfARunThatDependsOnAnotherAppIsWritten() {
        let files = MemoryFiles()
        assertSquashWritten(author(files).withoutOptimizing(), files, "unoptimized")
    }
}
