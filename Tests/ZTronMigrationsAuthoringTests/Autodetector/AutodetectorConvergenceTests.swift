import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// The property that makes an autodetector worth having: the migrations it generates, applied to the
/// old state, leave nothing to detect. Django has no such test; its expectations are spelled out
/// operation by operation.
class AutodetectorConvergenceTests: AutodetectorTestCase {
    /// Applies generated migrations to a state, each after the migrations of the run it depends on.
    private func apply(_ changes: Changes, to state: ProjectState, file: StaticString, line: UInt) throws -> ProjectState {
        var pending = changes.pairs.flatMap { $0.value }
        var applied = Set<MigrationKey>()
        var state = state
        while !pending.isEmpty {
            let generated = Set(pending.map(\.key))
            guard let next = pending.firstIndex(where: { migration in
                migration.dependencies.allSatisfy { dependency in
                    if case .migration(let key) = dependency {
                        return applied.contains(key) || !generated.contains(key)
                    }
                    return true
                }
            }) else {
                XCTFail("The generated migrations depend on each other in a cycle\n\(repr(changes))", file: file, line: line)
                return state
            }
            let migration = pending.remove(at: next)
            state = try migration.mutateState(state)
            applied.insert(migration.key)
        }
        return state
    }

    /// Asserts that the migrations detected between two states turn the first into the second, with
    /// and without Django's derivation of dependencies.
    private func assertConverges(_ before: ProjectState, _ after: ProjectState, renames: Bool = false,
                                 swappables: [String: String] = [:], file: StaticString = #filePath,
                                 line: UInt = #line) throws {
        for infersDependencies in [true, false] {
            let questioner = ScriptedQuestioner(renames: renames, renamesModels: renames, addition: 0, alteration: .value(0))
            let changes = try MigrationAutodetector(from: before, to: after, questioner: questioner,
                                                    infersDependencies: infersDependencies, swappables: swappables)
                .detectChanges()
            let migrated = try apply(changes, to: before, file: file, line: line)
            let left = try MigrationAutodetector(from: migrated, to: after, questioner: ScriptedQuestioner(),
                                                 infersDependencies: infersDependencies, swappables: swappables)
                .detectChanges()
            XCTAssertEqual(left.count, 0, "Applying\n\(repr(changes))leaves\n\(repr(left))", file: file, line: line)
            XCTAssertTrue(migrated == after, "The migrated state differs from the new state after\n\(repr(changes))",
                          file: file, line: line)
        }
    }

    private func assertConverges(_ before: [Model], _ after: [Model], renames: Bool = false,
                                 swappables: [String: String] = [:], file: StaticString = #filePath,
                                 line: UInt = #line) throws {
        try assertConverges(makeProjectState(before), makeProjectState(after), renames: renames, swappables: swappables,
                            file: file, line: line)
    }

    func test_newAndDeletedModels_converge() throws {
        let everything = [Fixture.authorWithBook, Fixture.book, Fixture.publisherWithBook, Fixture.attribution,
                          Fixture.edition, Fixture.knight, Fixture.rabbit, Fixture.aardvarkTestapp]
        try assertConverges([], everything)
        try assertConverges(everything, [])
        try assertConverges([Fixture.authorWithPublisher, Fixture.publisherWithAuthor], [Fixture.authorName])
        try assertConverges([Fixture.authorName], [Fixture.aardvarkBasedOnAuthor, Fixture.authorName, Fixture.authorUnmanaged])
        try assertConverges([Fixture.authorEmpty, Fixture.authorUnmanaged], [Fixture.authorEmpty, Fixture.authorUnmanagedManaged])
        try assertConverges([Fixture.authorEmpty, Fixture.authorUnmanagedManaged], [Fixture.authorEmpty, Fixture.authorUnmanaged])
    }

    func test_fields_converge() throws {
        try assertConverges([Fixture.authorEmpty], [Fixture.authorWithBiographyNonBlank])
        try assertConverges([Fixture.authorNameNull], [Fixture.authorNameLonger])
        try assertConverges([Fixture.authorName, Fixture.publisherWithAuthor],
                            [Fixture.aardvarkTestapp, Fixture.publisherWithAardvarkAuthor])
        try assertConverges([Fixture.authorWithPublisherString], [Fixture.authorWithPublisher, Fixture.publisher])
        try assertConverges([Fixture.authorEmpty, Fixture.bookWithNoAuthorFk], [Fixture.authorEmpty, Fixture.book])
        let generated = Field.generated(sql("lower(\"name\") || lower(\"surname\")"), as: .char(30), stored: true)
        let plain = autodetectorModel("testapp", "Author", ["id": .auto(), "name": .char(20)])
        let full = autodetectorModel("testapp", "Author", [
            "id": .auto(), "name": .char(20), "surname": .char(20), "lower_full_name": generated
        ])
        // Without Django's derivation the generated column is added ahead of the column it uses; the
        // state takes it all the same, a database would not (design 4.9).
        try assertConverges([plain], [full])
        try assertConverges([full], [plain])
        let composite = autodetectorModel("app", "foo", ["id": .integer()]) { $0.primaryKey("foo_id", "bar_id") }
        try assertConverges([autodetectorModel("app", "foo", ["id": .auto()])], [composite])
        try assertConverges([composite], [autodetectorModel("app", "foo", ["id": .auto()])])
    }

    func test_renames_converge() throws {
        try assertConverges([Fixture.authorName], [Fixture.authorNameRenamed], renames: true)
        try assertConverges([Fixture.authorWithBook, Fixture.book],
                            [Fixture.authorRenamedWithBook, Fixture.bookWithFieldAndAuthorRenamed], renames: true)
        try assertConverges([Fixture.authorWithDbTableOptions], [Fixture.authorRenamedWithNewDbTableOptions], renames: true)
        try assertConverges([Fixture.authorEmpty, Fixture.bookUniqueTogether3],
                            [Fixture.authorEmpty, Fixture.bookUniqueTogether4], renames: true)
        // The same changes as a removal and an addition, when the renames are declined.
        try assertConverges([Fixture.authorWithBook, Fixture.book],
                            [Fixture.authorRenamedWithBook, Fixture.bookWithFieldAndAuthorRenamed])
        // Renames that keep the column, with a constraint and with a foreign key that name the field.
        let before = [
            autodetectorModel("app", "Foo", ["id": .auto(), "field": .integer().unique(), "other": .integer()]) {
                $0.unique("unique_fields", "field", "other")
            },
            autodetectorModel("app", "Bar", ["id": .auto(), "foo": .foreignKey("app.Foo", "field"), "number": .integer()]) {
                $0.foreignKey("bar_number", ["number"], references: "app.Foo", ["other"])
            }
        ]
        let after = [
            autodetectorModel("app", "Foo", [
                "id": .auto(), "renamed": .integer().unique().column("field"), "another": .integer()
            ]) { $0.unique("unique_fields", "renamed", "another") },
            autodetectorModel("app", "Baz", [
                "id": .auto(), "foo": .foreignKey("app.Foo", "renamed"), "count": .integer()
            ]) { $0.foreignKey("bar_number", ["count"], references: "app.Foo", ["another"]) }
        ]
        try assertConverges(before, after, renames: true)
    }

    /// The state renames a column inside the indexes, constraints and SQL of its model when the field
    /// is renamed. The autodetector still compares what the old state had with what the new one has,
    /// as Django does: whatever names the old column is removed before the rename and added after it.
    func test_renamedColumn_isRemovedFromWhatNamesItAndAddedBack() throws {
        func book(_ title: String) -> Model {
            let quoted = "\"\(title)\""
            return autodetectorModel("library", "Book", [
                "id": .auto(), title: .char(200), "shout": .generated(sql("upper(\(quoted))"), as: .char(200))
            ]) {
                $0.index(Index("book_title", on: title))
                    .index(Index("book_title_lower", expressions: sql("lower(\(quoted))")))
                    .index(Index("book_id", on: "id").where(sql("\(quoted) <> ''")))
                    .unique("book_unique_title", title)
                    .check("book_title_filled", sql("\(quoted) <> ''"))
            }
        }
        let before = [book("title")]
        let after = [book("name")]
        let changes = try getChanges(before, after, ScriptedQuestioner(renames: true))
        assertNumberMigrations(changes, "library", 1)
        assertOperationTypes(changes, "library", 0, [
            "RemoveConstraint", "RemoveConstraint", "RemoveIndex", "RemoveIndex", "RemoveIndex", "RenameField", "AlterField",
            "AddIndex", "AddIndex", "AddIndex", "AddConstraint", "AddConstraint"
        ])
        XCTAssertEqual(try operation(changes, "library", 0, 5), RenameField(modelName: "book", oldName: "title", newName: "name"))
        XCTAssertEqual((try operation(changes, "library", 0, 6) as AlterField).name, "shout")
        try assertConverges(before, after, renames: true)
        // Declined, the rename is a column that goes and a column that comes.
        try assertConverges(before, after)
    }

    func test_options_converge() throws {
        try assertConverges([Fixture.authorEmpty], [Fixture.authorWithOptions])
        try assertConverges([Fixture.authorWithOptions], [Fixture.authorWithDbTableComment])
        try assertConverges([Fixture.authorWithDbTableOptions], [Fixture.authorWithNewDbTableOptions])
        try assertConverges([Fixture.authorEmpty, Fixture.bookUniqueTogether], [Fixture.authorEmpty, Fixture.bookUniqueTogether2])
        try assertConverges([Fixture.authorEmpty, Fixture.bookUniqueTogether3], [Fixture.authorEmpty, Fixture.bookUniqueTogether])
        try assertConverges([Fixture.book, Fixture.authorWithBook], [Fixture.book, Fixture.authorWithBookOrderWrt])
        try assertConverges([Fixture.book, Fixture.authorWithBookOrderWrt], [Fixture.authorName])
        try assertConverges([Fixture.authorEmpty, Fixture.bookIndexes], [Fixture.authorEmpty, Fixture.bookUnorderedIndexes])
        let indexTogether = Fixture.book.with { $0.indexTogether = [["author", "title"]] }
        try assertConverges([Fixture.authorEmpty, indexTogether], [Fixture.authorEmpty, Fixture.bookIndexes])
        let checked = Fixture.authorName.check("name_contains_bob", sql("\"name\" LIKE '%Bob%'"))
        try assertConverges([Fixture.authorName], [checked])
        try assertConverges([checked], [Fixture.authorName.check("name_contains_bob", sql("\"name\" LIKE '%bob%'"))])
    }

    func test_swappableModels_converge() throws {
        let tenant = autodetectorModel("a", "Tenant", ["id": .auto(), "primary_address": .foreignKey("b.Address")]) {
            $0.swappable("AUTH_USER_MODEL")
        }
        let address = autodetectorModel("b", "Address", ["id": .auto(), "tenant": .foreignKey("a.Tenant")])
        try assertConverges([], [address, tenant], swappables: ["AUTH_USER_MODEL": "a.Tenant"])
        try assertConverges([Fixture.customUser, Fixture.authorWithUser], [Fixture.customUser, Fixture.authorWithCustomUser],
                            swappables: ["AUTH_USER_MODEL": "thirdapp.CustomUser"])
    }

    func test_triggersAndViews_converge() throws {
        var before = makeProjectState([Fixture.authorName, Fixture.publisher])
        before.triggers = [TriggerState(app: "testapp", name: "audit", model: "Author", sql: "CREATE TRIGGER audit ...")]
        before.views = [ViewState(app: "testapp", name: "names", sql: "CREATE VIEW names ...")]
        var after = makeProjectState([Fixture.authorNameLonger, Fixture.publisherWithAuthor, Fixture.otherPony])
        after.triggers = [
            TriggerState(app: "testapp", name: "audit", model: "Publisher", sql: "CREATE TRIGGER audit ..."),
            TriggerState(app: "otherapp", name: "stamp", model: "Pony", sql: "CREATE TRIGGER stamp ...", dependsOn: ["testapp.Author"])
        ]
        after.views = [ViewState(app: "otherapp", name: "ponies", sql: "CREATE VIEW ponies ...", dependsOn: ["Pony"])]
        try assertConverges(before, after)
        try assertConverges(after, before)
    }

    func test_aRecreatedView_convergesWithItsTriggersAndWhatNamesIt() throws {
        var before = makeProjectState([Fixture.authorName])
        before.views = [ViewState(app: "testapp", name: "names", sql: "CREATE VIEW \"names\" AS SELECT 1"),
                        ViewState(app: "testapp", name: "summary", sql: "CREATE VIEW \"summary\" AS SELECT * FROM \"names\"")]
        before.triggers = [TriggerState(app: "testapp", name: "names_insert", model: "names", sql: "CREATE TRIGGER ...")]
        var after = makeProjectState([Fixture.authorNameLonger])
        after.views = [ViewState(app: "testapp", name: "names", sql: "CREATE VIEW \"names\" AS SELECT 2"), before.views[1]]
        after.triggers = before.triggers
        try assertConverges(before, after)
        try assertConverges(after, before)
    }
}
