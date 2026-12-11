import ZTronMigrations

// Django: none; the counterpart of the generators for the triggers and views of design 4.11

extension MigrationAutodetector {
    /// Drops the triggers and views that are gone or whose definition changed, and what a recreated
    /// view takes down with it (`takenDownByRecreatedViews()`).
    ///
    /// These operations go in front of everything else the run generates for the app, triggers before
    /// views and each kind in the reverse of the order the old state declares it, so that what
    /// depends on something is dropped before it.
    func generateDeletedExtensions() {
        let takenDown = takenDownByRecreatedViews()
        let triggers = fromState.triggers.filter { !fromState.realApps.contains($0.app) }
        for trigger in triggers.reversed() where isChanged(trigger, toState.trigger(trigger.app, trigger.name))
            || takenDown.triggers.contains(ModelKey(trigger.app, trigger.name)) {
            addExtension(trigger.app, DeleteTrigger(name: trigger.name), to: \.leadingOperations)
        }
        let views = fromState.views.filter { !fromState.realApps.contains($0.app) }
        for view in views.reversed() where toState.view(view.app, view.name)?.sql != view.sql
            || takenDown.views.contains(ModelKey(view.app, view.name)) {
            addExtension(view.app, DeleteView(name: view.name), to: \.leadingOperations)
        }
    }

    /// Creates the views and triggers that are new or whose definition changed, and those that
    /// `generateDeletedExtensions()` took down with a recreated view.
    ///
    /// These operations go behind everything else the run generates for the app, views before
    /// triggers and each kind in the order the new state declares it.
    ///
    /// - Parameter convertApps: Apps without migrations that get initial ones.
    func generateCreatedExtensions(_ convertApps: Set<String>) {
        let takenDown = takenDownByRecreatedViews()
        for view in toState.views {
            let isMigrated = !fromState.realApps.contains(view.app)
            guard isMigrated || convertApps.contains(view.app),
                  !isMigrated || fromState.view(view.app, view.name)?.sql != view.sql
                    || takenDown.views.contains(ModelKey(view.app, view.name)) else {
                continue
            }
            addExtension(view.app, CreateView(name: view.name, sql: view.sql, dependsOn: view.dependsOn),
                         to: \.trailingOperations)
        }
        for trigger in toState.triggers {
            let isMigrated = !fromState.realApps.contains(trigger.app)
            guard isMigrated || convertApps.contains(trigger.app),
                  !isMigrated || isChanged(trigger, fromState.trigger(trigger.app, trigger.name))
                    || takenDown.triggers.contains(ModelKey(trigger.app, trigger.name)) else {
                continue
            }
            let operation = CreateTrigger(name: trigger.name, model: trigger.model, sql: trigger.sql,
                                          dependsOn: trigger.dependsOn)
            addExtension(trigger.app, operation, to: \.trailingOperations)
        }
    }

    /// What SQLite takes down with a view that the run drops and creates again, or cannot keep while
    /// the view is gone: the triggers on it, which SQLite drops with it, and the views and triggers
    /// whose statement names it, which break every rename or rebuild of a table until the view is
    /// back. A view taken down this way takes down what names it in turn. The run drops all of them
    /// with the view and creates them again behind it.
    ///
    /// Only objects of the view's own app count: one migration per app cannot drop an object of
    /// another app before the view and create it again after it. A view that is gone from the new
    /// state takes nothing down: what still names it is a mistake of the declarations, which no
    /// migration can repair.
    private func takenDownByRecreatedViews() -> (views: Set<ModelKey>, triggers: Set<ModelKey>) {
        let views = fromState.views.filter { !fromState.realApps.contains($0.app) }
        var takenDown = Set(views.filter { view in
            toState.view(view.app, view.name).map { $0.sql != view.sql } ?? false
        }.map { ModelKey($0.app, $0.name) })
        guard !takenDown.isEmpty else {
            return ([], [])
        }
        var grew = true
        while grew {
            grew = false
            for view in views where !takenDown.contains(ModelKey(view.app, view.name))
                && names(view.sql, anyOf: takenDown, in: view.app) {
                takenDown.insert(ModelKey(view.app, view.name))
                grew = true
            }
        }
        let triggers = fromState.triggers.filter { trigger in
            let model = resolveRelation(trigger.model, app: trigger.app, model: "")
            return !fromState.realApps.contains(trigger.app)
                && ((model.app == trigger.app && takenDown.contains(model)) || names(trigger.sql, anyOf: takenDown, in: trigger.app))
        }
        return (takenDown, Set(triggers.map { ModelKey($0.app, $0.name) }))
    }

    /// Whether a statement names one of the given views of its app.
    private func names(_ sql: String, anyOf views: Set<ModelKey>, in app: String) -> Bool {
        views.contains { $0.app == app && sqlMentions(sql, $0.name) }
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
