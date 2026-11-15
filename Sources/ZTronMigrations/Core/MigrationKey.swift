/// Identifies a migration: the label of its app and its name, Django's `(app_label, migration_name)`.
///
/// Keys order like a Python tuple of strings, which is the order Django sorts plans, leaves and roots by.
public struct MigrationKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    /// The label of the app the migration belongs to.
    public let app: String

    /// The name of the migration, for example `0001_initial`.
    public let name: String

    /// Creates a key.
    ///
    /// - Parameters:
    ///   - app: The label of the app the migration belongs to.
    ///   - name: The name of the migration.
    public init(_ app: String, _ name: String) {
        self.app = app
        self.name = name
    }

    public static func < (lhs: MigrationKey, rhs: MigrationKey) -> Bool {
        if lhs.app != rhs.app {
            return pythonLess(lhs.app, rhs.app)
        }
        return pythonLess(lhs.name, rhs.name)
    }

    /// `app.name`, the form Django prints a migration in.
    public var description: String {
        "\(app).\(name)"
    }

    /// `('app', 'name')`, the form a Python tuple takes in Django's messages.
    package var tupleDescription: String {
        "(\(pythonRepr(app)), \(pythonRepr(name)))"
    }
}

/// One migration of a plan together with the direction it runs in.
public struct MigrationStep: Hashable, Sendable, CustomStringConvertible {
    /// The migration.
    public let key: MigrationKey

    /// `true` when the migration is unapplied rather than applied.
    public let backwards: Bool

    package init(_ key: MigrationKey, backwards: Bool) {
        self.key = key
        self.backwards = backwards
    }

    public var description: String {
        backwards ? "Unapply \(key)" : "Apply \(key)"
    }
}

/// Where a plan ends: at a migration, or before the first migration of an app.
package enum MigrationTarget: Hashable, Sendable {
    /// Up to and including this migration.
    case migration(MigrationKey)

    /// Django's `(app_label, None)`: nothing of the app applied.
    case zero(app: String)

    package var app: String {
        switch self {
        case .migration(let key): key.app
        case .zero(let app): app
        }
    }
}
