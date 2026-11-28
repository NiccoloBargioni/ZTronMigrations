import XCTest
import SQLite
@testable import ZTronMigrations

/// Documentation/Index.md, Differences from Django (Applying): "SQL that names a column the table does
/// not have is refused when the table or index is written. SQLite would read the quoted name as a
/// string and accept it." Django refuses the same field with a FieldError when it compiles the
/// expression. `addField` checks a generated column only when it remakes the table: a nullable
/// virtual generated column goes through `ALTER TABLE ... ADD COLUMN` unchecked.
final class ProofCS2Tests: MigrationTestCase {
    func test_CS2_addFieldRefusesAGeneratedColumnThatNamesAMissingColumn() throws {
        let typo = SQLite.Expression<String>("nme")
        let migrator = Migrator().app(
            "ztron",
            Migration("0001_initial").initial().createModel(Model("Gallery").field("name", .char(40))),
            Migration("0002_shout").after("0001_initial")
                .addField("Gallery", "shout", .generated(typo.uppercaseString, as: .text(), stored: false).null())
        )
        do {
            try migrator.migrate(db)
            try db.run("INSERT INTO \"ztron_gallery\" (\"name\") VALUES ('andrew')")
            let shout = try db.scalar("SELECT \"shout\" FROM \"ztron_gallery\"")
            XCTFail("CS2: the generated column was added; for name 'andrew' it reads \(String(describing: shout)), " +
                    "because SQLite took \"nme\" for a string")
        } catch let error as MigrationError {
            // Any refusal that names the missing column will do; its wording and quoting are not the promise.
            guard error.description.contains("nme") else {
                return XCTFail("CS2: refused for another reason: \(error)")
            }
        }
        XCTAssertFalse(try columnNames("ztron_gallery").contains("shout"), "CS2: the column was written anyway")
    }
}
