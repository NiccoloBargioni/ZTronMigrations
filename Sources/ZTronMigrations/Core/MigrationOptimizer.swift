// Django: django.db.migrations.optimizer.MigrationOptimizer
/// Shortens a list of operations by merging those that cancel or absorb each other, such as a
/// `CreateModel` followed by an `AddField` on the same model.
///
/// What can be merged is decided by each operation's `reduce`; this type only walks the list.
package struct MigrationOptimizer {
    /// How many passes the last `optimize` took. Django tracks it for its tests, and so do ours.
    package private(set) var iterations = 0

    package init() {}

    /// Optimizes a list of operations of one app.
    package static func optimize(_ operations: [any MigrationOperation], _ appLabel: String) -> [any MigrationOperation] {
        var optimizer = MigrationOptimizer()
        return optimizer.optimize(operations, appLabel)
    }

    // Django: django.db.migrations.optimizer.MigrationOptimizer.optimize
    /// Runs the inner loop until a pass changes nothing.
    ///
    /// Django compares the result of a pass with its input by identity. A pass that performs a
    /// reduction always returns a different list, so a flag says the same thing.
    package mutating func optimize(_ operations: [any MigrationOperation], _ appLabel: String) -> [any MigrationOperation] {
        iterations = 0
        var operations = operations
        while true {
            let (result, changed) = Self.optimizeInner(operations, appLabel)
            iterations += 1
            if !changed {
                return result
            }
            operations = result
        }
    }

    // Django: django.db.migrations.optimizer.MigrationOptimizer.optimize_inner
    /// One pass: finds the first pair that reduces and returns the list with that reduction applied.
    private static func optimizeInner(_ operations: [any MigrationOperation],
                                      _ appLabel: String) -> ([any MigrationOperation], changed: Bool) {
        var newOperations = [any MigrationOperation]()
        for (index, operation) in operations.enumerated() {
            // Whether to reduce on the right or on the left.
            var right = true
            var keepTrying = false
            // Compare it to each operation after it.
            for (offset, other) in operations[(index + 1)...].enumerated() {
                switch operation.reduce(other, appLabel) {
                case .replace(let result):
                    let inBetween = Array(operations[(index + 1)..<(index + offset + 1)])
                    if right {
                        newOperations += inBetween
                        newOperations += result
                    } else if inBetween.allSatisfy({ $0.reduce(other, appLabel).isOptimizeThrough }) {
                        // Perform a left reduction if all of the in-between operations can optimize
                        // through other.
                        newOperations += result
                        newOperations += inBetween
                    } else {
                        // Otherwise keep trying.
                        newOperations.append(operation)
                        keepTrying = true
                    }
                    if !keepTrying {
                        newOperations += operations[(index + offset + 2)...]
                        return (newOperations, true)
                    }
                case .blocked:
                    // Can't perform a right reduction.
                    right = false
                case .optimizeThrough:
                    break
                }
                if keepTrying {
                    break
                }
            }
            if !keepTrying {
                newOperations.append(operation)
            }
        }
        return (newOperations, false)
    }
}

extension Reduction {
    /// `reduce(...) is True` in Django.
    package var isOptimizeThrough: Bool {
        if case .optimizeThrough = self {
            return true
        }
        return false
    }
}
