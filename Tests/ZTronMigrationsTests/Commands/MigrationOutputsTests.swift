import XCTest
@testable import ZTronMigrations

class MigrationOutputsTests: XCTestCase {
    func test_bufferedOutput_separatesErrorsFromTheRest() {
        let output = BufferedOutput()
        output.write("Operations to perform:", style: .heading, terminator: "\n")
        output.write("  Applying ztron.0001_initial...", style: .plain, terminator: "")
        output.write(" OK", style: .success, terminator: "\n")
        output.write("No operations found.", style: .error, terminator: "\n")
        XCTAssertEqual("Operations to perform:\n  Applying ztron.0001_initial... OK\n", output.text)
        XCTAssertEqual("No operations found.\n", output.errorText)
    }

    func test_bufferedOutput_isSafeAcrossThreads() {
        let output = BufferedOutput()
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            output.write("\(index)", style: index.isMultiple(of: 2) ? .plain : .error, terminator: "\n")
        }
        XCTAssertEqual(100, output.text.split(separator: "\n").count)
        XCTAssertEqual(100, output.errorText.split(separator: "\n").count)
    }

    func test_consoleOutput_coloursByStyle() {
        XCTAssertEqual("plain", ConsoleOutput.colour("plain", .plain))
        let expected: [(OutputStyle, String)] = [
            (.heading, "36;1"), (.label, "1"), (.success, "32;1"), (.warning, "33;1"), (.notice, "31"),
            (.error, "31;1")
        ]
        for (style, codes) in expected {
            XCTAssertEqual("\u{1B}[\(codes)mtext\u{1B}[0m", ConsoleOutput.colour("text", style))
        }
    }

    func test_consoleOutput_writesToBothStreams() {
        // Nothing can be asserted about a terminal; this proves the calls do not fail.
        for coloured in [nil, true, false] as [Bool?] {
            let output = ConsoleOutput(coloured: coloured)
            output.write("", style: .plain, terminator: "")
            output.write("", style: .error, terminator: "")
        }
    }

    func test_outputStyle_hasStableNames() {
        XCTAssertEqual(["plain", "heading", "label", "success", "warning", "notice", "error"],
                       [OutputStyle.plain, .heading, .label, .success, .warning, .notice, .error].map(\.rawValue))
    }

    func test_status_isIdentifiedByItsKey() {
        let key = MigrationKey("ztron", "0001_initial")
        let applied = MigrationStatus(key: key, mark: .applied, appliedAt: Date(timeIntervalSince1970: 0), replacedCount: 2)
        XCTAssertEqual(key, applied.id)
        XCTAssertEqual(.applied, applied.mark)
        XCTAssertEqual(2, applied.replacedCount)
        XCTAssertNotNil(applied.appliedAt)
        let pending = MigrationStatus(key: key, mark: .pending)
        XCTAssertNil(pending.appliedAt)
        XCTAssertEqual(0, pending.replacedCount)
        XCTAssertNotEqual(applied, pending)
        XCTAssertNotEqual(pending, MigrationStatus(key: key, mark: .softApplied))
    }

    func test_events_compare() {
        let step = MigrationStep(MigrationKey("ztron", "0001_initial"), backwards: false)
        XCTAssertEqual(MigrationEvent.started(step, fake: false), .started(step, fake: false))
        XCTAssertNotEqual(MigrationEvent.started(step, fake: false), .finished(step, fake: false))
        XCTAssertNotEqual(MigrationEvent.willMigrate(app: "ztron", plan: [step]), .didMigrate(app: "ztron", plan: [step]))
        XCTAssertEqual(MigrationEvent.renderingStates, .renderingStates)
        XCTAssertNotEqual(MigrationEvent.renderingStates, .renderedStates)
    }
}
