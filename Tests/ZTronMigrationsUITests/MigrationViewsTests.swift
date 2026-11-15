#if canImport(SwiftUI) && canImport(AppKit)
import AppKit
import SwiftUI
import XCTest
import ZTronMigrations
@testable import ZTronMigrationsUI

/// Puts a view into a hosting view and lays it out, which evaluates its body.
@MainActor
func render<Content: View>(_ view: Content, width: CGFloat = 320, height: CGFloat = 480) -> NSHostingView<Content> {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: width, height: height)
    host.layoutSubtreeIfNeeded()
    return host
}

class MigrationViewsTests: XCTestCase {
    private struct Failure: Error, CustomStringConvertible {
        var description: String { "the migration failed" }
    }

    private let key = MigrationKey("ztron", "0001_initial")

    @MainActor
    func test_progressView_rendersIndeterminateAndDeterminateProgress() {
        XCTAssertGreaterThan(render(MigrationProgressView(MigrationProgress())).fittingSize.height, 0)
        var progress = MigrationProgress()
        let step = MigrationStep(key, backwards: false)
        progress.record(.willMigrate(app: "ztron", plan: [step]))
        progress.record(.started(step, fake: false))
        XCTAssertGreaterThan(render(MigrationProgressView(progress)).fittingSize.height, 0)
    }

    @MainActor
    func test_failureView_rendersTheError() {
        var retried = false
        let view = MigrationFailureView(Failure()) { retried = true }
        XCTAssertGreaterThan(render(view).fittingSize.height, 0)
        XCTAssertFalse(retried)
    }

    @MainActor
    func test_row_rendersEachMark() {
        let statuses = [
            MigrationStatus(key: key, mark: .applied, appliedAt: Date(timeIntervalSince1970: 0)),
            MigrationStatus(key: key, mark: .pending),
            MigrationStatus(key: key, mark: .softApplied, replacedCount: 3)
        ]
        for status in statuses {
            XCTAssertGreaterThan(render(MigrationRow(status)).fittingSize.height, 0)
        }
    }

    func test_row_choosesSymbolAndTitle() {
        XCTAssertEqual("checkmark.circle.fill", MigrationRow.symbol(.applied))
        XCTAssertEqual("circle", MigrationRow.symbol(.pending))
        XCTAssertEqual("minus.circle", MigrationRow.symbol(.softApplied))
        XCTAssertEqual("0001_initial", MigrationRow.title(MigrationStatus(key: key, mark: .pending)))
        XCTAssertEqual("0001_initial (3 squashed migrations)",
                       MigrationRow.title(MigrationStatus(key: key, mark: .softApplied, replacedCount: 3)))
    }

    func test_sections_groupByAppInOrder() {
        let statuses = [
            MigrationStatus(key: MigrationKey("ztron", "0001_initial"), mark: .applied),
            MigrationStatus(key: MigrationKey("guides", "0001_initial"), mark: .pending),
            MigrationStatus(key: MigrationKey("ztron", "0002_gallery_rating"), mark: .pending)
        ]
        let sections = MigrationList.sections(statuses)
        XCTAssertEqual(["ztron", "guides"], sections.map(\.app))
        XCTAssertEqual(["0001_initial", "0002_gallery_rating"], sections.first?.statuses.map(\.key.name))
        XCTAssertTrue(MigrationList.sections([]).isEmpty)
    }
}
#endif
