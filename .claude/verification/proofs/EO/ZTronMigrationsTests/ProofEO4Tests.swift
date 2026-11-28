import XCTest
import SQLite
@testable import ZTronMigrations

// EO4: the SQL that sqlmigrate prints for a RunSQL statement with numbered or named parameters
// does not do what migrate does. Migrate binds the values the SQLite way (`?NNN` takes value NNN, a
// repeated `:name` is one parameter); `inliningSQLParameters` (Core/SQLTokenizer.swift), which
// renders the statement for sqlmigrate, gives every parameter token the next value in turn.
// The public `runSQL(_:_:)` documents one `?` per value, but migrate accepts these forms (it checks
// the count SQLite reports), and SQLToken.Kind.parameter lists them as what collected SQL substitutes.
final class ProofEO4Tests: ModelOperationTestCase {
    private let app = "eo4"

    private func collected(_ operation: RunSQL, _ state: ProjectState) throws -> [String] {
        try db.schemaEditor(collectSQL: true) { editor -> [String] in
            try operation.databaseForwards(app, editor, from: state, to: state)
            return editor.collectedSQL
        }
    }

    func test_EO4_printedSQLInsertsWhatTheMigrationInserts() throws {
        let created = try apply(app, [RunSQL(sql: .script("CREATE TABLE t (a, b)"))])
        let insert = RunSQL(sql: .statements([SQLStatement("INSERT INTO t (a, b) VALUES (?2, ?1)", [10, 20])]))
        _ = try apply(app, [insert], to: created)
        let migrated = try rows("t")
        let printed = try collected(insert, created)
        db = try Connection()
        try db.run("CREATE TABLE t (a, b)")
        for statement in printed {
            try db.run(statement)
        }
        XCTAssertEqual(migrated, try rows("t"), "EO4: migrate inserted \(migrated), sqlmigrate prints \(printed)")
    }

    func test_EO4_repeatedNamedParameterIsPrinted() throws {
        let created = try apply(app, [RunSQL(sql: .script("CREATE TABLE t (a, b)"))])
        let update = RunSQL(sql: .statements([SQLStatement("UPDATE t SET a = :v WHERE b = :v", [7])]))
        XCTAssertNoThrow(try apply(app, [update], to: created), "EO4: migrate refuses the statement")
        XCTAssertNoThrow(try collected(update, created), "EO4: sqlmigrate refuses a statement that migrate runs")
    }
}
