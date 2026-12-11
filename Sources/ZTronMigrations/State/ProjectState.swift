// Django: django.db.migrations.state.ProjectState
/// The schema at one point of the migration history: every model of every app, plus the triggers and
/// views the extensions track.
///
/// It is a value. What Django does with `clone()` is an assignment here, and a copy costs nothing
/// until it is mutated; a mutation then copies the one model it touches.
package struct ProjectState: Sendable {
    /// Django: `ProjectState.models`.
    package private(set) var models: [ModelKey: Model] = [:]

    /// The keys of `models` in insertion order, which is the order a Python dict iterates in.
    package private(set) var modelKeys: [ModelKey] = []

    /// Apps whose models are real, not historical. Django: `real_apps`.
    package var realApps: Set<String> = []

    /// The declared models of the real apps, which Django takes from the global app registry when it
    /// renders a state. They are targets for relations and bases, and never part of `models`.
    package private(set) var realModels: [ModelKey: Model] = [:]

    /// The triggers created by `createTrigger`, in creation order.
    package var triggers: [TriggerState] = []

    /// The views created by `createView`, in creation order.
    package var views: [ViewState] = []

    /// `true` once `resolve()` succeeded. Django: `"apps" in state.__dict__`. As there, it survives
    /// copies and mutations.
    package private(set) var isResolved = false

    private var relationsCache = RelationsCache()

    /// Creates a state.
    ///
    /// - Parameters:
    ///   - models: The historical models, each with its app label set.
    ///   - realApps: The labels of the apps without migrations.
    ///   - realModels: The declared models of those apps, when the caller knows them.
    package init(models: [Model] = [], realApps: Set<String> = [], realModels: [Model] = []) {
        self.realApps = realApps
        for model in models {
            insert(model)
        }
        for model in realModels {
            self.realModels[model.key] = model
        }
    }

    /// The models in insertion order.
    package var orderedModels: [Model] {
        modelKeys.compactMap { models[$0] }
    }

    /// Looks a model up, with the message of the `LookupError` Django raises for a missing one.
    package func model(_ app: String, _ name: String) throws -> Model {
        guard let model = models[ModelKey(app, name)] else {
            throw Self.missingModel(app, name)
        }
        return model
    }

    /// A historical model, or the model of a real app that stands in for one when a state is rendered.
    package func renderedModel(_ key: ModelKey) -> Model? {
        models[key] ?? realModels[key]
    }

    /// Stores a model under its key, keeping its position if it is already there.
    ///
    /// This is plain storage: it forgets the cached relations instead of maintaining them. `addModel`
    /// is the mutator that ports Django's `add_model`.
    package mutating func setModel(_ model: Model) {
        insert(model)
        invalidateRelations()
    }

    /// Removes a model and returns it. Plain storage, like `setModel`; `removeModel` ports `remove_model`.
    @discardableResult
    package mutating func dropModel(_ key: ModelKey) -> Model? {
        guard let model = remove(key) else {
            return nil
        }
        invalidateRelations()
        return model
    }
}

// MARK: - Storage primitives

extension ProjectState {
    /// Python: `self.models[key] = model`. Returns the model that was stored under the key before.
    @discardableResult
    mutating func insert(_ model: Model) -> Model? {
        let previous = models.updateValue(model, forKey: model.key)
        if previous == nil {
            modelKeys.append(model.key)
        }
        return previous
    }

    /// Python: `del self.models[key]`. Returns the removed model.
    @discardableResult
    mutating func remove(_ key: ModelKey) -> Model? {
        guard let model = models.removeValue(forKey: key) else {
            return nil
        }
        modelKeys.removeAll { $0 == key }
        return model
    }

    /// Changes one model. The change is made on a copy and stored only when `body` returns, so a body
    /// that throws leaves the state as it was.
    ///
    /// - Throws: `MigrationError.invalid` when the state has no such model, and whatever `body` throws.
    mutating func modify<Output>(_ appLabel: String, _ modelName: String,
                                 _ body: (inout Model) throws -> Output) throws -> Output {
        let key = ModelKey(appLabel, modelName)
        guard var model = models[key] else {
            throw Self.missingModel(appLabel, modelName)
        }
        let output = try body(&model)
        models[key] = model
        return output
    }

    /// Records that `resolve()` succeeded.
    mutating func markResolved() {
        isResolved = true
    }

    /// The error for a model the state does not have. Django raises a bare `KeyError` here; the text is
    /// the one `model(_:_:)` uses for the same condition.
    package static func missingModel(_ appLabel: String, _ modelName: String) -> MigrationError {
        .invalid("No installed app with label '\(appLabel)' has a model named '\(modelName)'.")
    }

    // Django: the FieldDoesNotExist raised by django.db.migrations.state.ProjectState.rename_field
    /// The error for a field a model does not have.
    package static func missingField(_ appLabel: String, _ modelName: String, _ name: String) -> MigrationError {
        .invalid("\(appLabel).\(modelName) has no field named '\(name)'")
    }
}

// MARK: - Relations cache

extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.relations
    /// The foreign keys that point at each model, computed on first use and maintained by the mutators.
    package var relations: Relations {
        relationsCache.resolved { resolveFieldsAndRelations() }
    }

    /// `true` once `relations` has been computed. Django: `_relations is not None`.
    package var hasResolvedRelations: Bool {
        relationsCache.current != nil
    }

    /// Edits the relations if they have been computed. Copies of a state share one cache, so this copy
    /// first takes a cache of its own.
    mutating func updateRelations(_ change: (inout Relations) -> Void) {
        if !isKnownUniquelyReferenced(&relationsCache) {
            relationsCache = relationsCache.copy()
        }
        relationsCache.update(change)
    }

    /// Forgets the cached relations of this copy.
    mutating func invalidateRelations() {
        relationsCache = RelationsCache()
    }
}

// MARK: - Equality

extension ProjectState: Equatable {
    // Django: django.db.migrations.state.ProjectState.__eq__
    /// Two states are equal when they hold the same models and real apps, whatever the order the
    /// models were added in, and the same triggers and views. The relations cache and `isResolved`
    /// do not count.
    package static func == (lhs: ProjectState, rhs: ProjectState) -> Bool {
        guard lhs.realApps == rhs.realApps, lhs.realModels == rhs.realModels,
              lhs.models.count == rhs.models.count else {
            return false
        }
        let sameModels = lhs.models.allSatisfy { key, model in
            rhs.models[key].map { model.hasSameState(as: $0) } ?? false
        }
        return sameModels && lhs.sortedTriggers == rhs.sortedTriggers && lhs.sortedViews == rhs.sortedViews
    }

    private var sortedTriggers: [TriggerState] {
        triggers.sorted { ($0.app, $0.name) < ($1.app, $1.name) }
    }

    private var sortedViews: [ViewState] {
        views.sorted { ($0.app, $0.name) < ($1.app, $1.name) }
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
        guard let target = renderedModel(key) else {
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
