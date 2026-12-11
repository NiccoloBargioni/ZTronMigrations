import SQLite
@testable import ZTronMigrations

/// GALLERY and LOG, the view `names` over GALLERY, an INSTEAD OF trigger on `names`, the view `summary`
/// over `names`, and a trigger on LOG that writes into `names`: everything SQLite drops with `names`,
/// or cannot keep while `names` is gone.
enum ViewDependents {
    static let galleries = Table("GALLERY"), logs = Table("LOG"), names = Table("names")
    static let title = SQLite.Expression<String>("title"), message = SQLite.Expression<String>("message")

    static var gallery: Model {
        Model("Gallery").table("GALLERY").field("title", .char(40))
    }

    /// GALLERY with a wider title, which the editor applies by rebuilding the table.
    static var wideGallery: Model {
        Model("Gallery").table("GALLERY").field("title", .char(80))
    }

    static var log: Model {
        Model("Log").table("LOG").field("message", .char(40))
    }

    static func namesSQL(changed: Bool = false) -> String {
        View("names").create(changed ? galleries.select(title).filter(title != "") : galleries.select(title))
    }

    static var summarySQL: String {
        View("summary").create(names.select(title))
    }

    static var namesInsert: String {
        View("names").createTrigger("names_insert", insteadOf: .insert) { galleries.insert(title <- NEW[title]) }
    }

    static var logNames: String {
        logs.createTrigger("log_names", .after, .insert) { names.insert(title <- NEW[message]) }
    }

    /// One migration that creates all of it.
    static var initial: Migration {
        Migration("0001_initial").initial()
            .createModel(gallery).createModel(log)
            .createView("names", namesSQL(), dependsOn: ["Gallery"])
            .createView("summary", summarySQL, dependsOn: ["Gallery"])
            .createTrigger("names_insert", on: "names", namesInsert)
            .createTrigger("log_names", on: "Log", logNames)
    }

    /// The declarations of `initial`, with `names` changed or not, GALLERY as given, and more models.
    static func declared(_ history: Migrator, gallery: Model = gallery, namesChanged: Bool = false,
                         adding more: Model...) -> Migrator {
        history.models("ztron", [gallery, log] + more)
            .view("ztron", "names", namesSQL(changed: namesChanged), dependsOn: ["Gallery"])
            .view("ztron", "summary", summarySQL, dependsOn: ["Gallery"])
            .trigger("ztron", "names_insert", on: "names", namesInsert)
            .trigger("ztron", "log_names", on: "Log", logNames)
    }
}
