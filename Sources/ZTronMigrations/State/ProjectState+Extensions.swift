// MARK: - Triggers

extension ProjectState {
    /// The trigger called `name` of `app`.
    package func trigger(_ app: String, _ name: String) -> TriggerState? {
        triggers.first { $0.app == app && $0.name == name }
    }

    /// The triggers of `app`, in creation order.
    package func triggers(of app: String) -> [TriggerState] {
        triggers.filter { $0.app == app }
    }

    /// Records a trigger.
    ///
    /// - Throws: `MigrationError.invalid` when the app already has a trigger of that name.
    package mutating func addTrigger(_ trigger: TriggerState) throws {
        guard self.trigger(trigger.app, trigger.name) == nil else {
            throw MigrationError.invalid("App '\(trigger.app)' already has a trigger named '\(trigger.name)'.")
        }
        triggers.append(trigger)
    }

    /// Forgets a trigger and returns it, so that the operation that deletes it can be reversed.
    ///
    /// - Throws: `MigrationError.invalid` when the app has no trigger of that name.
    @discardableResult
    package mutating func removeTrigger(_ app: String, _ name: String) throws -> TriggerState {
        guard let index = triggers.firstIndex(where: { $0.app == app && $0.name == name }) else {
            throw MigrationError.invalid("App '\(app)' has no trigger named '\(name)'.")
        }
        return triggers.remove(at: index)
    }
}

// MARK: - Views

extension ProjectState {
    /// The view called `name` of `app`.
    package func view(_ app: String, _ name: String) -> ViewState? {
        views.first { $0.app == app && $0.name == name }
    }

    /// The views of `app`, in creation order.
    package func views(of app: String) -> [ViewState] {
        views.filter { $0.app == app }
    }

    /// Records a view.
    ///
    /// - Throws: `MigrationError.invalid` when the app already has a view of that name.
    package mutating func addView(_ view: ViewState) throws {
        guard self.view(view.app, view.name) == nil else {
            throw MigrationError.invalid("App '\(view.app)' already has a view named '\(view.name)'.")
        }
        views.append(view)
    }

    /// Forgets a view and returns it, so that the operation that deletes it can be reversed.
    ///
    /// - Throws: `MigrationError.invalid` when the app has no view of that name.
    @discardableResult
    package mutating func removeView(_ app: String, _ name: String) throws -> ViewState {
        guard let index = views.firstIndex(where: { $0.app == app && $0.name == name }) else {
            throw MigrationError.invalid("App '\(app)' has no view named '\(name)'.")
        }
        return views.remove(at: index)
    }
}
