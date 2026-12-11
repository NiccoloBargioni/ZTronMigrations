import XCTest
import SQLite
@testable import ZTronMigrations

// The values of a migration file: literals local to it (D11).
private let galleries = Table("GALLERY"), logs = Table("LOG"), tools = Table("TOOL")
private let nameColumn = SQLite.Expression<String>("name"), title = SQLite.Expression<String>("title")
private let rating = SQLite.Expression<Double?>("rating"), message = SQLite.Expression<String>("message")
private let summary = View("gallery_summary")

/// §6.2 and §6.3: the typed trigger and view calls build what their String twins build with the SQL of
/// the fork's builders, and record, without calling a builder, what they cannot lower (6.5).
final class TypedSchemaObjectTests: XCTestCase {
    private typealias Chain = (any OperationChain) -> any OperationChain

    /// Asserts that `typed` builds the operations `twin` builds, on a list and on a migration.
    private func assertSame(_ typed: Chain, _ twin: Chain, file: StaticString = #filePath, line: UInt = #line) {
        for start in [Operations() as any OperationChain, Migration("0002_x") as any OperationChain] {
            let built = typed(start).operations.list, expected = twin(start).operations.list
            XCTAssertTrue(sameOperations(built, expected), "\(built) is not \(expected)", file: file, line: line)
            XCTAssertEqual(1, built.count, file: file, line: line)
            XCTAssertFalse(built.contains { $0 is InvalidDeclaration }, "\(built)", file: file, line: line)
        }
    }

    /// Asserts that a call appended one `InvalidDeclaration` with `message`, and nothing else.
    private func assertIssue(_ message: String, _ built: Operations, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(1, built.list.count, "\(built.list)", file: file, line: line)
        XCTAssertEqual(message, (built.list.first as? InvalidDeclaration)?.message, file: file, line: line)
    }

    /// The SQL of the trigger a list holds, or the issue it holds instead.
    private func sql(_ built: Operations) -> String {
        switch built.list.first {
        case let trigger as CreateTrigger:
            trigger.sql
        case let invalid as InvalidDeclaration:
            "issue: \(invalid.message)"
        default:
            "nothing"
        }
    }

    private static let notAModel = " does not name a model: a model is named by a plain Table(name), without a database, " +
        "an alias or a clause."
    private static let notAView = " does not name a view: a view is named by a plain View(name), without a database, " +
        "an alias or a clause."
    private static let notAField = " does not name a field of trigger 't': a field is named by its column, " +
        "SQLite.Expression<V>(name), bare."

    // MARK: - Lowering

    func test_createTrigger_typedFormsLowerToTheStringForms() {
        let logInsert = galleries.createTrigger("log_insert", .after, .insert) { logs.insert(message <- NEW[nameColumn]) }
        assertSame({ $0.createTrigger("log_insert", on: galleries, .after, .insert, dependsOn: [logs]) {
            logs.insert(message <- NEW[nameColumn])
        } }, { $0.createTrigger("log_insert", on: "GALLERY", logInsert, dependsOn: ["LOG"]) })
        assertSame({ $0.createTrigger("log_insert", on: galleries, app: "guides", .after, .insert) {
            logs.insert(message <- NEW[nameColumn])
        } }, { $0.createTrigger("log_insert", on: "guides.GALLERY", logInsert) })

        let logRename = galleries.createTrigger("log_rename", .after, .update(of: [nameColumn, title])) {
            logs.insert(message <- OLD[nameColumn])
        }
        assertSame({ $0.createTrigger("log_rename", on: galleries, .after, .update(of: [nameColumn, title])) {
            logs.insert(message <- OLD[nameColumn])
        } }, { $0.createTrigger("log_rename", on: "GALLERY", logRename) })

        // The guide's example.
        let forbid = galleries.createTrigger("forbid_empty_name", .before, .insert, when: NEW[nameColumn] == "") {
            raise(.abort, "a gallery needs a name")
        }
        assertSame({ $0.createTrigger("forbid_empty_name", on: galleries, .before, .insert, when: NEW[nameColumn] == "") {
            raise(.abort, "a gallery needs a name")
        } }, { $0.createTrigger("forbid_empty_name", on: "GALLERY", forbid) })

        // A body with `if` and several statements, with `app:` and `dependsOn`.
        let audited = true
        let several = galleries.createTrigger("several", .before, .delete, when: OLD[rating] > 3.0) {
            if audited {
                logs.insert(message <- OLD[nameColumn])
            }
            tools.filter(nameColumn == OLD[nameColumn]).delete()
            raiseWhen(OLD[nameColumn] == "keep", .abort, "kept")
        }
        assertSame({ $0.createTrigger("several", on: galleries, app: "ztron", .before, .delete, when: OLD[rating] > 3.0,
                                      dependsOn: [logs, tools]) {
            if audited {
                logs.insert(message <- OLD[nameColumn])
            }
            tools.filter(nameColumn == OLD[nameColumn]).delete()
            raiseWhen(OLD[nameColumn] == "keep", .abort, "kept")
        } }, { $0.createTrigger("several", on: "ztron.GALLERY", several, dependsOn: ["LOG", "TOOL"]) })

        let insertSummary = summary.createTrigger("insert_summary", insteadOf: .insert) { galleries.insert(nameColumn <- NEW[nameColumn]) }
        assertSame({ $0.createTrigger("insert_summary", on: summary, insteadOf: .insert, dependsOn: [galleries]) {
            galleries.insert(nameColumn <- NEW[nameColumn])
        } }, { $0.createTrigger("insert_summary", on: "gallery_summary", insertSummary, dependsOn: ["GALLERY"]) })
        let deleteSummary = summary.createTrigger("delete_summary", insteadOf: .delete, when: OLD[nameColumn] != "") {
            galleries.filter(nameColumn == OLD[nameColumn]).delete()
        }
        assertSame({ $0.createTrigger("delete_summary", on: summary, insteadOf: .delete, when: OLD[nameColumn] != "") {
            galleries.filter(nameColumn == OLD[nameColumn]).delete()
        } }, { $0.createTrigger("delete_summary", on: "gallery_summary", deleteSummary) })
    }

    // 6.2: every kind of condition gives the SQL of the fork's matching builder, on a table and on a view.
    func test_triggerCondition_givesTheForksSQLForEveryKind() {
        let equality = NEW[nameColumn] == "", optional = NEW[rating] > 3.0
        let exists = tools.filter(nameColumn == NEW[nameColumn]).exists
        let subquery = Select<Bool>("SELECT \"flag\" FROM \"TOOL\" WHERE \"name\" = ?", ["x"])
        let strict = !equality.template.isEmpty
        let ternary = strict ? NEW[nameColumn] == "" : NEW[nameColumn] != "x"
        let coalesced = (NEW[rating] ?? 0) > 3.0
        let some: SQLite.Expression<Bool>? = equality, none: SQLite.Expression<Bool>? = nil
        let someOptional: SQLite.Expression<Bool?>? = optional, noOptional: SQLite.Expression<Bool?>? = nil
        let someSelect: Select<Bool>? = exists, noSelect: Select<Bool>? = nil
        let nested: SQLite.Expression<Bool>?? = .some(equality), nestedNone: SQLite.Expression<Bool>?? = .some(nil)

        func onTable(_ condition: some TriggerCondition) -> String {
            sql(Operations().createTrigger("t", on: galleries, .before, .insert, when: condition) { raise(.ignore) })
        }
        func onView(_ condition: some TriggerCondition) -> String {
            sql(Operations().createTrigger("t", on: summary, insteadOf: .insert, when: condition) { raise(.ignore) })
        }
        func table(_ when: SQLite.Expression<Bool>?) -> String {
            galleries.createTrigger("t", .before, .insert, when: when) { raise(.ignore) }
        }
        func table(_ when: SQLite.Expression<Bool?>) -> String {
            galleries.createTrigger("t", .before, .insert, when: when) { raise(.ignore) }
        }
        func table(_ when: Select<Bool>) -> String {
            galleries.createTrigger("t", .before, .insert, when: when) { raise(.ignore) }
        }
        func view(_ when: SQLite.Expression<Bool>?) -> String {
            summary.createTrigger("t", insteadOf: .insert, when: when) { raise(.ignore) }
        }
        func view(_ when: SQLite.Expression<Bool?>) -> String {
            summary.createTrigger("t", insteadOf: .insert, when: when) { raise(.ignore) }
        }
        func view(_ when: Select<Bool>) -> String {
            summary.createTrigger("t", insteadOf: .insert, when: when) { raise(.ignore) }
        }

        func assertKind(_ typed: (String, String), _ fork: (String, String), _ kind: String) {
            XCTAssertEqual(fork.0, typed.0, "\(kind) on a table")
            XCTAssertEqual(fork.1, typed.1, "\(kind) on a view")
        }
        assertKind((onTable(equality), onView(equality)), (table(equality), view(equality)), "Expression<Bool>")
        assertKind((onTable(optional), onView(optional)), (table(optional), view(optional)), "Expression<Bool?>")
        assertKind((onTable(exists), onView(exists)), (table(exists), view(exists)), "an exists")
        assertKind((onTable(subquery), onView(subquery)), (table(subquery), view(subquery)), "a subquery")
        assertKind((onTable(ternary), onView(ternary)), (table(ternary), view(ternary)), "a ternary")
        assertKind((onTable(coalesced), onView(coalesced)), (table(coalesced), view(coalesced)), "a ??")
        assertKind((onTable(some), onView(some)), (table(equality), view(equality)), "Expression<Bool>?")
        assertKind((onTable(none), onView(none)), (table(nil), view(nil)), "Expression<Bool>? nil")
        assertKind((onTable(someOptional), onView(someOptional)), (table(optional), view(optional)), "Expression<Bool?>?")
        assertKind((onTable(noOptional), onView(noOptional)), (table(nil), view(nil)), "Expression<Bool?>? nil")
        assertKind((onTable(someSelect), onView(someSelect)), (table(exists), view(exists)), "Select<Bool>?")
        assertKind((onTable(noSelect), onView(noSelect)), (table(nil), view(nil)), "Select<Bool>? nil")
        assertKind((onTable(nested), onView(nested)), (table(equality), view(equality)), "Expression<Bool>??")
        assertKind((onTable(nestedNone), onView(nestedNone)), (table(nil), view(nil)), "Expression<Bool>?? nil")
        XCTAssertTrue(table(exists).contains("WHEN EXISTS (SELECT * FROM \"TOOL\""), table(exists))
        XCTAssertTrue(table(subquery).contains("WHEN (SELECT \"flag\" FROM \"TOOL\" WHERE \"name\" = 'x')"), table(subquery))
        XCTAssertFalse(table(nil).contains("WHEN"), table(nil))
    }

    // MARK: - What a trigger cannot lower

    func test_createTrigger_reportsWhatTheForkCannotRender() {
        func trigger(_ name: String = "t", on table: Table = galleries, app: String? = nil, timing: TriggerTiming = .before,
                     event: TriggerEvent = .insert, dependsOn: [Table] = []) -> Operations {
            Operations().createTrigger(name, on: table, app: app, timing, event, dependsOn: dependsOn) { raise(.ignore) }
        }
        func condition(_ when: SQLite.Expression<Bool>) -> Operations {
            Operations().createTrigger("t", on: galleries, .before, .insert, when: when) { raise(.ignore) }
        }
        // T2 to T7.
        assertIssue("The trigger name 'what?' contains '?', which cannot be written into a schema statement.",
                    trigger("what?"))
        assertIssue("'SELECT * FROM \"aux\".\"GALLERY\"'" + Self.notAModel, trigger(on: Table("GALLERY", database: "aux")))
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel, trigger(on: galleries.alias("g")))
        assertIssue("The model name 'ztron.GALLERY' contains '.', which a reference reads as 'app.Model'.",
                    trigger(on: Table("ztron.GALLERY")))
        assertIssue("'' is not an app label: a label is not empty and contains no '.'.", trigger(app: ""))
        assertIssue("'a.b' is not an app label: a label is not empty and contains no '.'.", trigger(app: "a.b"))
        assertIssue("The table name 'GAL?LERY' contains '?', which cannot be written into a schema statement.",
                    trigger(on: Table("GAL?LERY")))
        assertIssue("The trigger 't' is INSTEAD OF, which only a view can have; 'GALLERY' is a table.", trigger(timing: .insteadOf))
        // The first issue of several: T3 before T7, T7 before T2.
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel, trigger(on: galleries.alias("g"), timing: .insteadOf))
        assertIssue("The trigger 'what?' is INSTEAD OF, which only a view can have; 'GALLERY' is a table.",
                    trigger("what?", timing: .insteadOf))

        // T8: UPDATE OF takes bare columns only.
        assertIssue("'\"GALLERY\".\"title\"'" + Self.notAField, trigger(timing: .after, event: .update(of: [galleries[title]])))
        assertIssue("'lower(\"title\")'" + Self.notAField, trigger(timing: .after, event: .update(of: [title.lowercaseString])))
        assertIssue("\"'title'\"" + Self.notAField, trigger(timing: .after, event: .update(of: ["title"])))

        // T9.
        assertIssue("The trigger 't' needs at least one statement.",
                    Operations().createTrigger("t", on: galleries, .before, .insert) {})

        // T10: no trap, because the builder is not called.
        let missing = SQLite.Expression<Bool>("\"title\" = ?", [])
        assertIssue("The SQL fragment '\"title\" = ?' of trigger 't' must contain exactly one '?' per bound value, and " +
                    "only as a placeholder.", condition(missing))
        assertIssue("The SQL fragment 'SELECT 1 WHERE \"title\" = ?' of trigger 't' must contain exactly one '?' per bound " +
                    "value, and only as a placeholder.", Operations().createTrigger("t", on: galleries, .before, .insert) {
                        Select<Void>("SELECT 1 WHERE \"title\" = ?", [])
                    })
        assertIssue("The SQL fragment '\"a?\"' of trigger 't' must contain exactly one '?' per bound value, and only as a " +
                    "placeholder.", trigger(timing: .after, event: .update(of: [SQLite.Expression<String>("a?")])))
        let extra = SQLite.Expression<Bool>("\"title\" = ?", [1, 2])
        assertIssue("The SQL fragment '\"title\" = ?' of trigger 't' must contain exactly one '?' per bound value, and " +
                    "only as a placeholder.", condition(extra))
        // Q15: a numbered parameter, after the count of the same fragment.
        assertIssue("The SQL fragment 'x = ?1' of trigger 't' contains the numbered parameter '?1': the SQLite.swift " +
                    "builders fill a '?' with the next bound value and keep the digits after it. Write one bare '?' per " +
                    "bound value.", condition(SQLite.Expression<Bool>("x = ?1", [5])))
        assertIssue("The SQL fragment 'x = ?1 OR ?' of trigger 't' must contain exactly one '?' per bound value, and " +
                    "only as a placeholder.", condition(SQLite.Expression<Bool>("x = ?1 OR ?", [5])))

        // T11.
        assertIssue("'SELECT * FROM \"LOG\" AS \"l\"'" + Self.notAModel, trigger(dependsOn: [logs.alias("l")]))
        assertIssue("The model name 'a.LOG' contains '.', which a reference reads as 'app.Model'.",
                    trigger(dependsOn: [Table("a.LOG")]))

        // T1 and the empty table of T6 lower as the String form takes them, which validation refuses.
        let empty = galleries.createTrigger("", .before, .insert) { raise(.ignore) }
        assertSame({ $0.createTrigger("", on: galleries, .before, .insert) { raise(.ignore) } },
                   { $0.createTrigger("", on: "GALLERY", empty) })
        assertThrows("A trigger needs a name.", try trigger("").list[0].validate())
        let noTable = Table("").createTrigger("t", .before, .insert) { raise(.ignore) }
        assertSame({ $0.createTrigger("t", on: Table(""), .before, .insert) { raise(.ignore) } },
                   { $0.createTrigger("t", on: "", noTable) })
        assertThrows("The trigger 't' needs the model it is on.", try trigger(on: Table("")).list[0].validate())
        XCTAssertNoThrow(try trigger(on: Table(""), app: "ztron").list[0].validate())
    }

    // MARK: - Views

    func test_createView_typedFormLowersToTheStringForm() {
        let query = galleries.select(nameColumn, title).filter(title != "draft")
        assertSame({ $0.createView(summary, as: query, dependsOn: [galleries]) },
                   { $0.createView("gallery_summary", summary.create(query), dependsOn: ["GALLERY"]) })
        assertSame({ $0.createView(summary, as: query) }, { $0.createView("gallery_summary", summary.create(query)) })
        assertSame({ $0.createView(View(""), as: query) }, { $0.createView("", View("").create(query)) })
    }

    func test_createView_reportsWhatTheForkCannotRender() {
        let query = galleries.select(nameColumn)
        assertIssue("'SELECT * FROM \"v\" AS \"a\"'" + Self.notAView, Operations().createView(View("v").alias("a"), as: query))
        assertIssue("'SELECT * FROM \"aux\".\"v\"'" + Self.notAView,
                    Operations().createView(View("v", database: "aux"), as: query))
        assertIssue("The view name 'v?' contains '?', which cannot be written into a schema statement.",
                    Operations().createView(View("v?"), as: query))
        assertIssue("The SQL fragment 'SELECT * FROM \"GALLERY\" WHERE \"title\" = ?' of view 'v' must contain exactly one " +
                    "'?' per bound value, and only as a placeholder.",
                    Operations().createView(View("v"), as: galleries.filter(SQLite.Expression<Bool>("\"title\" = ?", []))))
        assertIssue("The SQL fragment 'SELECT ?1 FROM \"GALLERY\"' of view 'v' contains the numbered parameter '?1': the SQLite.swift " +
                    "builders fill a '?' with the next bound value and keep the digits after it. Write one bare '?' per " +
                    "bound value.", Operations().createView(View("v"), as: galleries.select(SQLite.Expression<Int>("?1", [1]))))
        assertIssue("'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                    Operations().createView(View("v"), as: query, dependsOn: [galleries.alias("g")]))
        assertIssue("The model name 'a.GALLERY' contains '.', which a reference reads as 'app.Model'.",
                    Operations().createView(View("v"), as: query, dependsOn: [Table("a.GALLERY")]))
        assertThrows("A view needs a name.", try Operations().createView(View(""), as: query).list[0].validate())

        // V1 and V2 of a trigger on a view.
        assertIssue("'SELECT * FROM \"v\" AS \"a\"'" + Self.notAView,
                    Operations().createTrigger("t", on: View("v").alias("a"), insteadOf: .insert) { raise(.ignore) })
        assertIssue("The view name 'v?' contains '?', which cannot be written into a schema statement.",
                    Operations().createTrigger("t", on: View("v?"), insteadOf: .insert) { raise(.ignore) })
        assertIssue("The trigger 't' needs at least one statement.",
                    Operations().createTrigger("t", on: View("v"), insteadOf: .insert, when: NEW[nameColumn] == "") {})
    }

    func test_deleteView_lowersAPlainViewUnchanged() {
        assertSame({ $0.deleteView(summary) }, { $0.deleteView("gallery_summary") })
        assertSame({ $0.deleteView(View("v?")) }, { $0.deleteView("v?") })
        assertSame({ $0.deleteView(View("")) }, { $0.deleteView("") })
        assertThrows("The view name 'v?' contains '?', which cannot be written into a schema statement.",
                     try Operations().deleteView(View("v?")).list[0].validate())
        assertIssue("'SELECT * FROM \"v\" AS \"a\"'" + Self.notAView, Operations().deleteView(View("v").alias("a")))
        // The String form keeps its overload.
        XCTAssertTrue(Operations().deleteView("v").list[0] is DeleteView)
    }

    // MARK: - Migrator

    func test_migrator_typedDeclarationsLowerToTheStringForms() {
        let logInsert = galleries.createTrigger("log_insert", .after, .insert) { logs.insert(message <- NEW[nameColumn]) }
        let forbid = galleries.createTrigger("forbid_empty_name", .before, .insert, when: NEW[nameColumn] == "") {
            raise(.abort, "a gallery needs a name")
        }
        let insertSummary = summary.createTrigger("insert_summary", insteadOf: .insert) { galleries.insert(nameColumn <- NEW[nameColumn]) }
        let deleteSummary = summary.createTrigger("delete_summary", insteadOf: .delete, when: OLD[nameColumn] != "") {
            galleries.filter(nameColumn == OLD[nameColumn]).delete()
        }
        let query = galleries.select(nameColumn, title)
        let typed = Migrator()
            .trigger("ztron", "log_insert", on: galleries, .after, .insert, dependsOn: [logs]) {
                logs.insert(message <- NEW[nameColumn])
            }
            .trigger("ztron", "forbid_empty_name", on: galleries, app: "ztron", .before, .insert, when: NEW[nameColumn] == "") {
                raise(.abort, "a gallery needs a name")
            }
            .trigger("ztron", "insert_summary", on: summary, insteadOf: .insert, dependsOn: [galleries]) {
                galleries.insert(nameColumn <- NEW[nameColumn])
            }
            .trigger("ztron", "delete_summary", on: summary, insteadOf: .delete, when: OLD[nameColumn] != "") {
                galleries.filter(nameColumn == OLD[nameColumn]).delete()
            }
            .view("ztron", summary, query, dependsOn: [galleries])
        let string = Migrator()
            .trigger("ztron", "log_insert", on: "GALLERY", logInsert, dependsOn: ["LOG"])
            .trigger("ztron", "forbid_empty_name", on: "ztron.GALLERY", forbid)
            .trigger("ztron", "insert_summary", on: "gallery_summary", insertSummary, dependsOn: ["GALLERY"])
            .trigger("ztron", "delete_summary", on: "gallery_summary", deleteSummary)
            .view("ztron", "gallery_summary", summary.create(query), dependsOn: ["GALLERY"])
        XCTAssertEqual(string.apps[0].triggers, typed.apps[0].triggers)
        XCTAssertEqual(string.apps[0].views, typed.apps[0].views)
        XCTAssertEqual(4, typed.apps[0].triggers.count)
        XCTAssertEqual([], typed.issues)

        let failed = Migrator()
            .trigger("ztron", "t", on: galleries.alias("g"), .before, .insert) { raise(.ignore) }
            .trigger("ztron", "t", on: galleries, .before, .insert, when: NEW[nameColumn] == "") {}
            .trigger("ztron", "t", on: View("v?"), insteadOf: .insert) { raise(.ignore) }
            .trigger("ztron", "t", on: View("v").alias("a"), insteadOf: .insert, when: NEW[nameColumn] == "") { raise(.ignore) }
            .view("ztron", View("v").alias("a"), query)
        XCTAssertEqual(["'SELECT * FROM \"GALLERY\" AS \"g\"'" + Self.notAModel,
                        "The trigger 't' needs at least one statement.",
                        "The view name 'v?' contains '?', which cannot be written into a schema statement.",
                        "'SELECT * FROM \"v\" AS \"a\"'" + Self.notAView,
                        "'SELECT * FROM \"v\" AS \"a\"'" + Self.notAView], failed.issues)
        XCTAssertTrue(failed.apps.isEmpty)
    }
}
