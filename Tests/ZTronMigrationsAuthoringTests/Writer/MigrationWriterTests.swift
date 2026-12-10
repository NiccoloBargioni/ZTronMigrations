import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

private let position = SQLite.Expression<Int>("position")

/// As in `SwiftSourceTests`, each case pairs a chain with the source that must be written for it,
/// and the source repeats the chain, so the written code declares the same operations.
class OperationWriterTests: XCTestCase {
    private func write(_ chain: Operations, indent: String = "") throws -> String {
        try OperationWriter.sources(chain.list, indent: indent).joined(separator: "\n")
    }

    func test_modelOperations_areWrittenAsVerbs() throws {
        XCTAssertEqual("""
            .deleteModel("Gallery")
            .renameModel("Gallery", to: "Album")
            .alterModelTable("Gallery", to: "GALLERY")
            .alterModelTable("Gallery", to: nil)
            .alterModelTableComment("Gallery", to: "pictures")
            .alterUniqueTogether("Gallery", [["a", "b"], ["c"]])
            .alterIndexTogether("Gallery", [])
            .alterOrderWithRespectTo("Gallery", "tool")
            .alterOrderWithRespectTo("Gallery", nil)
            .alterModelOptions("Gallery", ["managed": false, "ordering": ["name"]])
            .alterModelOptions("Gallery", [:])
            """, try write(Operations()
                .deleteModel("Gallery")
                .renameModel("Gallery", to: "Album")
                .alterModelTable("Gallery", to: "GALLERY")
                .alterModelTable("Gallery", to: nil)
                .alterModelTableComment("Gallery", to: "pictures")
                .alterUniqueTogether("Gallery", [["a", "b"], ["c"]])
                .alterIndexTogether("Gallery", [])
                .alterOrderWithRespectTo("Gallery", "tool")
                .alterOrderWithRespectTo("Gallery", nil)
                .alterModelOptions("Gallery", ["managed": false, "ordering": ["name"]])
                .alterModelOptions("Gallery", [:])))
    }

    func test_createModel_nestsTheModelChain() throws {
        XCTAssertEqual("""
                .createModel(Model("Tool")
                    .field("name", Field(String.self).primaryKey())
                    .table("TOOL"))
            """, try write(Operations().createModel(Model("Tool")
                .field("name", Field(String.self).primaryKey())
                .table("TOOL")), indent: "    "))
    }

    func test_fieldOperations_areWrittenAsVerbs() throws {
        XCTAssertEqual("""
            .addField("Gallery", "rating", Field(Double.self).null())
            .addField("Gallery", "stars", .integer().default(0), preserveDefault: false)
            .removeField("Gallery", "rating")
            .alterField("Gallery", "rating", Field(Double.self))
            .alterField("Gallery", "rating", Field(Double.self).default(1.5), preserveDefault: false)
            .renameField("Gallery", "position", to: "ordinal")
            """, try write(Operations()
                .addField("Gallery", "rating", Field(Double.self).null())
                .addField("Gallery", "stars", .integer().default(0), preserveDefault: false)
                .removeField("Gallery", "rating")
                .alterField("Gallery", "rating", Field(Double.self))
                .alterField("Gallery", "rating", Field(Double.self).default(1.5), preserveDefault: false)
                .renameField("Gallery", "position", to: "ordinal")))
    }

    func test_indexAndConstraintOperations_areWrittenAsVerbs() throws {
        XCTAssertEqual("""
            .addIndex("Gallery", Index("gallery_tool_idx", on: "tool"))
            .removeIndex("Gallery", "gallery_tool_idx")
            .renameIndex("Gallery", "old", to: "new")
            .renameIndex("Gallery", fields: ["a", "b"], to: "new")
            .addConstraint("Gallery", .check("c", SQLite.Expression<Bool>("(\\"position\\" >= ?)", [0])))
            .removeConstraint("Gallery", "c")
            .alterConstraint("Gallery", "u", .unique("u", "a", "b"))
            """, try write(Operations()
                .addIndex("Gallery", Index("gallery_tool_idx", on: "tool"))
                .removeIndex("Gallery", "gallery_tool_idx")
                .renameIndex("Gallery", "old", to: "new")
                .renameIndex("Gallery", fields: ["a", "b"], to: "new")
                .addConstraint("Gallery", .check("c", position >= 0))
                .removeConstraint("Gallery", "c")
                .alterConstraint("Gallery", "u", .unique("u", "a", "b"))))
    }

    func test_separate_writesBothLists() throws {
        XCTAssertEqual("""
                .separate(
                    database: Operations()
                        .runSQL("ALTER TABLE t ADD COLUMN c"),
                    state: Operations()
                        .addField("T", "c", Field(Int.self).null())
                        .removeField("T", "d")
                )
                .separate(
                    database: Operations(),
                    state: Operations()
                )
            """, try write(Operations()
                .separate(
                    database: Operations()
                        .runSQL("ALTER TABLE t ADD COLUMN c"),
                    state: Operations()
                        .addField("T", "c", Field(Int.self).null())
                        .removeField("T", "d")
                )
                .separate(), indent: "    "))
    }

    func test_runSQL_writesEveryArgumentThatIsSet() throws {
        XCTAssertEqual("""
            .runSQL("SELECT 1")
            .runSQL("A", reverse: "")
            .runSQL("UPDATE t SET a = ? WHERE b = ?", [5, "x"], reverse: "B")
            .runSQL("A", hints: ["k": "v", "z": "y"], elidable: true)
            .runSQL("A", state: Operations()
                .deleteModel("M"))
            """, try write(Operations()
                .runSQL("SELECT 1")
                .runSQL("A", reverse: "")
                .runSQL("UPDATE t SET a = ? WHERE b = ?", [5, "x"], reverse: "B")
                .runSQL("A", hints: ["z": "y", "k": "v"], elidable: true)
                .runSQL("A", state: Operations()
                    .deleteModel("M"))))
    }

    // C2 (§6.6): several statements and a bound reverse are written as the list form; only a script
    // paired with bound statements is left that no public form builds.
    func test_runSQL_refusesAScriptPairedWithBoundStatements() throws {
        let several = RunSQL(sql: .statements([SQLStatement("A"), SQLStatement("B")]))
        XCTAssertEqual(".runSQL(bound: [\n    (\"A\", []),\n    (\"B\", [])\n])",
                       try OperationWriter.source(several, indent: ""))
        let boundReverse = RunSQL(sql: .script("A"), reverseSQL: .statements([SQLStatement("B", [1])]))
        XCTAssertThrowsError(try OperationWriter.source(boundReverse, indent: "")) { error in
            XCTAssertEqual("Cannot serialize: RunSQL that pairs a script with bound statements", "\(error)")
        }
        let boundSQL = RunSQL(sql: .statements([SQLStatement("A"), SQLStatement("B")]), reverseSQL: .script("C"))
        XCTAssertThrowsError(try OperationWriter.source(boundSQL, indent: "")) { error in
            XCTAssertEqual("Cannot serialize: RunSQL that pairs a script with bound statements", "\(error)")
        }
    }

    // N25 (§6.6): the list form, with every argument, without forward SQL, today's form for one
    // statement, and a long statement wrapped.
    func test_runSQL_writesBoundStatementsAsAList() throws {
        let galleries = Table("GALLERY"), title = SQLite.Expression<String>("title")
        let rating = SQLite.Expression<Double?>("rating")
        let welcome = galleries.filter(title == "Welcome").delete()
        let chain = Operations()
            .runSQL(statements: galleries.filter(rating == nil).update(rating <- 0.0), galleries.insert(title <- "Welcome"),
                    reverse: [welcome], state: Operations().deleteModel("M"), hints: ["k": "v"], elidable: true)
            .runSQL(reverse: [welcome])
            .runSQL(statements: galleries.insert(title <- "Welcome"), reverse: [])
            .runSQL(bound: [
                ("UPDATE \"GALLERY\" SET \"rating\" = ? WHERE (\"title\" IN (SELECT \"title\" FROM \"GALLERY\" WHERE " +
                    "(\"ordinal\" > ?)) AND (\"rating\" IS NOT ?))", [1.5, 10, nil]),
                ("UPDATE \"GALLERY\" SET \"thumb\" = ?, \"ordinal\" = ?", [Blob(bytes: [0, 255]), 3])
            ])
        XCTAssertEqual(#"""
                    .runSQL(bound: [
                        ("UPDATE \"GALLERY\" SET \"rating\" = ? WHERE (\"rating\" IS ?)", [0.0, nil]),
                        ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Welcome"])
                    ], reverse: [
                        ("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])
                    ], state: Operations()
                        .deleteModel("M"), hints: ["k": "v"], elidable: true)
                    .runSQL(bound: [], reverse: [
                        ("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])
                    ])
                    .runSQL("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Welcome"], reverse: "")
                    .runSQL(bound: [
                        ("UPDATE \"GALLERY\" SET \"rating\" = ? WHERE (\"title\" IN (SELECT \"title\" FROM \"GALLERY\" WHERE (\"ordinal\" " +
                            "> ?)) AND (\"rating\" IS NOT ?))", [1.5, 10, nil]),
                        ("UPDATE \"GALLERY\" SET \"thumb\" = ?, \"ordinal\" = ?", [Blob(bytes: [0, 255]), 3])
                    ])
            """#, try write(chain, indent: "        "))
    }

    func test_runSwift_writesNamedCodeByReference() throws {
        XCTAssertEqual("""
            .runSwift(MigrationCode("Backfill.ordinals", Backfill.ordinals))
            .runSwift(MigrationCode("Backfill.ordinals", Backfill.ordinals), reverse: .noop, atomic: true, \
            hints: ["k": "v"], elidable: true)
            .runSwift(.noop, reverse: MigrationCode("Backfill.undo", Backfill.undo), atomic: false)
            """, try write(Operations()
                .runSwift(MigrationCode("Backfill.ordinals") { _ in })
                .runSwift(MigrationCode("Backfill.ordinals") { _ in }, reverse: .noop, atomic: true,
                          hints: ["k": "v"], elidable: true)
                .runSwift(.noop, reverse: MigrationCode("Backfill.undo") { _ in }, atomic: false)))
    }

    func test_runSwift_refusesAnAnonymousClosure() {
        XCTAssertThrowsError(try write(Operations().runSwift { _ in })) { error in
            XCTAssertEqual("Cannot serialize function: anonymous closure", "\(error)")
        }
        XCTAssertThrowsError(try write(Operations().runSwift(.noop, reverse: MigrationCode(anonymous: { _ in }))))
    }

    func test_triggersAndViews_areWrittenAsVerbs() throws {
        XCTAssertEqual("""
            .createTrigger("t", on: "Label", "CREATE TRIGGER t", dependsOn: ["VisualMedia"])
            .createTrigger("t", on: "Label", "CREATE TRIGGER t")
            .deleteTrigger("t")
            .createView("v", "CREATE VIEW v", dependsOn: ["Gallery"])
            .createView("v", "CREATE VIEW v")
            .deleteView("v")
            """, try write(Operations()
                .createTrigger("t", on: "Label", "CREATE TRIGGER t", dependsOn: ["VisualMedia"])
                .createTrigger("t", on: "Label", "CREATE TRIGGER t")
                .deleteTrigger("t")
                .createView("v", "CREATE VIEW v", dependsOn: ["Gallery"])
                .createView("v", "CREATE VIEW v")
                .deleteView("v")))
    }

    func test_longStrings_areSplitAtLineEndsAndSpaces() {
        XCTAssertEqual("\"short\"", SwiftSource.string("short", wrappedFor: "    "))
        XCTAssertEqual("\"\"", SwiftSource.string("", wrappedFor: "    "))
        XCTAssertEqual("\"line one\\n\" +\n    \"line two\"", SwiftSource.string("line one\nline two", wrappedFor: "    "))
        XCTAssertEqual("\"a\\n\" +\n  \"b\\n\"", SwiftSource.string("a\nb\n", wrappedFor: "  "))
        let long = String(repeating: "word ", count: 30)
        let wrapped = SwiftSource.string(long, wrappedFor: "")
        XCTAssertEqual(2, wrapped.components(separatedBy: " +\n").count)
        for line in wrapped.components(separatedBy: " +\n") {
            XCTAssertLessThan(line.count, 100)
        }
        XCTAssertEqual(long, wrapped.components(separatedBy: " +\n")
            .map { String($0.dropFirst().dropLast()) }.joined())
    }

    func test_unknownOperation_cannotBeWritten() {
        struct Unknown: MigrationOperation, Equatable {
            func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}
            func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {}
            func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {}
            func describe() -> String { "unknown" }
        }
        XCTAssertThrowsError(try OperationWriter.source(Unknown(), indent: "")) { error in
            XCTAssertEqual("Cannot serialize: <Unknown unknown>", "\(error)")
        }
    }
}

/// A client's value type that shares its name with Foundation's `Date`.
enum WriterCatalog {
    struct Date: Value {
        static let declaredDatatype = "TEXT"
        let text: String

        static func fromDatatypeValue(_ datatypeValue: String) -> Date {
            Date(text: datatypeValue)
        }

        var datatypeValue: String {
            text
        }
    }
}

class MigrationWriterTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_794_052_800) // 2026-11-07 12:00:00 UTC
    private let utc = TimeZone(identifier: "UTC") ?? .current

    private func writer(_ migration: Migration, header: Bool = true) -> MigrationWriter {
        MigrationWriter(migration.bound(to: "ztron"), extending: "ZTronSchema", includesHeader: header, date: date,
                        timeZone: utc)
    }

    func test_names_followTheMigrationName() {
        let writer = writer(Migration("0002_gallery_rating"))
        XCTAssertEqual("0002_gallery_rating.swift", writer.fileName)
        XCTAssertEqual("migration0002GalleryRating", writer.constantName)
        XCTAssertEqual("migration0001Initial", MigrationWriter.constantName("0001_initial"))
        XCTAssertEqual("migration0003SquashedX", MigrationWriter.constantName("0003_squashed-x"))
        XCTAssertEqual("migration", MigrationWriter.constantName(""))
    }

    func test_source_writesTheDocumentedExample() throws {
        let migration = Migration("0002_gallery_rating")
            .after("0001_initial")
            .addField("Gallery", "rating", Field(Double.self).null())
        XCTAssertEqual("""
            // Generated by ZTronMigrations 0.1.0 on 2026-11-07 12:00

            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0002GalleryRating = Migration("0002_gallery_rating")
                    .after("0001_initial")
                    .addField("Gallery", "rating", Field(Double.self).null())
            }

            """, try writer(migration).source())
    }

    func test_source_writesThePlacementInDjangosOrder() throws {
        let migration = Migration("0005_squashed")
            .nonAtomic()
            .before("guides", "0004_y")
            .after("0001_initial")
            .after("guides", "__first__")
            .after(swappable: "USER")
            .initial()
            .replacing("0002_a", "0003_b")
            .replacing("0009_z", in: "old")
            .deleteModel("Gallery")
        XCTAssertEqual("""
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0005Squashed = Migration("0005_squashed")
                    .replacing("0002_a", "0003_b")
                    .replacing("0009_z", in: "old")
                    .initial()
                    .after("0001_initial")
                    .after("guides", "__first__")
                    .after(swappable: "USER")
                    .before("guides", "0004_y")
                    .nonAtomic()
                    .deleteModel("Gallery")
            }

            """, try writer(migration, header: false).source())
    }

    func test_source_writesAnEmptyMigrationAndLeavesNotInitialUnsaid() throws {
        // Django's writer writes `initial = True` and nothing else.
        XCTAssertEqual("""
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0002Empty = Migration("0002_empty")
            }

            """, try writer(Migration("0002_empty").initial(false), header: false).source())
    }

    // D13: a field of one of the fork's Foundation types needs Foundation in the written file.
    func test_source_importsFoundationForAFieldOfAFoundationType() throws {
        let migration = Migration("0002_gallery_taken")
            .after("0001_initial")
            .addField("Gallery", "taken", Field(Date.self).null())
        XCTAssertEqual("""
            import Foundation
            import SQLite
            import ZTronMigrations

            extension ZTronSchema {
                static let migration0002GalleryTaken = Migration("0002_gallery_taken")
                    .after("0001_initial")
                    .addField("Gallery", "taken", Field(Date.self).null())
            }

            """, try writer(migration, header: false).source())
        let created = Migration("0001_initial").createModel(
            Model("Gallery").field("thumbnail", Field(Data.self)).field("token", Field(UUID.self))
        )
        XCTAssertTrue(try writer(created, header: false).source().hasPrefix("import Foundation\nimport SQLite\n"))
        let altered = Migration("0003_x").alterField("Gallery", "site", Field(URL.self).null())
        XCTAssertTrue(try writer(altered, header: false).source().hasPrefix("import Foundation\nimport SQLite\n"))
        // A client's type of the same name is written qualified and needs no Foundation.
        let own = Migration("0004_y").addField("Gallery", "a", Field(WriterCatalog.Date.self))
        let source = try writer(own, header: false).source()
        XCTAssertTrue(source.hasPrefix("import SQLite\n"), source)
        XCTAssertTrue(source.contains("Field(WriterCatalog.Date.self)"), source)
    }

    func test_source_refusesWhatCannotBeWritten() {
        XCTAssertThrowsError(try writer(Migration("0002_x").runSwift { _ in }).source())
    }

    func test_init_defaultsToNowInTheCurrentTimeZone() throws {
        let writer = MigrationWriter(Migration("0001_initial").bound(to: "ztron"), extending: "S")
        XCTAssertTrue(writer.includesHeader)
        XCTAssertLessThan(abs(writer.date.timeIntervalSinceNow), 5)
        XCTAssertEqual(TimeZone.current, writer.timeZone)
        XCTAssertTrue(try writer.source().hasPrefix("// Generated by ZTronMigrations 0.1.0 on 20"))
    }

    func test_index_listsTheMigrationsInOrder() {
        XCTAssertEqual("""
            // Generated by ZTronMigrations. Lists the migrations of app "ztron".

            import ZTronMigrations

            extension ZTronSchema {
                static let migrations: [Migration] = [
                    migration0001Initial,
                    migration0002GalleryRating
                ]
            }

            """, MigrationWriter.index(of: ["0001_initial", "0002_gallery_rating"], extending: "ZTronSchema",
                                       app: "ztron"))
        XCTAssertEqual("""
            // Generated by ZTronMigrations. Lists the migrations of app "ztron".

            import ZTronMigrations

            extension ZTronSchema {
                static let migrations: [Migration] = []
            }

            """, MigrationWriter.index(of: [], extending: "ZTronSchema", app: "ztron"))
        XCTAssertEqual("Migrations.swift", MigrationWriter.indexFileName)
    }
}
