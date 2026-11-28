import XCTest
import SQLite
@testable import ZTronMigrations

// EO3: a composite primary key of no field, of one field, or naming a field twice is accepted.
// Django's CompositePrimaryKey.__init__ (django/db/models/fields/composite.py) refuses all three
// ("CompositePrimaryKey args must be unique strings.", "CompositePrimaryKey must include at least
// two fields."). Here `Model.primaryKey()` with no field creates a table with no key at all, not even
// the automatic "id" that Index.md promises to a model without a primary key.
final class ProofEO3Tests: ModelOperationTestCase {
    func test_EO3_compositePrimaryKeyNeedsTwoDistinctFields() {
        let declarations: [(String, Model)] = [
            ("no field", Model("Tag").field("a", .integer()).primaryKey()),
            ("one field", Model("Tag").field("a", .integer()).primaryKey("a")),
            ("a field twice", Model("Tag").field("a", .integer()).field("b", .integer()).primaryKey("a", "a"))
        ]
        for (label, model) in declarations {
            XCTAssertThrowsError(try CreateModel(model: model).validate(),
                                 "EO3: a composite primary key of \(label) passes validate()")
        }
    }

    func test_EO3_aModelDeclaredWithAnEmptyKeyStillHasAKey() throws {
        let model = Model("Tag").field("a", .integer()).primaryKey()
        guard (try? CreateModel(model: model).validate()) != nil else {
            return
        }
        _ = try apply("eo3", [CreateModel(model: model)])
        let keyColumns = try db.prepare("PRAGMA table_info(\"eo3_tag\")").filter { ($0[5] as? Int64 ?? 0) > 0 }.count
        let sql = try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'eo3_tag'") as? String ?? "missing"
        XCTAssertGreaterThan(keyColumns, 0, "EO3: the model was accepted and its table has no primary key: \(sql)")
    }
}
