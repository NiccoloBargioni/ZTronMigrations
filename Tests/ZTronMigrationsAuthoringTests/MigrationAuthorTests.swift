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

    /// The models the typed dependencies name, declared in two apps.
    private let declared = Migrator()
        .models("ztron", Model("Gallery"), Model("Tool"), Model("Label").field("image", .text()), Model("VisualMedia"))
        .models("guides", Model("Guide"))
    private let image = SQLite.Expression<String>("image")

    /// Asserts that an expression throws `MigrationError.badMigration` with `message`.
    private func assertThrows<T>(_ message: String, _ expression: @autoclosure () throws -> T,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(message, "\(error)", file: file, line: line)
            guard case .badMigration? = error as? MigrationError else {
                return XCTFail("expected badMigration, got \(error)", file: file, line: line)
            }
        }
    }

    // §7.2, D1: the typed dependencies declare what their String twins declare.
    func test_dependencies_typedFormsLowerToTheStringForms() {
        let typed = declared.authoring()
            .depending("ztron", Table("GALLERY"), on: "ztron", Table("Tool"))
            .depending("ztron", Table("Label"), field: image, on: "ztron", Table("VisualMedia"))
            .depending("ztron", Table("Label"), field: SQLite.Expression<String?>("image"), on: "ztron", Table("VisualMedia"))
            .depending("ztron", Table("Label"), field: Table("Label")[image], on: "ztron", Table("VisualMedia"))
            .depending("guides", Table("Guide"), on: "ztron", Table("Tool"))
        let string = declared.authoring()
            .depending("ztron", "GALLERY", on: "ztron", "Tool")
            .depending("ztron", "Label", field: "image", on: "ztron", "VisualMedia")
            .depending("ztron", "Label", field: "image", on: "ztron", "VisualMedia")
            .depending("ztron", "Label", field: "image", on: "ztron", "VisualMedia")
            .depending("guides", "Guide", on: "ztron", "Tool")
        XCTAssertEqual(string.declarations, typed.declarations)
        XCTAssertEqual(5, typed.declarations.count)
        XCTAssertEqual([], typed.migrator.issues)
    }

    // §7.2: what a typed dependency cannot read is recorded on the author's migrator, and nothing is declared.
    func test_dependencies_typedFormsReportWhatTheyCannotRead() {
        func notPlain(_ sql: String) -> String {
            "\(pythonRepr(sql)) does not name a model: a model is named by a plain Table(name), without a database, an " +
                "alias or a clause."
        }
        func notAField(_ sql: String) -> String {
            "\(pythonRepr(sql)) does not name a field of model Label: a field is named by its column, " +
                "SQLite.Expression<V>(name), bare or qualified by 'Label'."
        }
        let author = declared.authoring()
        let cases: [(MigrationAuthor, String)] = [
            (author.depending("ztron", Table("Gallery").alias("g"), on: "ztron", Table("Tool")),
             notPlain(#"SELECT * FROM "Gallery" AS "g""#)),
            (author.depending("ztron", Table("Gallery", database: "aux"), on: "ztron", Table("Tool")),
             notPlain(#"SELECT * FROM "aux"."Gallery""#)),
            (author.depending("ztron", Table("Gallery").filter(image == "x"), on: "ztron", Table("Tool")),
             notPlain(#"SELECT * FROM "Gallery" WHERE ("image" = 'x')"#)),
            (author.depending("ztron", Table("Gallery"), on: "ztron", Table("Tool").limit(1)),
             notPlain(#"SELECT * FROM "Tool" LIMIT 1"#)),
            (author.depending("ztron", Table("a.b"), on: "ztron", Table("Tool")),
             "The model name 'a.b' contains '.', which a reference reads as 'app.Model'."),
            (author.depending("ztron", Table("Label"), field: Table("VisualMedia")[image], on: "ztron", Table("VisualMedia")),
             notAField(#""VisualMedia"."image""#)),
            (author.depending("ztron", Table("Label"), field: image.lowercaseString, on: "ztron", Table("VisualMedia")),
             notAField(#"lower("image")"#)),
            (author.depending("ztron", Table("Label"), field: image + "x", on: "ztron", Table("VisualMedia")),
             notAField(#"("image" || 'x')"#)),
            (author.depending("ztron", Table("Label").alias("l"), field: image, on: "ztron", Table("VisualMedia")),
             notPlain(#"SELECT * FROM "Label" AS "l""#)),
            (author.depending("ztron", Table("Label"), field: image, on: "ztron", Table("a.b")),
             "The model name 'a.b' contains '.', which a reference reads as 'app.Model'.")
        ]
        for (author, message) in cases {
            XCTAssertEqual([message], author.migrator.issues)
            XCTAssertEqual([], author.declarations)
            assertThrows(message, try author.migrator.validate())
        }
    }

    // §7.2, D7 and §10, question 17: a typed key the migrator does not declare, or a field the dependent
    // model does not declare, records the state's text, and nothing is declared.
    func test_dependencies_typedFormsReportAModelTheMigratorDoesNotDeclare() {
        let tables = Migrator().models("ztron", Model("Gallery").table("ZTRON_GALLERY"), Model("Tool"),
                                       Model("Label").field("image", Field(String.self).column("IMAGE")))
        let cases: [(MigrationAuthor, [String])] = [
            (tables.authoring().depending("ztron", Table("ZTRON_GALLERY"), on: "ztron", Table("Tool")),
             ["No installed app with label 'ztron' has a model named 'ztron_gallery'."]),
            (declared.authoring().depending("ztron", Table("ztron_gallery"), on: "ztron", Table("Tool")),
             ["No installed app with label 'ztron' has a model named 'ztron_gallery'."]),
            (declared.authoring().depending("ztron", Table("A"), on: "guides", Table("B")),
             ["No installed app with label 'ztron' has a model named 'a'.",
              "No installed app with label 'guides' has a model named 'b'."]),
            (tables.authoring().depending("ztron", Table("Label"), field: SQLite.Expression<String>("IMAGE"), on: "ztron",
                                          Table("Tool")),
             ["ztron.label has no field named 'IMAGE'"]),
            (tables.authoring().depending("ztron", Table("Label"), field: image, on: "ztron", Table("Nope")),
             ["No installed app with label 'ztron' has a model named 'nope'."]),
            (tables.authoring().depending("ztron", Table("Nope"), field: image, on: "ztron", Table("Tool")),
             ["No installed app with label 'ztron' has a model named 'nope'."])
        ]
        for (author, issues) in cases {
            XCTAssertEqual(issues, author.migrator.issues)
            XCTAssertEqual([], author.declarations)
            assertThrows(issues[0], try author.migrator.validate())
        }
        XCTAssertEqual(["ztron.label has no field named 'IMAGE'"],
                       tables.authoring().depending("ztron", Table("Label"), field: SQLite.Expression<String>("IMAGE"),
                                                    on: "ztron", Table("Nope")).migrator.issues.suffix(1))
        let string = tables.authoring()
            .depending("ztron", "ZTRON_GALLERY", on: "ztron", "Tool")
            .depending("ztron", "Label", field: "IMAGE", on: "ztron", "Tool")
        XCTAssertEqual([], string.migrator.issues)
        XCTAssertEqual(2, string.declarations.count)
    }

    // D14: the typed migrator and author declarations against the history their String twins wrote.
    func test_typedForms_keepAStringHistory() throws {
        let tool = Model("Tool").field("name", .char(40))
        let gallery = Model("Gallery").field("tool", .foreignKey("Tool"))
        let history = Migrator().app("ztron", Migration("0001_initial").initial().createModel(tool).createModel(gallery))
            .models("ztron", tool, gallery)
        let string = history.historyTable("django_migrations").swappable("USER", "ztron.Tool")
        let db = try Connection()
        try string.migrate(db)
        XCTAssertFalse(try string.authoring().depending("ztron", "Gallery", on: "ztron", "Tool").hasChanges())

        let typed = history.historyTable(Table("django_migrations")).swappable("USER", Table("Tool"), app: "ztron")
        let author = typed.authoring()
            .depending("ztron", Table("Gallery"), on: "ztron", Table("Tool"))
            .depending("ztron", Table("Gallery"), field: SQLite.Expression<Int64>("tool"), on: "ztron", Table("Tool"))
        XCTAssertEqual([], author.migrator.issues)
        XCTAssertFalse(try author.hasChanges())
        XCTAssertEqual([], try typed.plan(db))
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
