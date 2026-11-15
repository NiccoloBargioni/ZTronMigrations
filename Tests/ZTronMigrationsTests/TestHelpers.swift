import XCTest
import SQLite
@testable import ZTronMigrations

/// The base class of tests that touch a database: an in-memory connection and the statements it ran.
class MigrationTestCase: XCTestCase {
    var db: Connection!

    /// Every statement the trace hook reported, in order.
    private(set) var executed = [String]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        db = try Connection()
        executed = []
        db.trace { [unowned self] sql in
            self.executed.append(sql)
        }
    }

    override func tearDown() {
        db = nil
        super.tearDown()
    }

    /// Forgets the statements seen so far.
    func resetTrace() {
        executed = []
    }

    /// The statements seen so far whose text starts with `prefix`.
    func executed(startingWith prefix: String) -> [String] {
        executed.filter { $0.hasPrefix(prefix) }
    }

    /// `type`, `name`, `tbl_name` and `sql` of every object in `sqlite_master`, ordered by type and name.
    func schemaSnapshot() throws -> [String] {
        try db.prepare("SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY type, name").map { row in
            row.map { $0.map { "\($0)" } ?? "NULL" }.joined(separator: " | ")
        }
    }

    /// The names of the tables, without SQLite's own.
    func tableNames() throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
            .compactMap { $0[0] as? String }
    }

    /// The names of a table's columns, in table order, hidden columns included.
    func columnNames(_ table: String) throws -> [String] {
        try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))").compactMap { $0[1] as? String }
    }

    /// The names of a table's indexes that were created with `CREATE INDEX`.
    func indexNames(_ table: String) throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = ? AND sql IS NOT NULL " +
                       "ORDER BY name", table).compactMap { $0[0] as? String }
    }

    /// Every row of a table, each value rendered as a SQL literal.
    func rows(_ table: String, orderBy: String = "rowid") throws -> [[String]] {
        try db.prepare("SELECT * FROM \(quoteName(table)) ORDER BY \(orderBy)").map { row in
            row.map { quoteValue($0) ?? "?" }
        }
    }
}

/// SplitMix64: a small generator with a fixed seed, so that every run of a property test draws the
/// same values.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// Asserts the SQL an expression renders to, with its bindings inlined.
func assertSQL(_ expected: @autoclosure () -> String, _ expressible: @autoclosure () -> Expressible,
               file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(expected(), SQLFragment(expressible()).sql, file: file, line: line)
}

/// Asserts that an expression throws a `MigrationError` whose message is `message`.
func assertThrows<T>(_ message: String, _ expression: @autoclosure () throws -> T,
                     file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
        XCTAssertEqual("\(error)", message, file: file, line: line)
    }
}
