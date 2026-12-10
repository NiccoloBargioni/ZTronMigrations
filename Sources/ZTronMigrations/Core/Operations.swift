/// An ordered list of operations, built by chaining.
///
/// A list is what `separate(database:state:)` and `runSQL(_:reverse:state:)` take:
///
///     Migration("0004_rating_column")
///         .separate(database: Operations().runSQL("ALTER TABLE \"GALLERY\" ADD COLUMN \"rating\" REAL"),
///                   state: Operations().addField("Gallery", "rating", Field(Double.self).null()))
public struct Operations: Sendable, OperationChain {
    package var list: [any MigrationOperation]

    /// An empty list.
    public init() {
        self.list = []
    }

    package init(_ list: [any MigrationOperation]) {
        self.list = list
    }

    public var operations: Operations {
        self
    }

    public func with(_ operations: Operations) -> Operations {
        operations
    }
}

/// Something that collects operations by chaining: a `Migration`, or a bare `Operations` list.
///
/// The verbs (`createModel`, `addField`, `runSQL`, ...) are extensions of this protocol, so both
/// types offer the same vocabulary.
public protocol OperationChain {
    /// The operations collected so far.
    var operations: Operations { get }

    /// Returns a copy that holds `operations` instead.
    func with(_ operations: Operations) -> Self
}

extension OperationChain {
    /// Returns a copy with one more operation at the end.
    package func appending(_ operation: any MigrationOperation) -> Self {
        with(Operations(operations.list + [operation]))
    }

    /// How a typed verb ends: with `operations` when nothing was recorded, and otherwise with one
    /// `InvalidDeclaration` that carries the first issue, in place of all of them.
    ///
    /// - Parameters:
    ///   - operations: The operations the verb builds. Not evaluated when there is an issue, so a fork
    ///     builder inside does not run.
    ///   - issues: What the verb recorded while it read its arguments.
    /// - Returns: A copy with the operations, or the `InvalidDeclaration`, at the end.
    package func appending(_ operations: @autoclosure () -> [any MigrationOperation],
                           unless issues: [String]) -> Self {
        if let issue = issues.first {
            return appending(InvalidDeclaration(issue))
        }
        return with(Operations(self.operations.list + operations()))
    }
}
