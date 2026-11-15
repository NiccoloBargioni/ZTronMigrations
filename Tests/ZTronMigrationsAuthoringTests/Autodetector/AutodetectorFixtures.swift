import SQLite
@testable import ZTronMigrations

/// The model states of Django's `AutodetectorTests`, under the same names in camel case.
///
/// Left out are the states of features this package does not have: proxies, many-to-many fields,
/// managers, `auto_now` and deconstructible field arguments.
enum Fixture {
    private static func cascade(_ model: String) -> Field {
        .foreignKey(model).onDelete(.cascade)
    }

    static let authorEmpty = autodetectorModel("testapp", "Author", ["id": .auto()])
    static let authorName = autodetectorModel("testapp", "Author", ["id": .auto(), "name": .char(200)])
    static let authorNameNull = autodetectorModel("testapp", "Author", ["id": .auto(), "name": .char(200).null()])
    static let authorNameLonger = autodetectorModel("testapp", "Author", ["id": .auto(), "name": .char(400)])
    static let authorNameRenamed = autodetectorModel("testapp", "Author", ["id": .auto(), "names": .char(200)])
    static let authorNameDefault = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200).default("Ada Lovelace")
    ])
    static let authorNameDbDefault = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200).dbDefault("Ada Lovelace")
    ])
    static let authorWithBiographyNonBlank = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(), "biography": .text()
    ])
    static let authorWithBiographyBlank = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char().blank(), "biography": .text().blank()
    ])
    static let authorWithBook = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "book": cascade("otherapp.Book")
    ])
    static let authorWithBookOrderWrt = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "book": cascade("otherapp.Book")
    ]) { $0.orderWithRespectTo("book") }
    static let authorRenamedWithBook = autodetectorModel("testapp", "Writer", [
        "id": .auto(), "name": .char(200), "book": cascade("otherapp.Book")
    ])
    static let authorWithPublisherString = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "publisher_name": .char(200)
    ])
    static let authorWithPublisher = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "publisher": cascade("testapp.Publisher")
    ])
    static let authorWithUser = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "user": cascade("auth.User")
    ])
    static let authorWithCustomUser = autodetectorModel("testapp", "Author", [
        "id": .auto(), "name": .char(200), "user": cascade("thirdapp.CustomUser")
    ])
    static let authorUnmanaged = autodetectorModel("testapp", "AuthorUnmanaged") {
        $0.unmanaged().inheriting("testapp.author")
    }
    static let authorUnmanagedManaged = autodetectorModel("testapp", "AuthorUnmanaged") { $0.inheriting("testapp.author") }
    static let authorUnmanagedDefaultPk = autodetectorModel("testapp", "Author", ["id": .auto()])
    static let authorUnmanagedCustomPk = autodetectorModel("testapp", "Author", ["pk_field": .integer().primaryKey()])
    static let authorWithOptions = autodetectorModel("testapp", "Author", ["id": .auto()]) {
        $0.option("permissions", [["can_hire", "Can hire"]]).option("verbose_name", "Authi")
    }
    static let authorWithDbTableComment = autodetectorModel("testapp", "Author", ["id": .auto()]) {
        $0.comment("Table comment")
    }
    static let authorWithDbTableOptions = autodetectorModel("testapp", "Author", ["id": .auto()]) { $0.table("author_one") }
    static let authorWithNewDbTableOptions = autodetectorModel("testapp", "Author", ["id": .auto()]) {
        $0.table("author_two")
    }
    static let authorRenamedWithDbTableOptions = autodetectorModel("testapp", "NewAuthor", ["id": .auto()]) {
        $0.table("author_one")
    }
    static let authorRenamedWithNewDbTableOptions = autodetectorModel("testapp", "NewAuthor", ["id": .auto()]) {
        $0.table("author_three")
    }
    static let contract = autodetectorModel("testapp", "Contract", [
        "id": .auto(), "author": cascade("testapp.Author"), "publisher": cascade("testapp.Publisher")
    ])
    static let publisher = autodetectorModel("testapp", "Publisher", ["id": .auto(), "name": .char(100)])
    static let publisherWithAuthor = autodetectorModel("testapp", "Publisher", [
        "id": .auto(), "author": cascade("testapp.Author"), "name": .char(100)
    ])
    static let publisherWithAardvarkAuthor = autodetectorModel("testapp", "Publisher", [
        "id": .auto(), "author": cascade("testapp.Aardvark"), "name": .char(100)
    ])
    static let publisherWithBook = autodetectorModel("testapp", "Publisher", [
        "id": .auto(), "author": cascade("otherapp.Book"), "name": .char(100)
    ])
    static let otherPony = autodetectorModel("otherapp", "Pony", ["id": .auto()])
    static let otherStable = autodetectorModel("otherapp", "Stable", ["id": .auto()])
    static let thirdThing = autodetectorModel("thirdapp", "Thing", ["id": .auto()])
    static let book = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Author"), "title": .char(200)
    ])
    static let bookMigrationsFk = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("migrations.UnmigratedModel"), "title": .char(200)
    ])
    static let bookWithNoAuthorFk = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": .integer(), "title": .char(200)
    ])
    static let bookWithNoAuthor = autodetectorModel("otherapp", "Book", ["id": .auto(), "title": .char(200)])
    static let bookWithAuthorRenamed = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Writer"), "title": .char(200)
    ])
    static let bookWithFieldAndAuthorRenamed = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "writer": cascade("testapp.Writer"), "title": .char(200)
    ])
    static let bookIndexes = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.index(Index("book_title_author_idx", on: "author", "title")) }
    static let bookUnorderedIndexes = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.index(Index("book_author_title_idx", on: "title", "author")) }
    static let bookUniqueTogether = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.uniqueTogether("author", "title") }
    static let bookUniqueTogether2 = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.uniqueTogether("title", "author") }
    static let bookUniqueTogether3 = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "newfield": .integer(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.uniqueTogether("title", "newfield") }
    static let bookUniqueTogether4 = autodetectorModel("otherapp", "Book", [
        "id": .auto(), "newfield2": .integer(), "author": cascade("testapp.Author"), "title": .char(200)
    ]) { $0.uniqueTogether("title", "newfield2") }
    static let attribution = autodetectorModel("otherapp", "Attribution", [
        "id": .auto(), "author": cascade("testapp.Author"), "book": cascade("otherapp.Book")
    ])
    static let edition = autodetectorModel("thirdapp", "Edition", ["id": .auto(), "book": cascade("otherapp.Book")])

    /// Django marks this one as swappable through its base `AbstractBaseUser`; here the model says so.
    static let customUser = autodetectorModel("thirdapp", "CustomUser", ["id": .auto(), "username": .char(255)]) {
        $0.swappable("AUTH_USER_MODEL")
    }
    static let customUserNoInherit = autodetectorModel("thirdapp", "CustomUser", ["id": .auto(), "username": .char(255)])
    static let aardvark = autodetectorModel("thirdapp", "Aardvark", ["id": .auto()])
    static let aardvarkTestapp = autodetectorModel("testapp", "Aardvark", ["id": .auto()])
    static let aardvarkBasedOnAuthor = autodetectorModel("testapp", "Aardvark") { $0.inheriting("testapp.Author") }
    static let aardvarkPkFkAuthor = autodetectorModel("testapp", "Aardvark", [
        "id": .oneToOne("testapp.Author").onDelete(.cascade).primaryKey()
    ])
    static let knight = autodetectorModel("eggs", "Knight", ["id": .auto()])
    static let rabbit = autodetectorModel("eggs", "Rabbit", [
        "id": .auto(), "knight": cascade("eggs.Knight"), "parent": cascade("eggs.Rabbit")
    ]) { $0.uniqueTogether("parent", "knight").index(Index("rabbit_circular_fk_index", on: "parent", "knight")) }
}
