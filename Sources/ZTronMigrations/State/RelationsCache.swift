import Foundation

/// The lazily computed relations of a project state.
///
/// It is a box so that a state stays a `Sendable` value and can still fill the cache from a getter.
/// Copies of a state share one box, which is correct for as long as their models agree; the first
/// copy that changes a relation takes a box of its own before it does.
final class RelationsCache: @unchecked Sendable {
    private let lock = NSLock()
    private var relations: Relations?

    init(_ relations: Relations? = nil) {
        self.relations = relations
    }

    /// The relations, if they have been computed. Django: `ProjectState._relations`.
    var current: Relations? {
        lock.lock()
        defer { lock.unlock() }
        return relations
    }

    /// The relations, computed and remembered on first use.
    func resolved(_ compute: () -> Relations) -> Relations {
        lock.lock()
        defer { lock.unlock() }
        if let relations {
            return relations
        }
        let computed = compute()
        relations = computed
        return computed
    }

    /// Applies a change, when the relations have been computed.
    func update(_ change: (inout Relations) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard var current = relations else {
            return
        }
        relations = nil
        change(&current)
        relations = current
    }

    /// A box of its own with the same content.
    func copy() -> RelationsCache {
        RelationsCache(current)
    }
}
