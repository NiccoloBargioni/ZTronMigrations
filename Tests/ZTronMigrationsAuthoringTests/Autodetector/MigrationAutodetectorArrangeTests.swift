import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// A provider that answers with a fixed function, to feed the autodetector dependencies that neither
/// declarations nor relations produce.
private struct FixedDependencies: OperationDependencyProvider {
    let answer: @Sendable (any MigrationOperation, String) -> [OperationDependency]

    func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                      to: ProjectState) -> [OperationDependency] {
        answer(operation, appLabel)
    }
}

/// The parts of the autodetector that Django's tests reach only on their good path: the errors of
/// the sort and of the chop loop, the entry point, and what `arrangeForGraph` does with apps that
/// get no initial migration.
class MigrationAutodetectorArrangeTests: AutodetectorTestCase {
    private let author = ModelKey("testapp", "Author")
    private let publisher = ModelKey("testapp", "Publisher")
    private let pony = ModelKey("otherapp", "Pony")

    private func autodetector(_ before: [Model], _ after: [Model], declarations: [DependencyDeclaration] = [],
                              providers: [any OperationDependencyProvider] = []) -> MigrationAutodetector {
        MigrationAutodetector(from: makeProjectState(before), to: makeProjectState(after), questioner: ScriptedQuestioner(),
                              declarations: declarations, providers: providers)
    }

    private func graph(_ keys: MigrationKey...) throws -> MigrationGraph<Void> {
        let graph = MigrationGraph<Void>()
        for key in keys {
            try graph.addNode(key, ())
        }
        return graph
    }

    // MARK: - Errors

    func test_sortMigrations_reportsDependenciesThatFormACycle() {
        let autodetector = autodetector([], [Fixture.authorEmpty, Fixture.publisher], declarations: [
            .model(author, needs: publisher), .model(publisher, needs: author)
        ])
        assertThrows("('nodes are in a cycle', [<CreateModel Create model Author>, <CreateModel Create model Publisher>, " +
                     "<CreateModel Create model Author>])", try autodetector.detectChanges())
        XCTAssertThrowsError(try autodetector.detectChanges()) { error in
            guard case .circularDependency = error as? MigrationError else {
                return XCTFail("\(error)")
            }
        }
    }

    func test_buildMigrationList_reportsAppsThatWaitForEachOther() {
        let autodetector = autodetector([], [Fixture.authorEmpty, Fixture.otherPony], declarations: [
            .model(author, needs: pony), .model(pony, needs: author)
        ])
        assertThrows("Cannot resolve operation dependencies: {'testapp': [<CreateModel Create model Author>], " +
                     "'otherapp': [<CreateModel Create model Pony>]}", try autodetector.detectChanges())
    }

    func test_checkDependency_refusesADependencyOnAModelThatIsNeitherCreatedNorRemoved() {
        let altered = FixedDependencies { _, _ in [OperationDependency("testapp", "Author", nil, .alter)] }
        let autodetector = autodetector([Fixture.authorEmpty], [Fixture.authorName], providers: [altered])
        assertThrows("Can't handle dependency OperationDependency(app_label='testapp', model_name='author', " +
                     "field_name=None, type=<Type.ALTER: 2>)", try autodetector.detectChanges())
    }

    func test_resolveDependency_refusesASettingNoModelFills() {
        let swappable = FixedDependencies { _, _ in [.swappable("MISSING_MODEL")] }
        let autodetector = autodetector([Fixture.authorEmpty], [Fixture.authorName], providers: [swappable])
        assertThrows("An operation depends on the swappable setting 'MISSING_MODEL', which was never given to " +
                     "swappable(_:_:).", try autodetector.detectChanges())
    }

    func test_resolveDependency_takesTheModelThatDeclaresASettingThatWasNotGiven() throws {
        // Two models declare the setting, one of them in an app without migrations; the smaller key wins.
        var after = makeProjectState([Fixture.customUser, Fixture.authorWithCustomUser])
        after.realApps = ["zoo"]
        let zooUser = autodetectorModel("zoo", "User", ["id": .auto()]) { $0.swappable("AUTH_USER_MODEL") }
        after = ProjectState(models: after.orderedModels, realApps: ["zoo"], realModels: [zooUser])
        let autodetector = MigrationAutodetector(from: makeProjectState([Fixture.customUser]), to: after,
                                                 questioner: ScriptedQuestioner(), infersDependencies: true)
        let changes = try autodetector.detectChanges()
        assertNumberMigrations(changes, "testapp", 1)
        assertOperationTypes(changes, "testapp", 0, ["CreateModel"])
        assertMigrationDependencies(changes, "testapp", 0, [("__setting__", "AUTH_USER_MODEL")])
    }

    func test_tableOptions_cannotChangeOnAKeptModel() {
        let plain = autodetectorModel("testapp", "Author", ["id": .auto()])
        let cases: [(Model, String)] = [
            (plain.withoutRowid(), "WITHOUT ROWID"), (plain.strict(), "STRICT"),
            (plain.withoutRowid().strict(), "WITHOUT ROWID and STRICT")
        ]
        for (changed, options) in cases {
            for (before, after) in [(plain, changed), (changed, plain)] {
                XCTAssertThrowsError(try autodetector([before], [after]).detectChanges()) { error in
                    XCTAssertEqual(error as? MigrationError, .command(
                        "Model 'testapp.Author' changes whether its table is \(options), which no migration operation " +
                            "can express. Write a migration by hand that creates the table anew and copies its rows."
                    ))
                }
            }
        }
        // A new or a deleted model has nothing to change, and an unchanged one is fine.
        XCTAssertEqual(try autodetector([], [plain.strict()]).detectChanges().count, 1)
        XCTAssertEqual(try autodetector([plain.withoutRowid()], []).detectChanges().count, 1)
        XCTAssertEqual(try autodetector([plain.strict()], [plain.strict()]).detectChanges().count, 0)
    }

    // MARK: - Entry points

    func test_detectChanges_givesTheSameAnswerEveryTime() throws {
        let autodetector = MigrationAutodetector(
            from: makeProjectState([Fixture.authorWithBook, Fixture.book]),
            to: makeProjectState([Fixture.authorRenamedWithBook, Fixture.bookWithFieldAndAuthorRenamed, Fixture.otherPony]),
            questioner: ScriptedQuestioner(renames: true, renamesModels: true), infersDependencies: true
        )
        let first = try autodetector.detectChanges()
        XCTAssertEqual(repr(first), repr(try autodetector.detectChanges()))
        assertOperationTypes(first, "testapp", 0, ["RenameModel"])
        assertOperationTypes(first, "otherapp", 0, ["CreateModel", "RenameField"])
    }

    func test_detectChanges_convertsTheAppsItIsToldTo() throws {
        var before = makeProjectState([])
        before.realApps = ["testapp", "otherapp"]
        let after = makeProjectState([Fixture.authorEmpty, Fixture.otherPony, Fixture.authorUnmanaged])
        let autodetector = MigrationAutodetector(from: before, to: after, questioner: ScriptedQuestioner())
        // Unmanaged models are tracked apart from the apps without migrations, as in Django.
        var changes = try autodetector.detectChanges()
        XCTAssertEqual(changes.keys, ["testapp"])
        XCTAssertEqual(changes["testapp"]?.first?.operationList.list.map { ($0 as? CreateModel)?.model.name },
                       ["AuthorUnmanaged"])
        changes = try autodetector.detectChanges(convertApps: ["testapp"])
        XCTAssertEqual(changes.keys, ["testapp"])
        XCTAssertEqual(changes["testapp"]?.first?.operationList.list.map { ($0 as? CreateModel)?.model.name },
                       ["AuthorUnmanaged", "Author"])
        XCTAssertEqual(changes["testapp"]?.first?.initial, true)
    }

    func test_changes_namesChainsAndTrims() throws {
        let graph = try graph(MigrationKey("testapp", "0001_initial"), MigrationKey("thirdapp", "0004_squashed_0007_things"))
        let autodetector = MigrationAutodetector(
            from: makeProjectState([Fixture.authorEmpty, Fixture.thirdThing]),
            to: makeProjectState([Fixture.authorWithBook, Fixture.book, Fixture.thirdThing, Fixture.edition, Fixture.knight]),
            questioner: ScriptedQuestioner(), infersDependencies: true
        )
        // The eggs get no initial migration and are dropped; the other app gets one.
        var changes = try autodetector.changes(graph: graph, initialApps: ["otherapp"])
        XCTAssertEqual(changes.keys, ["otherapp", "testapp", "thirdapp"])
        XCTAssertEqual(changes["otherapp"]?.map(\.name), ["0001_initial"])
        assertMigrationDependencies(changes, "otherapp", 0, [("testapp", "0001_initial")])
        XCTAssertEqual(changes["testapp"]?.map(\.name), ["0002_author_book_author_name"])
        assertMigrationDependencies(changes, "testapp", 0, [("testapp", "0001_initial"), ("otherapp", "0001_initial")])
        XCTAssertEqual(changes["thirdapp"]?.map(\.name), ["0008_edition"])
        assertMigrationDependencies(changes, "thirdapp", 0, [("thirdapp", "0004_squashed_0007_things"),
                                                             ("otherapp", "0001_initial")])
        // Trimming to one app keeps what that app depends on.
        changes = try autodetector.changes(graph: graph, trimToApps: ["testapp"], migrationName: "books",
                                           initialApps: ["otherapp", "eggs"])
        XCTAssertEqual(changes.keys, ["otherapp", "testapp"])
        XCTAssertEqual(changes["otherapp"]?.map(\.name), ["0001_books"])
        XCTAssertEqual(changes["testapp"]?.map(\.name), ["0002_books"])
    }

    func test_arrangeForGraph_pointsAtTheFirstMigrationOfAnAppThatGetsNone() throws {
        let autodetector = MigrationAutodetector(
            from: makeProjectState([]), to: makeProjectState([Fixture.authorName, Fixture.book]),
            questioner: ScriptedQuestioner(), infersDependencies: true
        )
        let changes = autodetector.arrangeForGraph(try autodetector.detectChanges(), MigrationGraph<Void>(),
                                                   migrationName: "", initialApps: ["otherapp"])
        XCTAssertEqual(changes.keys, ["otherapp"])
        XCTAssertEqual(changes["otherapp"]?.map(\.name), ["0001_initial"])
        assertMigrationDependencies(changes, "otherapp", 0, [("testapp", "__first__")])
    }

    func test_arrangeForGraph_startsAtOneAfterALeafWithoutANumber() throws {
        let graph = try graph(MigrationKey("testapp", "custom"))
        let changes = try autodetector([Fixture.authorEmpty], [Fixture.authorName]).changes(graph: graph)
        XCTAssertEqual(changes["testapp"]?.map(\.name), ["0001_author_name"])
        assertMigrationDependencies(changes, "testapp", 0, [("testapp", "custom")])
    }

    func test_optimizeMigrations_ordersTheDependenciesOfAMigrationByKey() throws {
        // Django keeps them in a set, whose order changes from run to run.
        let declarations: [DependencyDeclaration] = [
            .migration(app: "testapp", needs: MigrationKey("zoo", "0001_initial")),
            .migration(app: "testapp", needs: MigrationKey("guides", "0007_rating")),
            .migration(app: "testapp", needs: MigrationKey("guides", "0002_walkthrough")),
            .migration(app: "testapp", needs: MigrationKey("guides", "0007_rating"))
        ]
        let autodetector = MigrationAutodetector(
            from: makeProjectState([Fixture.customUser]), to: makeProjectState([Fixture.customUser, Fixture.authorWithCustomUser]),
            questioner: ScriptedQuestioner(), declarations: declarations, infersDependencies: true,
            swappables: ["AUTH_USER_MODEL": "thirdapp.CustomUser"]
        )
        let changes = try autodetector.detectChanges()
        XCTAssertEqual(changes["testapp"]?.map { dependencies($0) }, [[
            "(__setting__, AUTH_USER_MODEL)", "(guides, 0002_walkthrough)", "(guides, 0007_rating)", "(zoo, 0001_initial)"
        ]])
    }

    func test_arrangeForGraph_namesAMigrationWithoutASuggestionAfterTheClock() throws {
        let graph = try graph(MigrationKey("testapp", "0009_last"))
        var changes = Changes()
        changes["testapp"] = [Migration("auto_1").bound(to: "testapp"), Migration("auto_2").bound(to: "testapp")]
        changes["otherapp"] = []
        let now = Date(timeIntervalSince1970: 2_145_956_520)
        let arranged = autodetector([], []).arrangeForGraph(changes, graph, initialApps: [], now: now)
        let timestamp = Migration.nameTimestamp(now)
        XCTAssertEqual(arranged["testapp"]?.map(\.name), ["0010_auto_\(timestamp)", "0011_auto_\(timestamp)"])
        XCTAssertEqual(arranged["testapp"]?.map { dependencies($0) }, [["(testapp, 0009_last)"], []])
        XCTAssertEqual(arranged["otherapp"]?.count, 0)
    }

    func test_trimToApps_followsDependenciesAcrossApps() throws {
        var changes = Changes()
        changes["a"] = [Migration("0001_initial").bound(to: "a").after("b", "0001_initial").after(swappable: "USER_MODEL")]
        changes["b"] = [Migration("0001_initial").bound(to: "b").after("c", "0001_initial")]
        changes["c"] = [Migration("0001_initial").bound(to: "c")]
        changes["d"] = [Migration("0001_initial").bound(to: "d").after("a", "0001_initial")]
        let autodetector = autodetector([], [])
        XCTAssertEqual(autodetector.trimToApps(changes, ["a"]).keys, ["a", "b", "c"])
        XCTAssertEqual(autodetector.trimToApps(changes, ["c"]).keys, ["c"])
        XCTAssertEqual(autodetector.trimToApps(changes, ["d", "missing"]).keys, ["a", "b", "c", "d"])
    }
}

// MARK: - Foreign key constraints and index_together

/// A foreign key constraint is a relation wherever Django looks at a foreign key field (design 4.11),
/// and an `index_together` that an index replaces becomes a `RenameIndex`.
class MigrationAutodetectorRelationTests: AutodetectorTestCase {
    private func gallery(_ name: String = "Gallery", tool: String = "Tool", fields: [String] = ["tool"],
                         toFields: [String] = ["id"]) -> Model {
        autodetectorModel("ztron", name, ["id": .auto(), fields[0]: .integer(), "master": .foreignKey("self")]) {
            $0.foreignKey("gallery_tool", fields, references: tool, toFields, onDelete: .cascade)
        }
    }

    private func tool(_ name: String = "Tool", key: String = "id") -> Model {
        autodetectorModel("ztron", name, [key: .auto(), "name": .char(50)])
    }

    private let renaming = ScriptedQuestioner(renames: true, renamesModels: true)

    func test_foreignKeyConstraint_followsTheRenameOfTheModelItPointsAt() throws {
        let changes = try getChanges([gallery(), tool()], [gallery(tool: "ztron.Utensil"), tool("Utensil")], renaming)
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["RenameModel"])
        XCTAssertEqual(try operation(changes, "ztron", 0, 0), RenameModel(oldName: "Tool", newName: "Utensil"))
    }

    func test_foreignKeyConstraint_followsTheRenameOfItsOwnModelAndOfItsColumns() throws {
        // The model is renamed, its column is renamed, and the column it points at is renamed.
        let changes = try getChanges([gallery(), tool()],
                                     [gallery("Album", fields: ["utensil"], toFields: ["key"]), tool(key: "key")], renaming)
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["RenameModel", "RenameField", "RenameField"])
        XCTAssertEqual(try operation(changes, "ztron", 0, 0), RenameModel(oldName: "Gallery", newName: "Album"))
        XCTAssertEqual(try operation(changes, "ztron", 0, 1), RenameField(modelName: "album", oldName: "tool", newName: "utensil"))
        XCTAssertEqual(try operation(changes, "ztron", 0, 2), RenameField(modelName: "tool", oldName: "id", newName: "key"))
    }

    func test_foreignKeyConstraint_spelledAnotherWayIsNoChange() throws {
        let changes = try getChanges([gallery(), tool()], [gallery(tool: "ztron.tool"), tool()])
        XCTAssertEqual(changes.count, 0)
    }

    func test_foreignKeyConstraint_thatChangedIsDroppedAndRecreated() throws {
        let changes = try getChanges([gallery(), tool()], [gallery(toFields: ["name"]), tool()])
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["RemoveConstraint", "AddConstraint"])
        XCTAssertEqual(try operation(changes, "ztron", 0, 0), RemoveConstraint(modelName: "gallery", name: "gallery_tool"))
        XCTAssertEqual((try operation(changes, "ztron", 0, 1) as AddConstraint).constraint.foreignKey?.toFields, ["name"])
    }

    func test_foreignKeyConstraint_isRemovedBeforeTheModelItPointsAtIsDeleted() throws {
        let plain = autodetectorModel("ztron", "Gallery", ["id": .auto(), "tool": .integer(), "master": .foreignKey("self")])
        let changes = try getChanges([gallery(), tool()], [plain])
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["RemoveConstraint", "DeleteModel"])
        XCTAssertEqual((try operation(changes, "ztron", 0, 1) as DeleteModel).name, "Tool")
    }

    func test_foreignKeyConstraint_ofANewModelWaitsForTheModelItPointsAt() throws {
        let changes = try getChanges([], [gallery(), tool()])
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["CreateModel", "CreateModel"])
        XCTAssertEqual((try operation(changes, "ztron", 0, 0) as CreateModel).model.name, "Tool")
        let created: CreateModel = try operation(changes, "ztron", 0, 1)
        XCTAssertEqual(created.model.name, "Gallery")
        XCTAssertEqual(created.model.constraints.map(\.name), ["gallery_tool"])
        XCTAssertEqual(created.model.fields.names, ["id", "tool", "master"])
    }

    func test_foreignKeyField_repointedToARenamedModelIsAltered() throws {
        // Django compares the new field with the old one's target and misses this change.
        let before = [
            tool(), tool("Gadget"),
            autodetectorModel("ztron", "Gallery", ["id": .auto(), "tool": .foreignKey("Gadget")])
        ]
        let after = [
            tool("Utensil"), tool("Gadget"),
            autodetectorModel("ztron", "Gallery", ["id": .auto(), "tool": .foreignKey("Utensil")])
        ]
        let questioner = ScriptedQuestioner(renamesModels: true)
        let changes = try getChanges(before, after, questioner)
        XCTAssertEqual(questioner.questions, ["askRenameModel(ztron, Tool, Utensil)"])
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["RenameModel", "AlterField"])
        XCTAssertEqual((try operation(changes, "ztron", 0, 1) as AlterField).field.relation?.to, "Utensil")
    }

    // MARK: - index_together

    private func book(_ change: (inout Model) -> Void) -> Model {
        autodetectorModel("otherapp", "Book", ["id": .auto(), "author": .integer(), "title": .char(200)]).with(change)
    }

    func test_indexTogether_replacedByAnIndexBecomesARenameIndex() throws {
        let before = book { $0.indexTogether = [["author", "title"], ["title"]] }
        let after = book { $0.indexes = [Index("book_author_title_idx", on: "author", "title")] }
        let changes = try getChanges([before], [after])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["RenameIndex"])
        XCTAssertEqual(try operation(changes, "otherapp", 0, 0),
                       RenameIndex(modelName: "book", newName: "book_author_title_idx", oldFields: ["author", "title"]))
    }

    func test_indexTogether_isNotRenamedToAnIndexThatIsMoreThanItsFields() throws {
        let before = book { $0.indexTogether = [["author", "title"]] }
        // Two candidates, an index with a condition and an index over an expression: none is the old one.
        let candidates = [
            Index("first_idx", on: "author", "title"), Index("second_idx", on: "author", "title"),
            Index("partial_idx", on: "title").where(sql("\"author\" > 0")), Index("lower_idx", expressions: sql("lower(\"title\")"))
        ]
        let changes = try getChanges([before], [book { $0.indexes = candidates }])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["AddIndex", "AddIndex", "AddIndex", "AddIndex"])
    }

    func test_indexTogether_thatStaysIsNoChange() throws {
        let model = book { $0.indexTogether = [["author", "title"]] }
        XCTAssertEqual(try getChanges([model], [model.with { $0.indexes = [] }]).count, 0)
    }
}
