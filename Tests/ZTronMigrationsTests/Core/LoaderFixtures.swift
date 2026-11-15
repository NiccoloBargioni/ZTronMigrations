import XCTest
import SQLite
@testable import ZTronMigrations

// Test-only operations for the graph, recorder and loader tests. They change the state the way the
// real operations will, and do nothing to a database.

/// Adds a model to the state.
struct StubCreateModel: MigrationOperation, Equatable {
    var model: Model

    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        state.setModel(model.with { $0.appLabel = appLabel })
    }

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func describe() -> String { "Create model \(model.name)" }
}

/// Removes a model from the state.
struct StubDeleteModel: MigrationOperation, Equatable {
    var name: String

    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        _ = try state.model(appLabel, name)
        state.dropModel(ModelKey(appLabel, name))
    }

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func describe() -> String { "Delete model \(name)" }
}

/// Adds a field to a model of the state, or removes it when `field` is `nil`.
struct StubAlterFields: MigrationOperation, Equatable {
    var modelName: String
    var name: String
    var field: Field?

    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        var model = try state.model(appLabel, modelName)
        model.fields[name] = field
        state.setModel(model)
    }

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func describe() -> String { "Alter field \(name) on \(modelName)" }
}

/// Fails the checks a registry runs on every operation.
struct StubInvalid: MigrationOperation, Equatable {
    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {}

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {}

    func describe() -> String { "Invalid" }

    func validate() throws {
        throw MigrationError.badMigration("StubInvalid is not a valid operation.")
    }
}

extension Migration {
    /// A copy that creates a model with the named fields, the first of which is its key.
    func creating(_ name: String, _ fields: String...) -> Migration {
        var model = Model(name)
        for (index, field) in fields.enumerated() {
            model = model.field(field, index == 0 ? .auto() : Field(String.self))
        }
        return appending(StubCreateModel(model: model))
    }
}

/// The fixtures of Django's loader tests, as migrators.
enum LoaderFixtures {
    // tests/migrations/test_migrations
    static let basic = Migrator()
        .app("migrations",
             Migration("0001_initial").initial()
                .creating("Author", "id", "name", "slug", "age", "silly_field")
                .creating("Tribble", "id", "fluffy"),
             Migration("0002_second").after("0001_initial")
                .appending(StubDeleteModel(name: "Tribble"))
                .appending(StubAlterFields(modelName: "Author", name: "silly_field", field: nil))
                .appending(StubAlterFields(modelName: "Author", name: "rating", field: .integer()))
                .creating("Book", "id", "author"))

    // tests/migrations/test_migrations_squashed
    static let squashed = Migrator()
        .app("migrations",
             Migration("0001_initial"),
             Migration("0001_squashed_0002").replacing("0001_initial", "0002_second"),
             Migration("0002_second").after("0001_initial"))

    // tests/migrations/test_migrations_squashed_complex, and with `erroneous` the same without the
    // replaced migrations 3, 4 and 5: tests/migrations/test_migrations_squashed_erroneous
    static func squashedComplex(erroneous: Bool = false) -> Migrator {
        let replaced = [
            Migration("3_auto").after("2_auto"),
            Migration("4_auto").after("3_auto"),
            Migration("5_auto").after("4_auto")
        ]
        return Migrator()
            .app("migrations",
                 Migration("1_auto"),
                 Migration("2_auto").after("1_auto"),
                 Migration("3_squashed_5").after("2_auto").replacing("3_auto", "4_auto", "5_auto"),
                 Migration("6_auto").after("5_auto"),
                 Migration("7_auto").after("6_auto"))
            .app("migrations", erroneous ? [] : replaced)
    }

    // tests/migrations/test_migrations_squashed_complex_multi_apps, and with `referencingSquashed`
    // tests/migrations/test_migrations_squashed_ref_squashed, where app1's squash depends on app2's
    // squash and app1's 4_auto on app1's squash.
    static func squashedMultiApps(referencingSquashed: Bool = false) -> Migrator {
        Migrator()
            .app("app1",
                 Migration("1_auto"),
                 Migration("2_auto").after("1_auto"),
                 Migration("2_squashed_3").after("1_auto")
                    .after("app2", referencingSquashed ? "1_squashed_2" : "2_auto")
                    .replacing("2_auto", "3_auto"),
                 Migration("3_auto").after("2_auto").after("app2", "2_auto"),
                 Migration("4_auto").after(referencingSquashed ? "2_squashed_3" : "3_auto"))
            .app("app2",
                 Migration("1_auto").after("app1", "1_auto"),
                 Migration("1_squashed_2").after("app1", "1_auto").replacing("1_auto", "2_auto"),
                 Migration("2_auto").after("1_auto"))
    }
}

extension MigrationTestCase {
    /// The statements the trace hook saw since the last reset that read without writing.
    var readStatements: [String] {
        executed.filter { $0.hasPrefix("SELECT") }
    }
}
