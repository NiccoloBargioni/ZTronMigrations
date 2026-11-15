import Foundation
import SQLite

// Django: django.db.migrations.loader.MigrationLoader
/// Loads the registered migrations and their status from the database, and builds the graph.
///
/// Some migrations are marked as replacing another set of migrations. If the migrations they
/// replace are all applied or all unapplied, the replacing migration takes their place in the graph
/// and dependencies on them are re-pointed to it. That is why the loader must talk to the database
/// as well as to the registry.
///
/// Where Django reads a directory of modules, the loader reads the `Migrator`: its apps in
/// registration order, each app's migrations by name.
package final class MigrationLoader {
    /// The registry: apps, migrations and the facts about the environment.
    package let migrator: Migrator

    /// The database whose history decides what is applied, or `nil` to load the registry alone.
    package let connection: Connection?

    /// The recorder of `connection`. The loader and whoever uses it share this one, so that the
    /// existence of the history table is established once.
    package let recorder: MigrationRecorder?

    /// Django: `ignore_no_migrations`. Tolerates a `__first__` or `__latest__` dependency on an app
    /// that has no migrations yet.
    package let ignoreNoMigrations: Bool

    /// Django: `replace_migrations`. `false` keeps squashed and replaced migrations side by side.
    package var replaceMigrations: Bool

    /// Django: `disk_migrations`. Every registered migration, in loading order.
    package internal(set) var diskMigrations = MigrationMap<Migration>()

    /// The apps registered without migrations.
    package internal(set) var unmigratedApps = Set<String>()

    /// The apps registered with migrations, even with none.
    package internal(set) var migratedApps = Set<String>()

    /// Django: `applied_migrations`. The applied migrations with the time they were applied. The
    /// time is `nil` for a replacing migration the loader marked as applied because everything it
    /// replaces is.
    package internal(set) var appliedMigrations = MigrationMap<Date?>()

    package internal(set) var graph = MigrationGraph<Migration>()

    /// The migrations that replace others, in loading order.
    package internal(set) var replacements = MigrationMap<Migration>()

    /// Django: `replacements_progress`. `false` while a replacement is being carried out.
    var replacementsProgress = [MigrationKey: Bool]()

    private var declarationsValidated = false

    /// Creates a loader.
    ///
    /// - Parameters:
    ///   - migrator: The registry.
    ///   - connection: The database to read the history from, or `nil` for none.
    ///   - recorder: A recorder of `connection` to share; one is created when `nil`.
    ///   - load: Pass `false` to build the graph later with `buildGraph()`.
    ///   - ignoreNoMigrations: Tolerates `__first__` dependencies on apps without migrations.
    ///   - replaceMigrations: Pass `false` to leave replaced migrations in the graph.
    package init(_ migrator: Migrator, connection: Connection?, recorder: MigrationRecorder? = nil, load: Bool = true,
                 ignoreNoMigrations: Bool = false, replaceMigrations: Bool = true) throws {
        self.migrator = migrator
        self.connection = connection
        self.recorder = recorder ?? connection.map {
            MigrationRecorder($0, table: migrator.historyTableName, now: migrator.now)
        }
        self.ignoreNoMigrations = ignoreNoMigrations
        self.replaceMigrations = replaceMigrations
        if load {
            try buildGraph()
        }
    }

    // Django: django.db.migrations.loader.MigrationLoader.load_disk
    /// Loads the migrations of every registered app.
    package func loadDisk() throws {
        if !declarationsValidated {
            try migrator.validateDeclarations()
            declarationsValidated = true
        }
        diskMigrations = MigrationMap()
        unmigratedApps = Set(migrator.unmigratedAppLabels)
        migratedApps = []
        for (app, migrations) in migrator.registeredMigrations {
            migratedApps.insert(app)
            for migration in migrations {
                diskMigrations.set(migration, for: migration.key)
            }
        }
    }

    // Django: django.db.migrations.loader.MigrationLoader.get_migration
    /// The named migration of the graph.
    ///
    /// - Throws: `MigrationError.invalid` naming the key, where Python raises `KeyError`.
    package func getMigration(_ appLabel: String, _ name: String) throws -> Migration {
        let key = MigrationKey(appLabel, name)
        guard let migration = graph[key] else {
            throw MigrationError.invalid(key.tupleDescription)
        }
        return migration
    }

    // Django: django.db.migrations.loader.MigrationLoader.get_migration_by_prefix
    /// The registered migration of an app whose name starts with `namePrefix`.
    ///
    /// - Throws: `MigrationError.ambiguity` when several match, `MigrationError.invalid` when none does.
    package func getMigrationByPrefix(_ appLabel: String, _ namePrefix: String) throws -> Migration {
        let results = diskMigrations.entries.filter { $0.key.app == appLabel && $0.key.name.hasPrefix(namePrefix) }
        if results.count > 1 {
            throw MigrationError.ambiguity(
                "There is more than one migration for '\(appLabel)' with the prefix '\(namePrefix)'"
            )
        }
        guard let result = results.first else {
            throw MigrationError.invalid("There is no migration for '\(appLabel)' with the prefix '\(namePrefix)'")
        }
        return result.value
    }

    // Django: django.db.migrations.loader.MigrationLoader.check_key
    /// Resolves `__first__` and `__latest__` to a migration of the graph.
    ///
    /// - Returns: The key to depend on, or `nil` when the dependency is to be ignored.
    func checkKey(_ key: MigrationKey, currentApp: String) throws -> MigrationKey? {
        if (key.name != "__first__" && key.name != "__latest__") || graph.contains(key) {
            return key
        }
        // `__first__` means "the first migration" for migrated apps and is ignored for unmigrated
        // apps. It lets a migration depend on an app before that app has migrations.
        if key.app == currentApp {
            // Ignore __first__ references to the same app (Django ticket #22325).
            return nil
        }
        if unmigratedApps.contains(key.app) {
            // The app isn't migrated, but something depends on it. Its models are added to the
            // state as real models, so that is fine.
            return nil
        }
        if migratedApps.contains(key.app) {
            let nodes = key.name == "__first__" ? graph.rootNodes(key.app) : graph.leafNodes(key.app)
            if let node = nodes.first {
                return node
            }
            if ignoreNoMigrations {
                return nil
            }
            throw MigrationError.invalid("Dependency on app with no migrations: \(key.app)")
        }
        throw MigrationError.invalid("Dependency on unknown app: \(key.app)")
    }

    // Django: django.db.migrations.loader.MigrationLoader.add_internal_dependencies
    /// Internal dependencies are added first, so that `__first__` dependencies find the correct root node.
    func addInternalDependencies(_ key: MigrationKey, _ migration: Migration) throws {
        // Ignore __first__ references to the same app.
        for parent in migrator.dependencyKeys(of: migration) where parent.app == key.app && parent.name != "__first__" {
            try graph.addDependency(key, key, parent, skipValidation: true)
        }
    }

    // Django: django.db.migrations.loader.MigrationLoader.add_external_dependencies
    func addExternalDependencies(_ key: MigrationKey, _ migration: Migration) throws {
        for parent in migrator.dependencyKeys(of: migration) where parent.app != key.app {
            if let parent = try checkKey(parent, currentApp: key.app) {
                try graph.addDependency(key, key, parent, skipValidation: true)
            }
        }
        for child in migration.runBefore {
            if let child = try checkKey(child, currentApp: key.app) {
                try graph.addDependency(key, child, key, skipValidation: true)
            }
        }
    }

    // Django: django.db.migrations.loader.MigrationLoader.build_graph
    /// Builds the dependency graph from the registry and the database.
    ///
    /// The graph must be rebuilt after migrations were applied or unapplied.
    package func buildGraph() throws {
        try loadDisk()
        appliedMigrations = try recorder?.appliedMigrations() ?? MigrationMap()
        // To start, populate the graph with nodes for all migrations and their dependencies, and
        // make note of the replacing migrations.
        graph = MigrationGraph()
        replacements = MigrationMap()
        let migrations = diskMigrations.entries
        for (key, migration) in migrations {
            try graph.addNode(key, migration)
            if !migration.replaces.isEmpty {
                replacements.set(migration, for: key)
            }
        }
        for (key, migration) in migrations {
            try addInternalDependencies(key, migration)
        }
        // Add external dependencies now that the internal ones have been resolved.
        for (key, migration) in migrations {
            try addExternalDependencies(key, migration)
        }
        // Carry out replacements where possible and if enabled.
        if replaceMigrations {
            replacementsProgress = [:]
            for (key, migration) in replacements.entries {
                try replaceMigration(key, migration)
            }
        }
        try validateConsistency()
        try graph.ensureNotCyclic()
    }

    // Django: django.db.migrations.loader.MigrationLoader.project_state
    /// The state the loaded migrations lead to.
    ///
    /// - Parameters:
    ///   - nodes: The migrations to stop at; `nil` means every leaf, the most recent state.
    ///   - atEnd: `false` gives the state before `nodes` have run.
    package func projectState(nodes: [MigrationKey]? = nil, atEnd: Bool = true) throws -> ProjectState {
        // The models of apps without migrations are real, not historical: Django reads them from its
        // app registry, and here the registry is the migrator.
        let realModels = migrator.apps.filter { $0.migrations == nil }.flatMap(\.models)
        return try graph.makeState(nodes: nodes, atEnd: atEnd, realApps: unmigratedApps, realModels: realModels)
    }
}
