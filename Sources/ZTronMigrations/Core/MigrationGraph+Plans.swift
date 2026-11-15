extension MigrationGraph {
    // MARK: - Plans

    // Django: django.db.migrations.graph.MigrationGraph.forwards_plan
    /// The migrations that must be applied before `target`, ending with `target` itself: the list to
    /// follow when applying migrations to a database.
    package func forwardsPlan(_ target: MigrationKey) throws -> [MigrationKey] {
        try iterativeDFS(target, forwards: true)
    }

    // Django: django.db.migrations.graph.MigrationGraph.backwards_plan
    /// The migrations that must be unapplied before `target`, ending with `target` itself: the list
    /// to follow when removing migrations from a database.
    package func backwardsPlan(_ target: MigrationKey) throws -> [MigrationKey] {
        try iterativeDFS(target, forwards: false)
    }

    // Django: django.db.migrations.graph.MigrationGraph.iterative_dfs
    /// Iterative depth-first search for dependencies (or dependents, when `forwards` is `false`).
    ///
    /// Each node is expanded once, so the search also ends on a graph with a cycle, where Django's
    /// does not; on an acyclic graph the order is Django's.
    package func iterativeDFS(_ start: MigrationKey, forwards: Bool) throws -> [MigrationKey] {
        guard let startSlot = slots[start] else {
            throw MigrationError.nodeNotFound("Node \(start.tupleDescription) not a valid node", node: start)
        }
        generation += 1
        var visited = [MigrationKey]()
        var stack = [(slot: startSlot, processed: false)]
        while let (slot, processed) = stack.popLast() {
            traversalSteps += 1
            if visitedIn[slot] == generation {
                continue
            }
            if processed {
                visitedIn[slot] = generation
                visited.append(keys[slot])
            } else if expandedIn[slot] != generation {
                expandedIn[slot] = generation
                stack.append((slot, true))
                for next in forwards ? sortedParents(slot) : sortedChildren(slot) {
                    stack.append((next, false))
                }
            }
        }
        return visited
    }

    // Django: django.db.migrations.graph.MigrationGraph._generate_plan
    /// The union of the forwards plans of `nodes`, in order and without repetition. When `atEnd` is
    /// `false` the nodes themselves are left out.
    package func generatePlan(_ nodes: [MigrationKey], atEnd: Bool) throws -> [MigrationKey] {
        let targets = Set(nodes)
        var plan = [MigrationKey]()
        var planned = Set<MigrationKey>()
        for node in nodes {
            for migration in try forwardsPlan(node) where !planned.contains(migration) {
                if atEnd || !targets.contains(migration) {
                    planned.insert(migration)
                    plan.append(migration)
                }
            }
        }
        return plan
    }

    // MARK: - Roots and leaves

    // Django: django.db.migrations.graph.MigrationGraph.root_nodes
    /// The nodes with no dependencies inside their app: the starting points of an app.
    ///
    /// - Parameter app: Limits the result to one app.
    package func rootNodes(_ app: String? = nil) -> [MigrationKey] {
        boundaryNodes(app) { self.sortedParents($0) }
    }

    // Django: django.db.migrations.graph.MigrationGraph.leaf_nodes
    /// The nodes with no dependents in their app: the most current version of an app's schema.
    /// More than one per app is a conflict that the commands handle.
    ///
    /// - Parameter app: Limits the result to one app.
    package func leafNodes(_ app: String? = nil) -> [MigrationKey] {
        boundaryNodes(app) { self.sortedChildren($0) }
    }

    private func boundaryNodes(_ app: String?, _ neighbours: (Int) -> [Int]) -> [MigrationKey] {
        // Django tests `not app`, so an empty label selects every app, like `nil`.
        let app = app.flatMap { $0.isEmpty ? nil : $0 }
        let candidates = app.map { slotsByApp[$0] ?? [] } ?? Array(alive.indices)
        var result = [MigrationKey]()
        for slot in candidates where alive[slot] {
            traversalSteps += 1
            let key = keys[slot]
            let adjacent = neighbours(slot)
            traversalSteps += adjacent.count
            if adjacent.allSatisfy({ keys[$0].app != key.app }) {
                result.append(key)
            }
        }
        return result.sorted()
    }

    // MARK: - Cycles

    // Django: django.db.migrations.graph.MigrationGraph.ensure_not_cyclic
    /// Throws `MigrationError.circularDependency` naming a cycle, if there is one.
    ///
    /// The algorithm is Guido van Rossum's, as in Django. The search starts from the smallest key
    /// and follows children in key order, so the same graph always reports the same cycle; Django's
    /// start node depends on set iteration order.
    package func ensureNotCyclic() throws {
        var todo = alive
        var stackPosition = [Int](repeating: -1, count: keys.count)
        for start in liveSlots.sorted(by: { keys[$0] < keys[$1] }) {
            traversalSteps += 1
            guard todo[start] else {
                continue
            }
            todo[start] = false
            var stack = [start]
            var nextChild = [0]
            stackPosition[start] = 0
            while let top = stack.last {
                let children = sortedChildren(top)
                var descended = false
                while nextChild[nextChild.count - 1] < children.count, !descended {
                    let child = children[nextChild[nextChild.count - 1]]
                    nextChild[nextChild.count - 1] += 1
                    traversalSteps += 1
                    if stackPosition[child] >= 0 {
                        let cycle = stack[stackPosition[child]...].map { "\(keys[$0].app).\(keys[$0].name)" }
                        throw MigrationError.circularDependency(cycle.joined(separator: ", "))
                    }
                    if todo[child] {
                        todo[child] = false
                        stackPosition[child] = stack.count
                        stack.append(child)
                        nextChild.append(0)
                        descended = true
                    }
                }
                if !descended {
                    stackPosition[top] = -1
                    stack.removeLast()
                    nextChild.removeLast()
                }
            }
        }
    }
}

extension MigrationGraph where Payload == Migration {
    // Django: django.db.migrations.graph.MigrationGraph.make_state
    /// The project state the migrations lead to.
    ///
    /// - Parameters:
    ///   - nodes: The migrations to stop at; `nil` means every leaf, the most current state.
    ///   - atEnd: `false` gives the state before the `nodes` have run.
    ///   - realApps: The apps without migrations, whose models are real rather than historical.
    ///   - realModels: The declared models of those apps, so that relations into them resolve.
    package func makeState(nodes: [MigrationKey]? = nil, atEnd: Bool = true, realApps: Set<String> = [],
                           realModels: [Model] = []) throws -> ProjectState {
        let nodes = nodes ?? leafNodes()
        if nodes.isEmpty {
            return ProjectState()
        }
        var state = ProjectState(realApps: realApps, realModels: realModels)
        for key in try generatePlan(nodes, atEnd: atEnd) {
            guard let migration = self[key] else {
                // A dummy node has no migration to run, where Python fails on `None.mutate_state`.
                throw missingMigrationError(key)
            }
            state = try migration.mutateState(state)
        }
        return state
    }
}
