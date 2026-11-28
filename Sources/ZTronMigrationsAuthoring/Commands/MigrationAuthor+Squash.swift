import Foundation
import ZTronMigrations

/// The migrations one squash covers.
struct SquashCandidates {
    let app: String
    let loader: MigrationLoader

    /// The migration the squash starts at, when one was named.
    let start: Migration?

    /// The migration the squash ends at.
    let end: Migration

    /// The migrations that are squashed, in the order they apply.
    let migrations: [Migration]
}

extension MigrationAuthor {
    // Django: django.core.management.commands.squashmigrations.Command.handle, up to the question
    /// Finds the run of an app's migrations that a squash replaces, and prints it.
    ///
    /// - Parameters:
    ///   - app: The label of the app.
    ///   - startName: The first migration to squash, or `nil` for the app's first.
    ///   - endName: The last migration to squash.
    ///   - asks: `true` when a question follows; the candidates are then listed at every verbosity.
    func squashCandidates(_ app: String, from startName: String?, through endName: String,
                          asks: Bool = false) throws -> SquashCandidates {
        // Validate app_label.
        try requireApp(app)
        // Load the current graph state, check the app and migration they asked for exists.
        let loader = try MigrationLoader(migrator, connection: nil)
        guard loader.migratedApps.contains(app) else {
            throw MigrationError.command(
                "App '\(app)' does not have migrations (so squashmigrations on it makes no sense)"
            )
        }
        let migration = try findMigration(loader, app, endName)
        // Work out the list of predecessor migrations.
        var toSquash = try loader.graph.forwardsPlan(migration.key).filter { $0.app == migration.appLabel }
            .map { try loader.getMigration($0.app, $0.name) }
        let start = try startName.map { try findMigration(loader, app, $0) }
        if let start {
            guard let index = toSquash.firstIndex(of: start) else {
                throw MigrationError.command(
                    "The migration '\(start)' cannot be found. Maybe it comes after the migration '\(migration)'?\n" +
                        "Have a look at:\n  showmigrations \(app)\nto debug this issue."
                )
            }
            toSquash = Array(toSquash[index...])
        }
        // Tell them what we're doing and optionally ask if we should proceed.
        // Django: `if self.verbosity > 0 or self.interactive`
        let level = asks ? 0 : 1
        write("Will squash the following migrations:", .heading, at: level)
        for squashed in toSquash {
            write(" - \(squashed.name)", at: level)
        }
        return SquashCandidates(app: app, loader: loader, start: start, end: migration, migrations: toSquash)
    }

    // Django: django.core.management.commands.squashmigrations.Command.handle, after the question
    /// Writes one migration that replaces the candidates.
    ///
    /// - Returns: The key of the squash migration.
    func performSquash(_ candidates: SquashCandidates) throws -> MigrationKey {
        let app = candidates.app
        let toSquash = candidates.migrations
        let squash = Migration(squashName(candidates.start, candidates.end)).bound(to: app).with {
            $0.dependencies = squashDependencies(toSquash)
            $0.replaces = toSquash.map(\.key)
            $0.initial = candidates.start == nil ? true : nil
            $0.operationList = Operations(optimized(toSquash.flatMap(\.operations.list), app))
        }
        guard !candidates.loader.diskMigrations.contains(squash.key), store.read(squash.name + ".swift", app: app) == nil else {
            throw MigrationError.command("Migration \(squash.name) already exists. Use a different name.")
        }
        // The state before all of them: what the first one starts from, and what the other apps the
        // later ones depend on have added by then.
        try Rehearsal.run([squash], from: candidates.loader.projectState(nodes: toSquash.map(\.key), atEnd: false),
                          routing: migrator.routing)
        // Write out the new migration file.
        let location = try store(squash)
        write("Created new squashed migration \(location)", .heading)
        write("  You should commit this migration but leave the old ones in place;\n" +
              "  the new migration will be used for new installs. Once you are sure\n" +
              "  all instances of the codebase have applied the migrations you squashed,\n" +
              "  you can delete them.")
        return squash.key
    }

    /// The operations of the squash: those of every squashed migration, optimized unless told not to.
    private func optimized(_ operations: [any MigrationOperation], _ app: String) -> [any MigrationOperation] {
        guard optimizes else {
            write("(Skipping optimization.)", .heading)
            return operations
        }
        write("Optimizing...", .heading)
        let optimizedOperations = MigrationOptimizer.optimize(operations, app)
        if optimizedOperations.count == operations.count {
            write("  No optimizations possible.")
        } else {
            write("  Optimized from \(operations.count) operations to \(optimizedOperations.count) operations.")
        }
        return optimizedOperations
    }

    /// The dependencies of the squash: every dependency of the first squashed migration, as it may be
    /// a `0002` that depends on a `0001`, and the dependencies on other apps of the rest. Sorted, as
    /// Django's writer sorts them.
    private func squashDependencies(_ migrations: [Migration]) -> [MigrationDependency] {
        var dependencies = [MigrationDependency]()
        for (index, migration) in migrations.enumerated() {
            for dependency in migration.dependencies where !dependencies.contains(dependency) {
                if case .migration(let key) = dependency, key.app == migration.appLabel, index > 0 {
                    continue
                }
                dependencies.append(dependency)
            }
        }
        func sortKey(_ dependency: MigrationDependency) -> String {
            switch dependency {
            case .migration(let key): "0\(key.app)\u{0}\(key.name)"
            case .swappable(let setting): "1\(setting)"
            }
        }
        return dependencies.sorted { pythonLess(sortKey($0), sortKey($1)) }
    }

    /// `<start>_squashed_<end>` with a start migration, `0001_squashed_<end>` without; `named(_:)`
    /// replaces the part after the number.
    private func squashName(_ start: Migration?, _ end: Migration) -> String {
        guard let start else {
            return "0001_" + (migrationName ?? "squashed_\(end.name)")
        }
        guard let migrationName else {
            return "\(start.name)_squashed_\(end.name)"
        }
        return "\(start.name.prefix { $0 != "_" })_\(migrationName)"
    }

    // Django: django.core.management.commands.optimizemigration.Command.handle
    /// Rewrites a migration with its operations optimized.
    ///
    /// - Returns: `true` when the migration could be optimized. Under `dryRun()` nothing is written,
    ///   which is `optimizemigration --check`.
    func performOptimize(_ app: String, _ name: String) throws -> Bool {
        // Validate app_label.
        try requireApp(app)
        // Load the current graph state.
        let loader = try MigrationLoader(migrator, connection: nil)
        guard loader.migratedApps.contains(app) else {
            throw MigrationError.command("App '\(app)' does not have migrations.")
        }
        // Find a migration, and optimize it.
        let migration = try findMigration(loader, app, name)
        let operations = migration.operations.list
        let newOperations = MigrationOptimizer.optimize(operations, migration.appLabel)
        if operations.count == newOperations.count {
            write("No optimizations possible.")
            return false
        }
        write("Optimizing from \(operations.count) operations to \(newOperations.count) operations.")
        if isDryRun {
            return true
        }
        // Set the new migration optimizations, and write out the optimized migration file.
        let optimizedMigration = migration.with(Operations(newOperations))
        // A migration that a squash replaces is not a node of the graph the loader builds; the
        // graph without replacements has it, as Django finds it among the migrations on disk.
        let states = loader.graph[migration.key] != nil
            ? loader : try MigrationLoader(migrator, connection: nil, replaceMigrations: false)
        try Rehearsal.run([optimizedMigration], from: states.projectState(nodes: [migration.key], atEnd: false),
                          routing: migrator.routing)
        let location = try store(optimizedMigration)
        write("Optimized migration \(location)", .heading)
        return true
    }
}
