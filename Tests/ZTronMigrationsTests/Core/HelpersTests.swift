import XCTest
import SQLite
@testable import ZTronMigrations

class HelpersTests: XCTestCase {
    func test_md5_matchesRFC1321TestSuite() {
        XCTAssertEqual("d41d8cd98f00b204e9800998ecf8427e", MD5.hexDigest([]))
        XCTAssertEqual("0cc175b9c0f1b6a831c399e269772661", MD5.hexDigest(Array("a".utf8)))
        XCTAssertEqual("900150983cd24fb0d6963f7d28e17f72", MD5.hexDigest(Array("abc".utf8)))
        XCTAssertEqual("f96b697d7cb7938d525a2f31aaf161d0", MD5.hexDigest(Array("message digest".utf8)))
        XCTAssertEqual("c3fcd3d76192e4007dfb496cca67e13b",
                       MD5.hexDigest(Array("abcdefghijklmnopqrstuvwxyz".utf8)))
        XCTAssertEqual("57edf4a22be3c955ac49da2e2107b67a", MD5.hexDigest(Array(
            "12345678901234567890123456789012345678901234567890123456789012345678901234567890".utf8)))
    }

    func test_md5_padsAcrossBlockBoundaries() {
        // 55, 56 and 64 bytes exercise the three padding layouts.
        XCTAssertEqual("ef1772b6dff9a122358552954ad0df65", MD5.hexDigest([UInt8](repeating: 97, count: 55)))
        XCTAssertEqual("3b0c8ac703f828b04c6c197006d17218", MD5.hexDigest([UInt8](repeating: 97, count: 56)))
        XCTAssertEqual("014842d480b571495a4a0363793f7367", MD5.hexDigest([UInt8](repeating: 97, count: 64)))
    }

    func test_namesDigest_concatenatesAndTruncates() {
        // hashlib.md5(b"tablecolumn").hexdigest()[:8]
        XCTAssertEqual(String(MD5.hexDigest(Array("tablecolumn".utf8)).prefix(8)),
                       namesDigest(["table", "column"], length: 8))
        XCTAssertEqual(6, namesDigest(["a"], length: 6).count)
    }

    func test_quoteValue_rendersEachBindingType() {
        XCTAssertEqual("NULL", quoteValue(nil))
        XCTAssertEqual("1", quoteValue(true))
        XCTAssertEqual("0", quoteValue(false))
        XCTAssertEqual("42", quoteValue(Int64(42)))
        XCTAssertEqual("-7", quoteValue(-7))
        XCTAssertEqual("1.5", quoteValue(1.5))
        XCTAssertEqual("'it''s'", quoteValue("it's"))
        XCTAssertEqual("X'000fff'", quoteValue(Blob(bytes: [0, 15, 255])))
    }

    func test_quoteValue_returnsNilForUnsupportedBinding() {
        struct Strange: Binding {}
        XCTAssertNil(quoteValue(Strange()))
    }

    func test_pythonRepr_quotesLikePython() {
        XCTAssertEqual("'abc'", pythonRepr("abc"))
        XCTAssertEqual("\"it's\"", pythonRepr("it's"))
        XCTAssertEqual("'say \"hi\"'", pythonRepr("say \"hi\""))
        XCTAssertEqual("'it\\'s \"x\"'", pythonRepr("it's \"x\""))
        XCTAssertEqual("'a\\\\b\\n\\r\\t'", pythonRepr("a\\b\n\r\t"))
        XCTAssertEqual("['a', 'b']", pythonRepr(["a", "b"]))
    }

    func test_pythonLess_comparesByCodePoint() {
        XCTAssertTrue(pythonLess("B", "a"))
        XCTAssertTrue(pythonLess("a", "ab"))
        XCTAssertFalse(pythonLess("b", "a"))
        XCTAssertFalse(pythonLess("a", "a"))
    }

    func test_pythonCapitalized_titlesAWord() {
        XCTAssertEqual("Gallery", pythonCapitalized("gALLERY"))
        XCTAssertEqual("", pythonCapitalized(""))
    }

    func test_join_keepsTemplatesAndBindingsInOrder() {
        let joined = join([SQLite.Expression<Void>("a = ?", [1]), SQLite.Expression<Void>("b = ?", ["x"])],
                          separator: " AND ")
        XCTAssertEqual("a = ? AND b = ?", joined.template)
        XCTAssertEqual("a = 1 AND b = 'x'", SQLFragment(joined).sql)
    }

    func test_quoteName_usesTheLibrarysQuoting() {
        XCTAssertEqual("\"GALLERY\"", quoteName("GALLERY"))
        XCTAssertEqual("\"a\"\"b\"", quoteName("a\"b"))
        XCTAssertEqual("\"a\"", column("a").template)
        XCTAssertEqual("NOT NULL", keyword("NOT NULL").template)
    }
}

class MigrationKeyTests: XCTestCase {
    func test_key_ordersLikeAPythonTuple() {
        let keys = [MigrationKey("b", "0001"), MigrationKey("a", "0002"), MigrationKey("a", "0001"),
                    MigrationKey("B", "0001")]
        XCTAssertEqual(["B.0001", "a.0001", "a.0002", "b.0001"], keys.sorted().map(\.description))
    }

    func test_key_describesItselfAsDjangoDoes() {
        XCTAssertEqual("ztron.0001_initial", MigrationKey("ztron", "0001_initial").description)
        XCTAssertEqual("('ztron', '0001_initial')", MigrationKey("ztron", "0001_initial").tupleDescription)
    }

    func test_step_describesItsDirection() {
        let key = MigrationKey("ztron", "0001_initial")
        XCTAssertEqual("Apply ztron.0001_initial", MigrationStep(key, backwards: false).description)
        XCTAssertEqual("Unapply ztron.0001_initial", MigrationStep(key, backwards: true).description)
    }

    func test_target_knowsItsApp() {
        XCTAssertEqual("ztron", MigrationTarget.migration(MigrationKey("ztron", "0001")).app)
        XCTAssertEqual("guides", MigrationTarget.zero(app: "guides").app)
    }

    func test_modelKey_lowercasesAndOrders() {
        XCTAssertEqual(ModelKey("ztron", "Gallery"), ModelKey("ztron", "gallery"))
        XCTAssertEqual("ztron.gallery", ModelKey("ztron", "Gallery").description)
        XCTAssertTrue(ModelKey("a", "z") < ModelKey("b", "a"))
        XCTAssertTrue(ModelKey("a", "a") < ModelKey("a", "b"))
    }
}

class MigrationErrorTests: XCTestCase {
    func test_error_describesItselfWithItsMessage() {
        let key = MigrationKey("ztron", "0001_initial")
        let errors: [MigrationError] = [
            .ambiguity("m"), .badMigration("m"), .circularDependency("m"), .inconsistentHistory("m"),
            .invalidBases("m"), .irreversible("m"), .nodeNotFound("m", node: key), .schemaMissing("m"),
            .invalidPlan("m"), .command("m"), .notSupported("m"), .integrity("m"), .binding("m"),
            .typeMismatch("m"), .unresolvedRelation("m"), .invalid("m")
        ]
        for error in errors {
            XCTAssertEqual("m", error.description)
        }
    }

    func test_error_commandCarriesAnExitCode() {
        guard case .command(_, let code) = MigrationError.command("m") else { return XCTFail("not a command error") }
        XCTAssertEqual(1, code)
        XCTAssertNotEqual(MigrationError.command("m"), MigrationError.command("m", exitCode: 3))
    }

    func test_error_dependentObjectNamesTheObjectAndColumn() {
        XCTAssertEqual(
            "trigger t refers to column 'position', which this migration renames or removes. " +
                "Delete it before the change and create it again afterwards.",
            MigrationError.dependentObjectNeedsRewrite(object: "trigger t", column: "position").description
        )
    }
}
