import SQLite

extension MigrationExecutor {
    // Django: django.db.migrations.executor.MigrationExecutor._migrate_all_forwards
    /// Applies the migrations of `plan` in the order they occur in `fullPlan`.
    func migrateAllForwards(_ state: ProjectState, _ plan: Plan, _ fullPlan: Plan, fake: Bool,
                            fakeInitial: Bool) throws -> ProjectState {
        var state = state
        var migrationsToRun = Set(plan.map(\.migration.key))
        for (migration, _) in fullPlan {
            if migrationsToRun.isEmpty {
                // Every migration that was applied is removed from the set, so that the loop can
                // stop once the last one has been applied.
                break
            }
            if migrationsToRun.contains(migration.key) {
                if !state.isResolved {
                    progress?(.renderStart)
                    try state.resolve()
                    progress?(.renderSuccess)
                }
                state = try applyMigration(state, migration, fake: fake, fakeInitial: fakeInitial)
                migrationsToRun.remove(migration.key)
            }
        }
        return state
    }

    // Django: django.db.migrations.executor.MigrationExecutor._migrate_all_backwards
    /// Unapplies the migrations of `plan`, in plan order.
    ///
    /// Unapplying a migration needs the project state before it, so the states before each of them
    /// are computed in a first run over the full plan and the migrations are unapplied in a second.
    func migrateAllBackwards(_ plan: Plan, _ fullPlan: Plan, fake: Bool) throws -> ProjectState {
        var migrationsToRun = Set(plan.map(\.migration.key))
        // Holds all migration states prior to the migrations being unapplied.
        var states = [MigrationKey: ProjectState]()
        var state = try createProjectState()
        var appliedMigrations = appliedInGraph
        progress?(.renderStart)
        for (migration, _) in fullPlan {
            if migrationsToRun.isEmpty {
                break
            }
            if migrationsToRun.contains(migration.key) {
                if !state.isResolved {
                    try state.resolve()
                }
                // The state before this migration.
                states[migration.key] = state
                // The old state keeps as-is, we continue with the new state.
                state = try migration.mutateState(state)
                migrationsToRun.remove(migration.key)
            } else if appliedMigrations.contains(migration.key) {
                // Only mutate the state if the migration is actually applied to make sure the
                // resulting state doesn't include changes from unrelated migrations.
                state = try migration.mutateState(state)
            }
        }
        progress?(.renderSuccess)

        var lastUnapplied: (key: MigrationKey, state: ProjectState)?
        for (migration, _) in plan {
            guard let before = states[migration.key] else {
                continue
            }
            try unapplyMigration(before, migration, fake: fake)
            appliedMigrations.remove(migration.key)
            lastUnapplied = (migration.key, before)
        }

        // Generate the post migration state by starting from the state before the last migration is
        // unapplied and mutating it to include all the remaining applied migrations.
        guard let last = lastUnapplied else {
            return state
        }
        var result = last.state
        let rest = fullPlan.drop { $0.migration.key != last.key }
        for (migration, _) in rest where appliedMigrations.contains(migration.key) {
            result = try migration.mutateState(result)
        }
        return result
    }

    // Django: django.db.migrations.executor.MigrationExecutor.apply_migration
    /// Runs a migration forwards and records it.
    ///
    /// For an atomic migration the history row is written inside the migration's transaction, so a
    /// crash between commit and record is not possible (design deviation V4). A non-atomic migration
    /// is recorded after its last statement, outside any transaction, as in Django.
    @discardableResult
    package func applyMigration(_ state: ProjectState, _ migration: Migration, fake: Bool = false,
                                fakeInitial: Bool = false) throws -> ProjectState {
        var state = state
        var fake = fake
        var recorded = false
        progress?(.applyStart(migration, fake: fake))
        if !fake {
            if fakeInitial {
                // Test to see if this is an already-applied initial migration.
                let (applied, after) = try detectSoftApplied(state, migration)
                if applied {
                    // Only a migration that counts as applied continues from its own after-state:
                    // one that still has to run must start from the state before it.
                    state = after ?? state
                    fake = true
                }
            }
            if !fake {
                // Alright, do it normally.
                state = try run(migration) { editor in try migration.apply(state, editor) } record: {
                    try self.recordMigration(migration.key)
                }
                recorded = migration.atomic
            }
        }
        if !recorded {
            try recordMigration(migration.key)
        }
        progress?(.applySuccess(migration, fake: fake))
        return state
    }

    // Django: django.db.migrations.executor.MigrationExecutor.unapply_migration
    /// Runs a migration backwards and removes its record, inside the same transaction when the
    /// migration is atomic (design deviation V4).
    @discardableResult
    package func unapplyMigration(_ state: ProjectState, _ migration: Migration,
                                  fake: Bool = false) throws -> ProjectState {
        var state = state
        var recorded = false
        progress?(.unapplyStart(migration, fake: fake))
        if !fake {
            state = try run(migration) { editor in try migration.unapply(state, editor) } record: {
                try self.recordMigration(migration.key, forward: false)
            }
            recorded = migration.atomic
        }
        if !recorded {
            try recordMigration(migration.key, forward: false)
        }
        progress?(.unapplySuccess(migration, fake: fake))
        return state
    }

    /// Opens a schema editor for a migration and runs `body` in it. `record` runs just before the
    /// commit of an atomic migration.
    private func run(_ migration: Migration, _ body: (SchemaEditor) throws -> ProjectState,
                     record: @escaping () throws -> Void) throws -> ProjectState {
        try connection.schemaEditor(routing: migrator.routing, atomic: migration.atomic,
                                    foreignKeyCheck: migrator.foreignKeyCheckScope,
                                    beforeCommit: migration.atomic ? record : nil, body)
    }
}
