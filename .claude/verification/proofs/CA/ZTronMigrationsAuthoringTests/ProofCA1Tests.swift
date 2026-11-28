import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// CA1: renaming a member of a composite primary key cannot be written by `makemigrations`.
///
/// Django 6.1.3 writes `RenameField` and `AlterField(name='pk', field=CompositePrimaryKey(...))` for this
/// change; its writer serializes both and `migrate` applies the migration. The port detects the same two
/// operations, prints them, and then fails with "Cannot serialize: a composite primary key is declared on
/// its model", so no migration can be made for the change.
final class ProofCA1Tests: XCTestCase {
    func test_CA1_renamingAMemberOfACompositePrimaryKeyWritesAMigration() throws {
        let tool = Model("Tool")
            .field("name", Field(String.self))
            .field("tab", Field(String.self))
            .primaryKey("name", "tab")
        let renamed = Model("Tool")
            .field("title", Field(String.self))
            .field("tab", Field(String.self))
            .primaryKey("title", "tab")
        let files = MemoryFiles()
        let output = BufferedOutput()
        let author = Migrator()
            .app("app", Migration("0001_initial").initial().createModel(tool))
            .models("app", renamed)
            .authoring()
            .writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema")
            .files(files)
            .output(output, verbosity: 1)
            .withoutHeader()
            .questioner(ScriptedQuestioner(renames: true))
        let written: [MigrationKey]
        do {
            written = try author.makeMigrations()
        } catch {
            XCTFail("CA1: makeMigrations threw \(error) after printing:\n\(output.text)")
            return
        }
        XCTAssertEqual(1, written.count, "CA1: expected one migration, got \(written)")
        let source = written.first.flatMap { files.read($0.name + ".swift", app: "app") } ?? ""
        XCTAssertTrue(source.contains(".renameField(\"tool\", \"name\", to: \"title\")"),
                      "CA1: the migration does not rename the field:\n\(source)")
    }
}
