import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

// EA6: the writer writes a Double with String(describing:), so an infinite or NaN default is written as
// `inf`, `-inf` or `nan`, which is not a Swift expression. Django's FloatSerializer writes float("inf").
final class ProofEA6Tests: XCTestCase {
    func test_EA6_nonFiniteDefaultsAreWrittenAsSwift() throws {
        let files = MemoryFiles()
        let reading = Model("Reading").field("id", .auto())
            .field("high", .float().default(Double.infinity))
            .field("low", .float().default(-Double.infinity))
            .field("unknown", .float().default(Double.nan))
        let written = try Migrator().models("lab", reading).authoring()
            .writing("lab", to: URL(fileURLWithPath: "/unused"), extending: "Lab")
            .files(files).output(BufferedOutput(), verbosity: 0).withoutHeader().makeMigrations()
        let source = try XCTUnwrap(files.read("0001_initial.swift", app: "lab"), "EA6: written \(written), files \(files.names)")
        for expected in [".default(Double.infinity)", ".default(-Double.infinity)", ".default(Double.nan)"] {
            XCTAssertTrue(source.contains(expected), "EA6: \(expected) is missing; the defaults are written as:\n\(source)")
        }
    }
}
