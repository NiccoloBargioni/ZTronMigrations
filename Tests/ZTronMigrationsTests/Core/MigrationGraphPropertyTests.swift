import XCTest
@testable import ZTronMigrations

/// SplitMix64: a small generator with a fixed seed, so that every run draws the same graphs.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// A random acyclic set of migrations: every app is a chain, and migrations of different apps
/// depend on each other only from a higher position to a lower one.
private struct RandomDAG {
    struct Edge: Hashable {
        let child: MigrationKey
        let parent: MigrationKey
    }

    let apps: [String]
    let length: Int
    private(set) var edges = Set<Edge>()

    static func key(_ app: String, _ position: Int) -> MigrationKey {
        MigrationKey(app, String(format: "%04d", position))
    }

    var keys: [MigrationKey] {
        apps.flatMap { app in (0..<length).map { Self.key(app, $0) } }
    }

    init(apps: Int, length: Int, crossEdges: Int, using generator: inout SeededGenerator,
         excludingParents excluded: Set<MigrationKey> = []) {
        self.apps = (0..<apps).map { "app\($0)" }
        self.length = length
        for app in self.apps {
            for position in 1..<length {
                edges.insert(Edge(child: Self.key(app, position), parent: Self.key(app, position - 1)))
            }
        }
        let chained = edges.count
        // Small graphs may not have room for as many distinct edges as asked for.
        var attempts = 0
        while edges.count < chained + crossEdges, attempts < crossEdges * 64 + 256 {
            attempts += 1
            let child = Int.random(in: 1..<length, using: &generator)
            let parent = Int.random(in: 0..<child, using: &generator)
            let childApp = Int.random(in: 0..<apps, using: &generator)
            let parentApp = (childApp + Int.random(in: 1..<apps, using: &generator)) % apps
            let edge = Edge(child: Self.key(self.apps[childApp], child), parent: Self.key(self.apps[parentApp], parent))
            if !excluded.contains(edge.parent) {
                edges.insert(edge)
            }
        }
    }

    /// The edges in a fixed order.
    var sortedEdges: [Edge] {
        edges.sorted { ($0.child, $0.parent) < ($1.child, $1.parent) }
    }

    func graph() throws -> MigrationGraph<Void> {
        let graph = MigrationGraph<Void>()
        for key in keys {
            try graph.addNode(key, ())
        }
        for edge in sortedEdges {
            try graph.addDependency(edge.child, edge.child, edge.parent, skipValidation: true)
        }
        return graph
    }
}

private func edgeSet(_ graph: MigrationGraph<Void>) -> Set<RandomDAG.Edge> {
    Set(graph.nodeKeys.flatMap { child in
        graph.parents(of: child).map { RandomDAG.Edge(child: child, parent: $0) }
    })
}

/// Everything reachable from `start` through `next`, `start` included.
private func closure(of start: MigrationKey, _ next: (MigrationKey) -> [MigrationKey]) -> Set<MigrationKey> {
    var seen: Set<MigrationKey> = [start]
    var queue = [start]
    while let key = queue.popLast() {
        for neighbour in next(key) where seen.insert(neighbour).inserted {
            queue.append(neighbour)
        }
    }
    return seen
}

// Quality gate Q10 of the design, on seeded random DAGs.
class MigrationGraphPropertyTests: XCTestCase {
    /// Asserts that `plan` is a topological order of the subgraph `next` reaches from `target`.
    private func assertTopological(_ plan: [MigrationKey], endingAt target: MigrationKey,
                                   _ next: (MigrationKey) -> [MigrationKey],
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(target, plan.last, file: file, line: line)
        XCTAssertEqual(closure(of: target, next), Set(plan), file: file, line: line)
        XCTAssertEqual(plan.count, Set(plan).count, "a plan repeats a migration", file: file, line: line)
        let position = Dictionary(uniqueKeysWithValues: plan.enumerated().map { ($1, $0) })
        for key in plan {
            for earlier in next(key) {
                XCTAssertLessThan(position[earlier] ?? .max, position[key] ?? .min,
                                  "\(earlier) must come before \(key)", file: file, line: line)
            }
        }
    }

    func test_plans_areTopologicalOrdersOfTheInducedSubgraph() throws {
        var generator = SeededGenerator(seed: 2026)
        for _ in 0..<40 {
            let dag = RandomDAG(apps: Int.random(in: 2...5, using: &generator),
                                length: Int.random(in: 2...12, using: &generator),
                                crossEdges: Int.random(in: 0...20, using: &generator), using: &generator)
            let graph = try dag.graph()
            XCTAssertNoThrow(try graph.validateConsistency())
            XCTAssertNoThrow(try graph.ensureNotCyclic())
            for _ in 0..<6 {
                let target = dag.keys[Int.random(in: 0..<dag.keys.count, using: &generator)]
                assertTopological(try graph.forwardsPlan(target), endingAt: target) { graph.parents(of: $0) }
                assertTopological(try graph.backwardsPlan(target), endingAt: target) { graph.children(of: $0) }
            }
            // The union of the plans of every leaf is a topological order of the whole graph.
            let everything = try graph.generatePlan(graph.leafNodes(), atEnd: true)
            XCTAssertEqual(Set(dag.keys), Set(everything))
            let position = Dictionary(uniqueKeysWithValues: everything.enumerated().map { ($1, $0) })
            for edge in dag.edges {
                XCTAssertLessThan(position[edge.parent] ?? .max, position[edge.child] ?? .min)
            }
        }
    }

    func test_plans_doNotDependOnInsertionOrder() throws {
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<20 {
            let dag = RandomDAG(apps: 4, length: 8, crossEdges: 15, using: &generator)
            let ordered = try dag.graph()
            let shuffled = MigrationGraph<Void>()
            for key in dag.keys.shuffled(using: &generator) {
                try shuffled.addNode(key, ())
            }
            for edge in dag.sortedEdges.shuffled(using: &generator) {
                try shuffled.addDependency(nil, edge.child, edge.parent, skipValidation: true)
            }
            for leaf in ordered.leafNodes() {
                XCTAssertEqual(try ordered.forwardsPlan(leaf), try shuffled.forwardsPlan(leaf))
            }
            for root in ordered.rootNodes() {
                XCTAssertEqual(try ordered.backwardsPlan(root), try shuffled.backwardsPlan(root))
            }
            XCTAssertEqual(ordered.leafNodes(), shuffled.leafNodes())
            XCTAssertEqual(ordered.rootNodes(), shuffled.rootNodes())
        }
    }

    /// Replacing a run of an app's migrations by a squash, and then taking the squash out again
    /// once the replaced migrations are back, leaves exactly the edges the graph started with.
    func test_replacingThenUnreplacing_leavesTheEdgeSetUnchanged() throws {
        var generator = SeededGenerator(seed: 99)
        for _ in 0..<40 {
            let length = Int.random(in: 4...10, using: &generator)
            let first = Int.random(in: 0..<length - 1, using: &generator)
            let last = Int.random(in: first + 1..<length, using: &generator)
            let replaced = (first...last).map { RandomDAG.key("app0", $0) }
            // `remove_replacement_node` remaps children to the latest replaced node only, so other
            // apps may depend on the end of the run, not on its middle.
            let dag = RandomDAG(apps: 3, length: length, crossEdges: 12, using: &generator,
                                excludingParents: Set(replaced.dropLast()))
            let graph = try dag.graph()
            let original = edgeSet(graph)
            XCTAssertEqual(dag.edges, original)

            // The squash depends on what the replaced migrations depend on outside themselves.
            let squash = MigrationKey("app0", "squashed")
            try graph.addNode(squash, ())
            let outsideParents = original.filter { replaced.contains($0.child) && !replaced.contains($0.parent) }
            for edge in outsideParents.sorted(by: { $0.parent < $1.parent }) {
                try graph.addDependency(squash, squash, edge.parent, skipValidation: true)
            }

            try graph.removeReplacedNodes(squash, replaced)
            XCTAssertNoThrow(try graph.ensureNotCyclic())
            XCTAssertEqual(Set(outsideParents.map(\.parent)), Set(graph.parents(of: squash)))
            XCTAssertEqual(Set(original.filter { $0.parent == replaced[replaced.count - 1] }.map(\.child)),
                           Set(graph.children(of: squash)))
            XCTAssertFalse(replaced.contains(where: graph.contains))

            // The replaced migrations come back with the dependencies they declare themselves.
            for key in replaced {
                try graph.addNode(key, ())
            }
            for edge in original.filter({ replaced.contains($0.child) }).sorted(by: { $0.parent < $1.parent }) {
                try graph.addDependency(edge.child, edge.child, edge.parent, skipValidation: true)
            }
            try graph.removeReplacementNode(squash, replaced)
            XCTAssertEqual(original, edgeSet(graph))
            XCTAssertNoThrow(try graph.validateConsistency())
            XCTAssertNoThrow(try graph.ensureNotCyclic())
        }
    }
}

// Deterministic performance bounds P1 and P2 of the design: on 10,000 migrations and 30,000
// dependencies every node and edge is visited a constant number of times.
class MigrationGraphScaleTests: XCTestCase {
    private static let apps = 10
    private static let length = 1000
    private static let nodes = 10_000
    private static let edges = 30_000

    private func largeGraph() throws -> MigrationGraph<Void> {
        var generator = SeededGenerator(seed: 10_000)
        let dag = RandomDAG(apps: Self.apps, length: Self.length, crossEdges: Self.edges - Self.apps * (Self.length - 1),
                            using: &generator)
        return try dag.graph()
    }

    /// The number of traversal steps `body` costs.
    private func steps(_ graph: MigrationGraph<Void>, _ body: () throws -> Void) rethrows -> Int {
        let before = graph.traversalSteps
        try body()
        return graph.traversalSteps - before
    }

    func test_validationAndCycleCheck_visitEveryNodeAndEdgeOnce() throws {
        let graph = try largeGraph()
        XCTAssertEqual("Graph: \(Self.nodes) nodes, \(Self.edges) edges", graph.description)
        XCTAssertEqual(0, try steps(graph) { try graph.validateConsistency() })
        XCTAssertEqual(Self.nodes + Self.edges, try steps(graph) { try graph.ensureNotCyclic() })
        XCTAssertEqual((0..<Self.apps).map { RandomDAG.key("app\($0)", 0) }, graph.rootNodes())
        XCTAssertEqual((0..<Self.apps).map { RandomDAG.key("app\($0)", Self.length - 1) }, graph.leafNodes())
    }

    func test_plans_costNodesPlusEdges() throws {
        let graph = try largeGraph()
        let leaf = RandomDAG.key("app9", Self.length - 1)
        var forwards = [MigrationKey]()
        let forwardsSteps = try steps(graph) { forwards = try graph.forwardsPlan(leaf) }
        XCTAssertEqual(leaf, forwards.last)
        XCTAssertLessThanOrEqual(forwards.count, Self.nodes)
        XCTAssertLessThanOrEqual(forwardsSteps, 1 + Self.nodes + Self.edges)

        let root = RandomDAG.key("app0", 0)
        var backwards = [MigrationKey]()
        let backwardsSteps = try steps(graph) { backwards = try graph.backwardsPlan(root) }
        XCTAssertEqual(root, backwards.last)
        XCTAssertLessThanOrEqual(backwardsSteps, 1 + Self.nodes + Self.edges)

        // Both plans are topological orders: every dependency comes before its dependent.
        let position = Dictionary(uniqueKeysWithValues: forwards.enumerated().map { ($1, $0) })
        for key in forwards {
            for parent in graph.parents(of: key) {
                XCTAssertLessThan(position[parent] ?? .max, position[key] ?? .min)
            }
        }
        let reversed = Dictionary(uniqueKeysWithValues: backwards.enumerated().map { ($1, $0) })
        for key in backwards {
            for child in graph.children(of: key) {
                XCTAssertLessThan(reversed[child] ?? .max, reversed[key] ?? .min)
            }
        }
    }
}
