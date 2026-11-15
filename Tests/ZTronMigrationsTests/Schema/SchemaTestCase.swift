import XCTest
import SQLite
@testable import ZTronMigrations

/// The base class of the schema editor tests: Django's test models, and what the tests read back
/// from the database.
class SchemaTestCase: MigrationTestCase {
    /// A column as `PRAGMA table_xinfo` reports it.
    struct Column: Equatable {
        var name: String

        /// The declared type in lower case: newer SQLite versions report the standard type names in
        /// upper case, whatever the statement said.
        var type: String
        var notNull: Bool
        var defaultValue: String?
        var primaryKey: Int
        var hidden: Int
    }

    // MARK: - Django's test models

    /// `schema.Author`
    var author: Model {
        model("Author")
            .field("id", .auto())
            .field("name", .char(255))
            .field("height", .positiveInteger().null().blank())
            .field("weight", .integer().null().blank())
    }

    /// `schema.Book`
    var book: Model {
        model("Book")
            .field("id", .auto())
            .field("author", .foreignKey("Author").onDelete(.cascade))
            .field("title", .char(100).indexed())
            .field("pub_date", .dateTime())
    }

    /// `schema.Tag`
    var tag: Model {
        model("Tag")
            .field("id", .auto())
            .field("title", .char(255))
            .field("slug", .slug().unique())
    }

    /// `schema.Node`, with a foreign key to itself.
    var node: Model {
        model("Node")
            .field("node_id", .auto())
            .field("parent", .foreignKey("self").null().blank().onDelete(.cascade))
    }

    /// Starts a model of app `schema`.
    func model(_ name: String, app: String = "schema") -> Model {
        Model(name).with { $0.appLabel = app }
    }

    /// A state that holds the given models.
    func state(_ models: Model...) -> ProjectState {
        ProjectState(models: models)
    }

    // MARK: - Editing

    /// Runs `block` in a schema editor session.
    @discardableResult
    func edit<T>(atomic: Bool = true, _ block: (SchemaEditor) throws -> T) throws -> T {
        try db.schemaEditor(atomic: atomic, block)
    }

    /// Creates the tables of the given models in one session.
    func create(_ models: Model...) throws {
        let state = ProjectState(models: models)
        try edit { editor in
            for model in models {
                try editor.createModel(model, in: state)
            }
        }
    }

    /// The statements seen so far that change the schema or copy rows: no pragmas, no reads, no
    /// transaction control.
    var statements: [String] {
        executed.filter { statement in
            ["CREATE ", "ALTER ", "DROP ", "INSERT ", "UPDATE "].contains { statement.hasPrefix($0) }
        }
    }

    /// The statements a block executes that change the schema or copy rows.
    func statements(_ block: () throws -> Void) rethrows -> [String] {
        resetTrace()
        try block()
        return statements
    }

    /// The statements a session collects instead of executing.
    func collected(_ block: (SchemaEditor) throws -> Void) throws -> [String] {
        let editor = try db.schemaEditor(collectSQL: true) { editor -> SchemaEditor in
            try block(editor)
            return editor
        }
        return editor.collectedSQL
    }

    // MARK: - Reading the schema

    /// The columns of a table, hidden ones included.
    func columns(_ table: String) throws -> [Column] {
        try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))").map { row in
            Column(name: row[1] as? String ?? "", type: (row[2] as? String ?? "").lowercased(), notNull: row[3] as? Int64 == 1,
                   defaultValue: row[4] as? String, primaryKey: Int(row[5] as? Int64 ?? 0),
                   hidden: Int(row[6] as? Int64 ?? 0))
        }
    }

    /// The column of a table with this name.
    func column(_ table: String, _ name: String) throws -> Column {
        try XCTUnwrap(columns(table).first { $0.name == name }, "no column \(name) in \(table)")
    }

    /// The statement that created an object.
    func sql(of name: String) throws -> String {
        try XCTUnwrap(db.scalar("SELECT sql FROM sqlite_master WHERE name = ?", name) as? String, "no object \(name)")
    }

    /// The indexes of a table that were created with `CREATE INDEX`, by name, with their statements.
    func indexes(_ table: String) throws -> [String: String] {
        var result = [String: String]()
        for row in try db.prepare("SELECT name, sql FROM sqlite_master WHERE type = 'index' AND tbl_name = ? " +
                                  "AND sql IS NOT NULL", table) {
            result[row[0] as? String ?? ""] = row[1] as? String ?? ""
        }
        return result
    }

    /// The foreign keys of a table as `from -> table.to`, sorted.
    func foreignKeys(_ table: String) throws -> [String] {
        try db.prepare("PRAGMA foreign_key_list(\(quoteName(table)))").map { row in
            "\(row[3] as? String ?? "?") -> \(row[2] as? String ?? "?").\(row[4] as? String ?? "?")"
        }.sorted()
    }

    /// The names of the triggers and views, sorted.
    func triggersAndViews() throws -> [String] {
        try db.prepare("SELECT name FROM sqlite_master WHERE type IN ('trigger', 'view') ORDER BY name")
            .compactMap { $0[0] as? String }
    }
}
