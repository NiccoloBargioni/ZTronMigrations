// Django: django.db.migrations.state.ProjectState._relations
/// The foreign keys that point at each model: Django's
/// `{remote_model_key: {model_key: {field_name: field}}}`.
///
/// The autodetector asks it what refers to a model, and so do the operations that have to follow a
/// renamed table. A foreign key constraint is a relation too, and sits next to the fields under the
/// constraint's name.
package struct Relations: Equatable, Sendable {
    /// What one model refers to one remote model with.
    package struct References: Equatable, Sendable {
        /// The foreign key fields, by field name. This is the part Django has.
        package var fields = OrderedDictionary<String, Field>()

        /// The foreign key constraints, by constraint name.
        package var constraints = OrderedDictionary<String, Constraint>()

        package var isEmpty: Bool {
            fields.isEmpty && constraints.isEmpty
        }
    }

    private var remotes = OrderedDictionary<ModelKey, OrderedDictionary<ModelKey, References>>()

    package init() {}

    /// The models that have an entry, in the order they were first referred to.
    package var keys: [ModelKey] {
        remotes.keys
    }

    package var isEmpty: Bool {
        remotes.isEmpty
    }

    /// `true` when `remote` has an entry. Python: `remote in relations`.
    package func contains(_ remote: ModelKey) -> Bool {
        remotes.contains(remote)
    }

    /// The models that refer to `remote`, each with what it refers with, in insertion order. Empty for
    /// a model nothing refers to, as Django's `defaultdict` is.
    package subscript(remote: ModelKey) -> OrderedDictionary<ModelKey, References> {
        remotes[remote] ?? OrderedDictionary()
    }

    /// The models that refer to the model `name` of `app`.
    package subscript(app: String, name: String) -> OrderedDictionary<ModelKey, References> {
        self[ModelKey(app, name)]
    }
}

// MARK: - Maintenance

extension Relations {
    // Django: django.db.migrations.state.ProjectState.resolve_model_relations
    /// Adds every relation `model` declares.
    mutating func add(_ model: Model) {
        for (name, field) in model.fields.pairs {
            add(field, named: name, of: model.key)
        }
        for constraint in model.constraints {
            add(constraint, of: model.key)
        }
    }

    /// Removes every relation `model` declares.
    mutating func remove(_ model: Model) {
        for (name, field) in model.fields.pairs {
            remove(field, named: name, of: model.key)
        }
        for constraint in model.constraints {
            remove(constraint, of: model.key)
        }
    }

    // Django: django.db.migrations.state.ProjectState.resolve_model_field_relations and
    // update_model_field_relation, for a field that is in its model
    /// Adds the relation of a field that `model` now has.
    mutating func add(_ field: Field, named name: String, of model: ModelKey) {
        guard let relation = field.relation else {
            return
        }
        let remote = resolveRelation(relation.to, app: model.app, model: model.name)
        edit(remote, model, createIfMissing: true) { $0.fields[name] = field }
    }

    // Django: django.db.migrations.state.ProjectState.resolve_model_field_relations and
    // update_model_field_relation, for a field that has left its model
    /// Removes the relation of a field that `model` no longer has.
    mutating func remove(_ field: Field, named name: String, of model: ModelKey) {
        guard let relation = field.relation else {
            return
        }
        let remote = resolveRelation(relation.to, app: model.app, model: model.name)
        edit(remote, model, createIfMissing: false) { $0.fields.removeValue(forKey: name) }
    }

    /// Adds the relation of a foreign key constraint that `model` now has.
    mutating func add(_ constraint: Constraint, of model: ModelKey) {
        guard let foreignKey = constraint.foreignKey else {
            return
        }
        let remote = resolveRelation(foreignKey.to, app: model.app, model: model.name)
        edit(remote, model, createIfMissing: true) { $0.constraints[constraint.name] = constraint }
    }

    /// Removes the relation of a foreign key constraint that `model` no longer has.
    mutating func remove(_ constraint: Constraint, of model: ModelKey) {
        guard let foreignKey = constraint.foreignKey else {
            return
        }
        let remote = resolveRelation(foreignKey.to, app: model.app, model: model.name)
        edit(remote, model, createIfMissing: false) { $0.constraints.removeValue(forKey: constraint.name) }
    }

    // Django: django.db.migrations.state.ProjectState.remove_model, the part that edits the relations
    /// Drops the relations to and from a removed model, and every entry that is left empty.
    mutating func removeModel(_ key: ModelKey) {
        remotes.removeValue(forKey: key)
        for (remote, referrers) in remotes.pairs {
            var referrers = referrers
            referrers.removeValue(forKey: key)
            remotes[remote] = referrers.isEmpty ? nil : referrers
        }
    }

    // Django: django.db.migrations.state.ProjectState.rename_model, the part that edits the relations
    /// Moves the entries of a renamed model to its new key. As in Python, a moved entry goes to the end.
    mutating func renameModel(_ old: ModelKey, to new: ModelKey) {
        remotes.rename(old, to: new)
        for (remote, referrers) in remotes.pairs {
            var referrers = referrers
            referrers.rename(old, to: new)
            remotes[remote] = referrers
        }
    }

    // Django: django.db.migrations.state.ProjectState.rename_field, the part that edits the relations
    /// Moves the entry of a renamed foreign key field of `model` to its new name.
    mutating func renameField(_ oldName: String, to newName: String, of model: ModelKey) {
        for remote in remotes.keys {
            guard var referrers = remotes[remote], var references = referrers[model],
                  references.fields.contains(oldName) else {
                continue
            }
            references.fields.rename(oldName, to: newName)
            referrers[model] = references
            remotes[remote] = referrers
        }
    }

    /// Stores the current values of the fields and constraints of `model` that the map already holds.
    ///
    /// Django's map holds the field objects themselves; a map of values has to be told when a field
    /// was changed in place, for example repointed by a model rename.
    mutating func refresh(_ model: Model) {
        for remote in remotes.keys {
            guard var referrers = remotes[remote], var references = referrers[model.key] else {
                continue
            }
            for name in references.fields.keys {
                if let field = model.fields[name] {
                    references.fields[name] = field
                }
            }
            for name in references.constraints.keys {
                if let constraint = model.constraints.first(where: { $0.name == name }) {
                    references.constraints[name] = constraint
                }
            }
            referrers[model.key] = references
            remotes[remote] = referrers
        }
    }

    /// Changes what `model` refers to `remote` with, dropping the model's entry when nothing is left.
    private mutating func edit(_ remote: ModelKey, _ model: ModelKey, createIfMissing: Bool,
                               _ change: (inout References) -> Void) {
        guard createIfMissing || remotes[remote]?[model] != nil else {
            return
        }
        remotes.update(remote, default: OrderedDictionary()) { referrers in
            var references = referrers[model] ?? References()
            change(&references)
            referrers[model] = references.isEmpty ? nil : references
        }
    }
}
