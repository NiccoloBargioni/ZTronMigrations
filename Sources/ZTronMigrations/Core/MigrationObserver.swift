/// Receives what happens while a migrator works: Django's progress callback and its `pre_migrate`
/// and `post_migrate` signals, as one boundary.
///
/// A progress view, a logger or a test conforms to it and is handed to `Migrator.observer(_:)`.
/// Events arrive on the thread that runs the migration.
public protocol MigrationObserver: Sendable {
    /// Called once per event, in order.
    func migrator(_ migrator: Migrator, did event: MigrationEvent)
}

/// One thing that happened during `migrate`.
public enum MigrationEvent: Sendable, Equatable {
    /// The plan is known and nothing has run yet. Sent once per registered app, in registration
    /// order. Django: `pre_migrate`.
    case willMigrate(app: String, plan: [MigrationStep])

    /// The states the plan needs are being computed. Django: `render_start`.
    case renderingStates

    /// The states are ready. Django: `render_success`.
    case renderedStates

    /// A migration is about to be applied or unapplied. Django: `apply_start`, `unapply_start`.
    case started(MigrationStep, fake: Bool)

    /// A migration was applied or unapplied. Django: `apply_success`, `unapply_success`.
    case finished(MigrationStep, fake: Bool)

    /// Every step of the plan ran. Sent once per registered app, in registration order.
    /// Django: `post_migrate`.
    case didMigrate(app: String, plan: [MigrationStep])
}

/// Receives the text a migrator prints: what Django's commands write to standard output and
/// standard error.
///
/// `ConsoleOutput` prints to the terminal and `BufferedOutput` collects for a test or a view.
public protocol MigrationOutput: Sendable {
    /// Writes one piece of text.
    ///
    /// - Parameters:
    ///   - text: The text, without its line ending.
    ///   - style: What the text is, so that a terminal can colour it.
    ///   - terminator: What follows the text; a line feed unless a line is still being built.
    func write(_ text: String, style: OutputStyle, terminator: String)
}

/// The roles Django's commands give their output.
public enum OutputStyle: String, Sendable {
    /// Plain text.
    case plain
    /// A heading such as `Running migrations:`.
    case heading
    /// A label such as `Apply all migrations: `.
    case label
    /// `OK`, and other good news.
    case success
    /// Something that needs attention but did not stop the command.
    case warning
    /// A hint.
    case notice
    /// A failure. Goes to standard error.
    case error
}
