import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA2: without inferringDependencies(), deleting a model together with the foreign key that points at
// it is written as DeleteModel before RemoveField. The migration applies, so the rehearsal passes, but
// it cannot be unapplied. Django's DeleteModel depends on the removal of every field that refers to the
// model (generate_deleted_models), so Django writes RemoveField first and the migration can be unapplied.
// Either outcome that keeps a rollback possible passes: a migration that can be unapplied, or a refusal
// that writes nothing.
final class ProofEA2Tests: XCTestCase {
    private let initial = Migration("0001_initial").initial()
        .createModel(Model("Author").field("id", .auto()).field("name", .text()))
        .createModel(Model("Book").field("id", .auto()).field("author", .foreignKey("Author")))

    /// The history above, and models where `Author` and the foreign key to it are gone: one app, no declarations.
    private var migrator: Migrator {
        Migrator().app("library", initial).models("library", Model("Book").field("id", .auto()))
    }

    func test_EA2_makeMigrationsWritesAMigrationThatCanBeUnapplied() throws {
        let files = MemoryFiles()
        let author = migrator.authoring().writing("library", to: URL(fileURLWithPath: "/unused"), extending: "Library")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader()
        let written: [MigrationKey]
        do {
            written = try author.makeMigrations()
        } catch {
            XCTAssertEqual([], files.names, "EA2: makeMigrations threw \(error), and wrote \(files.names)")
            return
        }
        let source = written.first.flatMap { files.read($0.name + ".swift", app: "library") } ?? "<nothing>"
        // What makeMigrations handed the writer, registered as the client registers the written file.
        let loader = try MigrationLoader(migrator, connection: nil, ignoreNoMigrations: true)
        let detector = MigrationAutodetector(from: try loader.projectState(), to: ProjectState(migrator: migrator),
                                             questioner: NonInteractiveQuestioner())
        let generated = try detector.changes(graph: loader.graph).pairs.flatMap(\.value)
        XCTAssertEqual(written, generated.map(\.key), "EA2: the reconstruction differs from what makeMigrations wrote")
        let history = migrator.app("library", generated)
        let db = try Connection()
        _ = try history.migrate(db)
        do {
            _ = try history.migrate(db, "library", to: "0001_initial")
        } catch {
            XCTFail("EA2: makeMigrations wrote \(written), which applies but cannot be unapplied: \(error)\n\(source)")
        }
        let authors = try db.scalar("SELECT count(*) FROM sqlite_schema WHERE name = 'library_author'") as? Int64
        XCTAssertEqual(1, authors, "EA2: after unapplying \(written), table library_author count is \(String(describing: authors))")
    }
}
