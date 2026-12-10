extension Migrator {
    /// Checks the declarations without a database.
    ///
    /// Declaring never throws, so this is where mistakes surface: a duplicate field, an unnamed
    /// index, what a typed declaration could not read, a migration registered twice, a dependency on
    /// a migration that does not exist, a cycle among the dependencies, an operation that does not fit
    /// the state the earlier migrations leave behind, a foreign key to a model the migrations never
    /// create, a trigger on a name that is no model or view of its app, a typed swappable naming no
    /// such model. The lazy references are resolved in the state of the whole history, as Django
    /// resolves them when it renders a state. Every verb performs the same checks before it touches a
    /// database; calling `validate()` from a unit test finds the mistakes before the app runs.
    ///
    /// - Throws: `MigrationError` describing the first mistake found.
    public func validate() throws {
        let loader = try MigrationLoader(self, connection: nil)
        var state = try loader.projectState()
        // Django: StateApps.__init__, which renders the state and checks its lazy references (D7).
        try state.resolve()
        try validateTypedSwappables(in: state)
        try validateTriggerModels(in: state)
    }

    /// Throws the state's message for a model a typed `swappable(_:_:app:)` named that is neither declared
    /// nor in `state`, the two places `detect_soft_applied` looks (D2).
    private func validateTypedSwappables(in state: ProjectState) throws {
        for reference in typedSwappables {
            let key = resolveRelation(reference, app: "", model: "")
            let declared = app(labelled: key.app)?.models.contains { $0.nameLower == key.name } ?? false
            guard declared || state.renderedModel(key) != nil else {
                throw MigrationError.badMigration(ProjectState.missingModel(key.app, key.name).description)
            }
        }
    }

    /// Throws the state's message for a trigger, declared or in `state`, typed or String, whose model is
    /// neither a model nor a view of its app, declared or in `state` (D2).
    private func validateTriggerModels(in state: ProjectState) throws {
        for trigger in state.triggers + apps.flatMap(\.triggers) {
            let key = resolveRelation(trigger.model, app: trigger.app, model: trigger.model)
            let declared = app(labelled: key.app).map { $0.models.map(\.name) + $0.views.map(\.name) } ?? []
            let names = declared + state.views(of: key.app).map(\.name)
            guard names.contains(where: { $0.lowercased() == key.name }) || state.renderedModel(key) != nil else {
                throw MigrationError.badMigration(ProjectState.missingModel(key.app, key.name).description)
            }
        }
    }

    /// The registration errors Python cannot have, and the checks Django performs in constructors.
    ///
    /// Django finds migrations on disk and fails while importing a broken one. Here migrations are
    /// registered, so the registry is where those failures become `MigrationError.badMigration`. The
    /// first issue a typed declaration of the migrator recorded comes first; the declared triggers and
    /// views, typed or String, then pass the checks of `CreateTrigger` and `CreateView`.
    package func validateDeclarations() throws {
        if let issue = issues.first {
            throw MigrationError.badMigration(issue)
        }
        // The editor's rule for names (SchemaEditor.requireRenderable): a `?` in a schema statement is only
        // ever a placeholder.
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
            // D7: a declared trigger or view, typed or String, must pass its operation's checks.
            for trigger in app.triggers {
                try CreateTrigger(name: trigger.name, model: trigger.model, sql: trigger.sql, dependsOn: trigger.dependsOn)
                    .validate()
            }
            for view in app.views {
                try CreateView(name: view.name, sql: view.sql, dependsOn: view.dependsOn).validate()
            }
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
