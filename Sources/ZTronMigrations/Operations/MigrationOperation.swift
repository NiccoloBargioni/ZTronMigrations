// Django: django.db.migrations.operations.base.OperationCategory
/// The symbol a command prints in front of an operation.
package enum OperationCategory: String, Sendable {
    case addition = "+"
    case removal = "-"
    case alteration = "~"
    case code = "p"
    case sql = "s"
    case mixed = "?"
}

/// What `Operation.reduce` returns in Django: a list, `True` or `False`.
package enum Reduction: Sendable {
    /// The two operations are replaced by these.
    case replace([any MigrationOperation])

    /// Nothing to merge, but the optimizer may look past this operation.
    case optimizeThrough

    /// The optimizer must stop here.
    case blocked
}

// Django: django.db.migrations.operations.base.Operation
/// One step of a migration: it changes the in-memory state, and it performs the same change on a database.
///
/// Operations are values. Clients create them through the verbs of `OperationChain`
/// (`createModel`, `addField`, `runSQL`, ...).
package protocol MigrationOperation: Sendable, CustomStringConvertible {
    /// `false` for an operation that cannot be undone, like running SQL without reverse SQL.
    var reversible: Bool { get }

    /// `false` for an operation that cannot be shown as SQL, like running Swift code.
    var reducesToSQL: Bool { get }

    /// Whether the operation needs its own transaction inside a non-atomic migration. `nil` follows
    /// the migration.
    var atomic: Bool? { get }

    /// `true` when the operation may be dropped while squashing.
    var elidable: Bool { get }

    var category: OperationCategory? { get }

    /// Changes `state` to what it is after the operation.
    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws

    /// Performs the change on the database.
    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws

    /// Undoes the change on the database.
    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws

    /// A brief summary of what the operation does.
    func describe() -> String

    /// A part of a file name that suits a migration containing this operation.
    var migrationNameFragment: String? { get }

    /// `true` if there is a chance the operation references the model. If in doubt, `true`.
    func referencesModel(_ name: String, _ appLabel: String) -> Bool

    /// `true` if there is a chance the operation references the field. If in doubt, `true`.
    func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool

    /// How this operation combines with one that follows it.
    func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction

    /// The checks Django performs in the operation's constructor. Run when the migration is registered.
    func validate() throws

    /// Value equality across operation types, which is what Django gets from comparing deconstructions.
    func isEqual(to other: any MigrationOperation) -> Bool
}

extension MigrationOperation {
    package var reversible: Bool { true }
    package var reducesToSQL: Bool { true }
    package var atomic: Bool? { false }
    package var elidable: Bool { false }
    package var category: OperationCategory? { nil }
    package var migrationNameFragment: String? { nil }

    package func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        true
    }

    package func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool {
        referencesModel(modelName, appLabel)
    }

    // Django: django.db.migrations.operations.base.Operation.reduce
    package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
        elidableReduction(operation)
    }

    /// The rule every `reduce` falls back to: an elidable operation gives way to its neighbour.
    package func elidableReduction(_ operation: any MigrationOperation) -> Reduction {
        if elidable {
            return .replace([operation])
        }
        if operation.elidable {
            return .replace([self])
        }
        return .blocked
    }

    package func validate() throws {}

    // Django: django.db.migrations.operations.base.Operation.formatted_description
    /// The description prefixed by the category symbol.
    package func formattedDescription() -> String {
        "\((category ?? .mixed).rawValue) \(describe())"
    }

    package var description: String {
        "<\(Self.self) \(describe())>"
    }
}

extension MigrationOperation where Self: Equatable {
    package func isEqual(to other: any MigrationOperation) -> Bool {
        (other as? Self) == self
    }
}

/// `true` when two lists hold equal operations in the same order.
package func sameOperations(_ lhs: [any MigrationOperation], _ rhs: [any MigrationOperation]) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.isEqual(to: $1) }
}
