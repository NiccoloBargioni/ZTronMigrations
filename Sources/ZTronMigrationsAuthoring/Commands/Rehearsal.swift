import SQLite
import ZTronMigrations

// Design 4.9, deviation V11
/// Tries generated migrations on an in-memory database before anything is written.
///
/// Dependencies come from the client, so an under-declared set can produce an order that does not
/// apply, which Django's own derivation cannot. The database is built from the state the
/// migrations start from, with `createModel` and no history replay, and from then on it follows
/// the state: SQL and Swift code are not run, because they are about data that is not there, and
/// an operation that keeps its own account of the state (`runSQL(state:)`,
/// `separate(database:state:)`) is applied through that account.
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
                    do {
                        try apply(operation, migration.appLabel, editor, &current)
                    } catch {
                        throw failure(error, migration, index, operation)
                    }
                }
                return current
            }
        }
    }

    /// Applies one operation to the state and to the rehearsal database, which follows the state.
    private static func apply(_ operation: any MigrationOperation, _ app: String, _ editor: SchemaEditor,
                              _ state: inout ProjectState) throws {
        // What the operation says it does to the schema, where that is not what it runs.
        let account: [any MigrationOperation]?
        if let operation = operation as? RunSQL {
            account = operation.stateOperations
        } else if let operation = operation as? SeparateDatabaseAndState {
            account = operation.stateOperations
        } else if operation is RunSwift {
            account = []
        } else {
            account = nil
        }
        guard let account else {
            let before = state
            try operation.stateForwards(app, &state)
            try operation.databaseForwards(app, editor, from: before, to: state)
            return
        }
        for operation in account {
            try apply(operation, app, editor, &state)
        }
    }

    /// Creates the tables, views and triggers of a state, in that order: a trigger can be on a view.
    private static func build(_ state: ProjectState, in db: Connection, _ routing: MigrationRouting) throws {
        try db.schemaEditor(routing: routing) { editor in
            for model in state.orderedModels where routing.allowMigrateModel(model) {
                try editor.createModel(model, in: state)
                try editor.alterIndexTogether(model, [], model.indexTogether)
            }
            for statement in state.views.map(\.sql) + state.triggers.map(\.sql) {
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
