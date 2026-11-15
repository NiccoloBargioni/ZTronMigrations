import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// The table of `DeclaredDependencies`, row by row, and what the autodetector makes of declarations.
class DeclaredDependenciesTests: AutodetectorTestCase {
    private let gallery = ModelKey("ztron", "Gallery")
    private let tool = ModelKey("ztron", "Tool")
    private let state = ProjectState()

    private func dependency(_ model: ModelKey, _ kind: OperationDependency.Kind, _ field: String? = nil) -> OperationDependency {
        OperationDependency(model.app, model.name, field, kind)
    }

    /// What a gallery that needs a tool, as a whole or through its field `tool`, means for an operation.
    private func translate(_ operation: any MigrationOperation, field: String? = nil,
                           app: String = "ztron") -> [OperationDependency] {
        let declaration: DependencyDeclaration = field.map { .field(gallery, field: $0, needs: tool) }
            ?? .model(gallery, needs: tool)
        return DeclaredDependencies([declaration]).dependencies(of: operation, appLabel: app, from: state, to: state)
    }

    private func galleryModel(_ fields: String...) -> Model {
        fields.reduce(Model("Gallery")) { $0.field($1, .integer()) }
    }

    func test_dependencies_ofACreateModelAreTheModelsItsModelNeeds() {
        XCTAssertEqual(translate(CreateModel(model: galleryModel("tool"))), [dependency(tool, .create)])
        XCTAssertEqual(translate(CreateModel(model: Model("Tool"))), [])
        XCTAssertEqual(translate(CreateModel(model: galleryModel("tool")), app: "guides"), [])
    }

    func test_dependencies_ofACreateModelFollowAFieldItCarries() {
        XCTAssertEqual(translate(CreateModel(model: galleryModel("tool")), field: "tool"), [dependency(tool, .create)])
        XCTAssertEqual(translate(CreateModel(model: galleryModel("name")), field: "tool"), [])
    }

    func test_dependencies_ofAFieldOperationFollowTheFieldAndItsModel() {
        let created = [dependency(tool, .create), dependency(gallery, .create)]
        let field = Field.integer()
        XCTAssertEqual(translate(AddField(modelName: "gallery", name: "tool", field: field), field: "tool"), created)
        XCTAssertEqual(translate(AlterField(modelName: "Gallery", name: "tool", field: field), field: "tool"), created)
        // Another field of the model only waits for the model.
        XCTAssertEqual(translate(AddField(modelName: "gallery", name: "name", field: field), field: "tool"),
                       [dependency(gallery, .create)])
        XCTAssertEqual(translate(AddField(modelName: "gallery", name: "tool", field: field)), [dependency(gallery, .create)])
        XCTAssertEqual(translate(AddField(modelName: "tool", name: "tool", field: field), field: "tool"), [])
    }

    func test_dependencies_ofADeleteModelAreTheRemovalOfWhatNeededIt() {
        XCTAssertEqual(translate(DeleteModel(name: "Tool")), [dependency(gallery, .remove)])
        XCTAssertEqual(translate(DeleteModel(name: "Tool"), field: "tool"),
                       [dependency(gallery, .remove, "tool"), dependency(gallery, .alter, "tool")])
        XCTAssertEqual(translate(DeleteModel(name: "Gallery")), [])
    }

    func test_dependencies_ofARenameModelAreTheOtherEndOfTheDeclaration() {
        XCTAssertEqual(translate(RenameModel(oldName: "Album", newName: "Gallery")), [dependency(tool, .create)])
        XCTAssertEqual(translate(RenameModel(oldName: "Utensil", newName: "Tool"), field: "tool"),
                       [dependency(gallery, .create)])
        XCTAssertEqual(translate(RenameModel(oldName: "Gallery", newName: "Album")), [])
    }

    func test_dependencies_ofAnIndexFollowTheFieldsItNames() {
        let named = [dependency(tool, .create), dependency(gallery, .create, "tool"), dependency(gallery, .create)]
        let own = [dependency(gallery, .create)]
        func added(_ index: Index, field: String? = "tool") -> [OperationDependency] {
            translate(AddIndex(modelName: "gallery", index: index), field: field)
        }
        XCTAssertEqual(added(Index("idx", on: "tool", "-position")), named)
        XCTAssertEqual(added(Index("idx", on: "-tool")), named)
        XCTAssertEqual(added(Index("idx", on: "position")), own)
        // SQL may name any field.
        XCTAssertEqual(added(Index("idx", expressions: sql("lower(\"name\")"))), named)
        XCTAssertEqual(added(Index("idx", on: "position").where(sql("\"position\" > 0"))), named)
        // A declaration about the model as a whole holds for whatever the index names.
        XCTAssertEqual(added(Index("idx", on: "position"), field: nil), [dependency(tool, .create), dependency(gallery, .create)])
        XCTAssertEqual(translate(AddIndex(modelName: "tool", index: Index("idx", on: "tool")), field: "tool"), [])
    }

    func test_dependencies_ofAConstraintFollowTheFieldsItNames() {
        let named = [dependency(tool, .create), dependency(gallery, .create, "tool"), dependency(gallery, .create)]
        let own = [dependency(gallery, .create)]
        func added(_ constraint: Constraint) -> [OperationDependency] {
            translate(AddConstraint(modelName: "gallery", constraint: constraint), field: "tool")
        }
        XCTAssertEqual(added(.unique("unq", "tool", "position")), named)
        XCTAssertEqual(added(.unique("unq", "position")), own)
        XCTAssertEqual(added(.unique("unq", ["position"], where: sql("\"position\" > 0"))), named)
        XCTAssertEqual(added(.unique("unq", expressions: [sql("lower(\"name\")")])), named)
        XCTAssertEqual(added(.check("chk", sql("\"position\" > 0"))), named)
        XCTAssertEqual(added(.foreignKey("fk", ["tool"], references: "ztron.Tool", ["id"])), named)
        XCTAssertEqual(added(.foreignKey("fk", ["position"], references: "ztron.Tool", ["id"])), own)
        let altered = AlterConstraint(modelName: "gallery", name: "unq", constraint: .unique("unq", "tool"))
        XCTAssertEqual(translate(altered, field: "tool"), named)
    }

    func test_dependencies_ofUniqueTogetherFollowTheFieldsOfItsGroups() {
        let named = [dependency(tool, .create), dependency(gallery, .create, "tool"), dependency(gallery, .create)]
        XCTAssertEqual(translate(AlterUniqueTogether(name: "gallery", uniqueTogether: [["name"], ["tool", "position"]]),
                                 field: "tool"), named)
        XCTAssertEqual(translate(AlterUniqueTogether(name: "gallery", uniqueTogether: [["name"]]), field: "tool"),
                       [dependency(gallery, .create)])
    }

    func test_dependencies_ofAnOrderWaitForItsFieldAndItsModel() {
        XCTAssertEqual(translate(AlterOrderWithRespectTo(name: "gallery", orderWithRespectTo: "tool")),
                       [dependency(gallery, .create, "tool"), dependency(gallery, .create)])
        XCTAssertEqual(translate(AlterOrderWithRespectTo(name: "gallery", orderWithRespectTo: nil), field: "tool"),
                       [dependency(gallery, .create)])
        XCTAssertEqual(translate(AlterOrderWithRespectTo(name: "tool", orderWithRespectTo: "tool")), [])
    }

    func test_dependencies_keepWhatFollowsACreateModelBehindItsForeignKeys() {
        // The fields the generators add after a CreateModel are read from the new state.
        let model = autodetectorModel("ztron", "Gallery", [
            "id": .auto(), "tool": .foreignKey("Tool"), "master": .foreignKey("self"), "name": .char(50)
        ])
        let provider = DeclaredDependencies([.model(gallery, needs: tool)])
        let new = makeProjectState([model])
        let behind = [dependency(tool, .create), dependency(gallery, .create, "master"),
                      dependency(gallery, .create, "tool"), dependency(gallery, .create)]
        XCTAssertEqual(provider.dependencies(of: AddIndex(modelName: "gallery", index: Index("idx", on: "name")),
                                             appLabel: "ztron", from: state, to: new), behind)
        XCTAssertEqual(provider.dependencies(of: AlterUniqueTogether(name: "gallery", uniqueTogether: [["name"]]),
                                             appLabel: "ztron", from: state, to: new), behind)
        // Without a declaration about the gallery nothing is added.
        XCTAssertEqual(DeclaredDependencies().dependencies(of: AddIndex(modelName: "gallery", index: Index("idx", on: "name")),
                                                           appLabel: "ztron", from: state, to: new), [])
    }

    func test_dependencies_ofATriggerAndAViewAreTheModelsTheyDeclare() {
        let provider = DeclaredDependencies()
        let trigger = CreateTrigger(name: "gallery_audit", model: "Gallery", sql: "CREATE TRIGGER ...",
                                    dependsOn: ["Tool", "guides.Walkthrough"])
        XCTAssertEqual(provider.dependencies(of: trigger, appLabel: "ztron", from: state, to: state), [
            dependency(gallery, .create), dependency(tool, .create),
            dependency(ModelKey("guides", "Walkthrough"), .create)
        ])
        let view = CreateView(name: "gallery_tools", sql: "CREATE VIEW ...", dependsOn: ["ztron.Gallery"])
        XCTAssertEqual(provider.dependencies(of: view, appLabel: "guides", from: state, to: state),
                       [dependency(gallery, .create)])
        XCTAssertEqual(provider.dependencies(of: CreateView(name: "empty", sql: "CREATE VIEW ..."), appLabel: "ztron",
                                             from: state, to: state), [])
    }

    func test_dependencies_areNoneForWhatTheTableDoesNotList() {
        XCTAssertEqual(translate(RemoveField(modelName: "gallery", name: "tool"), field: "tool"), [])
        XCTAssertEqual(translate(DeleteTrigger(name: "gallery_audit")), [])
        let declared = DeclaredDependencies([.migration(app: "ztron", needs: MigrationKey("guides", "0001_initial"))])
        XCTAssertEqual(declared.dependencies(of: CreateModel(model: Model("Gallery")), appLabel: "ztron", from: state,
                                             to: state), [])
    }

    // MARK: - In the autodetector

    private func changes(_ before: [Model], _ after: [Model],
                         _ declarations: [DependencyDeclaration]) throws -> Changes {
        try MigrationAutodetector(from: makeProjectState(before), to: makeProjectState(after),
                                  questioner: ScriptedQuestioner(), declarations: declarations).detectChanges()
    }

    func test_declaration_ordersTwoNewModelsOfOneApp() throws {
        let models = [Fixture.aardvarkPkFkAuthor, Fixture.authorName]
        let aardvark = ModelKey("testapp", "Aardvark")
        let author = ModelKey("testapp", "Author")
        var changes = try changes([], models, [])
        XCTAssertEqual(changes["testapp"]?.first?.operationList.list.map { ($0 as? CreateModel)?.model.name },
                       ["Aardvark", "Author"])
        changes = try self.changes([], models, [.model(aardvark, needs: author)])
        assertNumberMigrations(changes, "testapp", 1)
        XCTAssertEqual(changes["testapp"]?.first?.operationList.list.map { ($0 as? CreateModel)?.model.name },
                       ["Author", "Aardvark"])
        assertMigrationDependencies(changes, "testapp", 0, [])
    }

    func test_declaration_acrossAppsBecomesAMigrationDependency() throws {
        let declarations: [DependencyDeclaration] = [
            .field(ModelKey("otherapp", "Book"), field: "author", needs: ModelKey("testapp", "Author"))
        ]
        let changes = try changes([], [Fixture.authorName, Fixture.book], declarations)
        assertNumberMigrations(changes, "testapp", 1)
        assertMigrationDependencies(changes, "testapp", 0, [])
        assertNumberMigrations(changes, "otherapp", 1)
        assertOperationTypes(changes, "otherapp", 0, ["CreateModel"])
        assertMigrationDependencies(changes, "otherapp", 0, [("testapp", "auto_1")])
    }

    func test_declaration_keepsAModelsOperationsBehindItsCreateModel() throws {
        // The gallery waits for the tool, so everything about the gallery has to wait for the gallery.
        let tool = autodetectorModel("ztron", "Tool", ["id": .auto()])
        let gallery = autodetectorModel("ztron", "Gallery", [
            "id": .auto(), "name": .char(50), "tool": .foreignKey("Tool").onDelete(.cascade)
        ]) { $0.index(Index("gallery_name", on: "name")).orderWithRespectTo("tool").uniqueTogether("name", "tool") }
        let changes = try changes([], [gallery, tool], [.model(self.gallery, needs: self.tool)])
        assertNumberMigrations(changes, "ztron", 1)
        assertOperationTypes(changes, "ztron", 0, ["CreateModel", "CreateModel"])
        let created: CreateModel = try operation(changes, "ztron", 0, 1)
        XCTAssertEqual(created.model.name, "Gallery")
        XCTAssertEqual(created.model.fields.names, ["id", "name", "tool"])
        XCTAssertEqual(created.model.indexes.map(\.name), ["gallery_name"])
        XCTAssertEqual(created.model.orderWithRespectTo, "tool")
        XCTAssertEqual(created.model.uniqueTogether, [["name", "tool"]])
    }

    func test_migrationDeclaration_isAddedToEveryMigrationOfItsApp() throws {
        let needed = MigrationKey("guides", "0007_walkthrough_rating")
        let declarations: [DependencyDeclaration] = [
            .migration(app: "otherapp", needs: needed), .migration(app: "thirdapp", needs: needed)
        ]
        // Circular foreign keys with Django's derivation on give the other app two migrations.
        let autodetector = MigrationAutodetector(
            from: makeProjectState([]), to: makeProjectState([Fixture.authorWithBook, Fixture.book]),
            questioner: ScriptedQuestioner(), declarations: declarations, infersDependencies: true
        )
        let changes = try autodetector.detectChanges()
        assertNumberMigrations(changes, "otherapp", 2)
        assertMigrationDependencies(changes, "otherapp", 0, [("guides", "0007_walkthrough_rating")])
        assertMigrationDependencies(changes, "otherapp", 1, [("guides", "0007_walkthrough_rating"), ("otherapp", "auto_1"),
                                                             ("testapp", "auto_1")])
        assertMigrationDependencies(changes, "testapp", 0, [("otherapp", "auto_1")])
        XCTAssertFalse(changes.contains("thirdapp"))
    }
}
