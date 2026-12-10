import Foundation
import SQLite

/// Everything an app declares about its schema history, and the verbs that act on a database.
///
///     let migrator = Migrator()
///         .app("ztron", ZTronSchema.initial, ZTronSchema.galleryRating)
///         .historyTable("django_migrations")
///
///     try migrator.migrate(db)                       // manage.py migrate
///     try migrator.fakeInitial().migrate(db)         // manage.py migrate --fake-initial
///     try migrator.migrate(db, "ztron", to: "0001")  // manage.py migrate ztron 0001
///
/// A migrator is a value, built by chaining; every call returns a copy. It replaces Django's
/// `INSTALLED_APPS`, `MIGRATION_MODULES`, settings and management commands. Declaring never throws:
/// mistakes are reported by the first verb, or by `validate()`.
public struct Migrator: Sendable {
    /// One registered app. Django: `AppConfig`.
    package struct App: Sendable {
        package var label: String

        /// The app's migrations, or `nil` for an app without migrations.
        package var migrations: [Migration]?

        /// The current schema, as the client declares it.
        package var models: [Model] = []
        package var triggers: [TriggerState] = []
        package var views: [ViewState] = []

        package init(label: String, migrations: [Migration]?) {
            self.label = label
            self.migrations = migrations
        }
    }

    /// The registered apps, in registration order. Django: `INSTALLED_APPS`.
    package var apps: [App] = []

    /// The name of the table that records applied migrations.
    package var historyTableName = "ztron_migrations"

    package var routing = MigrationRouting()
    package var foreignKeyCheckScope = ForeignKeyCheck.full
    package var observers: [any MigrationObserver] = []
    package var output: (any MigrationOutput)?
    package var verbosity = 0
    package var isFake = false
    package var isFakeInitial = false
    package var syncsUnmigratedApps = false

    /// What the typed declarations could not lower, in the order they were made. `validateDeclarations()`
    /// throws the first one.
    package var issues: [String] = []

    /// The references the typed `swappable(_:_:app:)` lowered to, in call order. `validate()` looks
    /// their models up.
    package var typedSwappables: [String] = []

    /// The time source for history rows and generated names. Tests replace it.
    package var now: @Sendable () -> Date = { Date() }

    /// Finds the apps whose declared models differ from what their migrations produce, given the
    /// state the migrations lead to and the declared state.
    ///
    /// `migrate` prints Django's "changes that are not yet reflected in a migration" hint with it.
    /// The autodetector lives in the authoring product, which installs this; without it the hint
    /// is skipped.
    package var changeDetector: (@Sendable (_ migrated: ProjectState, _ declared: ProjectState) throws -> [String])?

    /// Creates a migrator with no apps.
    public init() {}

    package func with(_ change: (inout Migrator) -> Void) -> Migrator {
        var copy = self
        change(&copy)
        return copy
    }

    /// The registered app with this label.
    package func app(labelled label: String) -> App? {
        apps.first { $0.label == label }
    }

    private mutating func edit(_ label: String, migrated: Bool, _ change: (inout App) -> Void) {
        if let index = apps.firstIndex(where: { $0.label == label }) {
            if migrated, apps[index].migrations == nil {
                apps[index].migrations = []
            }
            change(&apps[index])
        } else {
            var app = App(label: label, migrations: migrated ? [] : nil)
            change(&app)
            apps.append(app)
        }
    }
}

// MARK: - Declaring apps

extension Migrator {
    /// Registers an app and its migrations. Calling it again for the same label adds migrations.
    ///
    /// - Parameters:
    ///   - label: The app's label, which is the `app` column of the history table.
    ///   - migrations: The app's migrations, in any order.
    /// - Returns: A copy of the migrator.
    public func app(_ label: String, _ migrations: Migration...) -> Migrator {
        app(label, migrations)
    }

    /// Registers an app and its migrations. Calling it again for the same label adds migrations.
    ///
    /// - Parameters:
    ///   - label: The app's label, which is the `app` column of the history table.
    ///   - migrations: The app's migrations, in any order.
    /// - Returns: A copy of the migrator.
    public func app(_ label: String, _ migrations: [Migration]) -> Migrator {
        with {
            $0.edit(label, migrated: true) { app in
                app.migrations = (app.migrations ?? []) + migrations.map { $0.bound(to: label) }
            }
        }
    }

    /// Registers an app that has no migrations. Its declared models are created by
    /// `syncingUnmigrated()`, without history rows. Django: an app without a migrations module.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - models: The app's tables.
    /// - Returns: A copy of the migrator.
    public func unmigrated(_ label: String, _ models: Model...) -> Migrator {
        with {
            $0.edit(label, migrated: false) { app in
                app.models += models.map { model in model.with { $0.appLabel = label } }
            }
        }
    }

    /// Declares the current schema of an app: what its tables look like after every migration ran.
    ///
    /// The authoring product compares this with the state the migrations produce and writes the
    /// migration that closes the gap. An app that only applies hand-written migrations does not need it.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - models: The app's tables.
    /// - Returns: A copy of the migrator.
    public func models(_ label: String, _ models: Model...) -> Migrator {
        self.models(label, models)
    }

    /// Declares the current schema of an app: what its tables look like after every migration ran.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - models: The app's tables.
    /// - Returns: A copy of the migrator.
    public func models(_ label: String, _ models: [Model]) -> Migrator {
        with {
            $0.edit(label, migrated: true) { app in
                app.models += models.map { model in model.with { $0.appLabel = label } }
            }
        }
    }

    /// Declares a trigger of the current schema.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The trigger's name.
    ///   - model: The model the trigger is on, as `"app.Model"` or a bare name of the same app.
    ///   - sql: The `CREATE TRIGGER` statement, as returned by the fork's `createTrigger`.
    ///   - dependsOn: The models the trigger body touches. Used to order generated operations.
    /// - Returns: A copy of the migrator.
    public func trigger(_ label: String, _ name: String, on model: String, _ sql: String,
                        dependsOn: [String] = []) -> Migrator {
        with {
            $0.edit(label, migrated: true) { app in
                app.triggers.append(TriggerState(app: label, name: name, model: model, sql: sql, dependsOn: dependsOn))
            }
        }
    }

    /// Declares a view of the current schema.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The view's name.
    ///   - sql: The `CREATE VIEW` statement, as returned by the fork's `View.create`.
    ///   - dependsOn: The models the view selects from. Used to order generated operations.
    /// - Returns: A copy of the migrator.
    public func view(_ label: String, _ name: String, _ sql: String, dependsOn: [String] = []) -> Migrator {
        with {
            $0.edit(label, migrated: true) { app in
                app.views.append(ViewState(app: label, name: name, sql: sql, dependsOn: dependsOn))
            }
        }
    }
}

// MARK: - Environment

extension Migrator {
    /// Names the table that records applied migrations. The default is `ztron_migrations`.
    ///
    /// The table has the columns and formats of Django's, so `django_migrations` makes the file
    /// readable by Django and the reverse.
    ///
    /// - Parameter name: The table name.
    /// - Returns: A copy of the migrator.
    public func historyTable(_ name: String) -> Migrator {
        with { $0.historyTableName = name }
    }

    /// Names the database being migrated, for routers. The default is `default`.
    ///
    /// - Parameter alias: The alias routers receive.
    /// - Returns: A copy of the migrator.
    public func databaseAlias(_ alias: String) -> Migrator {
        with { $0.routing.alias = alias }
    }

    /// Adds a router. Routers are asked in the order they were added.
    ///
    /// - Parameter router: Decides which models are migrated on which database.
    /// - Returns: A copy of the migrator.
    public func router(_ router: any MigrationRouter) -> Migrator {
        with { $0.routing.routers.append(router) }
    }

    /// States which model fills a swappable slot. Django: a setting such as `AUTH_USER_MODEL`.
    ///
    /// - Parameters:
    ///   - setting: The name models and migrations refer to.
    ///   - model: The model, as `"app.Model"`. An empty model swaps no model out, as an empty setting
    ///     does in Django.
    /// - Returns: A copy of the migrator.
    public func swappable(_ setting: String, _ model: String) -> Migrator {
        with { $0.routing.swappables[setting] = model }
    }

    /// Chooses how much of the database is checked for foreign key violations after each migration.
    ///
    /// - Parameter scope: `.full` (the default, as in Django) or `.affectedTables`.
    /// - Returns: A copy of the migrator.
    public func foreignKeyCheck(_ scope: ForeignKeyCheck) -> Migrator {
        with { $0.foreignKeyCheckScope = scope }
    }

    /// Adds an observer of progress.
    ///
    /// - Parameter observer: Receives every `MigrationEvent`.
    /// - Returns: A copy of the migrator.
    public func observer(_ observer: any MigrationObserver) -> Migrator {
        with { $0.observers.append(observer) }
    }

    /// Prints what Django's commands print.
    ///
    /// - Parameters:
    ///   - output: Where the text goes.
    ///   - verbosity: `0` prints nothing, `1` what `manage.py` prints by default, `2` and `3` more.
    /// - Returns: A copy of the migrator.
    public func output(_ output: any MigrationOutput, verbosity: Int = 1) -> Migrator {
        with {
            $0.output = output
            $0.verbosity = verbosity
        }
    }
}

// MARK: - Modes

extension Migrator {
    /// Records migrations as applied or unapplied without touching the schema. Django: `--fake`.
    ///
    /// - Returns: A copy of the migrator.
    public func fake() -> Migrator {
        with { $0.isFake = true }
    }

    /// Records an initial migration as applied when its tables already exist. Django: `--fake-initial`.
    ///
    /// - Returns: A copy of the migrator.
    public func fakeInitial() -> Migrator {
        with { $0.isFakeInitial = true }
    }

    /// Also creates the tables of apps registered with `unmigrated(_:_:)`. Django: `--run-syncdb`.
    ///
    /// - Returns: A copy of the migrator.
    public func syncingUnmigrated() -> Migrator {
        with { $0.syncsUnmigratedApps = true }
    }
}

/// How much of the database is checked for foreign key violations after a migration.
public enum ForeignKeyCheck: Sendable {
    /// The whole database, as Django does.
    case full

    /// Only the tables a migration created, remade or altered, and the tables that refer to them.
    /// Falls back to `full` for a migration that runs SQL or Swift code.
    case affectedTables
}
