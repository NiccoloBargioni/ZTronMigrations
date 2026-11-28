import SQLite

extension MigrationExecutor {
    // Django: django.db.migrations.executor.MigrationExecutor.detect_soft_applied
    /// Tests whether a migration has been implicitly applied: that the tables or columns it would
    /// create exist. It is meant for initial migrations only, as it looks at `CreateModel` and
    /// `AddField` alone.
    ///
    /// - Parameters:
    ///   - projectState: The state before the migration, or `nil` to take it from the graph.
    ///   - migration: The migration to test.
    /// - Returns: Whether it counts as applied, and the state to continue with: the state after the
    ///   migration when it does, `projectState` otherwise.
    package func detectSoftApplied(_ projectState: ProjectState?,
                                   _ migration: Migration) throws -> (applied: Bool, state: ProjectState?) {
        if let initial = migration.initial {
            if !initial {
                // Bail if it's NOT an initial migration.
                return (false, projectState)
            }
        } else if migrator.dependencyKeys(of: migration).contains(where: { $0.app == migration.appLabel }) {
            // Bail if the migration isn't the first one in its app.
            return (false, projectState)
        }
        let afterState = try projectState.map { try migration.mutateState($0) }
            ?? loader.projectState(nodes: [migration.key], atEnd: true)
        let introspection = Introspection(connection)
        // SQLite ignores the case of table names, for the letters A to Z only.
        let existingTables = Set(try introspection.tableNames().map(\.sqliteFolded))
        var foundCreateModel = false
        var foundAddField = false
        // Make sure all create model and add field operations are done.
        for operation in migration.operations.list {
            if let operation = operation as? CreateModel {
                guard let model = try detectable(operation.model.name, of: migration, in: afterState) else {
                    continue
                }
                if !existingTables.contains(model.tableName.sqliteFolded) {
                    return (false, projectState)
                }
                foundCreateModel = true
            } else if let operation = operation as? AddField {
                guard let model = try detectable(operation.modelName, of: migration, in: afterState) else {
                    continue
                }
                let column = model.effectiveFields[operation.name]?.column(named: operation.name) ?? operation.name
                let columns = try introspection.columnNames(table: model.tableName).map(\.sqliteFolded)
                if !columns.contains(column.sqliteFolded) {
                    return (false, projectState)
                }
                foundAddField = true
            }
        }
        // If we get this far and we found at least one CreateModel or AddField migration, the
        // migration is considered implicitly applied.
        return (foundCreateModel || foundAddField, afterState)
    }

    // Django: `should_skip_detecting_model` and the swapped-model lookup inside detect_soft_applied
    /// The model whose table is looked for, or `nil` for a model without a table of its own on this
    /// database: unmanaged, or routed elsewhere.
    private func detectable(_ name: String, of migration: Migration, in state: ProjectState) throws -> Model? {
        var model = try state.model(migration.appLabel, name)
        if let swapped = migrator.routing.swapped(model) {
            // The model to test with comes from the declared schema, as it's not a direct dependency.
            let key = resolveRelation(swapped, app: model.appLabel, model: model.name)
            let declared = migrator.app(labelled: key.app)?.models.first { $0.nameLower == key.name }
            guard let replacement = state.renderedModel(key) ?? declared else {
                throw MigrationError.invalid(
                    "No installed app with label '\(key.app)' has a model named '\(key.name)'."
                )
            }
            model = replacement
        }
        guard model.managed, migrator.routing.allowMigrate(app: migration.appLabel, model: model.nameLower) else {
            return nil
        }
        return model
    }
}
