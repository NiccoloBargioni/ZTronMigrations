extension ProjectState {
    // Django: django.db.migrations.state.StateApps.__init__
    /// Checks what Django finds out when it renders a state into model classes: that the bases of
    /// every model resolve, and that every foreign key points at a model that exists. Afterwards the
    /// state is resolved, which is what `"apps" in state.__dict__` says in Django.
    ///
    /// - Throws: `MigrationError.invalidBases` for a base that cannot be resolved,
    ///   `MigrationError.unresolvedRelation` for a relation to a model that does not exist. The state
    ///   is not marked as resolved then.
    package mutating func resolve() throws {
        try checkBases()
        try checkLazyReferences()
        markResolved()
    }

    // Django: django.db.migrations.state.StateApps.render_multiple
    /// Renders the models in rounds, each round taking the models whose bases are rendered already,
    /// until a round makes no progress.
    private func checkBases() throws {
        var rendered = Set<ModelKey>()
        var unrendered = orderedModels
        while !unrendered.isEmpty {
            var newUnrendered = [Model]()
            for model in unrendered {
                let resolves = model.bases.allSatisfy { base in
                    let key = resolveRelation(base, app: model.appLabel, model: model.name)
                    return rendered.contains(key) || isRealModel(key)
                }
                if resolves {
                    rendered.insert(model.key)
                } else {
                    newUnrendered.append(model)
                }
            }
            if newUnrendered.count == unrendered.count {
                let states = newUnrendered.map { "<ModelState: '\($0.label)'>" }.joined(separator: ", ")
                throw MigrationError.invalidBases(
                    "Cannot resolve bases for [\(states)]\nThis can happen if you are inheriting models " +
                        "from an app with migrations (e.g. contrib.auth)\n in an app with no migrations; see " +
                        "https://docs.djangoproject.com/en/6.1/topics/migrations/#dependencies for more"
                )
            }
            unrendered = newUnrendered
        }
    }

    // Django: django.core.checks.model_checks._check_lazy_references, as StateApps.__init__ uses it
    /// Collects one message per relation whose model does not exist, sorted as Django sorts them.
    private func checkLazyReferences() throws {
        var messages = [String]()
        for model in orderedModels {
            for (name, field) in model.fields.pairs {
                if let relation = field.relation, let error = modelError(relation.to, from: model) {
                    messages.append("The field \(model.label).\(name) was declared with a lazy reference to \(error).")
                }
            }
            for constraint in model.constraints {
                if let foreignKey = constraint.foreignKey, let error = modelError(foreignKey.to, from: model) {
                    messages.append("The foreign key constraint \(model.label).\(constraint.name) was declared " +
                        "with a lazy reference to \(error).")
                }
            }
        }
        guard messages.isEmpty else {
            throw MigrationError.unresolvedRelation(messages.sorted(by: pythonLess).joined(separator: "\n"))
        }
    }

    // Django: app_model_error in django.core.checks.model_checks._check_lazy_references
    /// The tail of a lazy reference message, or `nil` when the model the reference names exists.
    private func modelError(_ reference: String, from model: Model) -> String? {
        let key = resolveRelation(reference, app: model.appLabel, model: model.name)
        guard models[key] == nil, !isRealModel(key) else {
            return nil
        }
        let isInstalled = realApps.contains(key.app) || models.keys.contains { $0.app == key.app }
        let modelError = isInstalled
            ? "app '\(key.app)' doesn't provide model '\(key.name)'"
            : "app '\(key.app)' isn't installed"
        return "'\(key)', but \(modelError)"
    }

    /// Whether `key` names a model of a real app. A real app whose models were not handed to the state
    /// is taken on trust, because its models cannot be known.
    private func isRealModel(_ key: ModelKey) -> Bool {
        if realModels[key] != nil {
            return true
        }
        return realApps.contains(key.app) && !realModels.keys.contains { $0.app == key.app }
    }
}
