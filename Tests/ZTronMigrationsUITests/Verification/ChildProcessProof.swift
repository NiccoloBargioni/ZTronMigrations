import Foundation
import XCTest

/// Support for the verification findings whose defect is a crash (`fatalError`,
/// `precondition`, a trap). A crash kills the test process, so such a proof runs its
/// crashing body in a child `xctest` process and fails the parent test when the child
/// does not exit cleanly. Once the defect is fixed the child passes, and so does the
/// parent.
enum ChildProcessProof {

    /// Set in the child's environment. A crash body runs only when it is present.
    static let environmentKey = "ZTRON_VERIFICATION_CHILD"

    /// Whether this process is the child started by `assertNoCrash`.
    static var isChild: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    /// Runs `ZTronMigrationsUITests.<testClass>/<testMethod>` of this test bundle in a child process
    /// and fails when the child crashes or fails.
    ///
    /// - Parameters:
    ///   - testClass: The class of the crash body, such as `"Finding07Tests"`.
    ///   - testMethod: The method of the crash body. It must start with
    ///     `try XCTSkipUnless(ChildProcessProof.isChild)` so that it runs only in the child.
    static func assertNoCrash(_ testClass: String, _ testMethod: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        #if os(macOS)
        let bundle = Bundle.allBundles.first { $0.bundlePath.hasSuffix(".xctest") }
        guard let bundlePath = bundle?.bundlePath else {
            XCTFail("cannot locate the .xctest bundle", file: file, line: line)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xctest", "-XCTest", "ZTronMigrationsUITests.\(testClass)/\(testMethod)", bundlePath]
        var environment = ProcessInfo.processInfo.environment
        environment[environmentKey] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            XCTFail("cannot start xctest: \(error)", file: file, line: line)
            return
        }
        let output = String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        let crashed = process.terminationReason == .uncaughtSignal
        let lines = output.split(separator: "\n")
        let relevant = lines.filter {
            $0.contains("Fatal error") || $0.contains("Precondition failed") || $0.contains("error:")
                || $0.contains("signal") || $0.contains("Assertion failed")
        }
        let summary = (relevant.isEmpty ? Array(lines.suffix(8)) : relevant).joined(separator: "\n")
        let verdict = crashed ? "crashed (signal \(process.terminationStatus))" : "exited with \(process.terminationStatus)"
        XCTAssertTrue(
            process.terminationStatus == 0 && !crashed,
            "child \(testClass)/\(testMethod) \(verdict):\n\(summary)",
            file: file, line: line
        )
        #else
        // Process is unavailable here; run the crash body directly with the environment key set.
        #endif
    }
}
