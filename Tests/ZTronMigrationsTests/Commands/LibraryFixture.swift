import XCTest
import SQLite
@testable import ZTronMigrations

/// A small schema with a history, declared through the public chain: the counterpart of Django's
/// `migrations.test_migrations` package, which its executor and command tests run against.
enum Library {
    static let author = Model("Author")
        .field("id", .auto())
        .field("name", .char(255))
        .field("slug", .slug().null())
        .field("age", .integer().default(0))
        .field("silly_field", .boolean().default(false))

    static let tribble = Model("Tribble")
        .field("id", .auto())
        .field("fluffy", .boolean().default(true))

    static let book = Model("Book")
        .field("id", .auto())
        .field("author", .foreignKey("migrations.Author").null().onDelete(.setNull))

    static let initial = Migration("0001_initial")
        .initial()
        .createModel(author)
        .createModel(tribble)
        .addField("tribble", "bool", .boolean().default(false))
        .alterUniqueTogether("author", [["name", "slug"]])

    static let second = Migration("0002_second")
        .after("0001_initial")
        .deleteModel("Tribble")
        .removeField("Author", "silly_field")
        .addField("Author", "rating", .integer().default(0))
        .createModel(book)

    /// Both migrations of the `migrations` app.
    static let migrator = Migrator().app("migrations", initial, second)

    /// A fixed time, so that history rows and timings are the same in every run.
    static let noon = Date(timeIntervalSince1970: 1_794_052_800) // 2026-11-07 12:00:00 UTC

    static func fixedClock(_ migrator: Migrator) -> Migrator {
        migrator.with { $0.now = { noon } }
    }
}

/// Collects the events a migrator reports.
final class EventRecorder: MigrationObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded = [MigrationEvent]()

    func migrator(_ migrator: Migrator, did event: MigrationEvent) {
        lock.lock()
        recorded.append(event)
        lock.unlock()
    }

    var events: [MigrationEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

extension MigrationTestCase {
    /// The rows of a history table as `app.name`, in the order they were recorded.
    func history(_ table: String = "ztron_migrations") throws -> [String] {
        guard try tableNames().contains(table) else {
            return []
        }
        return try db.prepare("SELECT app, name FROM \(quoteName(table)) ORDER BY id").map { row in
            "\(row[0] as? String ?? "?").\(row[1] as? String ?? "?")"
        }
    }

    /// The names of the tables other than the history table.
    func schemaTables(excluding history: String = "ztron_migrations") throws -> [String] {
        try tableNames().filter { $0 != history }
    }
}
