import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA1: the autodetector resolves a swappable setting that was never given to swappable(_:_:) to the
// model that declares it, and writes the dependency as .after(swappable:). The migrator refuses that
// dependency, so what makeMigrations wrote, after its rehearsal passed, can be neither migrated nor
// extended by the next makeMigrations.
final class ProofEA1Tests: XCTestCase {
    private let user = Model("User").field("id", .auto()).swappable("AUTH_USER_MODEL")
    private let post = Model("Post").field("id", .auto()).field("author", .foreignKey("accounts.User"))

    private var declared: Migrator {
        Migrator().models("accounts", user).models("blog", post)
    }

    func test_EA1_makeMigrationsRefusesOrWritesMigrationsThatMigrate() throws {
        let files = MemoryFiles()
        let author = declared.authoring().files(files).output(BufferedOutput(), verbosity: 0).withoutHeader()
            .inferringDependencies()
            .writing("accounts", to: URL(fileURLWithPath: "/accounts"), extending: "Accounts")
            .writing("blog", to: URL(fileURLWithPath: "/blog"), extending: "Blog")
        let written: [MigrationKey]
        do {
            written = try author.makeMigrations()
        } catch {
            // Refusing what does not apply, as the rehearsal does, is the other correct outcome.
            XCTAssertEqual([], files.names, "EA1: makeMigrations threw \(error), and wrote \(files.names)")
            return
        }
        // The migrations makeMigrations handed the writer, registered as the client registers the files.
        let loader = try MigrationLoader(declared, connection: nil, ignoreNoMigrations: true)
        let detector = MigrationAutodetector(from: try loader.projectState(), to: ProjectState(migrator: declared),
                                             questioner: NonInteractiveQuestioner(), infersDependencies: true,
                                             swappables: declared.routing.swappables)
        let generated = try detector.changes(graph: loader.graph, initialApps: ["accounts", "blog"]).pairs.flatMap(\.value)
        let next = Migrator().app("accounts", generated.filter { $0.appLabel == "accounts" })
            .app("blog", generated.filter { $0.appLabel == "blog" })
        let source = files.read("0001_initial.swift", app: "blog") ?? "<nothing>"
        do {
            _ = try next.migrate(Connection())
        } catch {
            XCTFail("EA1: makeMigrations wrote \(written), but migrating what it wrote threw: \(error)\nblog/0001_initial:\n\(source)")
        }
    }
}
