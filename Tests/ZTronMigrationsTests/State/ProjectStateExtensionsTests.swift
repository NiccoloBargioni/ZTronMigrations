import XCTest
@testable import ZTronMigrations

class ProjectStateExtensionsTests: XCTestCase {
    private let first = TriggerState(app: "ztron", name: "first", model: "Label", sql: "CREATE TRIGGER first")
    private let second = TriggerState(app: "guides", name: "first", model: "Step", sql: "CREATE TRIGGER other",
                                      dependsOn: ["ztron.Label"])
    private let summary = ViewState(app: "ztron", name: "summary", sql: "CREATE VIEW summary", dependsOn: ["Gallery"])
    private let detail = ViewState(app: "guides", name: "summary", sql: "CREATE VIEW detail")

    func test_triggers_areKeptPerAppInCreationOrder() throws {
        var state = ProjectState()
        try state.addTrigger(first)
        try state.addTrigger(second)
        try state.addTrigger(TriggerState(app: "ztron", name: "second", model: "Label", sql: "CREATE TRIGGER second"))
        XCTAssertEqual(["first", "first", "second"], state.triggers.map(\.name))
        XCTAssertEqual(["first", "second"], state.triggers(of: "ztron").map(\.name))
        XCTAssertEqual(second, state.trigger("guides", "first"))
        XCTAssertNil(state.trigger("guides", "second"))
        XCTAssertNil(state.trigger("ztron", "FIRST"))
    }

    func test_triggers_refuseDuplicatesAndMissingNames() throws {
        var state = ProjectState()
        try state.addTrigger(first)
        assertThrows("App 'ztron' already has a trigger named 'first'.", try state.addTrigger(first))
        assertThrows("App 'ztron' has no trigger named 'missing'.", try state.removeTrigger("ztron", "missing"))
        XCTAssertEqual(first, try state.removeTrigger("ztron", "first"))
        XCTAssertTrue(state.triggers.isEmpty)
        assertThrows("App 'ztron' has no trigger named 'first'.", try state.removeTrigger("ztron", "first"))
    }

    func test_views_areKeptPerAppInCreationOrder() throws {
        var state = ProjectState()
        try state.addView(summary)
        try state.addView(detail)
        XCTAssertEqual([summary, detail], state.views)
        XCTAssertEqual([detail], state.views(of: "guides"))
        XCTAssertEqual(summary, state.view("ztron", "summary"))
        XCTAssertNil(state.view("ztron", "detail"))
    }

    func test_views_refuseDuplicatesAndMissingNames() throws {
        var state = ProjectState()
        try state.addView(summary)
        assertThrows("App 'ztron' already has a view named 'summary'.", try state.addView(summary))
        assertThrows("App 'guides' has no view named 'summary'.", try state.removeView("guides", "summary"))
        XCTAssertEqual(summary, try state.removeView("ztron", "summary"))
        XCTAssertTrue(state.views.isEmpty)
    }
}
