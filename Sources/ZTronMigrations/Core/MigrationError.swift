/// Everything the package throws. Messages are Django's wherever Django has one.
public enum MigrationError: Error, Equatable, CustomStringConvertible, Sendable {
    /// More than one migration matches a name prefix. Django: `AmbiguityError`.
    case ambiguity(String)

    /// A migration or declaration is malformed. Django: `BadMigrationError`, and the errors Python
    /// raises while importing a migration module.
    case badMigration(String)

    /// The dependency graph contains a cycle. Django: `CircularDependencyError`.
    case circularDependency(String)

    /// An applied migration has dependencies that are not applied. Django: `InconsistentMigrationHistory`.
    case inconsistentHistory(String)

    /// A model names a base that cannot be resolved. Django: `InvalidBasesError`.
    case invalidBases(String)

    /// An irreversible operation is about to be reversed. Django: `IrreversibleError`.
    case irreversible(String)

    /// A migration refers to a node that is not in the graph. Django: `NodeNotFoundError`.
    case nodeNotFound(String, node: MigrationKey, origin: MigrationKey? = nil)

    /// The history table cannot be created. Django: `MigrationSchemaMissing`.
    case schemaMissing(String)

    /// A plan mixes directions. Django: `InvalidMigrationPlan`.
    case invalidPlan(String)

    /// A command cannot do what it was asked. Django: `CommandError`, with its return code.
    case command(String, exitCode: Int32 = 1)

    /// SQLite, or the way the connection is set up, does not allow the operation. Django: `NotSupportedError`.
    case notSupported(String)

    /// A migration left rows that violate a foreign key. Django: `IntegrityError`.
    case integrity(String)

    /// A statement was given the wrong number or kind of bindings.
    case binding(String)

    /// A column was read with a Swift type whose SQLite affinity differs from the field's.
    case typeMismatch(String)

    /// A trigger or view mentions a column that a table remake renames or removes.
    case dependentObjectNeedsRewrite(object: String, column: String)

    /// A relation names a model that the state does not contain.
    case unresolvedRelation(String)

    /// A state lookup failed or an argument is not acceptable. Django: `ValueError`, `LookupError`,
    /// `KeyError` and `FieldDoesNotExist`.
    case invalid(String)

    public var description: String {
        switch self {
        case .ambiguity(let message), .badMigration(let message), .circularDependency(let message),
             .inconsistentHistory(let message), .invalidBases(let message), .irreversible(let message),
             .schemaMissing(let message), .invalidPlan(let message), .notSupported(let message),
             .integrity(let message), .binding(let message), .typeMismatch(let message),
             .unresolvedRelation(let message), .invalid(let message):
            return message
        case .nodeNotFound(let message, _, _):
            return message
        case .command(let message, _):
            return message
        case .dependentObjectNeedsRewrite(let object, let column):
            return "\(object) refers to column \(pythonRepr(column)), which this migration renames or removes. " +
                "Delete it before the change and create it again afterwards."
        }
    }
}
