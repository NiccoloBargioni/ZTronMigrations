import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// Regression tests for the fixes of F16, F18, F19, F28, F29, F31 and F32: what the proofs do not pin.
private struct HiddenRating: Value {
    static let declaredDatatype = "INTEGER"

    static func fromDatatypeValue(_ datatypeValue: Int64) -> HiddenRating {
        HiddenRating()
    }

    var datatypeValue: Int64 {
        0
    }
}

final class F16RegressionTests: XCTestCase {
    struct Box<Wrapped>: Value {
        static var declaredDatatype: String {
            "TEXT"
        }

        static func fromDatatypeValue(_ datatypeValue: String) -> Box<Wrapped> {
            Box()
        }

        var datatypeValue: String {
            ""
        }
    }

    func test_sourceName_namesATypeAsAnotherFileOfTheModuleWould() {
        XCTAssertEqual("String", Field.sourceName(of: String.self))
        XCTAssertEqual("Int64", Field.sourceName(of: Int64.self))
        XCTAssertEqual("Blob", Field.sourceName(of: Blob.self))
        XCTAssertEqual("F16RegressionTests.Box<Swift.Int>", Field.sourceName(of: Box<Int>.self))
        // A private type cannot be named from another file; it keeps the name it had before.
        XCTAssertEqual("HiddenRating", Field.sourceName(of: HiddenRating.self))
        XCTAssertEqual(Field(String.self), Field(Swift.String.self))
    }
}

final class F18RegressionTests: XCTestCase {
    func test_theRenameOfAKeyMember_leavesNothingElseToDetect() throws {
        let tool = Model("Tool").field("name", Field(String.self)).field("tab", Field(String.self)).primaryKey("name", "tab")
        let renamed = Model("Tool").field("title", Field(String.self)).field("tab", Field(String.self)).primaryKey("title", "tab")
        let history = Migrator().app("app", Migration("0001_initial").initial().createModel(tool))
        func changes(_ migrator: Migrator) throws -> [Migration] {
            let loader = try MigrationLoader(migrator, connection: nil)
            return try MigrationAutodetector(from: try loader.projectState(), to: ProjectState(migrator: migrator),
                                             questioner: ScriptedQuestioner(renames: true))
                .changes(graph: loader.graph).pairs.flatMap(\.value)
        }
        let first = try changes(history.models("app", renamed))
        XCTAssertEqual(["RenameField"], first.flatMap(\.operations.list).map { "\(type(of: $0))" })
        let next = Migrator().app("app", [Migration("0001_initial").initial().createModel(tool)] + first).models("app", renamed)
        XCTAssertEqual([], try changes(next).map(\.name))
        let db = try Connection()
        try next.migrate(db)
        XCTAssertEqual(["title", "tab"], try db.prepare("PRAGMA table_info(\"app_tool\")").compactMap { $0[1] as? String })
    }
}

final class F19RegressionTests: XCTestCase {
    func test_anUnsetSwappableSetting_isNamedInTheRefusal() {
        let user = Model("User").field("id", .auto()).swappable("AUTH_USER_MODEL")
        let post = Model("Post").field("id", .auto()).field("author", .foreignKey("accounts.User"))
        let files = MemoryFiles()
        let author = Migrator().models("accounts", user).models("blog", post).authoring().files(files)
            .output(BufferedOutput(), verbosity: 0).withoutHeader().inferringDependencies()
            .writing("accounts", to: URL(fileURLWithPath: "/accounts"), extending: "Accounts")
            .writing("blog", to: URL(fileURLWithPath: "/blog"), extending: "Blog")
        XCTAssertThrowsError(try author.makeMigrations()) { error in
            XCTAssertEqual(
                MigrationError.command(
                    "Migration blog.0001_initial would depend on the swappable setting 'AUTH_USER_MODEL', which was " +
                        "never given to swappable(_:_:). Give it to the migrator and run makemigrations again. " +
                        "Nothing was written."
                ),
                error as? MigrationError
            )
        }
        XCTAssertEqual([], files.names)
    }
}

final class F28RegressionTests: XCTestCase {
    func test_double_writesEveryValueAsSwift() throws {
        XCTAssertEqual("1.5", SwiftSource.double(1.5))
        XCTAssertEqual("-0.0", SwiftSource.double(-0.0))
        XCTAssertEqual("1e-05", SwiftSource.double(0.00001))
        XCTAssertEqual("Double.infinity", try SwiftSource.binding(Double.infinity))
        XCTAssertEqual("-Double.infinity", try SwiftSource.binding(-Double.infinity))
        XCTAssertEqual("Double.nan", try SwiftSource.binding(Double.nan))
        XCTAssertEqual("2.5", SwiftSource.option(.double(2.5)))
        XCTAssertEqual("[.double(Double.infinity), .double(-Double.infinity), .double(Double.nan)]",
                       SwiftSource.option(.list([.double(.infinity), .double(-.infinity), .double(.nan)])))
    }
}

final class CommandLineRegressionTests: XCTestCase {
    private let tool = Model("Tool").field("name", .char(40))
    private var files = MemoryFiles()
    private var console = BufferedOutput()

    private func run(_ arguments: String, prompt: ScriptedPrompt = ScriptedPrompt()) throws -> Int32 {
        console = BufferedOutput()
        let migrator = Migrator()
            .app("app", Migration("0001_initial").initial().createModel(tool),
                 Migration("0002_stars").after("0001_initial").addField("Tool", "stars", .integer().default(0)))
            .models("app", tool.field("stars", .integer().default(0)).field("notes", .text().null()))
        let author = migrator.authoring().writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema")
            .files(files).withoutHeader()
        return author.runCommandLine(["tool"] + arguments.split(separator: " ").map(String.init),
                                     databases: ["default": try Connection()], console: console, prompt: prompt)
    }

    // F29
    func test_squashWithoutAQuestion_atVerbosityZero_printsNothing() throws {
        XCTAssertEqual(0, try run("squashmigrations app 0002 --no-input -v 0"))
        XCTAssertEqual("", console.text)
        XCTAssertEqual(["app/0001_squashed_0002_stars.swift", "app/Migrations.swift"], files.names)
    }

    // F31
    func test_helpInEveryForm_exitsWithZero() throws {
        for arguments in ["", "help", "--help", "-h"] {
            XCTAssertEqual(0, try run(arguments), arguments)
            XCTAssertEqual("Commands: migrate, showmigrations, sqlmigrate, makemigrations, squashmigrations, " +
                "optimizemigration\n", console.text, arguments)
            XCTAssertEqual("", console.errorText, arguments)
        }
        XCTAssertEqual(0, try run("help sqlmigrate"))
        XCTAssertTrue(console.text.hasPrefix("usage: sqlmigrate [options] app_label migration_name\n"), console.text)
        XCTAssertEqual(0, try run("sqlmigrate --help"))
        XCTAssertTrue(console.text.hasPrefix("usage: sqlmigrate [options] app_label migration_name\n"), console.text)
    }

    func test_anUnknownCommand_exitsWithOne_alsoBehindHelp() throws {
        for arguments in ["frobnicate", "frobnicate --help", "help frobnicate"] {
            XCTAssertEqual(1, try run(arguments), arguments)
            XCTAssertEqual("Unknown command: 'frobnicate'\nType 'tool help' for usage.\n", console.errorText, arguments)
        }
    }

    // F32
    func test_abbreviatedOptions_areTakenWhenOnlyOneFits() throws {
        XCTAssertEqual(0, try run("makemigrations --dry --verb=0"))
        XCTAssertEqual("", console.text)
        XCTAssertEqual(0, try run("makemigrations --dry --verb 0 --noin"))
        XCTAssertEqual([], files.names)
        XCTAssertEqual(0, try run("makemigrations --na extra --no-in --no-h"))
        XCTAssertEqual(["app/0003_extra.swift", "app/Migrations.swift"], files.names)
    }

    func test_anAmbiguousOrUnknownOption_isAUsageError() throws {
        XCTAssertEqual(2, try run("makemigrations --no"))
        XCTAssertEqual("makemigrations: error: ambiguous option: --no could match --no-color, --no-header, --no-input, " +
            "--noinput\n", console.errorText)
        XCTAssertEqual(2, try run("makemigrations --zzz"))
        XCTAssertEqual("makemigrations: error: unrecognized arguments: --zzz\n", console.errorText)
        XCTAssertEqual(2, try run("migrate --dry"))
        XCTAssertEqual("migrate: error: unrecognized arguments: --dry\n", console.errorText)
    }
}
