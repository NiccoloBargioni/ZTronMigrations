import Foundation
import ZTronMigrations

// Django: django.db.migrations.autodetector.MigrationAutodetector
/// Takes a pair of project states and compares them to see what the first would need doing to make it
/// match the second, the second usually being the project's current state.
///
///     let changes = try MigrationAutodetector(from: loader.projectState(), to: ProjectState(migrator: migrator),
///                                             questioner: questioner, declarations: declarations)
///         .changes(graph: loader.graph, initialApps: ["ztron"])
///
/// This operates on entire projects at a time, as changes interact: a foreign key cannot be added
/// without a migration that creates the table it points at.
///
/// What a generated operation depends on is not read from the states by default. It comes from the
/// client's declarations (`DeclaredDependencies`), from Django's derivation when `infersDependencies`
/// is set (`RelationalDependencies`), and from any further provider; the answers are united.
package final class MigrationAutodetector {
    /// An operation a generator produced, with what must already have happened before it can run.
    /// Django: the operation and its `_auto_deps`.
    struct Generated {
        let operation: any MigrationOperation
        let dependencies: [OperationDependency]
    }

    /// `(app_label, model_name, field_name)`, ordered like the Python tuple.
    struct FieldKey: Hashable, Comparable {
        let model: ModelKey
        let field: String

        init(_ model: ModelKey, _ field: String) {
            self.model = model
            self.field = field
        }

        static func < (lhs: FieldKey, rhs: FieldKey) -> Bool {
            lhs.model != rhs.model ? lhs.model < rhs.model : pythonLess(lhs.field, rhs.field)
        }
    }

    /// A field rename the questioner confirmed. Django: an entry of `renamed_operations`.
    struct RenamedField {
        let model: ModelKey

        /// The `db_column` the old field declared, if it declared one.
        let oldColumn: String?
        let oldName: String
        let field: Field
        let newName: String
    }

    /// What changed among the indexes of a model. Django: an entry of `altered_indexes`.
    struct IndexChanges {
        var added: [Index]
        var removed: [Index]
        var renamed: [(oldName: String?, newName: String, oldFields: [String]?)]
    }

    /// What changed among the constraints of a model. Django: an entry of `altered_constraints`.
    struct ConstraintChanges {
        var added: [Constraint]
        var removed: [Constraint]
        var altered: [Constraint]
    }

    let fromState: ProjectState
    let toState: ProjectState
    let questioner: any MigrationQuestioner
    let providers: [any OperationDependencyProvider]
    let declarations: [DependencyDeclaration]

    /// Setting name to `"app.Model"`: which model fills each swappable slot.
    let swappables: [String: String]

    /// The apps that have a model in the old state.
    let existingApps: Set<String>

    /// The old state with the renames found so far applied to it. Providers are given this as `from`,
    /// so that the names in it are the ones the generated operations use.
    var renamedFromState: ProjectState

    var generatedOperations = OrderedDictionary<String, [Generated]>()

    /// The operations that drop triggers and views; they go in front of an app's sorted operations.
    var leadingOperations = OrderedDictionary<String, [Generated]>()

    /// The operations that create views and triggers; they go behind an app's sorted operations.
    var trailingOperations = OrderedDictionary<String, [Generated]>()
    var migrations = OrderedDictionary<String, [Migration]>()
    var alteredIndexes = OrderedDictionary<ModelKey, IndexChanges>()
    var alteredConstraints = OrderedDictionary<ModelKey, ConstraintChanges>()

    /// The key of a renamed model to the lower-case name it had.
    var renamedModels = [ModelKey: String]()

    /// `app.oldname` to `app.newname`, both in lower case.
    var renamedModelsRel = [String: String]()

    /// The key of a renamed field to the name it had.
    var renamedFields = [FieldKey: String]()
    var renamedOperations = [RenamedField]()

    var oldModelKeys = Set<ModelKey>()
    var oldUnmanagedKeys = Set<ModelKey>()
    var newModelKeys = Set<ModelKey>()
    var newUnmanagedKeys = Set<ModelKey>()
    var keptModelKeys = Set<ModelKey>()
    var keptUnmanagedKeys = Set<ModelKey>()
    var oldFieldKeys = Set<FieldKey>()
    var newFieldKeys = Set<FieldKey>()

    // Django: django.db.migrations.autodetector.MigrationAutodetector.__init__
    /// Creates an autodetector for a pair of states. Nothing is compared until a verb is called.
    ///
    /// - Parameters:
    ///   - fromState: The state the migrations on disk produce.
    ///   - toState: The state the models declare now.
    ///   - questioner: Answers what the states cannot: renames and the defaults of new columns.
    ///   - declarations: What the client declared with `MigrationAuthor.depending(...)`.
    ///   - infersDependencies: `true` to derive dependencies from relations as Django does.
    ///   - providers: Further sources of dependencies.
    ///   - swappables: Setting name to `"app.Model"`, as given to `Migrator.swappable(_:_:)`.
    package init(from fromState: ProjectState, to toState: ProjectState, questioner: any MigrationQuestioner,
                 declarations: [DependencyDeclaration] = [], infersDependencies: Bool = false,
                 providers: [any OperationDependencyProvider] = [], swappables: [String: String] = [:]) {
        self.fromState = fromState
        self.toState = toState
        self.questioner = questioner
        self.declarations = declarations
        self.swappables = swappables
        // What a generated column needs of its own table is derived either way; Django's lists have
        // it in a place of their own, which `RelationalDependencies` keeps.
        let derived: [any OperationDependencyProvider] = infersDependencies
            ? [RelationalDependencies(swappables: swappables)]
            : [GeneratedColumnDependencies(), DeletedModelDependencies()]
        self.providers = [DeclaredDependencies(declarations)] + derived + providers
        existingApps = Set(fromState.modelKeys.map(\.app))
        renamedFromState = fromState
    }
}

// MARK: - Entry points

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.changes
    /// The migrations that turn the old state into the new one, named and chained to the graph.
    ///
    /// - Parameters:
    ///   - graph: The graph of the migrations on disk, to base names and dependencies on.
    ///   - trimToApps: The apps to restrict the result to, as far as dependencies allow; none when empty.
    ///   - convertApps: Apps without migrations that get initial ones.
    ///   - migrationName: A name for the migrations instead of the suggested one.
    ///   - initialApps: The apps without migrations for which an initial migration is wanted. Django
    ///     asks its questioner (`ask_initial`); here the caller says.
    ///   - now: The time a migration whose operations suggest no name is named after.
    /// - Returns: The migrations of each app, in the order the apps got their first one.
    /// - Throws: `MigrationError`, or whatever the questioner throws.
    package func changes<Payload>(graph: MigrationGraph<Payload>, trimToApps: Set<String> = [],
                                  convertApps: Set<String> = [], migrationName: String? = nil,
                                  initialApps: Set<String> = [],
                                  now: Date = Date()) throws -> OrderedDictionary<String, [Migration]> {
        var changes = try detectChanges(convertApps: convertApps, graph: graph)
        changes = arrangeForGraph(changes, graph, migrationName: migrationName, initialApps: initialApps, now: now)
        if !trimToApps.isEmpty {
            changes = self.trimToApps(changes, trimToApps)
        }
        return changes
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._detect_changes
    /// The migrations that turn the old state into the new one, with a graph that helps to find the
    /// migration another app's model is in.
    ///
    /// The migrations are not specially named (`auto_1`, `auto_2`, ...), but the names matter for the
    /// dependencies inside the set.
    package func detectChanges<Payload>(convertApps: Set<String> = [],
                                        graph: MigrationGraph<Payload>) throws -> OrderedDictionary<String, [Migration]> {
        try detect(convertApps) { graph.leafNodes($0) }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._detect_changes, without a graph
    /// The migrations that turn the old state into the new one. A dependency on an app that gets no
    /// migration in this run names its `__first__` migration.
    package func detectChanges(convertApps: Set<String> = []) throws -> OrderedDictionary<String, [Migration]> {
        try detect(convertApps, nil)
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._detect_changes
    /// Runs the generators in Django's order, between the two phases for triggers and views, then
    /// sorts the operations, chops them up into migrations and optimizes those.
    private func detect(_ convertApps: Set<String>,
                        _ leafNodes: ((String) -> [MigrationKey])?) throws -> OrderedDictionary<String, [Migration]> {
        reset()
        prepareModelKeys(convertApps)
        generateDeletedExtensions()

        // Renames have to come first
        try generateRenamedModels()

        // Prepare lists of fields and generate through model map
        try prepareFieldLists()
        try checkTableOptions()

        // Generate non-rename model operations
        try generateDeletedModels()
        try generateCreatedModels()
        try generateAlteredOptions()
        try generateAlteredDbTableComment()

        // Create the renamed fields and store them in renamedFields. They are used by
        // createAlteredIndexes, generateAlteredFields, generateRemovedAlteredUniqueTogether and
        // generateAlteredUniqueTogether.
        try createRenamedFields()
        // Create the altered indexes and store them in alteredIndexes. This avoids the same
        // computation in generateRemovedIndexes and generateAddedIndexes.
        try createAlteredIndexes()
        try createAlteredConstraints()
        // Generate index removal operations before field is removed
        generateRemovedConstraints()
        generateRemovedIndexes()
        // Generate field renaming operations.
        generateRenamedFields()
        generateRenamedIndexes()
        // Generate removal of foo together.
        try generateRemovedAlteredUniqueTogether()
        // Generate field operations.
        generateRemovedFields()
        try generateAddedFields()
        try generateAlteredFields()
        try generateAlteredOrderWithRespectTo()
        try generateAlteredUniqueTogether()
        generateAddedIndexes()
        generateAddedConstraints()
        generateAlteredConstraints()
        try generateAlteredDbTable()
        generateCreatedExtensions(convertApps)

        try sortMigrations()
        try buildMigrationList(leafNodes)
        optimizeMigrations()
        return migrations
    }

    private func reset() {
        renamedFromState = fromState
        generatedOperations = OrderedDictionary()
        leadingOperations = OrderedDictionary()
        trailingOperations = OrderedDictionary()
        migrations = OrderedDictionary()
        alteredIndexes = OrderedDictionary()
        alteredConstraints = OrderedDictionary()
        renamedFields = [:]
        renamedOperations = []
    }

    // Django: the head of django.db.migrations.autodetector.MigrationAutodetector._detect_changes
    /// Prepares the model keys. Unmanaged models are tracked apart, and the models of an app without
    /// migrations count only on the new side, when the app is being converted.
    private func prepareModelKeys(_ convertApps: Set<String>) {
        oldModelKeys = []
        oldUnmanagedKeys = []
        newModelKeys = []
        newUnmanagedKeys = []
        for model in fromState.orderedModels {
            if !model.managed {
                oldUnmanagedKeys.insert(model.key)
            } else if !fromState.realApps.contains(model.appLabel) {
                oldModelKeys.insert(model.key)
            }
        }
        for model in toState.orderedModels {
            if !model.managed {
                newUnmanagedKeys.insert(model.key)
            } else if !fromState.realApps.contains(model.appLabel) || convertApps.contains(model.appLabel) {
                newModelKeys.insert(model.key)
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._prepare_field_lists
    /// Prepares the field lists of the models that are kept.
    private func prepareFieldLists() throws {
        keptModelKeys = oldModelKeys.intersection(newModelKeys)
        keptUnmanagedKeys = oldUnmanagedKeys.intersection(newUnmanagedKeys)
        oldFieldKeys = []
        newFieldKeys = []
        for key in keptModelKeys.sorted() {
            oldFieldKeys.formUnion(try oldModel(for: key).fields.names.map { FieldKey(key, $0) })
            newFieldKeys.formUnion(try newModel(for: key).fields.names.map { FieldKey(key, $0) })
        }
    }
}

// MARK: - Shared by the generators

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.add_operation
    /// Stores a generated operation with the dependencies the providers give it.
    ///
    /// - Parameters:
    ///   - app: The app the operation is for.
    ///   - operation: The operation.
    ///   - beginning: `true` to put it in front of the app's operations instead of behind them.
    func addOperation(_ app: String, _ operation: any MigrationOperation, beginning: Bool = false) {
        let generated = generated(app, operation)
        generatedOperations.update(app, default: []) { operations in
            operations.insert(generated, at: beginning ? 0 : operations.count)
        }
    }

    /// An operation with the union of what the providers say it depends on, in the order they say it.
    func generated(_ app: String, _ operation: any MigrationOperation) -> Generated {
        var dependencies = [OperationDependency]()
        for provider in providers {
            let provided = provider.dependencies(of: operation, appLabel: app, from: renamedFromState, to: toState)
            for dependency in provided where !dependencies.contains(dependency) {
                dependencies.append(dependency)
            }
        }
        return Generated(operation: operation, dependencies: dependencies)
    }

    /// The model of the old state that a kept model was, under the name it had there.
    func oldModel(for key: ModelKey) throws -> Model {
        try fromState.model(key.app, renamedModels[key] ?? key.name)
    }

    /// A model of the new state.
    func newModel(for key: ModelKey) throws -> Model {
        try toState.model(key.app, key.name)
    }

    // Django: django.db.migrations.state.ModelState.get_field, whose KeyError names the missing field
    /// A field of a model. `_order` stands for the field that `order_with_respect_to` names.
    ///
    /// - Throws: `MigrationError.invalid` when `order_with_respect_to` names a field the model does
    ///   not have.
    func field(_ name: String, of model: Model) throws -> Field {
        guard let field = model.field(named: name) else {
            let missing = name == "_order" ? model.orderWithRespectTo ?? name : name
            throw MigrationError.invalid("\(model.label) has no field named \(pythonRepr(missing))")
        }
        return field
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.deep_deconstruct
    /// What two fields are compared by.
    ///
    /// Django deconstructs a field recursively into plain values. A `Field` is a value already, so all
    /// that is left to do is to spell the model a relation points at in one way, `app.model`, as
    /// Django's `ForeignKey.deconstruct` does.
    ///
    /// - Parameters:
    ///   - field: The field.
    ///   - model: The model that declares it, which scopes a bare model name and `"self"`.
    func deepDeconstruct(_ field: Field, in model: ModelKey) -> Field {
        field.with { field in
            if let target = field.relation?.to {
                field.relation?.to = resolveRelation(target, app: model.app, model: model.name).description
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.only_relation_agnostic_fields
    /// The definitions of the fields, ordered by field name, without the model a relation points at.
    /// Used for detecting renames, as the related fields change during renames.
    func onlyRelationAgnosticFields(_ fields: FieldList) -> [Field] {
        fields.pairs.sorted { pythonLess($0.name, $1.name) }.map { pair in
            pair.field.with { $0.relation?.to = "" }
        }
    }
}
