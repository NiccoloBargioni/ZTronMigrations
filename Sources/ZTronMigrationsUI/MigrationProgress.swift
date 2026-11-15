import ZTronMigrations

/// How far a migration run has come: what a progress view shows.
public struct MigrationProgress: Equatable, Sendable {
    /// Every step of the run, in order. Empty until the plan is known.
    public private(set) var plan: [MigrationStep] = []

    /// The number of steps that are done.
    public private(set) var completed = 0

    /// The step that is running, or the last one that ran.
    public private(set) var current: MigrationStep?

    /// Progress before anything is known.
    public init() {}

    /// The share of the plan that is done, from 0 to 1, or `nil` while the plan is unknown or empty.
    /// `ProgressView(value:)` shows `nil` as indeterminate.
    public var fraction: Double? {
        plan.isEmpty ? nil : min(1, Double(completed) / Double(plan.count))
    }

    /// One line that says what is happening, for example `Apply ztron.0002_gallery_rating`.
    public var title: String {
        current?.description ?? "Preparing the database"
    }

    /// Advances with an event of the run.
    package mutating func record(_ event: MigrationEvent) {
        switch event {
        case .willMigrate(_, let plan):
            if self.plan.isEmpty {
                self.plan = plan
            }
        case .started(let step, _):
            current = step
        case .finished(let step, _):
            current = step
            completed += 1
        case .renderingStates, .renderedStates, .didMigrate:
            break
        }
    }
}
