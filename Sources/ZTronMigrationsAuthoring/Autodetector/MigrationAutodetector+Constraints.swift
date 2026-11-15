import ZTronMigrations

// The generators for constraints: added, removed and altered.

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector._constraint_should_be_dropped_and_recreated
    /// Whether two constraints of the same name differ in a way the database can see.
    ///
    /// A constraint here has no attribute the database does not see (Django's `violation_error_code`
    /// and `violation_error_message`), so the one difference that does not count is the new name of a
    /// field that was renamed while keeping its column.
    ///
    /// - Parameters:
    ///   - oldConstraint: The constraint of the old model.
    ///   - newConstraint: The constraint of the new model.
    ///   - model: The model both belong to. Django looks at the renamed fields of every model.
    func constraintShouldBeDroppedAndRecreated(_ oldConstraint: Constraint, _ newConstraint: Constraint,
                                               in model: ModelKey) -> Bool {
        var compared = newConstraint
        if case .unique(var fields, let expressions, let condition) = newConstraint.kind {
            for renamed in renamedOperations where renamed.model == model {
                // Rename the field in the new constraint back, when the column name is preserved.
                if renamed.field.dbColumn != nil, renamed.oldColumn == renamed.field.dbColumn,
                   let index = fields.firstIndex(of: renamed.newName) {
                    fields[index] = renamed.oldName
                }
            }
            compared.kind = .unique(fields: fields, expressions: expressions, condition: condition)
        }
        return oldConstraint != compared
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.create_altered_constraints
    /// Works out, for every kept model, which constraints were added, removed and altered.
    ///
    /// A foreign key constraint is a relation, so it is compared the way `generateAlteredFields()`
    /// compares foreign key fields: with its target spelled `app.model`, and with the old constraint
    /// read as the renames of this run leave it.
    func createAlteredConstraints() throws {
        for key in keptModelKeys.sorted() {
            let oldModel = try self.oldModel(for: key)
            let oldConstraints = oldModel.constraints.map { (constraint: $0, compared: afterRenames($0, of: oldModel.key, now: key)) }
            let newConstraints = try newModel(for: key).constraints.map { (constraint: $0, compared: resolved($0, in: key)) }
            var changes = ConstraintChanges(added: [], removed: [], altered: [])
            var alteredNames = [String]()
            for old in oldConstraints {
                for new in newConstraints where old.compared != new.compared && old.compared.name == new.compared.name
                    && !constraintShouldBeDroppedAndRecreated(old.compared, new.compared, in: key) {
                    changes.altered.append(new.constraint)
                    alteredNames.append(new.constraint.name)
                }
            }
            let oldCompared = oldConstraints.map { $0.compared }
            let newCompared = newConstraints.map { $0.compared }
            changes.added = newConstraints.filter { !oldCompared.contains($0.compared) && !alteredNames.contains($0.constraint.name) }
                .map { $0.constraint }
            changes.removed = oldConstraints.filter { !newCompared.contains($0.compared) && !alteredNames.contains($0.constraint.name) }
                .map { $0.constraint }
            alteredConstraints[key] = changes
        }
    }

    /// A constraint with the model a foreign key points at spelled `app.model`.
    private func resolved(_ constraint: Constraint, in model: ModelKey) -> Constraint {
        guard case .foreignKey(var foreignKey) = constraint.kind else {
            return constraint
        }
        foreignKey.to = resolveRelation(foreignKey.to, app: model.app, model: model.name).description
        return Constraint(name: constraint.name, kind: .foreignKey(foreignKey))
    }

    /// An old constraint as the renames of this run leave it: `RenameModel` repoints the target of a
    /// foreign key, and `RenameField` rewrites its columns on both sides.
    private func afterRenames(_ constraint: Constraint, of oldModel: ModelKey, now model: ModelKey) -> Constraint {
        guard case .foreignKey(var foreignKey) = resolved(constraint, in: oldModel).kind else {
            return constraint
        }
        foreignKey.to = renamedModelsRel[foreignKey.to] ?? foreignKey.to
        let target = resolveRelation(foreignKey.to, app: model.app, model: model.name)
        foreignKey.fields = foreignKey.fields.map { renamedName($0, in: model) }
        foreignKey.toFields = foreignKey.toFields.map { renamedName($0, in: target) }
        return Constraint(name: constraint.name, kind: .foreignKey(foreignKey))
    }

    /// The name a field of the old model has after the renames of this run.
    private func renamedName(_ name: String, in model: ModelKey) -> String {
        renamedOperations.first { $0.model == model && $0.oldName == name }?.newName ?? name
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_added_constraints
    func generateAddedConstraints() {
        for (key, changes) in alteredConstraints.pairs {
            for constraint in changes.added {
                addOperation(key.app, AddConstraint(modelName: key.name, constraint: constraint))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_removed_constraints
    func generateRemovedConstraints() {
        for (key, changes) in alteredConstraints.pairs {
            for constraint in changes.removed {
                addOperation(key.app, RemoveConstraint(modelName: key.name, name: constraint.name))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_constraints
    func generateAlteredConstraints() {
        for (key, changes) in alteredConstraints.pairs {
            for constraint in changes.altered {
                addOperation(key.app, AlterConstraint(modelName: key.name, name: constraint.name, constraint: constraint))
            }
        }
    }
}
