#if canImport(SwiftUI) && canImport(AppKit)
import AppKit
import Combine
import class SQLite.Connection
import SwiftUI
import XCTest
import ZTronMigrations
@testable import ZTronMigrationsUI

/// A database whose work waits until the test lets it go, to observe a run in flight.
final class GatedDatabase: MigrationDatabase, @unchecked Sendable {
    private let inner = DatabaseFile(opening: { try Connection() })
    private let lock = NSLock()
    private var waiters = [CheckedContinuation<Void, Never>]()
    private var isOpen = false

    func open() {
        lock.lock()
        isOpen = true
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    private func enqueue(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        let pass = isOpen
        if !pass {
            waiters.append(continuation)
        }
        lock.unlock()
        if pass {
            continuation.resume()
        }
    }

    func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        await withCheckedContinuation { continuation in
            enqueue(continuation)
        }
        return try await inner.withConnection(body)
    }
}

/// A database that fails a number of times before it works.
final class FlakyDatabase: MigrationDatabase, @unchecked Sendable {
    struct Unavailable: Error, CustomStringConvertible {
        var description: String { "the database is unavailable" }
    }

    private let inner = DatabaseFile(opening: { try Connection() })
    private let lock = NSLock()
    private var failuresLeft: Int
    private var callCount = 0

    init(failures: Int) {
        failuresLeft = failures
    }

    /// How often work was asked for.
    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
    }

    private func shouldFail() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        callCount += 1
        guard failuresLeft > 0 else {
            return false
        }
        failuresLeft -= 1
        return true
    }

    func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        if shouldFail() {
            throw Unavailable()
        }
        return try await inner.withConnection(body)
    }
}

class MigrationRunnerTests: XCTestCase {
    private let migrator = Migrator().app(
        "notes",
        Migration("0001_initial").runSQL("CREATE TABLE note (id INTEGER PRIMARY KEY, body TEXT)", reverse: "DROP TABLE note"),
        Migration("0002_tags").after("0001_initial").runSQL("CREATE TABLE tag (id INTEGER PRIMARY KEY)",
                                                            reverse: "DROP TABLE tag")
    )

    private func describe(_ phase: MigrationRunner.Phase) -> String {
        switch phase {
        case .idle:
            "idle"
        case .migrating(let progress):
            "migrating \(progress.completed)/\(progress.plan.count) \(progress.current?.key.name ?? "-")"
        case .finished(let steps):
            "finished \(steps.count)"
        case .failed(let error):
            "failed \(error)"
        }
    }

    @MainActor
    func test_run_migratesAndPublishesEveryPhase() async throws {
        let database = DatabaseFile(opening: { try Connection() })
        let runner = MigrationRunner(migrator, on: database)
        XCTAssertFalse(runner.isFinished)
        var phases = [String]()
        let subscription = runner.$phase.sink { [self] phase in
            let description = describe(phase)
            if phases.last != description {
                phases.append(description)
            }
        }
        await runner.run()
        subscription.cancel()
        XCTAssertEqual([
            "idle", "migrating 0/0 -", "migrating 0/2 -", "migrating 0/2 0001_initial", "migrating 1/2 0001_initial",
            "migrating 1/2 0002_tags", "migrating 2/2 0002_tags", "finished 2"
        ], phases)
        XCTAssertTrue(runner.isFinished)
        let tables = try await database.withConnection { db in
            try db.scalar("SELECT count(*) FROM sqlite_master WHERE name IN ('note', 'tag')") as? Int64
        }
        XCTAssertEqual(2, tables)
    }

    @MainActor
    func test_run_doesNothingOnceFinished() async {
        let runner = MigrationRunner(migrator, on: DatabaseFile(opening: { try Connection() }))
        await runner.run()
        await runner.run()
        // The second run would report an empty plan if it had run.
        XCTAssertEqual("finished 2", describe(runner.phase))
    }

    @MainActor
    func test_run_reportsAFailureAndTriesAgain() async {
        let runner = MigrationRunner(migrator, on: FlakyDatabase(failures: 1))
        await runner.run()
        XCTAssertEqual("failed the database is unavailable", describe(runner.phase))
        XCTAssertFalse(runner.isFinished)
        await runner.run()
        XCTAssertEqual("finished 2", describe(runner.phase))
    }

    @MainActor
    func test_run_reportsAMigrationThatFails() async {
        let broken = Migrator().app("notes", Migration("0001_initial").runSQL("CREATE TABLE"))
        let runner = MigrationRunner(broken, on: DatabaseFile(opening: { try Connection() }))
        await runner.run()
        guard case .failed = runner.phase else {
            return XCTFail("expected a failure, got \(describe(runner.phase))")
        }
    }

    @MainActor
    func test_run_ignoresASecondCallWhileInFlight() async {
        let database = GatedDatabase()
        let runner = MigrationRunner(migrator, on: database)
        let first = Task { await runner.run() }
        while describe(runner.phase) == "idle" {
            await Task.yield()
        }
        XCTAssertEqual("migrating 0/0 -", describe(runner.phase))
        await runner.run()
        XCTAssertEqual("migrating 0/0 -", describe(runner.phase))
        database.open()
        await first.value
        XCTAssertEqual("finished 2", describe(runner.phase))
    }

    // MARK: - The gate

    private struct Marker: View {
        let text: String
        var body: some View { Text(text) }
    }

    @MainActor
    private func phaseView(_ runner: MigrationRunner, retried: @escaping () -> Void = {}) -> some View {
        MigrationPhaseView(runner: runner, content: { Marker(text: "content") },
                           progress: { MigrationProgressView($0) },
                           failure: { error, retry in
                               MigrationFailureView(error) {
                                   retried()
                                   retry()
                               }
                           })
    }

    @MainActor
    func test_phaseView_rendersEveryPhase() async {
        let idle = MigrationRunner(migrator, on: DatabaseFile(opening: { try Connection() }))
        XCTAssertGreaterThan(render(phaseView(idle)).fittingSize.height, 0)

        let gated = GatedDatabase()
        let migrating = MigrationRunner(migrator, on: gated)
        let run = Task { await migrating.run() }
        while describe(migrating.phase) == "idle" {
            await Task.yield()
        }
        XCTAssertGreaterThan(render(phaseView(migrating)).fittingSize.height, 0)
        gated.open()
        await run.value
        XCTAssertGreaterThan(render(phaseView(migrating)).fittingSize.height, 0)

        let failed = MigrationRunner(migrator, on: FlakyDatabase(failures: 1))
        await failed.run()
        XCTAssertGreaterThan(render(phaseView(failed)).fittingSize.height, 0)
    }

    @MainActor
    func test_phaseView_handsTheFailureViewARetryThatRunsAgain() async {
        final class Retry: @unchecked Sendable {
            var action: (() -> Void)?
        }
        let retry = Retry()
        let runner = MigrationRunner(migrator, on: FlakyDatabase(failures: 1))
        await runner.run()
        let view = MigrationPhaseView(runner: runner, content: { Marker(text: "content") },
                                      progress: { MigrationProgressView($0) },
                                      failure: { _, action -> Marker in
                                          retry.action = action
                                          return Marker(text: "failed")
                                      })
        _ = render(view)
        XCTAssertNotNil(retry.action)
        retry.action?()
        for _ in 0..<500 where !runner.isFinished {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertEqual("finished 2", describe(runner.phase))
    }

    @MainActor
    func test_gate_buildsWithDefaultAndCustomViews() {
        let database = DatabaseFile(opening: { try Connection() })
        let gate = MigrationGate(migrator, on: database) { Marker(text: "content") }
        XCTAssertGreaterThan(render(gate).fittingSize.height, 0)
        let custom = gate
            .progress { progress in Marker(text: progress.title) }
            .failure { error, _ in Marker(text: "\(error)") }
        XCTAssertGreaterThan(render(custom).fittingSize.height, 0)
        XCTAssertGreaterThan(render(Marker(text: "content").migrated(by: migrator, on: database)).fittingSize.height, 0)
    }

    @MainActor
    func test_gate_migratesWhenItAppears() async throws {
        let database = DatabaseFile(opening: { try Connection() })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        // A window made in code releases itself on close() unless told otherwise; ARC releases it too.
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MigrationGate(migrator, on: database) { Marker(text: "content") })
        window.orderFrontRegardless()
        defer { window.close() }
        // The gate's task runs once SwiftUI has put the view on screen.
        for _ in 0..<200 {
            let tables = try await database.withConnection { db in
                try db.scalar("SELECT count(*) FROM sqlite_master WHERE name IN ('note', 'tag')") as? Int64
            }
            if tables == 2 {
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the gate did not migrate")
    }

    @MainActor
    func test_listModel_loadsTheStatuses() async throws {
        let database = DatabaseFile(opening: { try Connection() })
        _ = try await database.withConnection { [migrator] db in try migrator.migrate(db, "notes", to: "0001") }
        let model = MigrationListModel(migrator, on: database)
        XCTAssertTrue(model.statuses.isEmpty)
        await model.load()
        XCTAssertEqual(["0001_initial", "0002_tags"], model.statuses.map(\.key.name))
        XCTAssertEqual([.applied, .pending], model.statuses.map(\.mark))
        XCTAssertNil(model.failure)
        _ = render(MigrationListContent(model: model))
    }

    @MainActor
    func test_listModel_reportsAFailureAndKeepsWhatItHad() async {
        let model = MigrationListModel(migrator, on: FlakyDatabase(failures: 1))
        await model.load()
        XCTAssertEqual("the database is unavailable", model.failure)
        XCTAssertTrue(model.statuses.isEmpty)
        _ = render(MigrationListContent(model: model))
        await model.load()
        XCTAssertNil(model.failure)
        XCTAssertEqual(2, model.statuses.count)
    }

    @MainActor
    func test_list_readsTheHistoryWhenItAppears() async throws {
        let database = FlakyDatabase(failures: 0)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MigrationList(migrator, on: database))
        window.orderFrontRegardless()
        defer { window.close() }
        // Reading the statuses creates no table, so the read itself is what can be observed.
        for _ in 0..<200 where database.calls == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertGreaterThan(database.calls, 0)
    }
}
#endif
