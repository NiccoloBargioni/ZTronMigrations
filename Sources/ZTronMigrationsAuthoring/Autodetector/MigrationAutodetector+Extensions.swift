import ZTronMigrations

// Django: none; the counterpart of the generators for the triggers and views of design 4.11

extension MigrationAutodetector {
    /// Drops the triggers and views that are gone or whose definition changed.
    ///
    /// These operations go in front of everything else the run generates for the app, triggers before
    /// views and each kind in the reverse of the order the old state declares it, so that what
    /// depends on something is dropped before it.
    func generateDeletedExtensions() {
        let triggers = fromState.triggers.filter { !fromState.realApps.contains($0.app) }
        for trigger in triggers.reversed() where isChanged(trigger, toState.trigger(trigger.app, trigger.name)) {
            addExtension(trigger.app, DeleteTrigger(name: trigger.name), to: \.leadingOperations)
        }
        let views = fromState.views.filter { !fromState.realApps.contains($0.app) }
        for view in views.reversed() where toState.view(view.app, view.name)?.sql != view.sql {
            addExtension(view.app, DeleteView(name: view.name), to: \.leadingOperations)
        }
    }

    /// Creates the views and triggers that are new or whose definition changed.
    ///
    /// These operations go behind everything else the run generates for the app, views before
    /// triggers and each kind in the order the new state declares it.
    ///
    /// - Parameter convertApps: Apps without migrations that get initial ones.
    func generateCreatedExtensions(_ convertApps: Set<String>) {
        for view in toState.views {
            let isMigrated = !fromState.realApps.contains(view.app)
            guard isMigrated || convertApps.contains(view.app),
                  !isMigrated || fromState.view(view.app, view.name)?.sql != view.sql else {
                continue
            }
            addExtension(view.app, CreateView(name: view.name, sql: view.sql, dependsOn: view.dependsOn),
                         to: \.trailingOperations)
        }
        for trigger in toState.triggers {
            let isMigrated = !fromState.realApps.contains(trigger.app)
            guard isMigrated || convertApps.contains(trigger.app),
                  !isMigrated || isChanged(trigger, fromState.trigger(trigger.app, trigger.name)) else {
                continue
            }
            let operation = CreateTrigger(name: trigger.name, model: trigger.model, sql: trigger.sql,
                                          dependsOn: trigger.dependsOn)
            addExtension(trigger.app, operation, to: \.trailingOperations)
        }
    }

    /// Whether a trigger has no counterpart in the other state, or one with another statement or on
    /// another model. `dependsOn` only orders operations and is not part of the definition.
    private func isChanged(_ trigger: TriggerState, _ other: TriggerState?) -> Bool {
        guard let other else {
            return true
        }
        return trigger.sql != other.sql
            || resolveRelation(trigger.model, app: trigger.app, model: "") != resolveRelation(other.model, app: other.app, model: "")
    }

    private func addExtension(_ app: String, _ operation: any MigrationOperation,
                              to list: ReferenceWritableKeyPath<MigrationAutodetector, OrderedDictionary<String, [Generated]>>) {
        let generated = generated(app, operation)
        self[keyPath: list].update(app, default: []) { $0.append(generated) }
    }
}
