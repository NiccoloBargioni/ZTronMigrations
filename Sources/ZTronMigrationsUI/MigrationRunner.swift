#if canImport(Combine)
import Combine
import ZTronMigrations

/// Runs a migrator off the main thread and publishes how it goes: the model behind `MigrationGate`,
/// and the piece to build a custom interface on.
///
///     @StateObject private var runner = MigrationRunner(ZTronSchema.migrator, on: database)
///
///     switch runner.phase {
///     case .idle, .migrating: SplashView()
///     case .finished: RootView()
///     case .failed(let error): FailureView(error)
///     }
@MainActor
public final class MigrationRunner: ObservableObject {
    /// Where a run stands.
    public enum Phase: Sendable {
        /// Nothing has run yet.
        case idle

        /// A run is in flight.
        case migrating(MigrationProgress)

        /// The database is up to date. The steps that ran are attached; none if it already was.
        case finished([MigrationStep])

        /// The run failed. The database is as it was before the migration that failed.
        case failed(any Error)
    }

    /// Where the run stands. Changes on the main actor.
    @Published public private(set) var phase = Phase.idle

    private let migrator: Migrator
    private let database: any MigrationDatabase
    private var progress = MigrationProgress()

    /// Creates a runner. Nothing happens until `run()`.
    ///
    /// - Parameters:
    ///   - migrator: The migrator to run. Its modes apply, so `migrator.fakeInitial()` works here too.
    ///   - database: Hands out the connection to migrate.
    public init(_ migrator: Migrator, on database: any MigrationDatabase) {
        self.migrator = migrator
        self.database = database
    }

    /// `true` once the database is up to date.
    public var isFinished: Bool {
        if case .finished = phase {
            return true
        }
        return false
    }

    /// Migrates the database. Does nothing while a run is in flight or after one succeeded; after a
    /// failure it tries again.
    public func run() async {
        switch phase {
        case .migrating, .finished:
            return
        case .idle, .failed:
            break
        }
        progress = MigrationProgress()
        phase = .migrating(progress)
        let (events, continuation) = AsyncStream.makeStream(of: MigrationEvent.self)
        let observed = migrator.observer(EventForwarder(continuation: continuation))
        let consumer = Task { [weak self] in
            for await event in events {
                self?.record(event)
            }
        }
        let outcome: Phase
        do {
            outcome = .finished(try await database.withConnection { db in try observed.migrate(db) })
        } catch {
            outcome = .failed(error)
        }
        continuation.finish()
        await consumer.value
        phase = outcome
    }

    private func record(_ event: MigrationEvent) {
        progress.record(event)
        phase = .migrating(progress)
    }
}

/// Carries events from the thread that migrates to the stream the runner reads on the main actor.
private struct EventForwarder: MigrationObserver {
    let continuation: AsyncStream<MigrationEvent>.Continuation

    func migrator(_ migrator: Migrator, did event: MigrationEvent) {
        continuation.yield(event)
    }
}
#endif
