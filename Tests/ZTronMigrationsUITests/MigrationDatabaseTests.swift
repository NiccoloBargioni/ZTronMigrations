import XCTest
import SQLite
import ZTronMigrations
@testable import ZTronMigrationsUI

/// Counts how often a database was opened, across threads.
final class OpenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

class DatabaseFileTests: XCTestCase {
    private struct Failure: Error, Equatable {}

    func test_withConnection_opensOnceAndKeepsTheConnection() async throws {
        let counter = OpenCounter()
        let database = DatabaseFile(opening: {
            counter.increment()
            return try Connection()
        })
        XCTAssertEqual(0, counter.value)
        try await database.withConnection { db in try db.execute("CREATE TABLE t (x INTEGER)") }
        try await database.withConnection { db in _ = try db.run("INSERT INTO t VALUES (?)", 7) }
        let value = try await database.withConnection { db in try db.scalar("SELECT x FROM t") as? Int64 }
        XCTAssertEqual(7, value)
        XCTAssertEqual(1, counter.value)
    }

    func test_withConnection_opensAFileByPath() async throws {
        let path = NSTemporaryDirectory() + "ztron-ui-\(UUID().uuidString).sqlite3"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = DatabaseFile(path)
        try await database.withConnection { db in try db.execute("CREATE TABLE t (x INTEGER)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        let tables = try await DatabaseFile(path).withConnection { db in
            try db.scalar("SELECT count(*) FROM sqlite_master WHERE name = 't'") as? Int64
        }
        XCTAssertEqual(1, tables)
    }

    func test_withConnection_runsOffTheMainThread() async throws {
        let database = DatabaseFile(opening: { try Connection() })
        let onMain = try await database.withConnection { _ in Thread.isMainThread }
        XCTAssertFalse(onMain)
    }

    func test_withConnection_rethrowsTheErrorOfTheWork() async {
        let database = DatabaseFile(opening: { try Connection() })
        do {
            try await database.withConnection { _ in throw Failure() }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(Failure(), error as? Failure)
        }
    }

    func test_withConnection_rethrowsTheErrorOfOpeningAndTriesAgain() async throws {
        let counter = OpenCounter()
        let database = DatabaseFile(opening: {
            counter.increment()
            if counter.value == 1 {
                throw Failure()
            }
            return try Connection()
        })
        do {
            try await database.withConnection { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(Failure(), error as? Failure)
        }
        try await database.withConnection { db in try db.execute("SELECT 1") }
        XCTAssertEqual(2, counter.value)
    }

    func test_withConnection_serializesConcurrentWork() async throws {
        let database = DatabaseFile(opening: { try Connection() })
        try await database.withConnection { db in try db.execute("CREATE TABLE t (x INTEGER)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for value in 0..<20 {
                group.addTask {
                    try await database.withConnection { db in _ = try db.run("INSERT INTO t VALUES (?)", value) }
                }
            }
            try await group.waitForAll()
        }
        let count = try await database.withConnection { db in try db.scalar("SELECT count(*) FROM t") as? Int64 }
        XCTAssertEqual(20, count)
    }
}

class MigrationProgressTests: XCTestCase {
    private let first = MigrationKey("ztron", "0001_initial")
    private let second = MigrationKey("ztron", "0002_gallery_rating")

    func test_progress_startsUnknown() {
        let progress = MigrationProgress()
        XCTAssertNil(progress.fraction)
        XCTAssertNil(progress.current)
        XCTAssertEqual(0, progress.completed)
        XCTAssertEqual("Preparing the database", progress.title)
    }

    func test_progress_followsTheEventsOfARun() {
        var progress = MigrationProgress()
        let plan = [MigrationStep(first, backwards: false), MigrationStep(second, backwards: false)]
        progress.record(.willMigrate(app: "ztron", plan: plan))
        progress.record(.willMigrate(app: "guides", plan: []))
        XCTAssertEqual(plan, progress.plan)
        XCTAssertEqual(0, progress.fraction)
        progress.record(.renderingStates)
        progress.record(.renderedStates)
        progress.record(.started(plan[0], fake: false))
        XCTAssertEqual("Apply ztron.0001_initial", progress.title)
        XCTAssertEqual(0, progress.fraction)
        progress.record(.finished(plan[0], fake: false))
        XCTAssertEqual(0.5, progress.fraction)
        progress.record(.started(plan[1], fake: true))
        progress.record(.finished(plan[1], fake: true))
        progress.record(.didMigrate(app: "ztron", plan: plan))
        XCTAssertEqual(1, progress.fraction)
        XCTAssertEqual(2, progress.completed)
        XCTAssertEqual(plan[1], progress.current)
    }

    func test_progress_neverExceedsOne() {
        var progress = MigrationProgress()
        let step = MigrationStep(first, backwards: true)
        progress.record(.willMigrate(app: "ztron", plan: [step]))
        progress.record(.finished(step, fake: false))
        progress.record(.finished(step, fake: false))
        XCTAssertEqual(1, progress.fraction)
        XCTAssertEqual("Unapply ztron.0001_initial", progress.title)
    }

    func test_progress_staysIndeterminateForAnEmptyPlan() {
        var progress = MigrationProgress()
        progress.record(.willMigrate(app: "ztron", plan: []))
        XCTAssertNil(progress.fraction)
    }
}
