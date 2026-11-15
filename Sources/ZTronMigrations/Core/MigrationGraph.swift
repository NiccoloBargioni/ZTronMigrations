// Django: django.db.migrations.graph.MigrationGraph
/// The digraph of all migrations: each migration is a node, each dependency an edge from a child to
/// the parent it needs.
///
/// The graph is generic over what a node carries, so that its algorithms depend on neither
/// `Migration` nor `ProjectState`. A node without a payload is a dummy: it stands for a migration
/// something refers to but nobody registered, and `validateConsistency()` reports it.
///
/// Nodes live in slots that are numbered in insertion order and never reused. Parents and children
/// are slot lists that are sorted by key before they are read, so every traversal visits each node
/// and each edge a constant number of times and no result depends on hash order.
package final class MigrationGraph<Payload>: CustomStringConvertible, CustomDebugStringConvertible {
    // Django: django.db.migrations.graph.DummyNode
    /// Why a node without a migration is in the graph.
    struct Dummy {
        let origin: MigrationKey?
        let errorMessage: String
    }

    /// Django: `node_map`, reduced to the slot of each key.
    var slots: [MigrationKey: Int] = [:]

    /// The slots of each app, dead ones included, in insertion order.
    var slotsByApp: [String: [Int]] = [:]

    var keys: [MigrationKey] = []
    var payloads: [Payload?] = []
    var dummies: [Dummy?] = []
    var alive: [Bool] = []
    var parentSlots: [[Int]] = []
    var childSlots: [[Int]] = []
    private var parentsSorted: [Bool] = []
    private var childrenSorted: [Bool] = []
    private var dummyCount = 0

    /// Scratch space of the traversals: the generation in which a slot was expanded and visited.
    var expandedIn: [Int] = []
    var visitedIn: [Int] = []
    var generation = 0

    /// How many nodes and edges the traversals have looked at since the graph was created. Tests
    /// read it to assert that a plan costs O(V + E).
    package internal(set) var traversalSteps = 0

    package init() {}

    // MARK: - Reading

    // Django: django.db.migrations.graph.MigrationGraph.__contains__
    /// `true` when the graph has a node for `key`, dummy nodes included.
    package func contains(_ key: MigrationKey) -> Bool {
        slots[key] != nil
    }

    /// Django: `graph.nodes[key]`. `nil` for a dummy node and for a key that is not in the graph.
    package subscript(key: MigrationKey) -> Payload? {
        slots[key].flatMap { payloads[$0] }
    }

    /// Django: `graph.nodes`, as its keys in insertion order.
    package var nodeKeys: [MigrationKey] {
        liveSlots.map { keys[$0] }
    }

    /// The number of nodes, dummy nodes included.
    package var count: Int {
        slots.count
    }

    /// `true` when `key` is in the graph only because something refers to it.
    package func isDummy(_ key: MigrationKey) -> Bool {
        slots[key].map { dummies[$0] != nil } ?? false
    }

    /// The migrations `key` depends on, sorted. Django: `node_map[key].parents`.
    package func parents(of key: MigrationKey) -> [MigrationKey] {
        slots[key].map { sortedParents($0).map { keys[$0] } } ?? []
    }

    /// The migrations that depend on `key`, sorted. Django: `node_map[key].children`.
    package func children(of key: MigrationKey) -> [MigrationKey] {
        slots[key].map { sortedChildren($0).map { keys[$0] } } ?? []
    }

    // Django: django.db.migrations.graph.Node.__repr__ and DummyNode.__repr__
    /// `<Node: ('app', 'name')>` or `<DummyNode: ('app', 'name')>`; `nil` for a key that is not in the graph.
    package func nodeDescription(_ key: MigrationKey) -> String? {
        slots[key].map { "<\(dummies[$0] == nil ? "Node" : "DummyNode"): \(key.tupleDescription)>" }
    }

    // Django: django.db.migrations.graph.MigrationGraph.__str__
    package var description: String {
        "Graph: \(count) nodes, \(edgeCount) edges"
    }

    // Django: django.db.migrations.graph.MigrationGraph.__repr__
    package var debugDescription: String {
        "<MigrationGraph: nodes=\(count), edges=\(edgeCount)>"
    }

    // Django: django.db.migrations.graph.MigrationGraph._nodes_and_edges
    private var edgeCount: Int {
        liveSlots.reduce(0) { $0 + sortedParents($1).count }
    }

    /// The slots that hold a node, in insertion order.
    var liveSlots: [Int] {
        alive.indices.filter { alive[$0] }
    }

    func sortedParents(_ slot: Int) -> [Int] {
        if !parentsSorted[slot] {
            parentSlots[slot] = normalized(parentSlots[slot])
            parentsSorted[slot] = true
        }
        return parentSlots[slot]
    }

    func sortedChildren(_ slot: Int) -> [Int] {
        if !childrenSorted[slot] {
            childSlots[slot] = normalized(childSlots[slot])
            childrenSorted[slot] = true
        }
        return childSlots[slot]
    }

    /// Sorted by key and without duplicates, which is what iterating `sorted(set_of_nodes)` gives Django.
    private func normalized(_ list: [Int]) -> [Int] {
        var result = [Int]()
        for slot in list.sorted(by: { keys[$0] < keys[$1] }) where result.last != slot {
            result.append(slot)
        }
        return result
    }

    // MARK: - Building

    // Django: django.db.migrations.graph.MigrationGraph.add_node
    /// Adds the node of a migration.
    ///
    /// - Throws: `MigrationError.invalid` when the key is already in the graph, where Django asserts.
    package func addNode(_ key: MigrationKey, _ payload: Payload) throws {
        guard slots[key] == nil else {
            throw MigrationError.invalid("Node \(key.tupleDescription) is already in the migration graph")
        }
        insert(key, payload, nil)
    }

    // Django: django.db.migrations.graph.MigrationGraph.add_dummy_node
    /// Adds a node that stands for a migration nobody registered. For a key that is already in the
    /// graph the node becomes a dummy and keeps its edges.
    package func addDummyNode(_ key: MigrationKey, origin: MigrationKey?, errorMessage: String) {
        let dummy = Dummy(origin: origin, errorMessage: errorMessage)
        guard let slot = slots[key] else {
            insert(key, nil, dummy)
            return
        }
        if dummies[slot] == nil {
            dummyCount += 1
        }
        payloads[slot] = nil
        dummies[slot] = dummy
    }

    private func insert(_ key: MigrationKey, _ payload: Payload?, _ dummy: Dummy?) {
        let slot = keys.count
        slots[key] = slot
        slotsByApp[key.app, default: []].append(slot)
        keys.append(key)
        payloads.append(payload)
        dummies.append(dummy)
        alive.append(true)
        parentSlots.append([])
        childSlots.append([])
        parentsSorted.append(true)
        childrenSorted.append(true)
        expandedIn.append(0)
        visitedIn.append(0)
        dummyCount += dummy == nil ? 0 : 1
    }

    // Django: django.db.migrations.graph.MigrationGraph.add_dependency
    /// Makes `child` depend on `parent`. A key that is not in the graph yet becomes a dummy node.
    ///
    /// - Parameters:
    ///   - migration: The migration that declares the dependency, for error messages.
    ///   - child: The dependent migration.
    ///   - parent: The migration it needs.
    ///   - skipValidation: Pass `true` to add many edges and call `validateConsistency()` once afterwards.
    package func addDependency(_ migration: MigrationKey?, _ child: MigrationKey, _ parent: MigrationKey,
                               skipValidation: Bool = false) throws {
        let name = originName(migration)
        if slots[child] == nil {
            addDummyNode(child, origin: migration, errorMessage:
                "Migration \(name) dependencies reference nonexistent child node \(child.tupleDescription)")
        }
        if slots[parent] == nil {
            addDummyNode(parent, origin: migration, errorMessage:
                "Migration \(name) dependencies reference nonexistent parent node \(parent.tupleDescription)")
        }
        if let childSlot = slots[child], let parentSlot = slots[parent] {
            link(child: childSlot, parent: parentSlot)
        }
        if !skipValidation {
            try validateConsistency()
        }
    }

    private func link(child: Int, parent: Int) {
        parentSlots[child].append(parent)
        parentsSorted[child] = false
        childSlots[parent].append(child)
        childrenSorted[parent] = false
    }

    /// Takes a node out of the graph. Its edge lists stay readable for the caller that rewires them.
    private func detach(_ slot: Int) {
        slots[keys[slot]] = nil
        alive[slot] = false
        dummyCount -= dummies[slot] == nil ? 0 : 1
    }

    // Django: django.db.migrations.graph.MigrationGraph.remove_replaced_nodes
    /// Removes each of the `replaced` nodes that exist. Dependencies that referenced them reference
    /// the `replacement` node instead.
    ///
    /// A replacement that lists itself among the replaced nodes is left in place, where Django would
    /// take it out of the graph and wire the remaining nodes to the removed object.
    package func removeReplacedNodes(_ replacement: MigrationKey, _ replaced: [MigrationKey]) throws {
        let replacedKeys = Set(replaced)
        guard let replacementSlot = slots[replacement] else {
            throw MigrationError.nodeNotFound(
                "Unable to find replacement node \(replacement.tupleDescription). It was either never added " +
                    "to the migration graph, or has been removed.",
                node: replacement
            )
        }
        for key in replaced {
            guard let slot = slots[key], slot != replacementSlot else {
                continue
            }
            detach(slot)
            for child in sortedChildren(slot) {
                parentSlots[child].removeAll { $0 == slot }
                // No dependency between the replaced node and the replacement node: it would make the
                // replacement refer to itself at a later iteration.
                if !replacedKeys.contains(keys[child]) {
                    link(child: child, parent: replacementSlot)
                }
            }
            for parent in sortedParents(slot) {
                childSlots[parent].removeAll { $0 == slot }
                if !replacedKeys.contains(keys[parent]) {
                    link(child: replacementSlot, parent: parent)
                }
            }
        }
    }

    // Django: django.db.migrations.graph.MigrationGraph.remove_replacement_node
    /// The inverse of `removeReplacedNodes`, almost: removes the `replacement` node and makes its
    /// children depend on the latest of the `replaced` nodes. Its parents are not remapped, because
    /// the replaced nodes are expected to have the correct ancestry already.
    package func removeReplacementNode(_ replacement: MigrationKey, _ replaced: [MigrationKey]) throws {
        guard let replacementSlot = slots[replacement] else {
            throw MigrationError.nodeNotFound(
                "Unable to remove replacement node \(replacement.tupleDescription). It was either never added " +
                    "to the migration graph, or has been removed already.",
                node: replacement
            )
        }
        detach(replacementSlot)
        let replacedSlots = Set(replaced).compactMap { slots[$0] }
        // Only the latest replaced nodes matter: drop those that are parents of other replaced nodes.
        let parentsOfReplaced = Set(replacedSlots.flatMap { sortedParents($0) })
        let latest = replacedSlots.filter { !parentsOfReplaced.contains($0) }
        for child in sortedChildren(replacementSlot) {
            parentSlots[child].removeAll { $0 == replacementSlot }
            for slot in latest {
                link(child: child, parent: slot)
            }
        }
        for parent in sortedParents(replacementSlot) {
            childSlots[parent].removeAll { $0 == replacementSlot }
        }
    }

    // Django: django.db.migrations.graph.MigrationGraph.validate_consistency
    /// Ensures no dummy node remains. Reports the first one in insertion order.
    package func validateConsistency() throws {
        if let dummy = firstDummySlot() {
            throw missingMigrationError(keys[dummy])
        }
    }

    /// The first dummy node in insertion order. Costs nothing while the graph has none.
    private func firstDummySlot() -> Int? {
        guard dummyCount > 0 else {
            return nil
        }
        return liveSlots.first { slot in
            traversalSteps += 1
            return dummies[slot] != nil
        }
    }

    // Django: django.db.migrations.graph.DummyNode.raise_error
    /// The error for a node that has no migration: the message its dummy node carries.
    func missingMigrationError(_ key: MigrationKey) -> MigrationError {
        guard let slot = slots[key], let dummy = dummies[slot] else {
            return .nodeNotFound("Node \(key.tupleDescription) not a valid node", node: key)
        }
        return .nodeNotFound(dummy.errorMessage, node: key, origin: dummy.origin)
    }
}

/// `str(migration)` of the migration that declares a dependency, and Python's `None` for none.
func originName(_ migration: MigrationKey?) -> String {
    migration?.description ?? "None"
}
