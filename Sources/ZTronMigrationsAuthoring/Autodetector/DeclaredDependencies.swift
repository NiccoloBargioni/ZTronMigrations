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
/// | `AlterOrderWithRespectTo` of `A` to `f` | any that names `A` as the dependent | `A.f` created |
/// | any operation above on `A` that neither creates, deletes nor renames it | any that names `A` as the dependent | `A` created |
/// | `CreateTrigger` | its own `model` and `dependsOn` | each model created |
/// | `CreateView` | its own `dependsOn` | each model created |
///
/// An index names the fields it lists, `unique_together` the fields of its groups, a foreign key
/// constraint its own columns. A check constraint, a unique constraint or an index over expressions or
/// with a condition is SQL, and is taken to name every field.
///
/// The last row but two keeps a model's operations behind its `CreateModel` once a declaration made
/// that `CreateModel` wait: the sort emits what waits for nothing first.
///
/// A `.migration(app:needs:)` declaration is not translated. The autodetector appends it to the
/// dependencies of the first migration it generates for the app.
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
        return declarations.flatMap { declaration -> [OperationDependency] in
            switch declaration {
            case .model(let dependent, let needed): translate(dependent, nil, needed, for: role)
            case .field(let dependent, let field, let needed): translate(dependent, field, needed, for: role)
            case .migration: []
            }
        }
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

    /// One row of the table: what the declaration that `dependent`, or its field `field`, needs
    /// `needed` means for an operation.
    private func translate(_ dependent: ModelKey, _ field: String?, _ needed: ModelKey,
                           for role: Role) -> [OperationDependency] {
        let created = OperationDependency(needed.app, needed.name, nil, .create)
        let own = OperationDependency(dependent.app, dependent.name, nil, .create)
        switch role {
        case .creates(dependent, let fields):
            return field.map { fields.contains($0) } ?? true ? [created] : []
        case .touches(dependent, let name):
            return field == name ? [created, own] : [own]
        case .deletes(needed):
            guard let field else {
                return [OperationDependency(dependent.app, dependent.name, nil, .remove)]
            }
            return [OperationDependency(dependent.app, dependent.name, field, .remove),
                    OperationDependency(dependent.app, dependent.name, field, .alter)]
        case .renames(let model):
            return model == dependent ? [created] : model == needed ? [own] : []
        case .spans(dependent, let fields):
            guard let field else {
                return [created, own]
            }
            let isNamed = fields.map { $0.contains(field) } ?? true
            return isNamed ? [created, OperationDependency(dependent.app, dependent.name, field, .create), own] : [own]
        case .orders(dependent, let ordering):
            return ordering.map { [OperationDependency(dependent.app, dependent.name, $0, .create), own] } ?? [own]
        default:
            return []
        }
    }
}
