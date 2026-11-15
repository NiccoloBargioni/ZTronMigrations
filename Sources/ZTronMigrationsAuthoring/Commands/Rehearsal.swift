import SQLite
import ZTronMigrations

// Design 4.9, deviation V11
/// Tries generated migrations on an in-memory database before anything is written.
///
/// Dependencies come from the client, so an under-declared set can produce an order that does not
/// apply, which Django's own derivation cannot. The database is built from the state the
/// migrations start from, with `createModel` and no history replay; operations that run SQL or
/// Swift code are skipped, because they are about data that is not there.
package enum Rehearsal {
    /// Applies `migrations` to a database that has the tables of `state`.
    ///
    /// - Parameters:
    ///   - migrations: The migrations to try, bound to their apps, in any order.
    ///   - state: The state before the first of them.
    ///   - routing: Which models have tables on this database.
    /// - Throws: `MigrationError.unresolvedRelation` for a reference that cannot be resolved, and
    ///   `MigrationError.command` naming the operation for anything else.
    package static func run(_ migrations: [Migration], from state: ProjectState,
                            routing: MigrationRouting = MigrationRouting()) throws {
        let db = try Connection()
        try build(state, in: db, routing)
        var state = state
        for migration in try ordered(migrations) {
            state = try db.schemaEditor(routing: routing) { editor in
                var current = state
                for (index, operation) in migration.operations.list.enumerated() {
                    let before = current
                    do {
                        try operation.stateForwards(migration.appLabel, &current)
                        if !(operation is RunSQL || operation is RunSwift) {
                            try operation.databaseForwards(migration.appLabel, editor, from: before, to: current)
                        }
                    } catch {
                        throw failure(error, migration, index, operation)
                    }
                }
                return current
            }
        }
    }

    /// Creates the tables, triggers and views of a state.
    private static func build(_ state: ProjectState, in db: Connection, _ routing: MigrationRouting) throws {
        try db.schemaEditor(routing: routing) { editor in
            for model in state.orderedModels where routing.allowMigrateModel(model) {
                try editor.createModel(model, in: state)
                try editor.alterIndexTogether(model, [], model.indexTogether)
            }
            for statement in state.triggers.map(\.sql) + state.views.map(\.sql) {
                try editor.execute(statement)
            }
        }
    }

    /// The migrations in an order in which each follows the others it depends on.
    private static func ordered(_ migrations: [Migration]) throws -> [Migration] {
        let keys = Set(migrations.map(\.key))
        var sorter = TopologicalSorter<MigrationKey>()
        for migration in migrations {
            let needed = migration.dependencies.compactMap { dependency -> MigrationKey? in
                if case .migration(let key) = dependency, keys.contains(key) {
                    return key
                }
                return nil
            }
            sorter.add(migration.key, needed)
        }
        guard let order = try? sorter.staticOrder() else {
            throw MigrationError.circularDependency(
                "The generated migrations depend on each other in a cycle: " +
                    migrations.map(\.description).joined(separator: ", ")
            )
        }
        return order.compactMap { key in migrations.first { $0.key == key } }
    }

    private static func failure(_ error: any Error, _ migration: Migration, _ index: Int,
                                _ operation: any MigrationOperation) -> MigrationError {
        let place = "Migration \(migration) does not apply: operation \(index + 1) (\(operation.describe())) failed"
        if case .unresolvedRelation(let message)? = error as? MigrationError {
            return .unresolvedRelation(
                "\(place): \(message). Declare what it depends on with depending(...), or use inferringDependencies()."
            )
        }
        return .command("\(place): \(error). Nothing was written.")
    }
}
