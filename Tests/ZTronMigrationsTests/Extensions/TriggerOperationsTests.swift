import XCTest
import SQLite
@testable import ZTronMigrations

/// The parts of the trigger and view operations that need no database: state, descriptions,
/// references, reductions and validation. The database side is in SchemaObjectDatabaseTests.swift.
class TriggerOperationsTests: XCTestCase {
    private let app = "ztron"
    private let sql = "CREATE TRIGGER \"forbid_label_on_video\" BEFORE INSERT ON \"LABEL\" FOR EACH ROW BEGIN " +
        "SELECT RAISE(ABORT, 'cannot attach a label to a video'); END"

    private var create: CreateTrigger {
        CreateTrigger(name: "forbid_label_on_video", model: "Label", sql: sql, dependsOn: ["VisualMedia", "guides.Step"])
    }

    func test_createTrigger_describesItself() {
        XCTAssertEqual("Create trigger forbid_label_on_video on model Label", create.describe())
        XCTAssertEqual("+ Create trigger forbid_label_on_video on model Label", create.formattedDescription())
        XCTAssertEqual("label_forbid_label_on_video", create.migrationNameFragment)
        XCTAssertEqual(.addition, create.category)
        XCTAssertTrue(create.reversible)
        XCTAssertTrue(create.reducesToSQL)
        XCTAssertEqual("Create trigger T on model Label",
                       CreateTrigger(name: "T", model: "ztron.Label", sql: "CREATE TRIGGER T").describe())
        XCTAssertEqual("label_t", CreateTrigger(name: "T", model: "ztron.Label", sql: "x").migrationNameFragment)
    }

    func test_deleteTrigger_describesItself() {
        let delete = DeleteTrigger(name: "Forbid_Label")
        XCTAssertEqual("Delete trigger Forbid_Label", delete.describe())
        XCTAssertEqual("- Delete trigger Forbid_Label", delete.formattedDescription())
        XCTAssertEqual("delete_forbid_label", delete.migrationNameFragment)
        XCTAssertEqual(.removal, delete.category)
        XCTAssertTrue(delete.reversible)
        XCTAssertTrue(delete.referencesModel("anything", app))
    }

    func test_stateForwards_recordsAndForgetsTheTrigger() throws {
        var state = ProjectState()
        try create.stateForwards(app, &state)
        XCTAssertEqual([TriggerState(app: app, name: "forbid_label_on_video", model: "Label", sql: sql,
                                     dependsOn: ["VisualMedia", "guides.Step"])], state.triggers)
        assertThrows("App 'ztron' already has a trigger named 'forbid_label_on_video'.",
                     try create.stateForwards(app, &state))
        try DeleteTrigger(name: "forbid_label_on_video").stateForwards(app, &state)
        XCTAssertTrue(state.triggers.isEmpty)
        assertThrows("App 'ztron' has no trigger named 'forbid_label_on_video'.",
                     try DeleteTrigger(name: "forbid_label_on_video").stateForwards(app, &state))
    }

    func test_stateForwards_keepsTriggersOfOtherAppsApart() throws {
        var state = ProjectState()
        try create.stateForwards(app, &state)
        try create.stateForwards("guides", &state)
        try DeleteTrigger(name: "forbid_label_on_video").stateForwards("guides", &state)
        XCTAssertEqual([app], state.triggers.map(\.app))
    }

    func test_referencesModel_knowsItsModelAndItsDeclaredDependencies() {
        XCTAssertTrue(create.referencesModel("Label", app))
        XCTAssertTrue(create.referencesModel("label", app))
        XCTAssertTrue(create.referencesModel("VisualMedia", app))
        XCTAssertTrue(create.referencesModel("Step", "guides"))
        XCTAssertFalse(create.referencesModel("Step", app))
        XCTAssertFalse(create.referencesModel("Gallery", app))
        // An operation does not know its app: a bare reference belongs to the app that is asked about.
        XCTAssertTrue(create.referencesModel("Label", "guides"))
        XCTAssertFalse(create.referencesModel("Step", "other"))
        XCTAssertTrue(create.referencesField("Label", "image", app))
        XCTAssertFalse(create.referencesField("Gallery", "name", app))
    }

    func test_reduce_cancelsATriggerAndItsDeletion() {
        guard case .replace(let result) = create.reduce(DeleteTrigger(name: "forbid_label_on_video"), app) else {
            return XCTFail("expected a reduction")
        }
        XCTAssertTrue(result.isEmpty)
    }

    func test_reduce_isBlockedByTheDeletionOfAnotherTrigger() {
        // A DeleteTrigger does not say which model its trigger is on, so it may touch any of them.
        guard case .blocked = create.reduce(DeleteTrigger(name: "another"), app) else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_isBlockedByWhatTouchesItsModels() {
        let unrelated = Probe(label: "unrelated", referenced: ["gallery"])
        let related = Probe(label: "related", referenced: ["visualmedia"])
        let foreign = Probe(label: "foreign", referenced: ["step"])
        guard case .optimizeThrough = create.reduce(unrelated, app) else { return XCTFail("expected optimizeThrough") }
        guard case .blocked = create.reduce(related, app) else { return XCTFail("expected blocked") }
        guard case .optimizeThrough = create.reduce(foreign, app) else {
            return XCTFail("a model of another app cannot be altered by this app's operations")
        }
        guard case .blocked = create.reduce(Probe(label: "anything"), app) else { return XCTFail("expected blocked") }
        guard case .blocked = create.reduce(CreateTrigger(name: "other", model: "Label", sql: "x"), app) else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_givesWayToAnElidableNeighbour() {
        guard case .replace(let kept) = create.reduce(Probe(label: "gone", isElidable: true), app) else {
            return XCTFail("expected replace")
        }
        XCTAssertTrue(sameOperations([create], kept))
        guard case .blocked = DeleteTrigger(name: "t").reduce(create, app) else { return XCTFail("expected blocked") }
    }

    func test_optimizer_dropsATriggerThatIsDeletedAgain() {
        let unrelated = Probe(label: "unrelated", referenced: ["gallery"])
        let optimized = MigrationOptimizer.optimize(
            [create, unrelated, DeleteTrigger(name: "forbid_label_on_video")], app
        )
        XCTAssertTrue(sameOperations([unrelated], optimized))
        let related = Probe(label: "related", referenced: ["label"])
        let kept = MigrationOptimizer.optimize([create, related, DeleteTrigger(name: "forbid_label_on_video")], app)
        XCTAssertEqual(3, kept.count)
    }

    func test_validate_refusesIncompleteTriggers() {
        XCTAssertNoThrow(try create.validate())
        XCTAssertNoThrow(try DeleteTrigger(name: "t").validate())
        assertThrows("A trigger needs a name.", try CreateTrigger(name: "", model: "Label", sql: sql).validate())
        assertThrows("A trigger needs a name.", try DeleteTrigger(name: "").validate())
        assertThrows("The trigger name 'what?' contains '?', which cannot be written into a schema statement.",
                     try DeleteTrigger(name: "what?").validate())
        assertThrows("The trigger 't' needs the statement that creates it.",
                     try CreateTrigger(name: "t", model: "Label", sql: " \n").validate())
        assertThrows("The statement of trigger 't' does not create it: it does not mention that name.",
                     try CreateTrigger(name: "t", model: "Label", sql: sql).validate())
        assertThrows("The trigger 'forbid_label_on_video' needs the model it is on.",
                     try CreateTrigger(name: "forbid_label_on_video", model: "", sql: sql).validate())
        assertThrows("The trigger 'forbid_label_on_video' must be created by exactly one statement.",
                     try CreateTrigger(name: "forbid_label_on_video", model: "Label", sql: sql + "; SELECT 1").validate())
        XCTAssertNoThrow(try CreateTrigger(name: "forbid_label_on_video", model: "Label", sql: sql + ";").validate())
    }
}

class ViewOperationsTests: XCTestCase {
    private let app = "ztron"
    private let sql = "CREATE VIEW \"gallery_summary\" AS SELECT \"name\" FROM \"GALLERY\""

    private var create: CreateView {
        CreateView(name: "gallery_summary", sql: sql, dependsOn: ["Gallery"])
    }

    func test_createView_describesItself() {
        XCTAssertEqual("Create view gallery_summary", create.describe())
        XCTAssertEqual("+ Create view gallery_summary", create.formattedDescription())
        XCTAssertEqual("gallery_summary", create.migrationNameFragment)
        XCTAssertEqual("summary", CreateView(name: "Summary", sql: "x").migrationNameFragment)
        XCTAssertEqual(.addition, create.category)
        XCTAssertTrue(create.reversible)
    }

    func test_deleteView_describesItself() {
        let delete = DeleteView(name: "Gallery_Summary")
        XCTAssertEqual("Delete view Gallery_Summary", delete.describe())
        XCTAssertEqual("- Delete view Gallery_Summary", delete.formattedDescription())
        XCTAssertEqual("delete_gallery_summary", delete.migrationNameFragment)
        XCTAssertEqual(.removal, delete.category)
        XCTAssertTrue(delete.reversible)
    }

    func test_stateForwards_recordsAndForgetsTheView() throws {
        var state = ProjectState()
        try create.stateForwards(app, &state)
        XCTAssertEqual([ViewState(app: app, name: "gallery_summary", sql: sql, dependsOn: ["Gallery"])], state.views)
        assertThrows("App 'ztron' already has a view named 'gallery_summary'.", try create.stateForwards(app, &state))
        try DeleteView(name: "gallery_summary").stateForwards(app, &state)
        XCTAssertTrue(state.views.isEmpty)
        assertThrows("App 'ztron' has no view named 'gallery_summary'.",
                     try DeleteView(name: "gallery_summary").stateForwards(app, &state))
    }

    func test_referencesModel_knowsItsDeclaredDependencies() {
        XCTAssertTrue(create.referencesModel("gallery", app))
        XCTAssertFalse(create.referencesModel("Tool", app))
        XCTAssertFalse(CreateView(name: "v", sql: "x").referencesModel("Gallery", app))
    }

    func test_reduce_cancelsAViewAndItsDeletion() {
        guard case .replace(let result) = create.reduce(DeleteView(name: "gallery_summary"), app) else {
            return XCTFail("expected a reduction")
        }
        XCTAssertTrue(result.isEmpty)
        // A DeleteView does not say which models its view selects from, so it may touch any of them.
        guard case .blocked = create.reduce(DeleteView(name: "another"), app) else {
            return XCTFail("expected blocked")
        }
    }

    func test_reduce_isBlockedByWhatTouchesItsModels() {
        guard case .optimizeThrough = create.reduce(Probe(label: "unrelated", referenced: ["tool"]), app) else {
            return XCTFail("expected optimizeThrough")
        }
        guard case .blocked = create.reduce(Probe(label: "related", referenced: ["gallery"]), app) else {
            return XCTFail("expected blocked")
        }
        guard case .replace = create.reduce(Probe(label: "gone", isElidable: true), app) else {
            return XCTFail("expected replace")
        }
    }

    func test_optimizer_dropsAViewThatIsDeletedAgain() {
        let unrelated = Probe(label: "unrelated", referenced: ["tool"])
        let optimized = MigrationOptimizer.optimize([create, unrelated, DeleteView(name: "gallery_summary")], app)
        XCTAssertTrue(sameOperations([unrelated], optimized))
    }

    // SQLite drops a view's triggers with it, so a view cannot be dropped together with its deletion
    // across a trigger on the view: the trigger would be left on a view that never exists.
    func test_reduce_isBlockedByATriggerOnTheView() {
        let onView = CreateTrigger(name: "summary_insert", model: "gallery_summary", sql: "CREATE TRIGGER ...")
        guard case .blocked = create.reduce(onView, app) else {
            return XCTFail("expected blocked")
        }
        let operations: [any MigrationOperation] = [create, onView, DeleteView(name: "gallery_summary")]
        XCTAssertTrue(sameOperations(operations, MigrationOptimizer.optimize(operations, app)))
    }

    func test_validate_refusesIncompleteViews() {
        XCTAssertNoThrow(try create.validate())
        XCTAssertNoThrow(try DeleteView(name: "v").validate())
        assertThrows("A view needs a name.", try CreateView(name: "", sql: sql).validate())
        assertThrows("A view needs a name.", try DeleteView(name: "").validate())
        assertThrows("The view name 'v?' contains '?', which cannot be written into a schema statement.",
                     try DeleteView(name: "v?").validate())
        assertThrows("The view 'v' needs the statement that creates it.", try CreateView(name: "v", sql: "").validate())
        assertThrows("The statement of view 'v' does not create it: it does not mention that name.",
                     try CreateView(name: "v", sql: sql).validate())
        assertThrows("The view 'gallery_summary' must be created by exactly one statement.",
                     try CreateView(name: "gallery_summary", sql: sql + "; DROP VIEW gallery_summary").validate())
    }

    func test_modelReferenceName_dropsTheAppLabel() {
        XCTAssertEqual("Label", modelReferenceName("ztron.Label"))
        XCTAssertEqual("Label", modelReferenceName("Label"))
        XCTAssertEqual("", modelReferenceName("ztron."))
    }
}
