import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA2: without inferringDependencies(), deleting a model together with the foreign key that points at
// it is generated as DeleteModel before RemoveField. The migration applies, and the rehearsal passes,
// but it cannot be unapplied. Django's DeleteModel depends on the removal of every field that refers
// to the model (generate_deleted_models), so Django writes RemoveField first.
final class ProofEA2Tests: XCTestCase {
    private let initial = Migration("0001_initial").initial()
        .createModel(Model("Author").field("id", .auto()).field("name", .text()))
        .createModel(Model("Book").field("id", .auto()).field("author", .foreignKey("Author")))

    /// The history above, and models where `Author` and the foreign key to it are gone: one app, no declarations.
    private var migrator: Migrator {
        Migrator().app("library", initial).models("library", Model("Book").field("id", .auto()))
    }

    func test_EA2_writtenMigrationRemovesTheForeignKeyBeforeDeletingItsTarget() throws {
        let files = MemoryFiles()
        let written = try migrator.authoring().writing("library", to: URL(fileURLWithPath: "/unused"), extending: "Library")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader().makeMigrations()
        let name = (written.first?.name ?? "<none>") + ".swift"
        let source = try XCTUnwrap(files.read(name, app: "library"), "EA2: written \(written), files \(files.names)")
        let removal = try XCTUnwrap(source.range(of: ".removeField("), "EA2: no removeField in \(name):\n\(source)")
        let deletion = try XCTUnwrap(source.range(of: ".deleteModel("), "EA2: no deleteModel in \(name):\n\(source)")
        XCTAssertLessThan(removal.lowerBound, deletion.lowerBound,
                          "EA2: \(name) deletes Author before it removes the foreign key to Author:\n\(source)")
    }

    func test_EA2_generatedMigrationCanBeUnapplied() throws {
        // What makeMigrations hands the writer for the migrator above.
        let loader = try MigrationLoader(migrator, connection: nil, ignoreNoMigrations: true)
        let detector = MigrationAutodetector(from: try loader.projectState(), to: ProjectState(migrator: migrator),
                                             questioner: NonInteractiveQuestioner())
        let generated = try detector.changes(graph: loader.graph).pairs.flatMap(\.value)
        let operations = generated.flatMap { $0.operationList.list.map { $0.describe() } }
        let history = Migrator().app("library", [initial] + generated)
        let db = try Connection()
        _ = try history.migrate(db)
        do {
            _ = try history.migrate(db, "library", to: "0001_initial")
        } catch {
            XCTFail("EA2: the generated migration \(operations) applies but cannot be unapplied: \(error)")
        }
        let authors = try db.scalar("SELECT count(*) FROM sqlite_schema WHERE name = 'library_author'") as? Int64
        XCTAssertEqual(1, authors, "EA2: after unapplying \(operations), table library_author count is \(String(describing: authors))")
    }
}
