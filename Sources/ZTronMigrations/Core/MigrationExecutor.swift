import SQLite

// Django: django.db.migrations.executor.MigrationExecutor
/// Loads the migrations and runs them up or down to a set of targets.
///
/// Like the connection it works on, an executor is used from one thread.
package final class MigrationExecutor {
    /// One migration of a plan and the direction it runs in. Django: `(Migration, backwards)`.
    package typealias Plan = [(migration: Migration, backwards: Bool)]

    // Django: the actions of the progress callback
    /// What the executor reports while it works.
    package enum Progress {
        case renderStart
        case renderSuccess
        case applyStart(Migration, fake: Bool)
        case applySuccess(Migration, fake: Bool)
        case unapplyStart(Migration, fake: Bool)
        case unapplySuccess(Migration, fake: Bool)
    }

    package let migrator: Migrator
    package let connection: Connection
    package let recorder: MigrationRecorder
    package let loader: MigrationLoader
    let progress: ((Progress) -> Void)?

    /// Creates an executor and loads the graph and the history.
    ///
    /// - Parameters:
    ///   - migrator: The registry and its environment.
    ///   - connection: The database to migrate.
    ///   - progress: Called for every step, on the calling thread.
    /// - Throws: `MigrationError` for declarations that do not form a consistent graph.
    package init(_ migrator: Migrator, connection: Connection, progress: ((Progress) -> Void)? = nil) throws {
        self.migrator = migrator
        self.connection = connection
        self.progress = progress
        // The executor and its loader share one recorder, so the history table is looked for once.
        let recorder = MigrationRecorder(connection, table: migrator.historyTableName, now: migrator.now)
        self.recorder = recorder
        self.loader = try MigrationLoader(migrator, connection: connection, recorder: recorder)
    }

    /// The migration behind a key of the graph.
    func migration(_ key: MigrationKey) throws -> Migration {
        guard let migration = loader.graph[key] else {
            throw MigrationError.nodeNotFound("Node \(key.tupleDescription) not a valid node", node: key)
        }
        return migration
    }

    /// Every leaf of the graph as a target.
    var leafTargets: [MigrationTarget] {
        loader.graph.leafNodes().map { .migration($0) }
    }

    /// The applied migrations that the graph knows.
    var appliedInGraph: Set<MigrationKey> {
        Set(loader.appliedMigrations.keys.filter { loader.graph[$0] != nil })
    }

    // Django: django.db.migrations.executor.MigrationExecutor.migration_plan
    /// The migrations to run, and their direction, to reach a set of targets.
    ///
    /// - Parameters:
    ///   - targets: Where to end.
    ///   - cleanStart: `true` plans as if nothing were applied.
    package func migrationPlan(_ targets: [MigrationTarget], cleanStart: Bool = false) throws -> Plan {
        var plan = Plan()
        var applied = cleanStart ? Set<MigrationKey>() : Set(loader.appliedMigrations.keys)
        func unapply(from node: MigrationKey) throws {
            for key in try loader.graph.backwardsPlan(node) where applied.contains(key) {
                plan.append((try migration(key), true))
                applied.remove(key)
            }
        }
        for target in targets {
            switch target {
            case .zero(let app):
                // A target of `(app_label, None)` means unmigrate everything.
                for root in loader.graph.rootNodes() where root.app == app {
                    try unapply(from: root)
                }
            case .migration(let key) where loader.replaceMigrations && !loader.graph.contains(key):
                // If the target is missing, it's likely a replaced migration. Reload the graph
                // without replacements.
                loader.replaceMigrations = false
                try loader.buildGraph()
                return try migrationPlan(targets, cleanStart: cleanStart)
            case .migration(let key) where applied.contains(key):
                // Don't migrate backwards all the way to the target node (that may roll back
                // dependencies in other apps that don't need to be rolled back); instead roll back
                // through target's immediate child(ren) in the same app, and no further.
                for node in loader.graph.children(of: key).filter({ $0.app == key.app }).sorted() {
                    try unapply(from: node)
                }
            case .migration(let key):
                for node in try loader.graph.forwardsPlan(key) where !applied.contains(node) {
                    plan.append((try migration(node), false))
                    applied.insert(node)
                }
            }
        }
        return plan
    }

    // Django: django.db.migrations.executor.MigrationExecutor._create_project_state
    /// A project state with every app without migrations, and the applied migrations if asked.
    package func createProjectState(withAppliedMigrations: Bool = false) throws -> ProjectState {
        let realModels = migrator.apps.filter { $0.migrations == nil }.flatMap(\.models)
        var state = ProjectState(realApps: loader.unmigratedApps, realModels: realModels)
        if withAppliedMigrations {
            // Create the forwards plan Django would follow on an empty database.
            let fullPlan = try migrationPlan(leafTargets, cleanStart: true)
            let applied = appliedInGraph
            for (migration, _) in fullPlan where applied.contains(migration.key) {
                state = try migration.mutateState(state)
            }
        }
        return state
    }

    // Django: django.db.migrations.executor.MigrationExecutor.migrate
    /// Migrates the database up to the given targets.
    ///
    /// All project states a migration needs are computed before it is applied or unapplied; the
    /// database operations run in a second step.
    ///
    /// - Parameters:
    ///   - targets: Where to end.
    ///   - plan: The plan to follow; computed from `targets` when `nil`.
    ///   - state: The state before the plan, when the caller already has it.
    ///   - fake: Record the migrations without running them.
    ///   - fakeInitial: Record an initial migration whose tables already exist without running it.
    /// - Returns: The state after the plan.
    @discardableResult
    package func migrate(_ targets: [MigrationTarget], plan: Plan? = nil, state: ProjectState? = nil,
                         fake: Bool = false, fakeInitial: Bool = false) throws -> ProjectState {
        // The history table must be present to record applied migrations, but don't create it if
        // there are no migrations to apply.
        if let plan, plan.isEmpty {
            if try !recorder.hasTable() {
                return try createProjectState(withAppliedMigrations: false)
            }
        } else {
            try recorder.ensureSchema()
        }
        let plan = try plan ?? migrationPlan(targets)
        // Create the forwards plan Django would follow on an empty database.
        let fullPlan = try migrationPlan(leafTargets, cleanStart: true)
        let allForwards = plan.allSatisfy { !$0.backwards }
        let allBackwards = plan.allSatisfy { $0.backwards }
        let result: ProjectState
        if plan.isEmpty {
            // The resulting state should include applied migrations.
            result = try state ?? createProjectState(withAppliedMigrations: true)
        } else if allForwards == allBackwards {
            // This should only happen if there's a mixed plan.
            throw MigrationError.invalidPlan(
                "Migration plans with both forwards and backwards migrations are not supported. Please split " +
                    "your migration process into separate plans of only forwards OR backwards migrations."
            )
        } else if allForwards {
            // The resulting state should still include applied migrations.
            let start = try state ?? createProjectState(withAppliedMigrations: true)
            result = try migrateAllForwards(start, plan, fullPlan, fake: fake, fakeInitial: fakeInitial)
        } else {
            result = try migrateAllBackwards(plan, fullPlan, fake: fake)
        }
        try checkReplacements()
        return result
    }

    // Django: django.db.migrations.executor.MigrationExecutor.check_replacements
    /// Marks replacement migrations applied if everything they replace is.
    ///
    /// This runs on every migrate, not only when migrations were applied or unapplied: a new squash
    /// can reach a deployment that already has all its replaced migrations applied. Then nothing
    /// is applied, but the squash must still be recorded.
    package func checkReplacements() throws {
        guard !loader.replacements.isEmpty else {
            // Nothing can be marked, so the history need not be read.
            return
        }
        let applied = try recorder.appliedMigrations()
        let appliedKeys = Set(applied.keys)
        for key in loader.replacements.keys where !applied.contains(key) && loader.allReplacedApplied(key, appliedKeys) {
            try recorder.recordApplied(key.app, key.name)
        }
    }

    // Django: django.db.migrations.executor.MigrationExecutor.record_migration
    /// Records a migration as applied or unapplied, together with the migrations it replaces.
    package func recordMigration(_ key: MigrationKey, forward: Bool = true) throws {
        // For replacement migrations, record individual statuses.
        for replaced in loader.diskMigrations[key]?.replaces ?? [] {
            try recordMigration(replaced, forward: forward)
        }
        if forward {
            try recorder.recordApplied(key.app, key.name)
        } else {
            try recorder.recordUnapplied(key.app, key.name)
        }
    }
}
