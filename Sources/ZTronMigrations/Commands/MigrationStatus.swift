import Foundation

/// One migration and where it stands on a database: a row of `showmigrations`.
public struct MigrationStatus: Hashable, Sendable, Identifiable {
    /// The mark `showmigrations --list` prints in front of a migration.
    public enum Mark: Sendable {
        /// `[X]`: recorded as applied.
        case applied

        /// `[ ]`: not applied.
        case pending

        /// `[-]`: a squash whose replaced migrations are all applied, but which is not recorded
        /// itself yet. The next `migrate` records it.
        case softApplied
    }

    /// The migration.
    public let key: MigrationKey

    /// Whether it is applied.
    public let mark: Mark

    /// When it was applied, if it is.
    public let appliedAt: Date?

    /// The number of migrations it squashes; `0` for an ordinary migration.
    public let replacedCount: Int

    // swiftlint:disable:next identifier_name
    public var id: MigrationKey {
        key
    }

    package init(key: MigrationKey, mark: Mark, appliedAt: Date? = nil, replacedCount: Int = 0) {
        self.key = key
        self.mark = mark
        self.appliedAt = appliedAt
        self.replacedCount = replacedCount
    }
}
