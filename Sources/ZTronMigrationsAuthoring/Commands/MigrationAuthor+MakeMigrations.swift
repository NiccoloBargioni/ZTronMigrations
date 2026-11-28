import Foundation
import SQLite
import ZTronMigrations

/// What one run of `makemigrations` did.
struct MakeMigrationsResult {
    /// The migrations that were written, or would be under `dryRun()`.
    var written = [MigrationKey]()

    /// Whether the autodetector found the declared models to differ from what the migrations produce.
    var hasChanges = false
}

// Django: django.core.management.commands.makemigrations.Command
extension MigrationAuthor {
    typealias AppChanges = [(key: String, value: [Migration])]

    func performMakeMigrations(checking db: Connection?, _ apps: [String]) throws -> [MigrationKey] {
        try runMakeMigrations(checking: db, apps).written
    }

    /// `makemigrations --check`, which implies `--dry-run`. Nobody is asked for a one-off default,
    /// because nothing is written.
    func performHasChanges(_ apps: [String]) throws -> Bool {
        let author = with {
            $0.isDryRun = true
            $0.questioner = $0.questioner ?? DryRunQuestioner(NonInteractiveQuestioner(output: output))
        }
        return try author.runMakeMigrations(checking: nil, apps).hasChanges
    }

    // Django: makemigrations.Command.handle
    /// Runs `makemigrations` with the modes of this author.
    ///
    /// - Parameters:
    ///   - db: A database whose history is checked for consistency first, and which says what is
    ///     applied when `updating()`.
    ///   - labels: The apps to write migrations for; all of them when empty.
    func runMakeMigrations(checking db: Connection?, _ labels: [String]) throws -> MakeMigrationsResult {
        // Django says "a valid Python identifier".
        if let migrationName, !Self.isIdentifier(migrationName) {
            throw MigrationError.command("The migration name must be a valid identifier.")
        }
        // Make sure the app they asked for exists
        let appLabels = labels.reduce(into: [String]()) { unique, label in
            if !unique.contains(label) {
                unique.append(label)
            }
        }
        let unknown = appLabels.filter { migrator.app(labelled: $0) == nil }
        guard unknown.isEmpty else {
            throw MigrationError.command(unknown.map { "No installed app with label '\($0)'." }.joined(separator: "\n"),
                                         exitCode: 2)
        }
        // Load the current graph state. Pass in nil for the connection so the loader doesn't try to
        // resolve replaced migrations from the database.
        let loader = try MigrationLoader(migrator, connection: nil, ignoreNoMigrations: true)
        // Raise an error if any migrations are applied before their dependencies.
        try checkConsistentHistory(loader, db)
        // Before anything else, see if there's conflicting apps and drop out hard if there are any
        // and they don't want to merge
        var conflicts = loader.detectConflicts()
        // If app_labels is specified, filter out conflicting migrations for unspecified apps.
        if !appLabels.isEmpty {
            conflicts = conflicts.filter { appLabels.contains($0.app) }
        }
        if !conflicts.isEmpty, !merges {
            let names = conflicts.map { "\($0.names.joined(separator: ", ")) in \($0.app)" }.joined(separator: "; ")
            throw MigrationError.command(
                "Conflicting migrations detected; multiple leaf nodes in the migration graph: (\(names)).\n" +
                    "To fix them run 'makemigrations --merge'"
            )
        }
        // If they want to merge and there's nothing to merge, then politely exit
        if merges, conflicts.isEmpty {
            write("No conflicts detected to merge.", at: 0)
            return MakeMigrationsResult()
        }
        // If they want to merge and there is something to merge, then divert into the merge code
        if merges {
            return MakeMigrationsResult(written: try handleMerge(loader, conflicts))
        }
        return try detectAndWrite(loader, appLabels, db)
    }

    // Django: makemigrations.Command.handle, from "Set up autodetector"
    private func detectAndWrite(_ loader: MigrationLoader, _ appLabels: [String],
                                _ db: Connection?) throws -> MakeMigrationsResult {
        // Set up autodetector
        let autodetector = MigrationAutodetector(
            from: try loader.projectState(), to: ProjectState(migrator: migrator), questioner: activeQuestioner,
            declarations: declarations, infersDependencies: infersDependencies, providers: providers,
            swappables: migrator.routing.swappables
        )
        // Django asks its questioner whether an app without migrations gets an initial one, and the
        // questioner looks for an empty migrations package. Here the registry knows: an app named
        // on the command line, or one registered with migrations but without any.
        let initialApps = Set(appLabels).union(migrator.apps.filter { $0.migrations?.isEmpty == true }.map(\.label))
        // If they want to make an empty migration, make one for each app
        if isEmpty {
            guard !appLabels.isEmpty else {
                throw MigrationError.command("You must supply at least one app label when using --empty.")
            }
            // Make a fake changes() result we can pass to arrange_for_graph
            var changes = OrderedDictionary<String, [Migration]>()
            for app in appLabels {
                changes[app] = [Migration("custom").bound(to: app)]
            }
            changes = autodetector.arrangeForGraph(changes, loader.graph, migrationName: migrationName,
                                                   initialApps: initialApps, now: migrator.now())
            return MakeMigrationsResult(written: try writeMigrationFiles(changes.pairs))
        }
        // Detect changes
        let changes = try autodetector.changes(
            graph: loader.graph, trimToApps: Set(appLabels), convertApps: Set(appLabels), migrationName: migrationName,
            initialApps: initialApps, now: migrator.now()
        ).pairs.filter { !$0.value.isEmpty }
        guard !changes.isEmpty else {
            // No changes? Tell them.
            switch appLabels.count {
            case 0:
                write("No changes detected")
            case 1:
                write("No changes detected in app '\(appLabels[0])'")
            default:
                write("No changes detected in apps '\(appLabels.joined(separator: "', '"))'")
            }
            return MakeMigrationsResult()
        }
        try requireKnownSwappables(changes.flatMap(\.value))
        if updates {
            return MakeMigrationsResult(written: try writeToLastMigrationFiles(changes, db), hasChanges: true)
        }
        try Rehearsal.run(changes.flatMap(\.value), from: rehearsalState(loader, converting: Set(appLabels)),
                          routing: migrator.routing)
        return MakeMigrationsResult(written: try writeMigrationFiles(changes), hasChanges: true)
    }

    // Django: `getattr(settings, dependency.model_name)` in MigrationAutodetector._resolve_dependency,
    // which stops makemigrations for a setting that is not defined
    /// Refuses a generated migration that depends on a swappable setting the migrator was never
    /// given. The migrator refuses such a migration when it is registered, so writing it would leave
    /// files that neither `migrate` nor the next `makeMigrations` accepts.
    private func requireKnownSwappables(_ migrations: [Migration]) throws {
        for migration in migrations {
            for case .swappable(let setting) in migration.dependencies where migrator.swappableDependency(setting) == nil {
                throw MigrationError.command(
                    "Migration \(migration) would depend on the swappable setting \(pythonRepr(setting)), which was " +
                        "never given to swappable(_:_:). Give it to the migrator and run makemigrations again. " +
                        "Nothing was written."
                )
            }
        }
    }

    // Django: str.isidentifier, for ASCII and letters
    /// Whether a name starts with a letter or an underscore and goes on with letters, digits and underscores.
    static func isIdentifier(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else {
            return false
        }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    // Django: the questioners makemigrations.Command.handle chooses, and their `dry_run`
    /// Who answers the autodetector: the questioner of this author, or nobody. Under `dryRun()` a
    /// questioner that would ask is not asked for one-off defaults, because nothing is written; the
    /// non-interactive one still gives up on a column it cannot add, as `--dry-run --no-input` does.
    private var activeQuestioner: any MigrationQuestioner {
        let questioner = self.questioner ?? NonInteractiveQuestioner(output: output)
        if isDryRun, !(questioner is NonInteractiveQuestioner), !(questioner is DryRunQuestioner) {
            return DryRunQuestioner(questioner)
        }
        return questioner
    }

    // Django: the consistency check of makemigrations.Command.handle
    /// Raises an error if any migrations are applied before their dependencies. A history that
    /// cannot be read is a warning.
    private func checkConsistentHistory(_ loader: MigrationLoader, _ db: Connection?) throws {
        // At least one model must be migrated to the database.
        let models = migrator.apps.flatMap(\.models)
        guard let db, models.contains(where: { migrator.routing.allowMigrate(app: $0.appLabel, model: $0.name) }) else {
            return
        }
        do {
            try loader.checkConsistentHistory(db)
        } catch let error as MigrationError {
            throw error
        } catch {
            output?.write(
                "Got an error checking a consistent migration history performed for database connection " +
                    "'\(migrator.routing.alias)': \(error)",
                style: .warning, terminator: "\n"
            )
        }
    }

    /// The state generated migrations are rehearsed from: what the registered migrations produce,
    /// without the tables of the apps that get their first migration in this run. Those are in the
    /// state because the app had no migrations, and the new migration creates them.
    private func rehearsalState(_ loader: MigrationLoader, converting apps: Set<String>) throws -> ProjectState {
        var state = try loader.projectState()
        let converted = apps.intersection(loader.unmigratedApps)
        for model in state.orderedModels where converted.contains(model.appLabel) {
            try state.removeModel(model.appLabel, model.name)
        }
        return state
    }

    // Django: makemigrations.Command.write_migration_files
    /// Takes the migrations of each app and writes them out as migration files.
    ///
    /// - Parameters:
    ///   - changes: The migrations of each app.
    ///   - replaced: App label to the name of the migration that `updating()` rewrote; its file is deleted.
    /// - Returns: The keys of the migrations, written or not.
    func writeMigrationFiles(_ changes: AppChanges, replacing replaced: [String: String] = [:]) throws -> [MigrationKey] {
        var written = [MigrationKey]()
        for (app, migrations) in changes {
            write("Migrations for '\(app)':", .heading)
            for migration in migrations {
                // Describe the migration
                let writer = try writer(for: migration)
                write("  \(store.location(of: writer.fileName, app: app))", .label)
                for operation in migration.operations.list {
                    write("    \(operation.formattedDescription())")
                }
                if !isDryRun {
                    // Write the migrations file to the disk.
                    let previous = replaced[app]
                    try store(migration, removing: previous.map { [$0] } ?? [], alongside: migrations.map(\.name))
                    if let previous {
                        write("Deleted \(store.location(of: previous + ".swift", app: app))", at: 0)
                    }
                } else if verbosity == 3 {
                    // Alternatively, makemigrations --dry-run --verbosity 3 will log the migrations
                    // rather than saving the file to the disk.
                    write("Full migrations file '\(writer.fileName)':", .heading)
                    let source = try writer.source()
                    write(source, terminator: source.hasSuffix("\n") ? "" : "\n")
                }
                written.append(migration.key)
            }
        }
        return written
    }

    // Django: makemigrations.Command.write_to_last_migration_files
    /// Folds the migrations of each app into the app's latest migration, and writes that under a new name.
    ///
    /// - Parameters:
    ///   - changes: The migrations of each app.
    ///   - db: The database that says what is applied. Without one, no migration counts as applied.
    private func writeToLastMigrationFiles(_ changes: AppChanges, _ db: Connection?) throws -> [MigrationKey] {
        let loader = try MigrationLoader(migrator, connection: db)
        var newChanges = AppChanges()
        var previousNames = [String: String]()
        var leaves = [MigrationKey]()
        for (app, migrations) in changes {
            let leaf = try updatableLeaf(of: app, loader)
            // Build new migration.
            var operations = leaf.operations.list
            var dependencies = leaf.dependencies
            for migration in migrations {
                operations += migration.operations.list
                for dependency in migration.dependencies where !dependencies.contains(dependency) {
                    if case .migration(let key) = dependency, key.app == migration.appLabel {
                        continue
                    }
                    dependencies.append(dependency)
                }
            }
            // Optimize migration.
            let optimized = leaf.with {
                $0.dependencies = dependencies
                $0.operationList = Operations(MigrationOptimizer.optimize(operations, app))
            }
            // Update name.
            let fragment = migrationName ?? optimized.suggestName(now: migrator.now())
            let suggested = "\(leaf.name.prefix(4))_\(fragment)"
            // Register overridden migration.
            let newName = leaf.name == suggested ? leaf.name + "_updated" : suggested
            newChanges.append((app, [optimized.with { $0.name = newName }]))
            previousNames[app] = leaf.name
            leaves.append(leaf.key)
        }
        // The rewritten leaves start from what everything else produces.
        let others = loader.graph.leafNodes().filter { !leaves.contains($0) } + leaves.flatMap { loader.graph.parents(of: $0) }
        try Rehearsal.run(newChanges.flatMap(\.value), from: loader.projectState(nodes: others), routing: migrator.routing)
        return try writeMigrationFiles(newChanges, replacing: previousNames)
    }

    // Django: the checks of makemigrations.Command.write_to_last_migration_files
    /// The latest migration of an app, if it may be rewritten.
    private func updatableLeaf(of app: String, _ loader: MigrationLoader) throws -> Migration {
        // Find last migration. Multiple leaf nodes have already been checked earlier in command.
        guard let leafKey = loader.graph.leafNodes(app).first, let leaf = loader.graph[leafKey] else {
            throw MigrationError.command("App \(app) has no migration, cannot update last migration.")
        }
        // Updated migration cannot be a squash migration, a dependency of another migration, and
        // cannot be already applied.
        if !leaf.replaces.isEmpty {
            throw MigrationError.command("Cannot update squash migration '\(leaf)'.")
        }
        if loader.appliedMigrations.contains(leafKey) {
            throw MigrationError.command("Cannot update applied migration '\(leaf)'.")
        }
        let depending = loader.diskMigrations.filter { $0.value.dependencies.contains(.migration(leafKey)) }
        if !depending.isEmpty {
            let formatted = depending.map { "'\($0.value)'" }.joined(separator: ", ")
            throw MigrationError.command("Cannot update migration '\(leaf)' that migrations \(formatted) depend on.")
        }
        return leaf
    }

    // Django: the autodetector `migrate` runs when there is nothing to apply
    /// Finds the apps whose declared models differ from what their migrations produce, with the
    /// dependencies of this author. Nobody is asked anything.
    var changeDetector: @Sendable (_ migrated: ProjectState, _ declared: ProjectState) throws -> [String] {
        { [self] migrated, declared in
            let autodetector = MigrationAutodetector(
                from: migrated, to: declared, questioner: DryRunQuestioner(NonInteractiveQuestioner()),
                declarations: declarations, infersDependencies: infersDependencies, providers: providers,
                swappables: migrator.routing.swappables
            )
            return try autodetector.detectChanges().pairs.filter { !$0.value.isEmpty }.map(\.key)
        }
    }
}
