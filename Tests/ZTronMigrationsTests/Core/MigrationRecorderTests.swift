import XCTest
import SQLite
@testable import ZTronMigrations

// Ports RecorderTests of django/tests/migrations/test_loader.py (test_apply, test_has_table_cached)
// under the names in the comments, and adds what the port specifies beyond Django: the shape of the
// table, the text form of `applied`, and the order of the rows.

class MigrationRecorderTests: MigrationTestCase {
    private let instant = Date(timeIntervalSince1970: 1_794_676_831.123456)

    private func makeRecorder(_ connection: Connection? = nil,
                              table: String = "ztron_migrations") -> MigrationRecorder {
        let instant = instant
        return MigrationRecorder(connection ?? db, table: table) { instant }
    }

    private func keys(_ recorder: MigrationRecorder, app: String) throws -> [MigrationKey] {
        try recorder.appliedMigrations().keys.filter { $0.app == app }
    }

    // test_apply
    func test_record_marksMigrationsAppliedAndUnapplied() throws {
        let recorder = makeRecorder()
        XCTAssertEqual([], try keys(recorder, app: "myapp"))
        try recorder.recordApplied("myapp", "0432_ponies")
        XCTAssertEqual([MigrationKey("myapp", "0432_ponies")], try keys(recorder, app: "myapp"))
        // That does not affect the records of another database.
        let other = makeRecorder(try Connection())
        XCTAssertEqual([], try keys(other, app: "myapp"))
        try recorder.recordUnapplied("myapp", "0432_ponies")
        XCTAssertEqual([], try keys(recorder, app: "myapp"))
    }

    // test_has_table_cached
    func test_hasTable_remembersAPositiveAnswer() throws {
        let recorder = makeRecorder()
        try recorder.ensureSchema()
        XCTAssertTrue(try recorder.hasTable())
        resetTrace()
        XCTAssertTrue(try recorder.hasTable())
        XCTAssertEqual([], executed)
    }

    func test_hasTable_asksAgainAfterANegativeAnswer() throws {
        let recorder = makeRecorder()
        XCTAssertFalse(try recorder.hasTable())
        XCTAssertFalse(try recorder.hasTable())
        XCTAssertEqual(2, readStatements.count)
        try db.run(recorder.createTableSQL)
        XCTAssertTrue(try recorder.hasTable())
        // A view of that name does not count: Django's table_names() leaves views out.
        try db.run("CREATE VIEW history AS SELECT 1 AS app, 2 AS name, 3 AS applied")
        XCTAssertFalse(try makeRecorder(table: "history").hasTable())
        XCTAssertFalse(try makeRecorder(table: "ZTRON_MIGRATIONS").hasTable())
    }

    func test_ensureSchema_createsDjangosTable() throws {
        let recorder = makeRecorder()
        XCTAssertEqual(
            "CREATE TABLE \"ztron_migrations\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, " +
                "\"app\" varchar(255) NOT NULL, \"name\" varchar(255) NOT NULL, \"applied\" datetime NOT NULL)",
            recorder.createTableSQL
        )
        try recorder.ensureSchema()
        XCTAssertEqual(["ztron_migrations"], try tableNames())
        XCTAssertEqual(["id", "app", "name", "applied"], try columnNames("ztron_migrations"))
        // A second call finds the table and creates nothing.
        resetTrace()
        try recorder.ensureSchema()
        XCTAssertEqual(1, executed.count)
        try recorder.ensureSchema()
        XCTAssertEqual(1, executed.count)
    }

    func test_ensureSchema_usesTheGivenTableName() throws {
        let recorder = makeRecorder(table: "django_migrations")
        try recorder.recordApplied("ztron", "0001_initial")
        XCTAssertEqual(["django_migrations"], try tableNames())
        XCTAssertEqual("django_migrations", recorder.tableName)
        XCTAssertTrue(recorder.connection === db)
    }

    func test_ensureSchema_reportsATableItCannotCreate() throws {
        let path = NSTemporaryDirectory() + "ztron-recorder-\(UUID().uuidString).sqlite3"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try Connection(path).run("CREATE TABLE other (id INTEGER)")
        let recorder = makeRecorder(try Connection(path, readonly: true))
        XCTAssertThrowsError(try recorder.ensureSchema()) { error in
            guard case .schemaMissing(let message)? = error as? MigrationError else {
                return XCTFail("expected schemaMissing, got \(error)")
            }
            XCTAssertTrue(message.hasPrefix("Unable to create the ztron_migrations table ("), message)
            XCTAssertTrue(message.contains("readonly"), message)
        }
        XCTAssertThrowsError(try recorder.recordApplied("ztron", "0001_initial"))
        XCTAssertThrowsError(try recorder.recordUnapplied("ztron", "0001_initial"))
    }

    func test_ensureSchema_refusesANameTheBuilderCannotRender() {
        assertThrows("Unable to create the why? table (its name must not be empty or contain '?')",
                     try makeRecorder(table: "why?").ensureSchema())
        assertThrows("Unable to create the  table (its name must not be empty or contain '?')",
                     try makeRecorder(table: "").ensureSchema())
    }

    func test_appliedMigrations_withoutATableIsEmptyAndCreatesNothing() throws {
        let recorder = makeRecorder()
        XCTAssertTrue(try recorder.appliedMigrations().isEmpty)
        XCTAssertEqual(1, executed.count)
        XCTAssertEqual([], try tableNames())
    }

    func test_appliedMigrations_followTheOrderOfTheRows() throws {
        let recorder = makeRecorder()
        try recorder.recordApplied("b", "0002")
        try recorder.recordApplied("a", "0001")
        try recorder.recordApplied("b", "0001")
        try recorder.recordUnapplied("a", "0001")
        try recorder.recordApplied("a", "0001")
        XCTAssertEqual([MigrationKey("b", "0002"), MigrationKey("b", "0001"), MigrationKey("a", "0001")],
                       try recorder.appliedMigrations().keys)
        resetTrace()
        _ = try recorder.appliedMigrations()
        XCTAssertEqual(["SELECT \"app\", \"name\", \"applied\" FROM \"ztron_migrations\" ORDER BY \"ROWID\" ASC"], executed)
    }

    func test_appliedMigrations_keepOneEntryForARepeatedRow() throws {
        let recorder = makeRecorder()
        try recorder.recordApplied("a", "0001")
        try recorder.recordApplied("b", "0001")
        try recorder.recordApplied("a", "0001")
        let applied = try recorder.appliedMigrations()
        XCTAssertEqual([MigrationKey("a", "0001"), MigrationKey("b", "0001")], applied.keys)
        XCTAssertEqual(3, try rows("ztron_migrations").count)
        // Unapplying removes every row of the migration.
        try recorder.recordUnapplied("a", "0001")
        XCTAssertEqual([MigrationKey("b", "0001")], try recorder.appliedMigrations().keys)
    }

    func test_recordApplied_storesTheTimeAsDjangoDoes() throws {
        let recorder = makeRecorder()
        try recorder.recordApplied("ztron", "0001_initial")
        XCTAssertEqual([["1", "'ztron'", "'0001_initial'", "'2026-11-14 17:20:31.123456'"]], try rows("ztron_migrations"))
        let applied = try recorder.appliedMigrations()[MigrationKey("ztron", "0001_initial")]
        XCTAssertEqual(instant.timeIntervalSince1970, (applied ?? nil)?.timeIntervalSince1970 ?? 0, accuracy: 0.000001)
    }

    func test_recordApplied_usesTheCurrentTimeByDefault() throws {
        let recorder = MigrationRecorder(db, table: "ztron_migrations")
        try recorder.recordApplied("ztron", "0001_initial")
        let applied = try recorder.appliedMigrations()[MigrationKey("ztron", "0001_initial")] ?? nil
        XCTAssertLessThan(abs(applied?.timeIntervalSinceNow ?? 100), 5)
    }

    func test_appliedMigrations_readDjangosAndSQLiteSwiftsDates() throws {
        let recorder = makeRecorder()
        try recorder.ensureSchema()
        let insert = "INSERT INTO ztron_migrations (app, name, applied) VALUES (?, ?, ?)"
        try db.run(insert, "a", "django", "2026-11-14 17:20:31.123456")
        try db.run(insert, "a", "whole", "2026-11-14 17:20:31")
        try db.run(insert, "a", "iso", "2026-11-14T17:20:31.123")
        try db.run(insert, "a", "text", "last tuesday")
        try db.run(insert, "a", "number", 1_794_676_831)
        let applied = try recorder.appliedMigrations()
        func seconds(_ name: String) -> Double? {
            (applied[MigrationKey("a", name)] ?? nil)?.timeIntervalSince1970
        }
        XCTAssertEqual(1_794_676_831.123456, seconds("django") ?? 0, accuracy: 0.000001)
        XCTAssertEqual(1_794_676_831, seconds("whole"))
        XCTAssertEqual(1_794_676_831.123, seconds("iso") ?? 0, accuracy: 0.000001)
        // A row whose time cannot be read is still an applied migration.
        XCTAssertNil(seconds("text"))
        XCTAssertNil(seconds("number"))
        XCTAssertEqual(5, applied.count)
        XCTAssertTrue(applied.contains(MigrationKey("a", "text")))
    }

    func test_flush_deletesEveryRecord() throws {
        let recorder = makeRecorder()
        try recorder.recordApplied("a", "0001")
        try recorder.recordApplied("b", "0001")
        try recorder.flush()
        XCTAssertTrue(try recorder.appliedMigrations().isEmpty)
        XCTAssertEqual(["ztron_migrations"], try tableNames())
        // As in Django, flushing does not create the table.
        XCTAssertThrowsError(try makeRecorder(try Connection()).flush())
    }
}

class DjangoDateTimeTests: XCTestCase {
    private func text(_ interval: Double) -> String {
        DjangoDateTime.string(from: Date(timeIntervalSince1970: interval))
    }

    private func interval(_ text: String) -> Double? {
        DjangoDateTime.date(from: text)?.timeIntervalSince1970
    }

    // The expected texts are str(datetime.fromtimestamp(t, timezone.utc).replace(tzinfo=None)).
    func test_string_matchesPythonsStrOfANaiveUTCDatetime() {
        XCTAssertEqual("1970-01-01 00:00:00", text(0))
        XCTAssertEqual("1970-01-01 00:00:01.500000", text(1.5))
        XCTAssertEqual("2026-11-14 17:20:31.123456", text(1_794_676_831.123456))
        XCTAssertEqual("1969-12-31 23:59:59", text(-1))
        XCTAssertEqual("1969-12-31 23:59:59.999999", text(-0.000001))
        XCTAssertEqual("2000-02-29 00:00:00", text(951_782_400))
        XCTAssertEqual("2023-11-14 22:13:21", text(1_700_000_000.9999996))
        XCTAssertEqual("2024-12-31 23:59:59.000001", text(1_735_689_599.000001))
    }

    func test_string_clampsToPythonsRange() {
        XCTAssertEqual("9999-12-31 23:59:59", text(253_402_300_799))
        XCTAssertEqual("0001-01-01 00:00:00", text(-62_135_596_800))
        XCTAssertEqual("9999-12-31 23:59:59", text(.infinity))
        XCTAssertEqual("4001-01-01 00:00:00", text(Date.distantFuture.timeIntervalSince1970))
        XCTAssertEqual("0001-01-01 00:00:00", text(Date.distantPast.timeIntervalSince1970))
        XCTAssertEqual("0001-01-01 00:00:00", text(-.infinity))
        XCTAssertEqual("1970-01-01 00:00:00", text(.nan))
    }

    func test_date_readsDjangosForm() {
        XCTAssertEqual(0, interval("1970-01-01 00:00:00"))
        XCTAssertEqual(1.5, interval("1970-01-01 00:00:01.500000"))
        XCTAssertEqual(-1, interval("1969-12-31 23:59:59"))
        XCTAssertEqual(951_782_400, interval("2000-02-29 00:00:00"))
        XCTAssertEqual(-62_135_596_800, interval("0001-01-01 00:00:00"))
        XCTAssertEqual(1_794_676_831.123456, interval("2026-11-14 17:20:31.123456") ?? 0, accuracy: 0.000001)
        XCTAssertEqual(0.25, interval("1970-01-01 00:00:00.25"))
    }

    func test_date_readsISOFormsAndOffsets() {
        XCTAssertEqual(1_794_676_831.123, interval("2026-11-14T17:20:31.123") ?? 0, accuracy: 0.000001)
        XCTAssertEqual(0, interval("1970-01-01T00:00:00Z"))
        XCTAssertEqual(0, interval("1970-01-01 02:00:00+02:00"))
        XCTAssertEqual(0, interval("1969-12-31 18:30:00.000-05:30"))
        XCTAssertEqual(86_400, interval("1970-01-02"))
        XCTAssertEqual(60, interval("1970-01-01 00:00:60"))
    }

    func test_date_refusesOtherText() {
        for text in ["", "yesterday", "0000-01-01 00:00:00", "1970-01-01 ", "1970-01-01 00:00", "1970-13-01 00:00:00", "1970-00-10",
                     "1970-01-32 00:00:00", "1970-01-01 24:00:00", "1970-01-01 00:60:00", "1970-01-01 00:00:61",
                     "1970/01/01 00:00:00", "1970-01-01x00:00:00", "1970-01-01 00:00:00 UTC",
                     "1970-01-01 00:00:00+0200", "1970-01-01 00:00:00Zulu", "19x0-01-01", "1970-01-01 0a:00:00",
                     "1970-01-01 00:00:00+0a:00"] {
            XCTAssertNil(interval(text), text)
        }
    }

    func test_stringAndDate_roundTrip() {
        // 1906 to 2033: within 2^31 seconds of 1970 a Double of seconds keeps microseconds apart.
        for index in 0..<500 {
            let microseconds = -2_000_000_000_000_000 + Int64(index) * 7_999_999_999_983
            let date = Date(timeIntervalSince1970: Double(microseconds) / 1_000_000)
            let text = DjangoDateTime.string(from: date)
            guard let parsed = DjangoDateTime.date(from: text) else {
                return XCTFail("cannot read \(text)")
            }
            XCTAssertEqual(text, DjangoDateTime.string(from: parsed))
        }
    }
}

class MigrationMapTests: XCTestCase {
    private func key(_ name: String) -> MigrationKey {
        MigrationKey("a", name)
    }

    func test_map_iteratesInInsertionOrder() {
        var map = MigrationMap<Int>()
        XCTAssertTrue(map.isEmpty)
        map.set(2, for: key("b"))
        map.set(1, for: key("a"))
        map.set(3, for: key("c"))
        map.set(20, for: key("b"))
        XCTAssertEqual([key("b"), key("a"), key("c")], map.keys)
        XCTAssertEqual([20, 1, 3], map.map(\.value))
        XCTAssertEqual(3, map.count)
        XCTAssertFalse(map.isEmpty)
        XCTAssertEqual(20, map[key("b")])
        XCTAssertNil(map[key("z")])
        XCTAssertTrue(map.contains(key("a")))
        XCTAssertFalse(map.contains(key("z")))
    }

    func test_map_movesAReinsertedKeyToTheEnd() {
        var map = MigrationMap<Int>()
        for (index, name) in ["a", "b", "c"].enumerated() {
            map.set(index, for: key(name))
        }
        XCTAssertEqual(0, map.remove(key("a")))
        XCTAssertNil(map.remove(key("a")))
        XCTAssertEqual([key("b"), key("c")], map.keys)
        map.set(9, for: key("a"))
        XCTAssertEqual([key("b"), key("c"), key("a")], map.keys)
        XCTAssertEqual([1, 2, 9], map.entries.map(\.value))
    }

    func test_map_staysConsistentThroughManyRemovals() {
        var map = MigrationMap<Int>()
        for index in 0..<200 {
            map.set(index, for: key(String(index)))
        }
        for index in 0..<200 where index % 4 != 0 {
            map.remove(key(String(index)))
        }
        map.set(-1, for: key("8"))
        map.set(1000, for: key("new"))
        XCTAssertEqual(51, map.count)
        XCTAssertEqual((0..<50).map { key(String($0 * 4)) } + [key("new")], map.keys)
        XCTAssertEqual(-1, map[key("8")])
        XCTAssertEqual(196, map[key("196")])
        XCTAssertEqual(1000, map.entries.last?.value)
    }

    func test_map_storesOptionalValues() {
        var map = MigrationMap<Date?>()
        map.set(nil, for: key("squash"))
        map.set(Date(timeIntervalSince1970: 1), for: key("recorded"))
        XCTAssertTrue(map.contains(key("squash")))
        XCTAssertEqual(.some(nil), map[key("squash")])
        XCTAssertEqual(1, (map[key("recorded")] ?? nil)?.timeIntervalSince1970)
        XCTAssertEqual(2, map.entries.count)
    }
}
