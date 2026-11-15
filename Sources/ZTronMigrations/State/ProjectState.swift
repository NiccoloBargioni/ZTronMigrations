// Django: django.db.migrations.state.ProjectState
/// The schema at one point of the migration history: every model of every app, plus the triggers and
/// views the extensions track.
///
/// It is a value. What Django does with `clone()` is an assignment here, and a copy costs nothing
/// until it is mutated.
package struct ProjectState: Equatable, Sendable {
    /// Django: `ProjectState.models`.
    package private(set) var models: [ModelKey: Model] = [:]

    /// The keys of `models` in insertion order, which is the order a Python dict iterates in.
    package private(set) var modelKeys: [ModelKey] = []

    /// Apps whose models are real, not historical. Django: `real_apps`.
    package var realApps: Set<String> = []

    /// The triggers created by `createTrigger`, in creation order.
    package var triggers: [TriggerState] = []

    /// The views created by `createView`, in creation order.
    package var views: [ViewState] = []

    package init(models: [Model] = [], realApps: Set<String> = []) {
        self.realApps = realApps
        for model in models {
            setModel(model)
        }
    }

    /// The models in insertion order.
    package var orderedModels: [Model] {
        modelKeys.compactMap { models[$0] }
    }

    /// Looks a model up, with the message of the `LookupError` Django raises for a missing one.
    package func model(_ app: String, _ name: String) throws -> Model {
        guard let model = models[ModelKey(app, name)] else {
            throw MigrationError.invalid("No installed app with label '\(app)' has a model named '\(name)'.")
        }
        return model
    }

    /// Stores a model under its key, keeping its position if it is already there.
    package mutating func setModel(_ model: Model) {
        if models.updateValue(model, forKey: model.key) == nil {
            modelKeys.append(model.key)
        }
    }

    /// Removes a model and returns it.
    @discardableResult
    package mutating func dropModel(_ key: ModelKey) -> Model? {
        guard let model = models.removeValue(forKey: key) else {
            return nil
        }
        modelKeys.removeAll { $0 == key }
        return model
    }
}

// MARK: - Related fields

extension ProjectState {
    /// The model and field a relation points at.
    package struct RelatedField: Equatable, Sendable {
        package let model: Model
        package let name: String
        package let field: Field

        /// The name of the referenced column.
        package var column: String {
            field.column(named: name)
        }
    }

    // Django: django.db.models.fields.related.ForeignObject.resolve_related_fields
    /// Resolves the target of a foreign key field declared on `model`.
    ///
    /// - Throws: `MigrationError.unresolvedRelation` when the model or the field does not exist.
    package func relatedField(of relation: FieldRelation, from model: Model) throws -> RelatedField {
        let key = resolveRelation(relation.to, app: model.appLabel, model: model.name)
        guard let target = models[key] else {
            throw MigrationError.unresolvedRelation("Related model \(pythonRepr(relation.to)) cannot be resolved")
        }
        if let name = relation.toField {
            guard let field = target.effectiveFields[name] else {
                throw MigrationError.unresolvedRelation("\(target.name) has no field named \(pythonRepr(name))")
            }
            return RelatedField(model: target, name: name, field: field)
        }
        guard let primaryKey = target.primaryKeyField, primaryKey.field.isConcrete else {
            throw MigrationError.unresolvedRelation(
                "\(target.label) has a composite primary key; a foreign key to it must name its columns " +
                    "with a foreign key constraint."
            )
        }
        return RelatedField(model: target, name: primaryKey.name, field: primaryKey.field)
    }

    // Django: django.db.models.fields.Field.db_type and ForeignKey.db_type (the target's rel_db_type)
    /// The declared SQL type of a field of `model`, following foreign keys to the column they point at.
    /// `nil` for a field that is not a column.
    package func datatype(of field: Field, in model: Model) throws -> String? {
        var field = field
        var model = model
        for _ in 0..<32 {
            if let datatype = field.datatype {
                return datatype
            }
            guard let relation = field.relation else {
                return nil
            }
            let related = try relatedField(of: relation, from: model)
            if let datatype = related.field.relatedDatatype {
                return datatype
            }
            field = related.field
            model = related.model
        }
        throw MigrationError.unresolvedRelation("The foreign keys of \(model.label) refer to each other in a cycle.")
    }
}

/// A trigger the state tracks. The statement is kept as rendered, because that is what the fork's
/// `createTrigger` returns and what the writer can serialize.
package struct TriggerState: Equatable, Sendable {
    package var app: String
    package var name: String

    /// The model the trigger is on, as `"app.Model"` or a bare name of the same app.
    package var model: String

    /// The `CREATE TRIGGER` statement.
    package var sql: String

    /// Models the client declares the trigger body touches. Used for ordering only.
    package var dependsOn: [String]

    package init(app: String, name: String, model: String, sql: String, dependsOn: [String] = []) {
        self.app = app
        self.name = name
        self.model = model
        self.sql = sql
        self.dependsOn = dependsOn
    }
}

/// A view the state tracks, kept as its rendered `CREATE VIEW` statement.
package struct ViewState: Equatable, Sendable {
    package var app: String
    package var name: String

    /// The `CREATE VIEW` statement.
    package var sql: String

    /// Models the client declares the view selects from. Used for ordering only.
    package var dependsOn: [String]

    package init(app: String, name: String, sql: String, dependsOn: [String] = []) {
        self.app = app
        self.name = name
        self.sql = sql
        self.dependsOn = dependsOn
    }
}
