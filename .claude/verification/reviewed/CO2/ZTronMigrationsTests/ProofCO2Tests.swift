import XCTest
import SQLite
@testable import ZTronMigrations

// CO2 (merged with EO3): `Model.validate()`, which `validate()` and every verb run for each
// `CreateModel`, skips checks that the package applies elsewhere or promises. Documentation/Index.md:
// "`validate()` also rejects ... a foreign key constraint whose column lists differ in length", and
// design section 2.4: "All validation that Django performs in constructors ... throws
// `MigrationError.badMigration` with Django's message" (Django 6.1.3: `Index.__init__`, and
// `CompositePrimaryKey.__init__`, which refuses no field, a repeated field and a single field).
final class ProofCO2Tests: MigrationTestCase {
    private func migrator(_ model: Model) -> Migrator {
        Migrator().app("a", Migration("0001_initial").initial().createModel(model))
    }

    private func validationError(_ model: Model) -> MigrationError? {
        do {
            try migrator(model).validate()
            return nil
        } catch {
            return error as? MigrationError
        }
    }

    func test_CO2_validateRejectsAForeignKeyConstraintWhoseColumnListsDiffer() {
        let model = Model("A")
            .field("x", Field(Int.self))
            .field("y", Field(Int.self))
            .foreignKey("fk", ["x", "y"], references: "self", ["x"])
        XCTAssertNotNil(validationError(model), "CO2: validate() accepts a foreign key constraint of 2 columns referencing 1")
    }

    func test_CO2_validateRejectsAnIndexWithoutFieldsOrExpressions() {
        let model = Model("A").field("x", Field(Int.self)).index(Index("a_ix", on: [String]()))
        XCTAssertEqual(.badMigration("At least one field or expression is required to define an index."), validationError(model),
                       "CO2: validate() accepts an index with no field and no expression")
    }

    func test_CO2_validateRejectsACompositePrimaryKeyWithoutFields() {
        let model = Model("A").field("p", Field(Int.self)).primaryKey()
        XCTAssertEqual(.badMigration("CompositePrimaryKey args must be unique strings."), validationError(model),
                       "CO2: validate() accepts a primary key of no fields")
        XCTAssertThrowsError(try migrator(model).migrate(db),
                             "CO2: migrate created a table without a primary key: \((try? schemaSnapshot()) ?? [])")
    }

    func test_CO2_validateRejectsACompositePrimaryKeyWithOneField() {
        let model = Model("A").field("p", Field(Int.self)).primaryKey("p")
        XCTAssertEqual(.badMigration("CompositePrimaryKey must include at least two fields."), validationError(model),
                       "CO2: validate() accepts a composite primary key of one field")
    }

    // From EO3: SQLite takes `PRIMARY KEY ("p", "p")` as a key on "p" alone.
    func test_CO2_validateRejectsACompositePrimaryKeyThatNamesAFieldTwice() {
        let model = Model("A").field("p", Field(Int.self)).field("q", Field(Int.self)).primaryKey("p", "p")
        XCTAssertEqual(.badMigration("CompositePrimaryKey args must be unique strings."), validationError(model),
                       "CO2: validate() accepts a composite primary key that names a field twice")
    }
}
