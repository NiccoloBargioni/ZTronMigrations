import XCTest
import SQLite
@testable import ZTronMigrations

/// The expected names were computed with Django's `Index.set_name_with_model`.
class IndexNamingTests: XCTestCase {
    private let book = stateModel("model_indexes", "Book", [
        "title": .char(50), "author": .char(50), "pages": Field.integer().column("page_count")
    ])

    private func name(_ index: Index, _ model: Model) throws -> String {
        var index = index
        try index.setName(with: model)
        return index.name
    }

    // Django: tests/model_indexes/tests.py, SimpleIndexesTests.test_name_auto_generation
    func test_setName_generatesANameFromTableColumnsAndDigest() throws {
        XCTAssertEqual("model_index_author_0f5565_idx", try name(Index("", on: "author"), book))
        // '-' for DESC columns should be accounted for in the index name.
        XCTAssertEqual("model_index_author_708765_idx", try name(Index("", on: "-author"), book))
        // fields may be truncated in the name. db_column is used for naming.
        XCTAssertEqual("model_index_page_co_69235a_idx", try name(Index("", on: "pages"), book))
        XCTAssertEqual("model_index_title_30a6af_idx", try name(Index("", on: "title", "-author"), book))
    }

    func test_setName_usesTheDeclaredTableWithoutItsQuotes() throws {
        let gallery = stateModel("ztron", "Gallery", ["tool": .text(), "position": .integer()])
        XCTAssertEqual("GALLERY_tool_2ec69a_idx", try name(Index("", on: "tool", "-position"), gallery.table("GALLERY")))
        XCTAssertEqual("GALLERY_tool_2ec69a_idx",
                       try name(Index("old", on: "tool", "-position"), gallery.table("\"main\".\"GALLERY\"")))
    }

    func test_setName_replacesALeadingUnderscoreOrDigit() throws {
        let model = stateModel("ztron", "M", ["a": .integer()])
        XCTAssertEqual("Dprivate_a_ee0c32_idx", try name(Index("", on: "a"), model.table("_private")))
        XCTAssertEqual("Dtable_a_521a43_idx", try name(Index("", on: "a"), model.table("1table")))
    }

    func test_setName_findsImplicitColumns() throws {
        let model = stateModel("ztron", "Book", ["author": .foreignKey("Author")]).orderWithRespectTo("author")
        XCTAssertEqual("ztron_book__order_02fa4b_idx", try name(Index("", on: "_order"), model))
        XCTAssertEqual("ztron_book_id_717959_idx", try name(Index("", on: "id"), model))
    }

    func test_setName_reportsWhatItCannotName() {
        assertThrows("Book has no field named 'missing'", try name(Index("", on: "missing"), book))
        assertThrows("An index must be named to use expressions.",
                     try name(Index("", expressions: SQLite.Expression<String>("title").lowercaseString), book))
    }

    func test_setName_refusesASuffixThatMakesTheNameTooLong() throws {
        var index = Index("", on: "author")
        assertThrows("Index too long for multiple database support. Is self.suffix longer than 3 characters?",
                     try index.setName(with: book, suffix: "toolong"))
        XCTAssertEqual("", index.name)
        var short = Index("", on: "a")
        try short.setName(with: stateModel("ztron", "M", ["a": .integer()]).table("t"), suffix: "toolong")
        XCTAssertEqual("t_a_adb186_toolong", short.name)
        XCTAssertEqual("idx", Index.nameSuffix)
        XCTAssertEqual(30, Index.maxNameLength)
    }

    // Django: django.db.backends.utils.split_identifier
    func test_splitIdentifier_separatesNamespaceAndName() {
        XCTAssertEqual("", splitIdentifier("GALLERY").namespace)
        XCTAssertEqual("GALLERY", splitIdentifier("GALLERY").name)
        XCTAssertEqual("GALLERY", splitIdentifier("\"GALLERY\"").name)
        XCTAssertEqual("main", splitIdentifier("\"main\".\"GALLERY\"").namespace)
        XCTAssertEqual("GALLERY", splitIdentifier("\"main\".\"GALLERY\"").name)
        XCTAssertEqual("a\".\"b\".\"c", splitIdentifier("\"a\".\"b\".\"c\"").name)
        XCTAssertEqual("", splitIdentifier("\"a\".\"b\".\"c\"").namespace)
    }
}
