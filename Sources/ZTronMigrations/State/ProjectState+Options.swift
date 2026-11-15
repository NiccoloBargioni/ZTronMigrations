// MARK: - Options

extension ProjectState {
    // Django: django.db.migrations.operations.models.AlterModelOptions.ALTER_OPTION_KEYS
    /// The options `AlterModelOptions` owns: it sets the ones it is given and removes the others.
    package static let alterOptionKeys = [
        "base_manager_name", "default_manager_name", "default_related_name", "get_latest_by", "managed",
        "ordering", "permissions", "default_permissions", "select_on_save", "verbose_name",
        "verbose_name_plural"
    ]

    // Django: django.db.migrations.state.ProjectState.alter_model_options, for an option that is a
    // typed property here
    /// Changes the options of a model: its table, its comment, `uniqueTogether`, `indexTogether`,
    /// `orderWithRespectTo` and the like.
    ///
    ///     try state.alterModel("ztron", "gallery") { $0.dbTable = "GALLERY" }
    ///
    /// Fields, indexes and constraints have mutators of their own, which keep Django's bookkeeping;
    /// if `change` touches them all the same, the relations of the model are rebuilt.
    ///
    /// - Parameters:
    ///   - appLabel: The model's app.
    ///   - modelName: The model's name.
    ///   - change: Edits the model in place. It must not rename the model or move it to another app.
    /// - Throws: `MigrationError.invalid` when the state has no such model or `change` renames it,
    ///   and whatever `change` throws.
    package mutating func alterModel(_ appLabel: String, _ modelName: String,
                                     _ change: (inout Model) throws -> Void) throws {
        let (old, new) = try modify(appLabel, modelName) { model -> (Model, Model) in
            let old = model
            try change(&model)
            guard model.key == old.key else {
                throw MigrationError.invalid(
                    "The options of \(old.label) cannot rename it or move it to another app; use renameModel."
                )
            }
            return (old, model)
        }
        if old.fields != new.fields || old.constraints != new.constraints {
            updateRelations { relations in
                relations.remove(old)
                relations.add(new)
            }
        }
    }

    // Django: django.db.migrations.state.ProjectState.alter_model_options
    /// Sets options by name, as `AlterModelOptions` does.
    ///
    /// `managed` is the one option of `alterOptionKeys` with a schema effect and is a typed property;
    /// every other key is kept in the model's opaque extras.
    ///
    /// - Parameters:
    ///   - appLabel: The model's app.
    ///   - modelName: The model's name.
    ///   - options: The options to set.
    ///   - optionKeys: Options to remove when `options` does not set them.
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func alterModelOptions(_ appLabel: String, _ modelName: String,
                                            _ options: [String: OptionValue],
                                            optionKeys: [String]? = nil) throws {
        try modify(appLabel, modelName) { model in
            for (key, value) in options {
                model.setOption(key, value)
            }
            for key in optionKeys ?? [] where options[key] == nil {
                model.setOption(key, nil)
            }
        }
    }

    // Django: django.db.migrations.state.ProjectState.remove_model_options
    /// Removes one set of fields from `uniqueTogether` or `indexTogether`.
    ///
    ///     try state.removeModelOption("ztron", "gallery", \.indexTogether, ["tool", "position"])
    ///
    /// - Parameters:
    ///   - appLabel: The model's app.
    ///   - modelName: The model's name.
    ///   - option: The option, as a key path.
    ///   - valueToRemove: The set of fields to remove.
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func removeModelOption(_ appLabel: String, _ modelName: String,
                                            _ option: WritableKeyPath<Model, [[String]]>,
                                            _ valueToRemove: [String]) throws {
        try modify(appLabel, modelName) { model in
            model[keyPath: option] = model[keyPath: option].filter { $0 != valueToRemove }
        }
    }
}

// MARK: - Indexes

extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.add_index
    /// Appends an index to a model.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func addIndex(_ appLabel: String, _ modelName: String, _ index: Index) throws {
        try modify(appLabel, modelName) { model in
            model.indexes.append(index)
        }
    }

    // Django: django.db.migrations.state.ProjectState.remove_index
    /// Removes the index called `indexName`. As in Django, nothing happens when there is none.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func removeIndex(_ appLabel: String, _ modelName: String, _ indexName: String) throws {
        try modify(appLabel, modelName) { model in
            model.indexes.removeAll { $0.name == indexName }
        }
    }

    // Django: django.db.migrations.state.ProjectState.rename_index
    /// Renames the index called `oldIndexName`. As in Django, nothing happens when there is none.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func renameIndex(_ appLabel: String, _ modelName: String, _ oldIndexName: String,
                                      _ newIndexName: String) throws {
        try modify(appLabel, modelName) { model in
            model.indexes = model.indexes.map { index in
                var index = index
                if index.name == oldIndexName {
                    index.name = newIndexName
                }
                return index
            }
        }
    }
}

// MARK: - Constraints

extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.add_constraint
    /// Appends a constraint to a model.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func addConstraint(_ appLabel: String, _ modelName: String,
                                        _ constraint: Constraint) throws {
        let key = ModelKey(appLabel, modelName)
        try modify(appLabel, modelName) { model in
            model.constraints.append(constraint)
        }
        updateRelations { $0.add(constraint, of: key) }
    }

    // Django: django.db.migrations.state.ProjectState.remove_constraint
    /// Removes the constraint called `constraintName`. As in Django, nothing happens when there is none.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func removeConstraint(_ appLabel: String, _ modelName: String,
                                           _ constraintName: String) throws {
        let key = ModelKey(appLabel, modelName)
        let removed = try modify(appLabel, modelName) { model -> [Constraint] in
            let removed = model.constraints.filter { $0.name == constraintName }
            model.constraints.removeAll { $0.name == constraintName }
            return removed
        }
        updateRelations { relations in
            for constraint in removed {
                relations.remove(constraint, of: key)
            }
        }
    }

    // Django: django.db.migrations.state.ProjectState.alter_constraint
    /// Replaces the constraint called `constraintName`. As in Django, nothing happens when there is none.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    package mutating func alterConstraint(_ appLabel: String, _ modelName: String, _ constraintName: String,
                                          _ constraint: Constraint) throws {
        let key = ModelKey(appLabel, modelName)
        let replaced = try modify(appLabel, modelName) { model -> [Constraint] in
            let replaced = model.constraints.filter { $0.name == constraintName }
            model.constraints = model.constraints.map { $0.name == constraintName ? constraint : $0 }
            return replaced
        }
        guard !replaced.isEmpty else {
            return
        }
        updateRelations { relations in
            for old in replaced {
                relations.remove(old, of: key)
            }
            relations.add(constraint, of: key)
        }
    }
}

extension Model {
    /// Sets or, with `nil`, removes an option by its Django name. `CreateModel` uses it too, when it
    /// absorbs an `AlterModelOptions`.
    mutating func setOption(_ key: String, _ value: OptionValue?) {
        if key == "managed" {
            managed = value.map(\.isTruthy) ?? true
        } else {
            extras[key] = value
        }
    }
}

private extension OptionValue {
    /// Python's truth value of the option.
    var isTruthy: Bool {
        switch self {
        case .bool(let value):
            value
        case .integer(let value):
            value != 0
        case .double(let value):
            value != 0
        case .string(let value):
            !value.isEmpty
        case .list(let values):
            !values.isEmpty
        }
    }
}
