// CPython: Lib/graphlib.py, class TopologicalSorter
/// A port of CPython's `graphlib.TopologicalSorter`.
///
/// The autodetector sorts generated operations with it, so ties must resolve in the order CPython
/// resolves them: nodes become ready in the order they were first mentioned, whether as a node or as
/// a predecessor.
package struct TopologicalSorter<Node: Hashable & Sendable> {
    /// Thrown by `prepare()` when the graph has a cycle. `cycle` starts and ends with the same node.
    package struct CycleError: Error, CustomStringConvertible {
        package let cycle: [Node]

        package var description: String {
            "nodes are in a cycle: \(cycle)"
        }
    }

    private struct Info {
        var predecessorCount = 0
        var successors: [Node] = []
        var passedOut = false
        var done = false
    }

    private var order: [Node] = []
    private var info: [Node: Info] = [:]
    private var readyNodes: [Node]?
    private var passedOutCount = 0
    private var finishedCount = 0

    package init() {}

    private mutating func register(_ node: Node) {
        if info[node] == nil {
            info[node] = Info()
            order.append(node)
        }
    }

    /// Adds a node and the nodes that must come before it. May be called several times per node.
    /// Ignored once `prepare()` ran, where CPython raises.
    package mutating func add(_ node: Node, _ predecessors: [Node] = []) {
        guard readyNodes == nil else {
            return
        }
        register(node)
        info[node]?.predecessorCount += predecessors.count
        for predecessor in predecessors {
            register(predecessor)
            info[predecessor]?.successors.append(node)
        }
    }

    /// Marks the graph as finished and checks it for cycles. A second call does nothing.
    package mutating func prepare() throws {
        guard readyNodes == nil else {
            return
        }
        readyNodes = order.filter { info[$0]?.predecessorCount == 0 }
        if let cycle = findCycle() {
            throw CycleError(cycle: cycle)
        }
    }

    /// The nodes whose predecessors are all done. Each node is returned once.
    package mutating func getReady() -> [Node] {
        let result = readyNodes ?? []
        for node in result {
            info[node]?.passedOut = true
        }
        readyNodes = []
        passedOutCount += result.count
        return result
    }

    /// `true` while more progress can be made.
    package var isActive: Bool {
        finishedCount < passedOutCount || !(readyNodes ?? []).isEmpty
    }

    /// Marks nodes returned by `getReady()` as processed, unblocking their successors.
    package mutating func done(_ nodes: [Node]) {
        for node in nodes {
            guard let nodeInfo = info[node], nodeInfo.passedOut, !nodeInfo.done else {
                continue
            }
            info[node]?.done = true
            for successor in nodeInfo.successors {
                info[successor]?.predecessorCount -= 1
                if info[successor]?.predecessorCount == 0 {
                    readyNodes?.append(successor)
                }
            }
            finishedCount += 1
        }
    }

    /// All nodes in an order in which every node follows its predecessors.
    ///
    /// - Throws: `CycleError` when there is no such order.
    package mutating func staticOrder() throws -> [Node] {
        try prepare()
        var result = [Node]()
        while isActive {
            let group = getReady()
            result.append(contentsOf: group)
            done(group)
        }
        return result
    }

    private func findCycle() -> [Node]? {
        var stack = [Node]()
        var iterators = [Int]()
        var seen = Set<Node>()
        var stackIndex = [Node: Int]()
        for start in order where !seen.contains(start) {
            var node = start
            while true {
                if seen.contains(node) {
                    if let index = stackIndex[node] {
                        return Array(stack[index...]) + [node]
                    }
                } else {
                    seen.insert(node)
                    iterators.append(0)
                    stackIndex[node] = stack.count
                    stack.append(node)
                }
                // Backtrack to the topmost stack entry with at least another successor.
                var next: Node?
                while let top = stack.last, let position = iterators.last {
                    let successors = info[top]?.successors ?? []
                    if position < successors.count {
                        iterators[iterators.count - 1] = position + 1
                        next = successors[position]
                        break
                    }
                    stackIndex[top] = nil
                    stack.removeLast()
                    iterators.removeLast()
                }
                guard let next else {
                    break
                }
                node = next
            }
        }
        return nil
    }
}
