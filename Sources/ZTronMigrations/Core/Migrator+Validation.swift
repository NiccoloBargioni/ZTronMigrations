extension Migrator {
    /// Checks the declarations without a database.
    ///
    /// Declaring never throws, so this is where mistakes surface: a duplicate field, an unnamed
    /// index, a migration registered twice, a dependency on a migration that does not exist, a cycle
    /// among the dependencies, an operation that does not fit the state the earlier migrations
    /// leave behind. Every verb performs the same checks before it touches a database; calling
    /// `validate()` from a unit test finds the mistakes before the app runs.
    ///
    /// - Throws: `MigrationError` describing the first mistake found.
    public func validate() throws {
        let loader = try MigrationLoader(self, connection: nil)
        _ = try loader.projectState()
    }

    /// The registration errors Python cannot have, and the checks Django performs in constructors.
    ///
    /// Django finds migrations on disk and fails while importing a broken one. Here migrations are
    /// registered, so the registry is where those failures become `MigrationError.badMigration`.
    package func validateDeclarations() throws {
        // The fork renders DDL with a compiler that takes every `?` for a placeholder.
        guard !historyTableName.isEmpty, !historyTableName.contains("?") else {
            throw MigrationError.badMigration(
                "The history table name \(pythonRepr(historyTableName)) must not be empty or contain '?'."
            )
        }
        for app in apps {
            guard !app.label.isEmpty else {
                throw MigrationError.badMigration("An app is registered with an empty label.")
            }
            try validateModels(of: app)
            try validateMigrations(of: app)
        }
    }

    private func validateModels(of app: App) throws {
        var names = Set<String>()
        for model in app.models {
            try model.validate()
            guard names.insert(model.nameLower).inserted else {
                throw MigrationError.badMigration(
                    "Conflicting \(pythonRepr(model.nameLower)) models in application \(pythonRepr(app.label))."
                )
            }
        }
    }

    private func validateMigrations(of app: App) throws {
        var names = Set<String>()
        for migration in app.migrations ?? [] {
            guard let first = migration.name.first else {
                throw MigrationError.badMigration("A migration of app \(pythonRepr(app.label)) has an empty name.")
            }
            // Django skips such files silently; a registry cannot skip silently.
            guard first != "_", first != "~" else {
                throw MigrationError.badMigration(
                    "Migration \(migration) has a name that starts with '_' or '~', which Django does not load."
                )
            }
            guard names.insert(migration.name).inserted else {
                throw MigrationError.badMigration("Migration \(migration) is registered more than once.")
            }
            for case .swappable(let setting) in migration.dependencies where swappableDependency(setting) == nil {
                throw MigrationError.badMigration(
                    "Migration \(migration) depends on the swappable setting \(pythonRepr(setting)), " +
                        "which was never given to swappable(_:_:)."
                )
            }
            for operation in migration.operationList.list {
                try operation.validate()
            }
        }
    }

    /// What Django's `load_disk` finds: every app that has migrations, in registration order, each
    /// with its migrations sorted by name.
    package var registeredMigrations: [(app: String, migrations: [Migration])] {
        apps.compactMap { app in
            app.migrations.map { migrations in
                (app.label, migrations.sorted { pythonLess($0.name, $1.name) })
            }
        }
    }

    /// The labels of the apps registered without migrations, in registration order.
    package var unmigratedAppLabels: [String] {
        apps.filter { $0.migrations == nil }.map(\.label)
    }

    // Django: django.db.migrations.migration.swappable_dependency
    /// The first migration of the app that provides the model of a swappable setting, or `nil` for a
    /// setting nobody set.
    package func swappableDependency(_ setting: String) -> MigrationKey? {
        routing.swappables[setting].map { model in
            MigrationKey(String(model.prefix { $0 != "." }), "__first__")
        }
    }

    /// The migrations a migration depends on, with its swappable dependencies resolved.
    package func dependencyKeys(of migration: Migration) -> [MigrationKey] {
        migration.dependencies.compactMap { dependency in
            switch dependency {
            case .migration(let key):
                key
            case .swappable(let setting):
                swappableDependency(setting)
            }
        }
    }
}
