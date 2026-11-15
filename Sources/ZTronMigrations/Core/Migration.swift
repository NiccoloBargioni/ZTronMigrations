// Django: django.db.migrations.migration.Migration
/// A named, ordered list of operations, described by chaining.
///
///     Migration("0002_gallery_rating")
///         .after("0001_initial")
///         .addField("Gallery", "rating", Field(Double.self).null())
///
/// A migration belongs to the app it is registered under with `Migrator.app(_:_:)`. Two migrations
/// are equal when their app and name are, as in Django.
public struct Migration: Hashable, Sendable, CustomStringConvertible, OperationChain {
    /// The name of the migration, for example `0002_gallery_rating`.
    package var name: String

    /// The label of the app. Empty until the migration is registered.
    package var appLabel = ""

    package var operationList = Operations()

    /// Migrations that must be applied first. An empty app label means the migration's own app.
    package var dependencies: [MigrationDependency] = []

    /// Migrations that must be applied after this one. Django: `run_before`.
    package var runBefore: [MigrationKey] = []

    /// The migrations this one squashes.
    package var replaces: [MigrationKey] = []

    /// `true` for the migration that creates an app's tables, `nil` to let position decide.
    package var initial: Bool?

    /// Whether the migration runs in one transaction.
    package var atomic = true

    /// Starts the declaration of a migration.
    ///
    /// - Parameter name: The name, unique within its app. By convention it starts with a number.
    public init(_ name: String) {
        self.name = name
    }

    public var operations: Operations {
        operationList
    }

    public func with(_ operations: Operations) -> Migration {
        with { $0.operationList = operations }
    }

    /// The migration's key.
    package var key: MigrationKey {
        MigrationKey(appLabel, name)
    }

    public static func == (lhs: Migration, rhs: Migration) -> Bool {
        lhs.key == rhs.key
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
    }

    public var description: String {
        "\(appLabel).\(name)"
    }
}

// MARK: - Chaining

extension Migration {
    /// Marks the migration as the one that creates its app's tables, which is what `fakeInitial()` looks for.
    ///
    /// - Parameter isInitial: Pass `false` to state that it is not, whatever its position.
    /// - Returns: A copy of the migration.
    public func initial(_ isInitial: Bool = true) -> Migration {
        with { $0.initial = isInitial }
    }

    /// Runs the migration without a surrounding transaction, so that it can commit in steps.
    ///
    /// - Returns: A copy of the migration.
    public func nonAtomic() -> Migration {
        with { $0.atomic = false }
    }

    /// Requires a migration of the same app to be applied first.
    ///
    /// - Parameter name: The name of the migration.
    /// - Returns: A copy of the migration.
    public func after(_ name: String) -> Migration {
        after(appLabel, name)
    }

    /// Requires a migration of another app to be applied first.
    ///
    /// - Parameters:
    ///   - app: The label of the other app.
    ///   - name: The name of the migration, or `__first__` or `__latest__`.
    /// - Returns: A copy of the migration.
    public func after(_ app: String, _ name: String) -> Migration {
        with { $0.dependencies.append(.migration(MigrationKey(app, name))) }
    }

    /// Requires the first migration of the app that provides a swappable model.
    ///
    /// - Parameter setting: The name given to `Migrator.swappable(_:_:)`.
    /// - Returns: A copy of the migration.
    public func after(swappable setting: String) -> Migration {
        with { $0.dependencies.append(.swappable(setting: setting)) }
    }

    /// Requires this migration to be applied before a migration of another app. Django: `run_before`.
    ///
    /// - Parameters:
    ///   - app: The label of the other app.
    ///   - name: The name of the migration.
    /// - Returns: A copy of the migration.
    public func before(_ app: String, _ name: String) -> Migration {
        with { $0.runBefore.append(MigrationKey(app, name)) }
    }

    /// Declares that this migration squashes migrations of the same app.
    ///
    /// - Parameter names: The names of the replaced migrations.
    /// - Returns: A copy of the migration.
    public func replacing(_ names: String...) -> Migration {
        with { $0.replaces.append(contentsOf: names.map { MigrationKey(appLabel, $0) }) }
    }

    /// Declares that this migration squashes a migration of another app.
    ///
    /// - Parameters:
    ///   - name: The name of the replaced migration.
    ///   - app: The label of the other app.
    /// - Returns: A copy of the migration.
    public func replacing(_ name: String, in app: String) -> Migration {
        with { $0.replaces.append(MigrationKey(app, name)) }
    }

    package func with(_ change: (inout Migration) -> Void) -> Migration {
        var copy = self
        change(&copy)
        return copy
    }

    // Django: django.db.migrations.migration.Migration.mutate_state
    /// The state after this migration, given the state before it.
    package func mutateState(_ state: ProjectState) throws -> ProjectState {
        var newState = state
        for operation in operationList.list {
            try operation.stateForwards(appLabel, &newState)
        }
        return newState
    }

    /// The migration as a member of `app`: its label set, and every reference to "this app" resolved.
    package func bound(to app: String) -> Migration {
        func resolve(_ key: MigrationKey) -> MigrationKey {
            key.app.isEmpty ? MigrationKey(app, key.name) : key
        }
        return with {
            $0.appLabel = app
            $0.dependencies = $0.dependencies.map { dependency in
                if case .migration(let key) = dependency {
                    return .migration(resolve(key))
                }
                return dependency
            }
            $0.runBefore = $0.runBefore.map(resolve)
            $0.replaces = $0.replaces.map(resolve)
        }
    }
}

/// What a migration depends on.
package enum MigrationDependency: Hashable, Sendable {
    /// Another migration. The name may be `__first__` or `__latest__`.
    case migration(MigrationKey)

    /// Django: `swappable_dependency(settings.X)`.
    case swappable(setting: String)
}
