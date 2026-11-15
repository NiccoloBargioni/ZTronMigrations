import ZTronMigrations

// Django: django.db.migrations.autodetector.OperationDependency
/// Something that must already have happened before a generated operation can run.
package struct OperationDependency: Hashable, Sendable {
    // Django: django.db.migrations.autodetector.OperationDependency.Type
    package enum Kind: Sendable {
        case create
        case remove
        case alter
        case removeOrderWithRespectTo
        case alterFooTogether
        case removeIndexOrConstraint
    }

    package var appLabel: String

    /// The model's name; compared in lower case, as Django's `model_name_lower`.
    package var modelName: String

    /// The field, index or constraint name, or `nil` for the model itself.
    package var fieldName: String?
    package var kind: Kind

    package init(_ appLabel: String, _ modelName: String, _ fieldName: String? = nil, _ kind: Kind) {
        self.appLabel = appLabel
        self.modelName = modelName.lowercased()
        self.fieldName = fieldName?.lowercased()
        self.kind = kind
    }
}

/// Tells the autodetector what a generated operation depends on.
///
/// In Django every generator computes these from relations. Here the default is the client's
/// declarations (`DeclaredDependencies`); Django's derivation is `RelationalDependencies`, which
/// `MigrationAuthor.inferringDependencies()` switches on. The answers of all providers are united.
package protocol OperationDependencyProvider: Sendable {
    /// What must already have happened before `operation`, generated for `appLabel`, can run.
    func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
                      to: ProjectState) -> [OperationDependency]
}

/// One thing the client stated with `MigrationAuthor.depending(...)`.
package enum DependencyDeclaration: Hashable, Sendable {
    /// A model needs another model.
    case model(ModelKey, needs: ModelKey)

    /// A field of a model needs another model.
    case field(ModelKey, field: String, needs: ModelKey)

    /// Whatever is generated for an app depends on a migration, verbatim.
    case migration(app: String, needs: MigrationKey)
}
