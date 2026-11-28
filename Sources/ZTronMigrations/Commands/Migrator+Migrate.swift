import SQLite

// Django: django.core.management.commands.migrate.Command
extension Migrator {
    /// What the arguments of `migrate` resolve to.
    private typealias Targets = (targets: [MigrationTarget], appLabelsOnly: Bool)

    // Django: django.core.management.commands.migrate.Command.handle
    /// Plans, and unless `planOnly` runs, a migration of the database.
    ///
    /// - Parameters:
    ///   - db: The database.
    ///   - app: The app to migrate, or `nil` for every app.
    ///   - name: The migration to end at, a prefix of it, or `zero`; `nil` for the latest.
    ///   - planOnly: `true` to stop after planning, as `migrate --plan`.
    /// - Returns: With `planOnly` the steps of the plan, in plan order; otherwise the steps that ran, in
    ///   the order they ran. The executor applies a forwards plan in the order of the full plan, as
    ///   Django does, which can differ from plan order when a target's dependencies cross apps.
    func performMigrate(_ db: Connection, app: String?, name: String?, planOnly: Bool) throws -> [MigrationStep] {
        try validate()
        let stopwatch = Stopwatch(now)
        var ran = [MigrationStep]()
        let executor = try MigrationExecutor(self, connection: db) { [self] event in
            switch event {
            case .applySuccess(let migration, _):
                ran.append(MigrationStep(migration.key, backwards: false))
            case .unapplySuccess(let migration, _):
                ran.append(MigrationStep(migration.key, backwards: true))
            default:
                break
            }
            report(event, stopwatch)
        }
        try checkHistory(executor, db)
        let (targets, appLabelsOnly) = try resolveTargets(executor, app: app, name: name)
        let plan = try executor.migrationPlan(targets)
        let steps = plan.map { MigrationStep($0.migration.key, backwards: $0.backwards) }
        if planOnly {
            describe(plan)
            return steps
        }
        // At this point, ignore run_syncdb if there aren't any apps to sync.
        let runSyncdb = syncsUnmigratedApps && !executor.loader.unmigratedApps.isEmpty
        announce(targets, appLabelsOnly: appLabelsOnly, runSyncdb: runSyncdb, app: app, executor)
        for registered in apps {
            write("Running pre-migrate handlers for application \(registered.label)", at: 2)
            notify(.willMigrate(app: registered.label, plan: steps))
        }
        if runSyncdb {
            write("Synchronizing apps without migrations:", .heading)
            try syncApps(db, app.map { [$0] } ?? executor.loader.unmigratedApps.sorted(by: pythonLess))
        }
        write("Running migrations:", .heading)
        if plan.isEmpty {
            write("  No migrations to apply.")
            try hintAtUnmigratedChanges(executor)
            // Nothing runs, so no state is needed: an empty one keeps the executor from building it.
            try executor.migrate(targets, plan: plan, state: ProjectState())
        } else {
            // The command resolves the state first, which is why a forwards run reports no rendering.
            var state = try executor.createProjectState(withAppliedMigrations: true)
            try state.resolve()
            try executor.migrate(targets, plan: plan, state: state, fake: isFake, fakeInitial: isFakeInitial)
        }
        for registered in apps {
            write("Running post-migrate handlers for application \(registered.label)", at: 2)
            notify(.didMigrate(app: registered.label, plan: steps))
        }
        return ran
    }

    /// Fails if a migration is applied before its dependencies, or if an app has several leaves.
    private func checkHistory(_ executor: MigrationExecutor, _ db: Connection) throws {
        // Raise an error if any migrations are applied before their dependencies.
        try executor.loader.checkConsistentHistory(db)
        // Before anything else, see if there's conflicting apps and drop out hard if there are any.
        let conflicts = executor.loader.detectConflicts()
        if !conflicts.isEmpty {
            let names = conflicts.map { "\($0.names.joined(separator: ", ")) in \($0.app)" }.joined(separator: "; ")
            throw MigrationError.command(
                "Conflicting migrations detected; multiple leaf nodes in the migration graph: (\(names)).\n" +
                    "To fix them run 'makemigrations --merge'"
            )
        }
    }

    /// Works out what the app and migration name mean.
    private func resolveTargets(_ executor: MigrationExecutor, app: String?, name: String?) throws -> Targets {
        guard let app else {
            return (executor.leafTargets, true)
        }
        // Validate app_label.
        try requireApp(app)
        if syncsUnmigratedApps {
            if executor.loader.migratedApps.contains(app) {
                throw MigrationError.command("Can't use run_syncdb with app '\(app)' as it has migrations.")
            }
        } else if !executor.loader.migratedApps.contains(app) {
            throw MigrationError.command("App '\(app)' does not have migrations.")
        }
        guard let name else {
            return (executor.loader.graph.leafNodes().filter { $0.app == app }.map { .migration($0) }, true)
        }
        if name == "zero" {
            return ([.zero(app: app)], false)
        }
        var target = try findMigration(executor.loader, app, name, hint: "").key
        // Partially applied squashed migrations are not included in the graph, use the last
        // replacement instead.
        if executor.loader.graph[target] == nil, let incomplete = executor.loader.replacements[target],
           let last = incomplete.replaces.last {
            target = last
        }
        return ([.migration(target)], false)
    }

    /// The migration of an app whose name starts with `prefix`, with the commands' error messages.
    func findMigration(_ loader: MigrationLoader, _ app: String, _ prefix: String, hint: String) throws -> Migration {
        do {
            return try loader.getMigrationByPrefix(app, prefix)
        } catch MigrationError.ambiguity {
            throw MigrationError.command(
                "More than one migration matches '\(prefix)' in app '\(app)'. Please be more specific."
            )
        } catch MigrationError.invalid {
            throw MigrationError.command("Cannot find a migration matching '\(prefix)' from app '\(app)'.\(hint)")
        }
    }

    /// Prints what `migrate --plan` prints.
    private func describe(_ plan: MigrationExecutor.Plan) {
        write("Planned operations:", .label, at: 0)
        if plan.isEmpty {
            write("  No planned migration operations.", at: 0)
        }
        for (migration, backwards) in plan {
            write(migration.description, .heading, at: 0)
            for operation in migration.operations.list {
                let (message, isError) = Self.describeOperation(operation, backwards: backwards)
                write("    " + message, isError ? .warning : .plain, at: 0)
            }
        }
    }

    /// Prints the "Operations to perform" block.
    private func announce(_ targets: [MigrationTarget], appLabelsOnly: Bool, runSyncdb: Bool, app: String?,
                          _ executor: MigrationExecutor) {
        write("Operations to perform:", .heading)
        if runSyncdb {
            if let app {
                write("  Synchronize unmigrated app: \(app)", .label)
            } else {
                write("  Synchronize unmigrated apps: ", .label, terminator: "")
                write(executor.loader.unmigratedApps.sorted(by: pythonLess).joined(separator: ", "))
            }
        }
        if appLabelsOnly {
            let labels = Set(targets.map(\.app)).sorted(by: pythonLess).joined(separator: ", ")
            write("  Apply all migrations: ", .label, terminator: "")
            write(labels.isEmpty ? "(none)" : labels)
        } else if case .migration(let key)? = targets.first {
            write("  Target specific migration: ", .label, terminator: "")
            write("\(key.name), from \(key.app)")
        } else if let target = targets.first {
            write("  Unapply all migrations: ", .label, terminator: "")
            write(target.app)
        }
    }

    /// If there are changes that aren't in migrations yet, tells how to fix it.
    private func hintAtUnmigratedChanges(_ executor: MigrationExecutor) throws {
        guard verbosity >= 1, output != nil, let changeDetector else {
            return
        }
        let changed = try changeDetector(executor.loader.projectState(), ProjectState(migrator: self))
        guard !changed.isEmpty else {
            return
        }
        let labels = changed.sorted(by: pythonLess).map { pythonRepr($0) }.joined(separator: ", ")
        write("  Your models in app(s): \(labels) have changes that are not yet reflected in a migration, " +
              "and so won't be applied.", .notice)
        write("  Run 'makemigrations' to make new migrations, and then re-run 'migrate' to apply them.", .notice)
    }

    // Django: django.core.management.commands.migrate.Command.migration_progress_callback
    /// Prints a step of the executor and hands it to the observers.
    private func report(_ event: MigrationExecutor.Progress, _ stopwatch: Stopwatch) {
        func finished(_ text: String) -> String {
            text + (verbosity > 1 ? stopwatch.elapsed : "")
        }
        switch event {
        case .applyStart(let migration, let fake):
            notify(.started(MigrationStep(migration.key, backwards: false), fake: fake))
            stopwatch.start()
            write("  Applying \(migration)...", terminator: "")
        case .unapplyStart(let migration, let fake):
            notify(.started(MigrationStep(migration.key, backwards: true), fake: fake))
            stopwatch.start()
            write("  Unapplying \(migration)...", terminator: "")
        case .applySuccess(let migration, let fake):
            write(finished(fake ? " FAKED" : " OK"), .success)
            notify(.finished(MigrationStep(migration.key, backwards: false), fake: fake))
        case .unapplySuccess(let migration, let fake):
            write(finished(fake ? " FAKED" : " OK"), .success)
            notify(.finished(MigrationStep(migration.key, backwards: true), fake: fake))
        case .renderStart:
            notify(.renderingStates)
            stopwatch.start()
            write("  Rendering model states...", terminator: "")
        case .renderSuccess:
            write(finished(" DONE"), .success)
            notify(.renderedStates)
        }
    }

    // Django: django.core.management.commands.migrate.Command.sync_apps
    /// Creates the tables of apps without migrations that do not exist yet, without history rows.
    private func syncApps(_ db: Connection, _ appLabels: [String]) throws {
        let tables = Set(try Introspection(db).tableNames())
        let state = ProjectState(migrator: self)
        write("  Creating tables...")
        try db.schemaEditor(routing: routing, foreignKeyCheck: foreignKeyCheckScope) { editor in
            for app in apps where appLabels.contains(app.label) {
                // Never install unmanaged models, etc.
                for model in app.models where routing.allowMigrateModel(model) && !tables.contains(model.tableName) {
                    write("    Processing \(app.label).\(model.name) model", at: 3)
                    write("    Creating table \(model.tableName)")
                    try editor.createModel(model, in: state)
                }
            }
            // Deferred SQL is executed when exiting the editor's context.
            write("    Running deferred SQL...")
        }
    }

    /// Deletes the history rows of an app's migrations that are no longer registered.
    func performPrune(_ db: Connection, _ app: String) throws -> [MigrationKey] {
        try validate()
        let executor = try MigrationExecutor(self, connection: db)
        try checkHistory(executor, db)
        _ = try resolveTargets(executor, app: app, name: nil)
        write("Pruning migrations:", .heading)
        let loader = executor.loader
        let toPrune = loader.appliedMigrations.keys.filter { $0.app == app && !loader.diskMigrations.contains($0) }.sorted()
        let blocked = loader.replacements.keys.filter { key in
            loader.replacements[key]?.replaces.contains { toPrune.contains($0) } ?? false
        }
        guard blocked.isEmpty else {
            // Django writes the two notices at every verbosity, prunes nothing and returns.
            write("  Cannot use --prune because the following squashed migrations have their 'replaces' attributes " +
                  "and may not be recorded as applied:", .notice, at: 0)
            for key in blocked {
                write("    \(key)", at: 0)
            }
            write("  Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in " +
                  "their Migration classes.", .notice, at: 0)
            return []
        }
        for key in toPrune {
            write("  Pruning \(key)", .label, terminator: "")
            try executor.recorder.recordUnapplied(key.app, key.name)
            write(" OK", .success)
        }
        if toPrune.isEmpty {
            write("  No migrations to prune.")
        }
        return toPrune
    }
}
