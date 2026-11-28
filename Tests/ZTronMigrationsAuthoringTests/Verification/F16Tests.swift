import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// F16: Field(V.self) records the value type as String(describing: V.self), which is the bare name of a
// nested type, and the writer writes it back as Field(Rating.self). Outside its enclosing type that
// name does not exist (the migration does not compile) or names another type.
final class F16Tests: XCTestCase {
    /// A client value type nested in another type, stored as an integer.
    struct Rating: Value, Sendable {
        static let declaredDatatype = "INTEGER"
        let stars: Int64

        static func fromDatatypeValue(_ datatypeValue: Int64) -> Rating {
            Rating(stars: datatypeValue)
        }

        var datatypeValue: Int64 {
            stars
        }
    }

    func test_F16_writtenFieldNamesTheNestedValueType() throws {
        let files = MemoryFiles()
        let migrator = Migrator().models("shop", Model("Review").field("id", .auto()).field("rating", Field(Rating.self).null()))
        let written = try migrator.authoring().writing("shop", to: URL(fileURLWithPath: "/unused"), extending: "Shop")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader().makeMigrations()
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "shop"), "F16: written \(written), files \(files.names)")
        XCTAssertTrue(source.contains("F16Tests.Rating.self"),
                      "F16: the field of type F16Tests.Rating is written as:\n\(source)")
    }
}
