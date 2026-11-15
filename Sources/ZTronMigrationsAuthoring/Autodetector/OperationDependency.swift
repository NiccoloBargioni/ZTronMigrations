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

    package init(_ appLabel: String, _ modelName: String, _ fieldName: String?, _ kind: Kind) {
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
    ///
    /// The autodetector sorts with CPython's `TopologicalSorter`, which emits the operations that wait
    /// for nothing first. A provider that makes a `CreateModel` wait therefore also has to make the
    /// operations on that model wait for the `CreateModel`, as both providers of this package do.
    ///
    /// - Parameters:
    ///   - operation: The generated operation.
    ///   - appLabel: The app it is generated for.
    ///   - from: The old state with the renames found in this run applied, so that the names in it
    ///     are the names the generated operations use. A model it lacks is being created.
    ///   - to: The new state. A model it lacks is being deleted.
    /// - Returns: The dependencies, in the order they are to be looked at.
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

// MARK: - Swappable models

extension OperationDependency {
    /// The app label of a dependency on whichever model a swappable setting names.
    package static let settingLabel = "__setting__"

    // Django: `OperationDependency("__setting__", setting, None, OperationDependency.Type.CREATE)`
    /// The dependency on the creation of the model that fills a swappable slot.
    ///
    /// The autodetector resolves it through the settings it was given, and a migration that depends on
    /// another app only through it gets a `MigrationDependency.swappable` instead of that app's migration.
    ///
    /// - Parameter setting: The name given to `Migrator.swappable(_:_:)`. Its case is kept.
    package static func swappable(_ setting: String) -> OperationDependency {
        var dependency = OperationDependency(settingLabel, "", nil, .create)
        dependency.modelName = setting
        return dependency
    }
}

// MARK: - Description

extension OperationDependency: CustomStringConvertible {
    /// Python's `repr` of the named tuple, for Django's messages.
    package var description: String {
        let field = fieldName.map { pythonRepr($0) } ?? "None"
        return "OperationDependency(app_label=\(pythonRepr(appLabel)), model_name=\(pythonRepr(modelName)), " +
            "field_name=\(field), type=\(kind.pythonRepr))"
    }
}

extension OperationDependency.Kind {
    /// The members of Django's enum, in the order of their values.
    private static let members: [(kind: OperationDependency.Kind, name: String)] = [
        (.create, "CREATE"), (.remove, "REMOVE"), (.alter, "ALTER"), (.removeOrderWithRespectTo, "REMOVE_ORDER_WRT"),
        (.alterFooTogether, "ALTER_FOO_TOGETHER"), (.removeIndexOrConstraint, "REMOVE_INDEX_OR_CONSTRAINT")
    ]

    /// Python's `repr` of the member: `<Type.CREATE: 0>`.
    var pythonRepr: String {
        Self.members.firstIndex { $0.kind == self }.map { "<Type.\(Self.members[$0].name): \($0)>" } ?? ""
    }
}
