import ZTronMigrations

// Django: none; stands where the `dependencies=` lists of the autodetector's generators stand
/// Translates what the client declared into the dependencies of generated operations.
///
/// The translation is mechanical. With a declaration that the model `A`, or its field `f`, needs the
/// model `B`:
///
/// | Generated operation | Declaration | Dependencies |
/// |---|---|---|
/// | `CreateModel` of `A` | `.model(A, needs: B)`, or `.field(A, f, needs: B)` when the operation carries `f` | `B` created |
/// | `AddField`, `AlterField` of `A.f` | `.field(A, f, needs: B)` | `B` created |
/// | `DeleteModel` of `B` | `.model(A, needs: B)` | `A` removed |
/// | `DeleteModel` of `B` | `.field(A, f, needs: B)` | `A.f` removed, `A.f` altered |
/// | `RenameModel` to `A` | either | `B` created |
/// | `RenameModel` to `B` | either | `A` created |
/// | `AddIndex`, `AddConstraint`, `AlterConstraint`, `AlterUniqueTogether` on `A` | `.model(A, needs: B)` | `B` created |
/// | the same, when it names `f` | `.field(A, f, needs: B)` | `B` created, `A.f` created |
/// | `CreateTrigger` | its own `model` and `dependsOn` | each model created |
/// | `CreateView` | its own `dependsOn` | each model created |
///
/// An index names the fields it lists, `unique_together` the fields of its groups, a foreign key
/// constraint its own columns. A check constraint, a unique constraint or an index over expressions or
/// with a condition is SQL, and is taken to name every field.
///
/// A declaration that names `A` as the dependent can make the `CreateModel` of `A` wait, and the sort
/// emits what waits for nothing first. So that the operations the generators put behind that
/// `CreateModel` stay behind it, and in their order, every such declaration also gives them what
/// Django gives the operations on a model that is being created:
///
/// | Generated operation on `A` | Dependencies |
/// |---|---|
/// | `AddField`, `AlterField` | `A` created |
/// | `AlterOrderWithRespectTo` to `f` | `A.f` created, `A` created |
/// | `AddIndex`, `AddConstraint`, `AlterConstraint`, `AlterUniqueTogether` | every foreign key field of `A` created, `A` created |
///
/// The foreign key fields are read from the new state: they are the fields the generators add with an
/// `AddField` of their own after a `CreateModel`. No relation between two models is derived from them.
///
/// A `.migration(app:needs:)` declaration is not translated. The autodetector appends it to the
/// dependencies of every migration it generates for the app.
package struct DeclaredDependencies: OperationDependencyProvider {
    /// How an operation takes part in the table.
    private enum Role {
        /// Creates a model with these fields.
        case creates(ModelKey, fields: [String])

        /// Adds or alters a field.
        case touches(ModelKey, field: String)

        /// Deletes a model.
        case deletes(ModelKey)

        /// Renames a model; the key is the new one.
        case renames(ModelKey)

        /// Adds or alters something that names fields of a model; `nil` stands for every field.
        case spans(ModelKey, fields: [String]?)

        /// Orders a model with respect to a field, or stops doing so.
        case orders(ModelKey, field: String?)

        /// The model the operation works on, when another operation of the run may have to create it
        /// first.
        var subject: ModelKey? {
            switch self {
            case .touches(let model, _), .spans(let model, _), .orders(let model, _): model
            default: nil
            }
        }
    }

    private static let roles: [@Sendable (any MigrationOperation, String) -> Role?] = [
        { operation, app in
            (operation as? CreateModel).map { .creates(ModelKey(app, $0.model.name), fields: $0.model.fields.names) }
        },
        { operation, app in (operation as? AddField).map { .touches(ModelKey(app, $0.modelName), field: $0.name) } },
        { operation, app in (operation as? AlterField).map { .touches(ModelKey(app, $0.modelName), field: $0.name) } },
        { operation, app in (operation as? DeleteModel).map { .deletes(ModelKey(app, $0.name)) } },
        { operation, app in (operation as? RenameModel).map { .renames(ModelKey(app, $0.newName)) } },
        { operation, app in
            (operation as? AddIndex).map { .spans(ModelKey(app, $0.modelName), fields: fields(of: $0.index)) }
        },
        { operation, app in
            (operation as? AddConstraint).map { .spans(ModelKey(app, $0.modelName), fields: fields(of: $0.constraint)) }
        },
        { operation, app in
            (operation as? AlterConstraint).map { .spans(ModelKey(app, $0.modelName), fields: fields(of: $0.constraint)) }
        },
        { operation, app in
            (operation as? AlterUniqueTogether).map { .spans(ModelKey(app, $0.name), fields: Array($0.uniqueTogether.joined())) }
        },
        { operation, app in
            (operation as? AlterOrderWithRespectTo).map { .orders(ModelKey(app, $0.name), field: $0.orderWithRespectTo) }
        }
    ]

    private let declarations: [DependencyDeclaration]

    /// - Parameter declarations: What the client declared with `MigrationAuthor.depending(...)`.
    package init(_ declarations: [DependencyDeclaration] = []) {
        self.declarations = declarations
    }

    package func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                              to: ProjectState) -> [OperationDependency] {
        if let models = Self.declaredModels(of: operation) {
            return models.map { model in
                let key = resolveRelation(model, app: appLabel, model: "")
                return OperationDependency(key.app, key.name, nil, .create)
            }
        }
        guard let role = Self.roles.lazy.compactMap({ $0(operation, appLabel) }).first else {
            return []
        }
        var dependents = [ModelKey]()
        let declared = declarations.flatMap { declaration -> [OperationDependency] in
            switch declaration {
            case .model(let dependent, let needed):
                dependents.append(dependent)
                return translate(dependent, nil, needed, for: role)
            case .field(let dependent, let field, let needed):
                dependents.append(dependent)
                return translate(dependent, field, needed, for: role)
            case .migration:
                return []
            }
        }
        return declared + structural(role, to, behind: dependents)
    }

    /// The models a trigger or a view says it needs, or `nil` for any other operation.
    private static func declaredModels(of operation: any MigrationOperation) -> [String]? {
        if let trigger = operation as? CreateTrigger {
            return [trigger.model] + trigger.dependsOn
        }
        return (operation as? CreateView)?.dependsOn
    }

    /// The fields an index names, or `nil` when it is SQL and may name any.
    private static func fields(of index: Index) -> [String]? {
        index.expressions.isEmpty && index.condition == nil ? index.fieldNames : nil
    }

    /// The fields a constraint names, or `nil` when it is SQL and may name any.
    private static func fields(of constraint: Constraint) -> [String]? {
        switch constraint.kind {
        case .check: nil
        case .unique(let fields, let expressions, let condition): expressions.isEmpty && condition == nil ? fields : nil
        case .foreignKey(let foreignKey): foreignKey.fields
        }
    }

    /// One row of the first table: what the declaration that `dependent`, or its field `field`, needs
    /// `needed` means for an operation.
    private func translate(_ dependent: ModelKey, _ field: String?, _ needed: ModelKey,
                           for role: Role) -> [OperationDependency] {
        let created = OperationDependency(needed.app, needed.name, nil, .create)
        switch role {
        case .creates(dependent, let fields):
            return field.map { fields.contains($0) } ?? true ? [created] : []
        case .touches(dependent, let name):
            return field == name ? [created] : []
        case .deletes(needed):
            guard let field else {
                return [OperationDependency(dependent.app, dependent.name, nil, .remove)]
            }
            return [OperationDependency(dependent.app, dependent.name, field, .remove),
                    OperationDependency(dependent.app, dependent.name, field, .alter)]
        case .renames(let model):
            let other = OperationDependency(dependent.app, dependent.name, nil, .create)
            return model == dependent ? [created] : model == needed ? [other] : []
        case .spans(dependent, let fields):
            guard let field else {
                return [created]
            }
            let isNamed = fields.map { $0.contains(field) } ?? true
            return isNamed ? [created, OperationDependency(dependent.app, dependent.name, field, .create)] : []
        default:
            return []
        }
    }

    // Django: the dependencies that
    // django.db.migrations.autodetector.MigrationAutodetector.generate_created_models gives the operations
    // that follow a CreateModel
    /// The second table: what keeps an operation on a model behind that model's `CreateModel` and
    /// behind the `AddField` operations of its foreign keys.
    ///
    /// - Parameters:
    ///   - role: What the operation does.
    ///   - to: The new state.
    ///   - dependents: The models that a declaration names as the dependent.
    private func structural(_ role: Role, _ to: ProjectState, behind dependents: [ModelKey]) -> [OperationDependency] {
        guard let model = role.subject, dependents.contains(model) else {
            return []
        }
        var dependencies = [OperationDependency]()
        if case .orders(_, let field?) = role {
            dependencies.append(OperationDependency(model.app, model.name, field, .create))
        }
        if case .spans = role {
            let relatedFields = (to.models[model]?.fields.pairs ?? []).filter { $0.field.isRelation && !$0.field.primaryKey }
            dependencies += relatedFields.map { $0.name }.sorted(by: pythonLess)
                .map { OperationDependency(model.app, model.name, $0, .create) }
        }
        return dependencies + [OperationDependency(model.app, model.name, nil, .create)]
    }
}
