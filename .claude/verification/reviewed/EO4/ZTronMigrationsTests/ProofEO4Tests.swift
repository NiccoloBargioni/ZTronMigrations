import XCTest
import SQLite
@testable import ZTronMigrations

// EO4: the SQL that sqlmigrate (`Migrator.sql`) prints for a `runSQL` statement with numbered or
// named parameters does not do what migrate does. Migrate binds the values the SQLite way (`?NNN`
// takes value NNN, a repeated `:name` is one parameter); `inliningSQLParameters`
// (Core/SQLTokenizer.swift), which renders the statement for sqlmigrate, gives every parameter token
// the next value in turn. The public `runSQL(_:_:)` documents one `?` per value, so refusing these
// forms with a `MigrationError` in validate() or migrate is as correct as printing them right; what
// is wrong is that migrate runs them and sqlmigrate prints something else, or refuses them.
final class ProofEO4Tests: MigrationTestCase {
    private static let setup = Migration("0001_table").initial()
        .runSQL("CREATE TABLE t (a, b); INSERT INTO t (a, b) VALUES (0, 7)")

    /// The rows of `t` after the statement, run by migrate and run from the SQL sqlmigrate prints for
    /// it. `nil` when validate() or migrate refuses the statement, or when sqlmigrate refuses it,
    /// which is recorded as a failure.
    private func effects(_ sql: String, _ bindings: [Binding?]) throws -> (migrated: [[String]], printed: [[String]])? {
        let migrator = Migrator().app("a", Self.setup, Migration("0002_statement").after("0001_table").runSQL(sql, bindings))
        do {
            try migrator.validate()
            try migrator.migrate(db)
        } catch is MigrationError {
            return nil
        }
        let migrated = try rows("t")
        db = try Connection()
        try Migrator().app("a", Self.setup).migrate(db)
        let printed: String
        do {
            printed = try migrator.sql(db, "a", "0002")
        } catch {
            XCTFail("EO4: sqlmigrate refuses a statement that migrate runs: \(error)")
            return nil
        }
        try db.execute(printed)
        return (migrated, try rows("t"))
    }

    func test_EO4_printedSQLInsertsWhatTheMigrationInserts() throws {
        guard let effects = try effects("INSERT INTO t (a, b) VALUES (?2, ?1)", [10, 20]) else {
            return
        }
        XCTAssertEqual(effects.migrated, effects.printed,
                       "EO4: migrate left \(effects.migrated), the SQL sqlmigrate prints leaves \(effects.printed)")
    }

    func test_EO4_repeatedNamedParameterIsPrinted() throws {
        guard let effects = try effects("UPDATE t SET a = :v WHERE b = :v", [7]) else {
            return
        }
        XCTAssertEqual(effects.migrated, effects.printed,
                       "EO4: migrate left \(effects.migrated), the SQL sqlmigrate prints leaves \(effects.printed)")
    }
}
