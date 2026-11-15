#if canImport(SwiftUI)
import SwiftUI
import ZTronMigrations

/// Every app's migrations with their applied state: `showmigrations` as a list, for a debug screen.
///
///     MigrationList(ZTronSchema.migrator, on: database)
public struct MigrationList: View {
    @StateObject private var model: MigrationListModel

    /// Creates the list. It reads the history when it appears and when it is refreshed.
    ///
    /// - Parameters:
    ///   - migrator: The migrator whose migrations are listed.
    ///   - database: Hands out the connection whose history is read.
    public init(_ migrator: Migrator, on database: any MigrationDatabase) {
        _model = StateObject(wrappedValue: MigrationListModel(migrator, on: database))
    }

    public var body: some View {
        MigrationListContent(model: model)
            .task { await model.load() }
            .refreshable { await model.load() }
    }

    /// The statuses grouped by app, keeping the order they arrive in.
    package nonisolated static func sections(_ statuses: [MigrationStatus]) -> [(app: String, statuses: [MigrationStatus])] {
        var sections = [(app: String, statuses: [MigrationStatus])]()
        for status in statuses {
            if let index = sections.firstIndex(where: { $0.app == status.key.app }) {
                sections[index].statuses.append(status)
            } else {
                sections.append((status.key.app, [status]))
            }
        }
        return sections
    }
}

/// Reads the statuses a `MigrationList` shows.
@MainActor
final class MigrationListModel: ObservableObject {
    /// Every migration with its applied state, as last read.
    @Published private(set) var statuses = [MigrationStatus]()

    /// Why the last read failed, if it did.
    @Published private(set) var failure: String?

    private let migrator: Migrator
    private let database: any MigrationDatabase

    init(_ migrator: Migrator, on database: any MigrationDatabase) {
        self.migrator = migrator
        self.database = database
    }

    /// Reads the history. A failure keeps the statuses that were read before.
    func load() async {
        do {
            let migrator = migrator
            statuses = try await database.withConnection { db in try migrator.status(db) }
            failure = nil
        } catch {
            failure = String(describing: error)
        }
    }
}

/// The rows of a `MigrationList`, one section per app.
struct MigrationListContent: View {
    @ObservedObject var model: MigrationListModel

    var body: some View {
        List {
            if let failure = model.failure {
                Text(failure)
                    .foregroundColor(.red)
            }
            ForEach(MigrationList.sections(model.statuses), id: \.app) { section in
                Section(header: Text(section.app)) {
                    ForEach(section.statuses) { status in
                        MigrationRow(status)
                    }
                }
            }
        }
    }
}

/// One row of a `MigrationList`: the mark, the migration's name, and when it was applied.
public struct MigrationRow: View {
    private let status: MigrationStatus

    /// Creates the row.
    ///
    /// - Parameter status: The migration and its applied state.
    public init(_ status: MigrationStatus) {
        self.status = status
    }

    public var body: some View {
        HStack {
            Image(systemName: MigrationRow.symbol(status.mark))
                .foregroundColor(status.mark == .pending ? .secondary : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(MigrationRow.title(status))
                if let appliedAt = status.appliedAt {
                    Text(appliedAt, style: .date)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The SF Symbol for a mark.
    package nonisolated static func symbol(_ mark: MigrationStatus.Mark) -> String {
        switch mark {
        case .applied:
            "checkmark.circle.fill"
        case .pending:
            "circle"
        case .softApplied:
            "minus.circle"
        }
    }

    /// The name, followed by Django's note for a squash.
    package nonisolated static func title(_ status: MigrationStatus) -> String {
        status.replacedCount > 0
            ? "\(status.key.name) (\(status.replacedCount) squashed migrations)"
            : status.key.name
    }
}
#endif
