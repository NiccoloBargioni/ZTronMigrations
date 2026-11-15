#if canImport(SwiftUI) && canImport(AppKit)
import AppKit
import class SQLite.Connection
import SwiftUI
import XCTest
import ZTronMigrations
import ZTronMigrationsUI

// The SwiftUI examples of Documentation/Index.md, compiled and run with nothing but the public
// interface in scope. An example that changes here changes in the guide.

private let migrator = Migrator().app(
    "ztron",
    Migration("0001_initial").runSQL("CREATE TABLE \"GALLERY\" (\"name\" TEXT)", reverse: "DROP TABLE \"GALLERY\"")
)

private struct RootView: View {
    var body: some View {
        Text("root")
    }
}

private struct FailureView: View {
    private let error: any Error
    private let retry: () -> Void

    init(_ error: any Error, retry: @escaping () -> Void) {
        self.error = error
        self.retry = retry
    }

    var body: some View {
        Button(String(describing: error), action: retry)
    }
}

/// An app's own type that owns its connection and the queue it lives on.
private final class Storage: @unchecked Sendable {
    private let queue = DispatchQueue(label: "storage")
    private var connection: Connection?

    func perform<T: Sendable>(_ work: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let connection = try self.connection ?? Connection()
                    self.connection = connection
                    continuation.resume(returning: try work(connection))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

extension Storage: MigrationDatabase {
    func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        try await perform { connection in try body(connection) }
    }
}

final class UIDocumentationExamplesTests: XCTestCase {
    @MainActor
    func test_theGateOfTheGuide_builds() {
        let path = NSTemporaryDirectory() + UUID().uuidString + ".sqlite3"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let gate = MigrationGate(migrator, on: DatabaseFile(path)) {
            RootView()
        }
        .progress { progress in ProgressView(progress.title, value: progress.fraction) }
        .failure { error, retry in FailureView(error, retry: retry) }
        let host = NSHostingView(rootView: gate)
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 240)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.height, 0)
        _ = RootView().migrated(by: migrator, on: DatabaseFile(path))
    }

    @MainActor
    func test_aRunnerOnTheAppsOwnDatabase_migrates() async throws {
        let storage = Storage()
        let runner = MigrationRunner(migrator, on: storage)
        XCTAssertFalse(runner.isFinished)
        await runner.run()
        guard case .finished(let steps) = runner.phase else {
            return XCTFail("\(runner.phase)")
        }
        XCTAssertEqual(["Apply ztron.0001_initial"], steps.map(\.description))
        // The same value serves the app afterwards.
        let count = try await storage.withConnection { db in try db.scalar("SELECT count(*) FROM \"GALLERY\"") as? Int64 }
        XCTAssertEqual(0, count)
        _ = MigrationList(migrator, on: storage)
        let status = try await storage.withConnection { db in try migrator.status(db) }
        XCTAssertEqual(1, status.count)
        _ = MigrationRow(status[0])
    }
}
#endif
