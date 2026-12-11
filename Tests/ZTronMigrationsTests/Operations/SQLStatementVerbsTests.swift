import XCTest
import SQLite
@testable import ZTronMigrations

// The values of a migration file: literals local to it (D11).
private let galleries = Table("GALLERY"), archive = Table("ARCHIVE")
private let title = SQLite.Expression<String>("title"), ordinal = SQLite.Expression<Int?>("ordinal")
private let rating = SQLite.Expression<Double?>("rating")

/// §6.1: `runSQL(statements:)` takes the fork's statements and keeps their values bound, and
/// `runSQL(bound:)` is the list form the writer writes for them.
final class SQLStatementVerbsTests: XCTestCase {
    private typealias Chain = (any OperationChain) -> any OperationChain

    /// Asserts that `typed` builds the operations `twin` builds, on a list and on a migration.
    private func assertSame(_ typed: Chain, _ twin: Chain, file: StaticString = #filePath, line: UInt = #line) {
        for start in [Operations() as any OperationChain, Migration("0002_x") as any OperationChain] {
            let built = typed(start).operations.list, expected = twin(start).operations.list
            XCTAssertTrue(sameOperations(built, expected), "\(built) is not \(expected)", file: file, line: line)
            XCTAssertEqual(1, built.count, file: file, line: line)
            XCTAssertFalse(built.contains { $0 is InvalidDeclaration }, "\(built)", file: file, line: line)
        }
    }

    /// Asserts that a call appended one `InvalidDeclaration` with `message`, which validation throws.
    private func assertIssue(_ message: String, _ built: Operations, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(1, built.list.count, "\(built.list)", file: file, line: line)
        XCTAssertEqual(message, (built.list.first as? InvalidDeclaration)?.message, file: file, line: line)
        XCTAssertThrowsError(try built.list.first?.validate(),
                             file: file, line: line) { error in
            XCTAssertEqual(.badMigration(message), error as? MigrationError, file: file, line: line)
        }
    }

    func test_runSQL_typedStatementsLowerToTheStringForms() {
        let update = galleries.filter(ordinal == nil).update(ordinal <- 0)
        assertSame({ $0.runSQL(statements: update) },
                   { $0.runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE (\"ordinal\" IS ?)", [0, nil]) })
        assertSame({ $0.runSQL(statements: update, reverse: []) },
                   { $0.runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE (\"ordinal\" IS ?)", [0, nil], reverse: "") })

        let insert = galleries.insert(title <- "Welcome"), delete = galleries.filter(title == "Welcome").delete()
        assertSame({ $0.runSQL(statements: update, insert, reverse: [delete], state: Operations().deleteModel("M"),
                               hints: ["k": "v"], elidable: true) },
                   { $0.runSQL(bound: [("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE (\"ordinal\" IS ?)", [0, nil]),
                                       ("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", ["Welcome"])],
                               reverse: [("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])],
                               state: Operations().deleteModel("M"), hints: ["k": "v"], elidable: true) })

        // An exists, insert() and insert(query) are statements too.
        let exists = galleries.filter(title == "x").exists
        assertSame({ $0.runSQL(statements: exists) },
                   { $0.runSQL("SELECT EXISTS (SELECT * FROM \"GALLERY\" WHERE (\"title\" = ?))", ["x"]) })
        assertSame({ $0.runSQL(statements: galleries.insert()) }, { $0.runSQL("INSERT INTO \"GALLERY\" DEFAULT VALUES", []) })
        assertSame({ $0.runSQL(statements: archive.insert(galleries.select(title))) },
                   { $0.runSQL("INSERT INTO \"ARCHIVE\" SELECT \"title\" FROM \"GALLERY\"", []) })

        // No statement is noop, as the empty script is.
        assertSame({ $0.runSQL() }, { $0.runSQL("") })
        assertSame({ $0.runSQL(bound: []) }, { $0.runSQL("") })
        assertSame({ $0.runSQL(reverse: [delete]) },
                   { $0.runSQL(bound: [], reverse: [("DELETE FROM \"GALLERY\" WHERE (\"title\" = ?)", ["Welcome"])]) })
        XCTAssertEqual(RunSQL(sql: .noop, reverseSQL: .noop), Operations().runSQL(reverse: []).list.first as? RunSQL)
    }

    func test_runSQL_reportsAStatementThatCannotRun() {
        struct Point: Binding {}
        let missing = Delete("DELETE FROM \"GALLERY\" WHERE \"title\" = ?", [])
        let missingText = "1 values expected, 0 passed to: DELETE FROM \"GALLERY\" WHERE \"title\" = ?"
        assertIssue(missingText, Operations().runSQL(statements: missing))
        assertIssue(missingText, Operations().runSQL(statements: galleries.insert(), reverse: [missing]))
        let extra = Update("UPDATE \"GALLERY\" SET \"title\" = ?", ["a", "b"])
        assertIssue("1 values expected, 2 passed to: UPDATE \"GALLERY\" SET \"title\" = ?", Operations().runSQL(statements: extra))

        let point = Insert("INSERT INTO \"GALLERY\" (\"title\") VALUES (?)", [Point()])
        let pointText = "A value of a type SQLite cannot bind was passed to: INSERT INTO \"GALLERY\" (\"title\") VALUES (?)"
        assertIssue(pointText, Operations().runSQL(statements: point))
        assertIssue(pointText, Operations().runSQL(reverse: [point]))
        // Both mistakes in one statement: the editor's order, the value first.
        let both = Insert("INSERT INTO \"GALLERY\" (\"title\") VALUES (?, ?)", [Point()])
        assertIssue("A value of a type SQLite cannot bind was passed to: INSERT INTO \"GALLERY\" (\"title\") VALUES (?, ?)",
                    Operations().runSQL(statements: both))

        // Q3 is RunSQL.validate()'s: the call is its String twin.
        let two = Insert("INSERT INTO \"GALLERY\" (\"title\") VALUES (1); DELETE FROM \"GALLERY\"", [])
        assertSame({ $0.runSQL(statements: two) },
                   { $0.runSQL("INSERT INTO \"GALLERY\" (\"title\") VALUES (1); DELETE FROM \"GALLERY\"", []) })
        assertThrows("You can only execute one statement at a time: INSERT INTO \"GALLERY\" (\"title\") VALUES (1); " +
                     "DELETE FROM \"GALLERY\"", try Operations().runSQL(statements: two).list[0].validate())

        // Placeholders are counted as SQLite prepares them: not in a quoted name, and ?1 once.
        let quoted = Table("a?b").insert(title <- "x")
        assertSame({ $0.runSQL(statements: quoted) }, { $0.runSQL("INSERT INTO \"a?b\" (\"title\") VALUES (?)", ["x"]) })
        let numbered = Update("UPDATE \"GALLERY\" SET \"rating\" = ?1 WHERE \"rating\" < ?1", [1.5])
        assertSame({ $0.runSQL(statements: numbered) },
                   { $0.runSQL("UPDATE \"GALLERY\" SET \"rating\" = ?1 WHERE \"rating\" < ?1", [1.5]) })
    }

    func test_runSQL_listFormBuildsBoundStatements() {
        let mixed: [(sql: String, bindings: [Binding?])] = [
            ("UPDATE \"GALLERY\" SET \"ordinal\" = ?, \"title\" = ?, \"rating\" = ?", [3, "x", nil]),
            ("UPDATE \"GALLERY\" SET \"rating\" = ?, \"thumb\" = ?", [1.5, Blob(bytes: [0, 255])])
        ]
        let built = Operations().runSQL(bound: mixed, reverse: []).list.first as? RunSQL
        XCTAssertEqual(RunSQL(sql: .statements([
            SQLStatement("UPDATE \"GALLERY\" SET \"ordinal\" = ?, \"title\" = ?, \"rating\" = ?", [3, "x", nil]),
            SQLStatement("UPDATE \"GALLERY\" SET \"rating\" = ?, \"thumb\" = ?", [1.5, Blob(bytes: [0, 255])])
        ]), reverseSQL: .noop), built)
        XCTAssertNil((Operations().runSQL(bound: mixed).list.first as? RunSQL)?.reverseSQL)

        // A computed list of the fork's statements goes through the list form.
        let statements: [any TriggerStatement] = [galleries.filter(rating == nil).update(rating <- 0.0),
                                                  galleries.insert(title <- "Welcome")]
        assertSame({ $0.runSQL(bound: statements.map { ($0.expression.template, $0.expression.bindings) }) },
                   { $0.runSQL(statements: galleries.filter(rating == nil).update(rating <- 0.0),
                               galleries.insert(title <- "Welcome")) })
    }
}
