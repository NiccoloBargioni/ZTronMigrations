// Django: django.db.migrations.operations.models.CreateModel.reduce
// The Python method is one chain of `isinstance` tests. Here each family of operations it absorbs
// has a method of its own, which answers `nil` when it has no rule for the operation.

extension CreateModel {
    /// A `CreateModel` absorbs what a later operation does to its model: the result is one
    /// `CreateModel` of the model as it is after both, or nothing at all when the model is deleted.
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        let absorbed = absorbingModelOperation(operation, appLabel) ?? absorbingOptionOperation(operation) ??
            absorbingFieldOperation(operation, appLabel) ?? absorbingIndexOperation(operation)
        if let absorbed {
            return .replace(absorbed.map { CreateModel(model: $0) })
        }
        return modelReduction(operation, appLabel)
    }

    /// `true` when `modelName` names this operation's model.
    private func isOwn(_ modelName: String) -> Bool {
        modelName.lowercased() == nameLower
    }

    // Django: the DeleteModel and RenameModel branches of CreateModel.reduce. The RenameModel branch also
    // points the model's own references to its old name at the new one (D12), which Django leaves.
    private func absorbingModelOperation(_ operation: any MigrationOperation, _ appLabel: String) -> [Model]? {
        if let delete = operation as? DeleteModel, isOwn(delete.name) {
            return []
        }
        if let rename = operation as? RenameModel, isOwn(rename.oldName) {
            return [renamingModel(rename.oldName, to: rename.newName, appLabel)]
        }
        return nil
    }

    /// The model under its new name, with its own fields and foreign key constraints that name the old
    /// name, bare or app-qualified, pointed at `"app.NewName"`, as `ProjectState.renameModel` points
    /// them. `"self"` stays. Django renames the model alone, which leaves such a reference naming a
    /// model the merged operation no longer creates.
    private func renamingModel(_ oldName: String, to newName: String, _ appLabel: String) -> Model {
        let old = ModelKey(appLabel, oldName)
        let remote = "\(appLabel).\(newName)"
        return model.with { copy in
            copy.name = newName
            for (name, field) in copy.fields.pairs
            where field.relation.map({ resolveRelation($0.to, app: appLabel, model: newName) }) == old {
                copy.fields[name] = field.with { $0.relation?.to = remote }
            }
            copy.constraints = copy.constraints.map { constraint in
                guard let foreignKey = constraint.foreignKey,
                      resolveRelation(foreignKey.to, app: appLabel, model: newName) == old else {
                    return constraint
                }
                return constraint.withForeignKey { $0.to = remote }
            }
        }
    }

    // Django: the AlterModelOptions, AlterModelTable, AlterModelTableComment,
    // AlterTogetherOptionOperation and AlterOrderWithRespectTo branches of CreateModel.reduce
    private func absorbingOptionOperation(_ operation: any MigrationOperation) -> [Model]? {
        guard let option = operation as? any ModelOptionOperation, isOwn(option.name) else {
            return nil
        }
        switch option {
        case let alter as AlterModelOptions:
            return [model.with { copy in
                for key in alter.options.keys.sorted() {
                    copy.setOption(key, alter.options[key])
                }
                for key in ProjectState.alterOptionKeys where alter.options[key] == nil {
                    copy.setOption(key, nil)
                }
            }]
        case let alter as AlterModelTable:
            return [model.with { $0.dbTable = alter.table }]
        case let alter as AlterModelTableComment:
            return [model.with { $0.dbTableComment = alter.tableComment }]
        case let alter as any AlterTogetherOptionOperation:
            return [model.with { $0[keyPath: type(of: alter).option] = alter.optionValue }]
        case let alter as AlterOrderWithRespectTo:
            return [model.with { $0.orderWithRespectTo = alter.orderWithRespectTo }]
        default:
            return nil
        }
    }

    // Django: the FieldOperation branch of CreateModel.reduce
    private func absorbingFieldOperation(_ operation: any MigrationOperation, _ appLabel: String) -> [Model]? {
        switch operation {
        case let add as AddField where isOwn(add.modelName):
            return [model.field(add.name, add.field)]
        case let alter as AlterField where isOwn(alter.modelName):
            return [model.with { copy in
                if let old = copy.fields[alter.name] {
                    copy.fields[alter.name] = alter.field
                    // A field that moves to another column takes the SQL that mentions it along, as
                    // `ProjectState.alterField` does. In Django a check names the field, not the column.
                    copy.renameColumnReferences(old.column(named: alter.name), to: alter.field.column(named: alter.name))
                }
            }]
        case let remove as RemoveField where isOwn(remove.modelName):
            return [removingField(remove.name)]
        case let rename as RenameField where isOwn(rename.modelName):
            return [renamingField(rename.oldName, to: rename.newName, appLabel)]
        default:
            return nil
        }
    }

    // Django: the RemoveField branch of CreateModel.reduce
    /// The model without a field, and without the options that name it.
    ///
    /// As in Django, `unique_together` and `index_together` are searched for the lower-cased name.
    private func removingField(_ fieldName: String) -> Model {
        let removed = fieldName.lowercased()
        func without(_ together: [[String]]) -> [[String]] {
            together.map { fields in fields.filter { $0 != removed } }.reduce(into: [[String]]()) { unique, fields in
                if !fields.isEmpty, !unique.contains(fields) {
                    unique.append(fields)
                }
            }
        }
        return model.with { copy in
            copy.uniqueTogether = without(copy.uniqueTogether)
            copy.indexTogether = without(copy.indexTogether)
            if copy.orderWithRespectTo == removed {
                copy.orderWithRespectTo = nil
            }
            copy.fields = FieldList(copy.fields.pairs.filter { $0.name.lowercased() != removed }.map { ($0.name, $0.field) })
        }
    }

    // Django: the RenameField branch of CreateModel.reduce
    /// The model with a field renamed where it stands, and with the options that name it rewritten.
    ///
    /// Django rewrites `unique_together`, `index_together` and `order_with_respect_to`. The members of
    /// a composite primary key and the columns of the model's foreign key constraints are rewritten as
    /// well, as `ProjectState.renameField` does, so that the state after the merged operation is the
    /// state after the two it replaces.
    ///
    /// The model's foreign keys to the renamed field of the model itself follow too, which Django's
    /// `CreateModel.reduce` leaves out and `ProjectState.renameField` does for every referrer.
    private func renamingField(_ oldName: String, to newName: String, _ appLabel: String) -> Model {
        model.with { copy in
            let renamed = copy.fields.pairs.map { ($0.name == oldName ? newName : $0.name, $0.field) }
            copy.fields = FieldList(renamed)
            if copy.fields.count != renamed.count {
                copy.issues.append("Found duplicate value \(newName) in CreateModel fields argument.")
            }
            let own = ModelKey(appLabel, copy.name)
            for (name, field) in copy.fields.pairs {
                if let relation = field.relation, relation.toField == oldName,
                   resolveRelation(relation.to, app: appLabel, model: copy.name) == own {
                    copy.fields[name] = field.with { $0.relation?.toField = newName }
                }
            }
            copy.constraints = copy.constraints.map { constraint in
                guard let foreignKey = constraint.foreignKey,
                      resolveRelation(foreignKey.to, app: appLabel, model: copy.name) == own else {
                    return constraint
                }
                return constraint.withForeignKey { $0.toFields = $0.toFields.map { $0 == oldName ? newName : $0 } }
            }
            copy.renameFieldReferences(oldName, to: newName)
            if copy.orderWithRespectTo == oldName {
                copy.orderWithRespectTo = newName
            }
        }
    }

    // Django: the IndexOperation branch of CreateModel.reduce
    private func absorbingIndexOperation(_ operation: any MigrationOperation) -> [Model]? {
        switch operation {
        case let add as AddIndex where isOwn(add.modelName):
            return [model.with { $0.indexes.append(add.index) }]
        case let remove as RemoveIndex where isOwn(remove.modelName):
            return [model.with { copy in copy.indexes.removeAll { $0.name == remove.name } }]
        case let add as AddConstraint where isOwn(add.modelName):
            return [model.with { $0.constraints.append(add.constraint) }]
        case let alter as AlterConstraint where isOwn(alter.modelName):
            return [model.with { copy in
                copy.constraints.removeAll { $0.name == alter.name }
                copy.constraints.append(alter.constraint)
            }]
        case let remove as RemoveConstraint where isOwn(remove.modelName):
            return [model.with { copy in copy.constraints.removeAll { $0.name == remove.name } }]
        default:
            return nil
        }
    }
}
