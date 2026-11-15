#if canImport(SwiftUI)
import SwiftUI
import ZTronMigrations

/// Migrates the database when it appears, and shows its content only once that succeeded.
///
///     MigrationGate(ZTronSchema.migrator, on: DatabaseFile(path)) {
///         RootView()
///     }
///     .progress { progress in ProgressView(progress.title, value: progress.fraction) }
///     .failure { error, retry in FailureView(error, retry: retry) }
///
/// The content, the progress view and the failure view find the `MigrationRunner` in the environment.
public struct MigrationGate<Content: View, Progress: View, Failure: View>: View {
    @StateObject private var runner: MigrationRunner

    private let migrator: Migrator
    private let database: any MigrationDatabase
    private let content: () -> Content
    private let progress: (MigrationProgress) -> Progress
    private let failure: (any Error, @escaping () -> Void) -> Failure

    private init(_ migrator: Migrator, _ database: any MigrationDatabase, content: @escaping () -> Content,
                 progress: @escaping (MigrationProgress) -> Progress,
                 failure: @escaping (any Error, @escaping () -> Void) -> Failure) {
        self.migrator = migrator
        self.database = database
        self.content = content
        self.progress = progress
        self.failure = failure
        _runner = StateObject(wrappedValue: MigrationRunner(migrator, on: database))
    }

    public var body: some View {
        MigrationPhaseView(runner: runner, content: content, progress: progress, failure: failure)
            .task { await runner.run() }
            .environmentObject(runner)
    }

    /// Replaces the view shown while the migration runs.
    ///
    /// - Parameter view: Builds the view from the progress so far.
    /// - Returns: A gate that shows it.
    public func progress<NewProgress: View>(
        @ViewBuilder _ view: @escaping (MigrationProgress) -> NewProgress
    ) -> MigrationGate<Content, NewProgress, Failure> {
        MigrationGate<Content, NewProgress, Failure>(migrator, database, content: content, progress: view,
                                                     failure: failure)
    }

    /// Replaces the view shown when the migration failed.
    ///
    /// - Parameter view: Builds the view from the error and an action that tries again.
    /// - Returns: A gate that shows it.
    public func failure<NewFailure: View>(
        @ViewBuilder _ view: @escaping (any Error, @escaping () -> Void) -> NewFailure
    ) -> MigrationGate<Content, Progress, NewFailure> {
        MigrationGate<Content, Progress, NewFailure>(migrator, database, content: content, progress: progress,
                                                     failure: view)
    }
}

/// Shows what the phase of a runner calls for: progress, the content, or the failure.
struct MigrationPhaseView<Content: View, Progress: View, Failure: View>: View {
    @ObservedObject var runner: MigrationRunner

    let content: () -> Content
    let progress: (MigrationProgress) -> Progress
    let failure: (any Error, @escaping () -> Void) -> Failure

    var body: some View {
        ZStack {
            switch runner.phase {
            case .idle:
                progress(MigrationProgress())
            case .migrating(let progress):
                self.progress(progress)
            case .finished:
                content()
            case .failed(let error):
                failure(error) { [runner] in
                    Task { await runner.run() }
                }
            }
        }
    }
}

extension MigrationGate where Progress == MigrationProgressView, Failure == MigrationFailureView {
    /// A gate with the default progress and failure views.
    ///
    /// - Parameters:
    ///   - migrator: The migrator to run. Its modes apply, so `migrator.fakeInitial()` works here too.
    ///   - database: Hands out the connection to migrate.
    ///   - content: The interface to show once the database is up to date.
    public init(_ migrator: Migrator, on database: any MigrationDatabase,
                @ViewBuilder content: @escaping () -> Content) {
        self.init(migrator, database, content: content,
                  progress: { MigrationProgressView($0) },
                  failure: { MigrationFailureView($0, retry: $1) })
    }
}

extension View {
    /// Shows this view only after the database was migrated, with the default progress and failure views.
    ///
    /// - Parameters:
    ///   - migrator: The migrator to run.
    ///   - database: Hands out the connection to migrate.
    /// - Returns: A `MigrationGate` around this view.
    public func migrated(by migrator: Migrator,
                         on database: any MigrationDatabase) -> MigrationGate<Self, MigrationProgressView, MigrationFailureView> {
        MigrationGate(migrator, on: database) { self }
    }
}

/// The default view while a migration runs: a progress bar and the step in flight.
public struct MigrationProgressView: View {
    private let progress: MigrationProgress

    /// Creates the view.
    ///
    /// - Parameter progress: The progress to show.
    public init(_ progress: MigrationProgress) {
        self.progress = progress
    }

    public var body: some View {
        VStack(spacing: 12) {
            ProgressView(value: progress.fraction)
                .frame(maxWidth: 240)
            Text(progress.title)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}

/// The default view after a migration failed: the error and a button that tries again.
public struct MigrationFailureView: View {
    private let error: any Error
    private let retry: () -> Void

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - error: The error to show.
    ///   - retry: Runs the migration again.
    public init(_ error: any Error, retry: @escaping () -> Void) {
        self.error = error
        self.retry = retry
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text("The database could not be updated")
                .font(.headline)
            Text(String(describing: error))
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
        }
        .padding()
    }
}
#endif
