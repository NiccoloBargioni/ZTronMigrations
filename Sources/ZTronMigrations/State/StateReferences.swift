/// One place where a state refers to a model, or to a field of it. Django: an item of `get_references`.
package struct StateReference: Equatable, Sendable {
    /// What holds the reference.
    package enum Source: Equatable, Sendable {
        /// A foreign key field.
        case field(Field)

        /// A foreign key constraint, which Django does not have.
        case constraint(Constraint)
    }

    /// The model that holds the reference.
    package let model: ModelKey

    /// The name of the field or of the constraint.
    package let name: String

    package let source: Source

    package init(model: ModelKey, name: String, source: Source) {
        self.model = model
        self.name = name
        self.source = source
    }
}

// Django: django.db.migrations.utils.field_references
/// Whether a field refers to a model and, when a field name is given, to that field of it.
///
/// A false positive is possible when `referenceFieldName` is given without `referenceField`, because
/// a foreign key to "the primary key" cannot be told apart then. That suits the optimizer, which only
/// asks whether it may reorder.
///
/// - Parameters:
///   - model: The model that declares `field`, which scopes `"self"` and bare model names.
///   - field: The field.
///   - referenceModel: The model that may be referred to.
///   - referenceFieldName: A field of `referenceModel`, to ask about that field only.
///   - referenceField: The field called `referenceFieldName`, when it is known.
package func fieldReferences(_ model: ModelKey, _ field: Field, _ referenceModel: ModelKey,
                             _ referenceFieldName: String? = nil, _ referenceField: Field? = nil) -> Bool {
    guard let relation = field.relation,
          resolveRelation(relation.to, app: model.app, model: model.name) == referenceModel else {
        return false
    }
    guard let referenceFieldName else {
        return true
    }
    if let toField = relation.toField {
        // Reference to field.
        return toField == referenceFieldName
    }
    // Reference to primary key.
    return referenceField?.primaryKey ?? true
}

/// Whether a foreign key constraint refers to a model and, when a field name is given, to that field
/// of it. The counterpart of `fieldReferences` for the constraints Django does not have.
///
/// - Parameters:
///   - model: The model that declares `constraint`, which scopes `"self"` and bare model names.
///   - constraint: The constraint. Anything but a foreign key refers to nothing.
///   - referenceModel: The model that may be referred to.
///   - referenceFieldName: A field of `referenceModel`, to ask about that field only.
package func constraintReferences(_ model: ModelKey, _ constraint: Constraint, _ referenceModel: ModelKey,
                                  _ referenceFieldName: String? = nil) -> Bool {
    guard let foreignKey = constraint.foreignKey,
          resolveRelation(foreignKey.to, app: model.app, model: model.name) == referenceModel else {
        return false
    }
    return referenceFieldName.map { foreignKey.toFields.contains($0) } ?? true
}

extension ProjectState {
    // Django: django.db.migrations.utils.get_references
    /// Every field and foreign key constraint that refers to a model, in model and declaration order.
    ///
    /// - Parameters:
    ///   - referenceModel: The model that is referred to.
    ///   - reference: A field of that model, to get the references to that field only.
    package func references(to referenceModel: ModelKey,
                            field reference: (name: String, field: Field)? = nil) -> [StateReference] {
        var references = [StateReference]()
        for model in orderedModels {
            for (name, field) in model.fields.pairs
            where fieldReferences(model.key, field, referenceModel, reference?.name, reference?.field) {
                references.append(StateReference(model: model.key, name: name, source: .field(field)))
            }
            for constraint in model.constraints
            where constraintReferences(model.key, constraint, referenceModel, reference?.name) {
                references.append(StateReference(model: model.key, name: constraint.name,
                                                 source: .constraint(constraint)))
            }
        }
        return references
    }

    // Django: django.db.migrations.utils.field_is_referenced
    /// Whether any model of the state refers to a field.
    package func isFieldReferenced(_ model: ModelKey, _ name: String, _ field: Field) -> Bool {
        !references(to: model, field: (name, field)).isEmpty
    }
}

extension Model {
    /// Whether a field or a foreign key constraint of the model refers to a model and, when a field
    /// name is given, to that field of it. This is the loop `CreateModel.references_model` runs.
    ///
    /// - Parameters:
    ///   - referenceModel: The model that may be referred to.
    ///   - app: The app this model belongs to, for a model that is not in a state yet.
    ///   - referenceFieldName: A field of `referenceModel`, to ask about that field only.
    ///   - referenceField: The field called `referenceFieldName`, when it is known.
    package func references(_ referenceModel: ModelKey, app: String, field referenceFieldName: String? = nil,
                            _ referenceField: Field? = nil) -> Bool {
        let key = ModelKey(app, name)
        return fields.pairs.contains { fieldReferences(key, $0.field, referenceModel, referenceFieldName, referenceField) } ||
            constraints.contains { constraintReferences(key, $0, referenceModel, referenceFieldName) }
    }
}

extension Field {
    // Django: the `Model._get_expr_references` test in
    // django.db.migrations.operations.fields.FieldOperation.references_field
    /// Whether the expression of a generated column mentions `name` as an identifier.
    ///
    /// The expression is stored as SQL, so this is the conservative identifier scan: it can say yes
    /// for a name that is not a column reference, and never says no for one that is.
    package func generatedExpressionMentions(_ name: String) -> Bool {
        generated.map { sqlMentions($0.expression.template, name) } ?? false
    }
}

extension Constraint {
    /// A copy with its foreign key changed. Any other kind of constraint is returned as it is.
    func withForeignKey(_ change: (inout ForeignKey) -> Void) -> Constraint {
        guard var foreignKey else {
            return self
        }
        change(&foreignKey)
        var copy = self
        copy.kind = .foreignKey(foreignKey)
        return copy
    }
}
