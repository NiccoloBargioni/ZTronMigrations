#if canImport(SwiftUI) && canImport(AppKit)
import XCTest

/// `make test` runs `swift test -Xswiftc -warnings-as-errors`, and `make coverage` runs every test.
/// `MigrationRunnerTests.test_gate_migratesWhenItAppears` and `test_list_readsTheHistoryWhenItAppears`
/// create an `NSWindow` in code, whose `isReleasedWhenClosed` is `true` by default, and call `close()`
/// on it under ARC: AppKit releases the window once more than ARC expects, and the test process dies
/// with SIGSEGV when the autorelease pool drains. The proof runs those two tests in a child process.
final class ProofCR3Tests: XCTestCase {
    @MainActor
    func test_CR3_windowTestsOfMigrationRunnerTests() async throws {
        try XCTSkipUnless(ChildProcessProof.isChild)
        let tests = MigrationRunnerTests()
        try await tests.test_gate_migratesWhenItAppears()
        try await tests.test_list_readsTheHistoryWhenItAppears()
    }

    func test_CR3_runnerWindowTestsDoNotCrashTheTestProcess() {
        ChildProcessProof.assertNoCrash("ProofCR3Tests", "test_CR3_windowTestsOfMigrationRunnerTests")
    }
}
#endif
