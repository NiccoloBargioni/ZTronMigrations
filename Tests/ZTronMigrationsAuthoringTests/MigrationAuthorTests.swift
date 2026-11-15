import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

class MigrationAuthorTests: XCTestCase {
    private struct EmptyProvider: OperationDependencyProvider {
        func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                          to: ProjectState) -> [OperationDependency] {
            []
        }
    }

    private let directory = URL(fileURLWithPath: "/tmp/ztron-migrations")

    func test_authoring_startsFromTheMigrator() {
        let author = Migrator().app("ztron", Migration("0001_initial")).authoring()
        XCTAssertEqual(["ztron"], author.migrator.apps.map(\.label))
        XCTAssertTrue(author.directories.isEmpty)
        XCTAssertNil(author.questioner)
        XCTAssertNil(author.fileStore)
        XCTAssertNil(author.output)
        XCTAssertEqual(0, author.verbosity)
        XCTAssertNil(author.migrationName)
        XCTAssertFalse(author.isDryRun || author.isEmpty || author.merges || author.updates || author.infersDependencies)
        XCTAssertTrue(author.includesHeader && author.optimizes)
    }

    func test_whereAndHow_chain() {
        let output = BufferedOutput()
        let files = MemoryFiles()
        let author = Migrator().authoring()
            .writing("ztron", to: directory, extending: "ZTronSchema")
            .files(files)
            .questioner(NonInteractiveQuestioner())
            .output(output, verbosity: 2)
        XCTAssertEqual(["ztron": directory], author.directories)
        XCTAssertEqual(["ztron": "ZTronSchema"], author.namespaces)
        XCTAssertNotNil(author.fileStore)
        XCTAssertNotNil(author.questioner)
        XCTAssertNotNil(author.output)
        XCTAssertEqual(2, author.verbosity)
        XCTAssertEqual(1, Migrator().authoring().output(output).verbosity)
    }

    func test_dependencies_chain() {
        let author = Migrator().authoring()
            .depending("ztron", "Gallery", on: "ztron", "Tool")
            .depending("ztron", "Label", field: "image", on: "ztron", "VisualMedia")
            .depending("guides", onMigration: "ztron", "0007_gallery_rating")
            .inferringDependencies()
            .dependencies(EmptyProvider())
        XCTAssertEqual([
            .model(ModelKey("ztron", "gallery"), needs: ModelKey("ztron", "tool")),
            .field(ModelKey("ztron", "label"), field: "image", needs: ModelKey("ztron", "visualmedia")),
            .migration(app: "guides", needs: MigrationKey("ztron", "0007_gallery_rating"))
        ], author.declarations)
        XCTAssertTrue(author.infersDependencies)
        XCTAssertEqual(1, author.providers.count)
    }

    func test_modes_chain() {
        let author = Migrator().authoring()
            .named("add_rating").dryRun().empty().merging().updating().withoutHeader().withoutOptimizing()
        XCTAssertEqual("add_rating", author.migrationName)
        XCTAssertTrue(author.isDryRun && author.isEmpty && author.merges && author.updates)
        XCTAssertFalse(author.includesHeader || author.optimizes)
    }

    func test_operationDependency_lowercasesItsNames() {
        let dependency = OperationDependency("ztron", "Gallery", "Position", .alter)
        XCTAssertEqual("gallery", dependency.modelName)
        XCTAssertEqual("position", dependency.fieldName)
        XCTAssertEqual(dependency, OperationDependency("ztron", "gallery", "position", .alter))
        XCTAssertNotEqual(dependency, OperationDependency("ztron", "gallery", nil, .create))
        XCTAssertNil(OperationDependency("ztron", "Gallery", nil, .create).fieldName)
    }
}

class MigrationFilesTests: XCTestCase {
    func test_memoryFiles_storeReadAndRemove() {
        let files = MemoryFiles()
        XCTAssertNil(files.read("0001_initial.swift", app: "ztron"))
        files.write("one", to: "0001_initial.swift", app: "ztron")
        files.write("two", to: "0001_initial.swift", app: "guides")
        files.write("three", to: "0001_initial.swift", app: "ztron")
        XCTAssertEqual("three", files.read("0001_initial.swift", app: "ztron"))
        XCTAssertEqual(["guides/0001_initial.swift", "ztron/0001_initial.swift"], files.names)
        XCTAssertEqual("ztron/0001_initial.swift", files.location(of: "0001_initial.swift", app: "ztron"))
        files.remove("0001_initial.swift", app: "ztron")
        files.remove("0001_initial.swift", app: "ztron")
        XCTAssertEqual(["guides/0001_initial.swift"], files.names)
    }

    func test_directoryFiles_writeReadAndRemoveOnDisk() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ztron-files-\(UUID().uuidString)").appendingPathComponent("Migrations")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let files = DirectoryFiles(["ztron": directory])
        XCTAssertNil(files.read("0001_initial.swift", app: "ztron"))
        try files.write("let a = 1\n", to: "0001_initial.swift", app: "ztron")
        try files.write("let a = 2\n", to: "0001_initial.swift", app: "ztron")
        XCTAssertEqual("let a = 2\n", files.read("0001_initial.swift", app: "ztron"))
        XCTAssertEqual(directory.appendingPathComponent("0001_initial.swift").path,
                       files.location(of: "0001_initial.swift", app: "ztron"))
        try files.remove("0001_initial.swift", app: "ztron")
        try files.remove("0001_initial.swift", app: "ztron")
        XCTAssertNil(files.read("0001_initial.swift", app: "ztron"))
    }

    func test_directoryFiles_refuseAnAppWithoutADirectory() {
        let files = DirectoryFiles([:])
        XCTAssertThrowsError(try files.write("x", to: "0001_initial.swift", app: "guides")) { error in
            XCTAssertEqual(MigrationFilesError.noDirectory(app: "guides"), error as? MigrationFilesError)
            XCTAssertEqual("No directory to write the migrations of app 'guides' to. Name one with " +
                           "writing(_:to:extending:).", "\(error)")
        }
        XCTAssertThrowsError(try files.remove("0001_initial.swift", app: "guides"))
        XCTAssertNil(files.read("0001_initial.swift", app: "guides"))
        XCTAssertEqual("guides/0001_initial.swift", files.location(of: "0001_initial.swift", app: "guides"))
    }

    func test_terminalPrompt_writesWithoutFailing() {
        TerminalPrompt().write("")
    }

    func test_terminalPrompt_readsLinesAndWritesText() throws {
        let typed = Pipe()
        let shown = Pipe()
        let prompt = TerminalPrompt(input: typed.fileHandleForReading, output: shown.fileHandleForWriting)
        typed.fileHandleForWriting.write(Data("yes\r\n\n".utf8) + Data([0xFF, 0x0A]) + Data("last".utf8))
        try typed.fileHandleForWriting.close()
        XCTAssertEqual("yes", prompt.readLine())
        XCTAssertEqual("", prompt.readLine())
        // A line that is not text reads as an empty one.
        XCTAssertEqual("", prompt.readLine())
        // The last line needs no line ending, and after it the input is over.
        XCTAssertEqual("last", prompt.readLine())
        XCTAssertNil(prompt.readLine())
        prompt.write("Select an option: ")
        try shown.fileHandleForWriting.close()
        XCTAssertEqual("Select an option: ", String(bytes: shown.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8))
    }

    func test_fieldKind_namesDjangosClasses() {
        let names: [(Field, String)] = [
            (Field(String.self), "Field"), (Field(sql: "x"), "Field"), (.auto(), "AutoField"),
            (.bigAuto(), "BigAutoField"), (.smallAuto(), "SmallAutoField"), (.integer(), "IntegerField"),
            (.bigInteger(), "BigIntegerField"), (.smallInteger(), "SmallIntegerField"),
            (.positiveInteger(), "PositiveIntegerField"), (.positiveBigInteger(), "PositiveBigIntegerField"),
            (.positiveSmallInteger(), "PositiveSmallIntegerField"), (.boolean(), "BooleanField"),
            (.char(3), "CharField"), (.slug(), "SlugField"), (.text(), "TextField"), (.json(), "JSONField"),
            (.float(), "FloatField"), (.decimal(), "DecimalField"), (.date(), "DateField"),
            (.dateTime(), "DateTimeField"), (.time(), "TimeField"), (.duration(), "DurationField"),
            (.binary(), "BinaryField"), (.uuid(), "UUIDField"), (.foreignKey("T"), "ForeignKey"),
            (.oneToOne("T"), "OneToOneField"), (.generated(SQLite.Expression<Int>("a"), as: .integer()), "GeneratedField"),
            (.compositePrimaryKey(["a"]), "CompositePrimaryKey")
        ]
        for (field, name) in names {
            XCTAssertEqual(name, field.kind.className)
        }
    }
}
