import XCTest
@testable import ZTronMigrations

private func key(_ app: String, _ name: String) -> MigrationKey {
    MigrationKey(app, name)
}

/// What the port adds to, or pins down about, Django's graph beyond its own test file.
class MigrationGraphBehaviourTests: XCTestCase {
    func test_addNode_refusesAKeyTwice() throws {
        let graph = MigrationGraph<Int>()
        try graph.addNode(key("a", "1"), 1)
        assertThrows("Node ('a', '1') is already in the migration graph", try graph.addNode(key("a", "1"), 2))
        XCTAssertEqual(1, graph[key("a", "1")])
        XCTAssertEqual(1, graph.count)
    }

    func test_subscript_givesThePayloadOfRealNodesOnly() throws {
        let graph = MigrationGraph<String>()
        try graph.addNode(key("a", "1"), "first")
        graph.addDummyNode(key("a", "2"), origin: nil, errorMessage: "missing")
        XCTAssertEqual("first", graph[key("a", "1")])
        XCTAssertNil(graph[key("a", "2")])
        XCTAssertNil(graph[key("a", "3")])
        XCTAssertTrue(graph.contains(key("a", "2")))
        XCTAssertFalse(graph.contains(key("a", "3")))
        XCTAssertTrue(graph.isDummy(key("a", "2")))
        XCTAssertFalse(graph.isDummy(key("a", "1")))
        XCTAssertFalse(graph.isDummy(key("a", "3")))
        XCTAssertEqual([], graph.parents(of: key("a", "3")))
        XCTAssertEqual([], graph.children(of: key("a", "3")))
    }

    func test_nodeKeys_keepInsertionOrderAcrossRemovals() throws {
        let graph = MigrationGraph<Void>()
        for name in ["2", "1", "3", "squash"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.removeReplacedNodes(key("a", "squash"), [key("a", "1"), key("a", "missing")])
        XCTAssertEqual([key("a", "2"), key("a", "3"), key("a", "squash")], graph.nodeKeys)
        // A key that was removed and comes back goes to the end, like a key of a Python dict.
        try graph.addNode(key("a", "1"), ())
        XCTAssertEqual([key("a", "2"), key("a", "3"), key("a", "squash"), key("a", "1")], graph.nodeKeys)
        XCTAssertEqual([key("a", "1"), key("a", "2"), key("a", "3"), key("a", "squash")], graph.rootNodes("a"))
    }

    func test_addDependency_countsARepeatedEdgeOnce() throws {
        let graph = MigrationGraph<Void>()
        try graph.addNode(key("a", "1"), ())
        try graph.addNode(key("a", "2"), ())
        for _ in 0..<3 {
            try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        }
        XCTAssertEqual("Graph: 2 nodes, 1 edges", graph.description)
        XCTAssertEqual([key("a", "1")], graph.parents(of: key("a", "2")))
        XCTAssertEqual([key("a", "2")], graph.children(of: key("a", "1")))
    }

    func test_addDependency_namesAMissingOriginLikePython() {
        let graph = MigrationGraph<Void>()
        assertThrows("Migration None dependencies reference nonexistent child node ('a', '2')",
                     try graph.addDependency(nil, key("a", "2"), key("a", "1")))
        // Both ends became dummy nodes, and the first one in insertion order is reported.
        XCTAssertEqual([key("a", "2"), key("a", "1")], graph.nodeKeys)
        XCTAssertEqual("Graph: 2 nodes, 1 edges", graph.description)
    }

    func test_addDummyNode_turnsAnExistingNodeIntoADummy() throws {
        let graph = MigrationGraph<Int>()
        try graph.addNode(key("a", "1"), 1)
        try graph.addNode(key("a", "2"), 2)
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        graph.addDummyNode(key("a", "1"), origin: key("a", "2"), errorMessage: "gone")
        graph.addDummyNode(key("a", "1"), origin: key("a", "2"), errorMessage: "gone again")
        XCTAssertNil(graph[key("a", "1")])
        XCTAssertEqual([key("a", "2")], graph.children(of: key("a", "1")))
        assertThrows("gone again", try graph.validateConsistency())
        // Replacing the dummy makes the graph consistent again.
        try graph.addNode(key("a", "squash"), 3)
        try graph.removeReplacedNodes(key("a", "squash"), [key("a", "1")])
        XCTAssertNoThrow(try graph.validateConsistency())
    }

    func test_rootAndLeafNodes_filterByApp() throws {
        let graph = MigrationGraph<Void>()
        for node in [key("a", "1"), key("a", "2"), key("b", "1"), key("b", "2")] {
            try graph.addNode(node, ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("b", "2"), key("b", "1"))
        // A dependency on another app makes a node neither less of a root nor less of a leaf.
        try graph.addDependency(nil, key("b", "1"), key("a", "2"))
        XCTAssertEqual([key("a", "1")], graph.rootNodes("a"))
        XCTAssertEqual([key("b", "1")], graph.rootNodes("b"))
        XCTAssertEqual([key("a", "2")], graph.leafNodes("a"))
        XCTAssertEqual([key("b", "2")], graph.leafNodes("b"))
        XCTAssertEqual([], graph.rootNodes("missing"))
        // Django tests `not app`, so an empty label means every app.
        XCTAssertEqual([key("a", "1"), key("b", "1")], graph.rootNodes(""))
        XCTAssertEqual([key("a", "2"), key("b", "2")], graph.leafNodes(nil))
    }

    func test_removeReplacedNodes_createsNoEdgeBetweenReplacedNodes() throws {
        // 1 <- 2 <- 3 <- 4, and a squash of 2 and 3 that depends on 1.
        let graph = MigrationGraph<Void>()
        for name in ["1", "2", "3", "4", "2_squashed_3"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("a", "3"), key("a", "2"))
        try graph.addDependency(nil, key("a", "4"), key("a", "3"))
        try graph.addDependency(nil, key("a", "2_squashed_3"), key("a", "1"))
        try graph.removeReplacedNodes(key("a", "2_squashed_3"), [key("a", "2"), key("a", "3"), key("a", "2")])
        XCTAssertEqual("Graph: 3 nodes, 2 edges", graph.description)
        XCTAssertEqual([key("a", "1"), key("a", "2_squashed_3"), key("a", "4")], try graph.forwardsPlan(key("a", "4")))
        XCTAssertNoThrow(try graph.ensureNotCyclic())
    }

    func test_removeReplacedNodes_makesAReplacementThatDependsOnAReplacedNodeCyclic() throws {
        // As in Django: the squash inherits the dependency on itself, and the cycle check reports it.
        let graph = MigrationGraph<Void>()
        try graph.addNode(key("a", "1"), ())
        try graph.addNode(key("a", "squash"), ())
        try graph.addDependency(nil, key("a", "squash"), key("a", "1"))
        try graph.removeReplacedNodes(key("a", "squash"), [key("a", "1")])
        assertThrows("a.squash", try graph.ensureNotCyclic())
    }

    func test_removeReplacedNodes_leavesAReplacementThatReplacesItselfInPlace() throws {
        let graph = MigrationGraph<Void>()
        for name in ["1", "2", "squash"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("a", "squash"), key("a", "1"))
        try graph.removeReplacedNodes(key("a", "squash"), [key("a", "squash"), key("a", "1")])
        XCTAssertEqual([key("a", "2"), key("a", "squash")], graph.nodeKeys)
        XCTAssertEqual([key("a", "squash")], graph.parents(of: key("a", "2")))
        XCTAssertEqual([], graph.parents(of: key("a", "squash")))
        XCTAssertNoThrow(try graph.ensureNotCyclic())
    }

    func test_removeReplacementNode_ignoresReplacedNodesThatAreMissing() throws {
        let graph = MigrationGraph<Void>()
        for name in ["2", "squash", "3"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.addDependency(nil, key("a", "3"), key("a", "squash"))
        try graph.addDependency(nil, key("a", "squash"), key("a", "2"))
        try graph.removeReplacementNode(key("a", "squash"), [key("a", "1"), key("a", "2"), key("a", "squash")])
        XCTAssertEqual([key("a", "2")], graph.parents(of: key("a", "3")))
        XCTAssertEqual([key("a", "3")], graph.children(of: key("a", "2")))
        XCTAssertEqual("Graph: 2 nodes, 1 edges", graph.description)
    }

    func test_iterativeDFS_endsOnACyclicGraph() throws {
        let graph = MigrationGraph<Void>()
        for name in ["1", "2", "3"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("a", "3"), key("a", "2"))
        try graph.addDependency(nil, key("a", "1"), key("a", "3"))
        try graph.addDependency(nil, key("a", "1"), key("a", "1"))
        XCTAssertEqual(Set([key("a", "1"), key("a", "2"), key("a", "3")]), Set(try graph.forwardsPlan(key("a", "3"))))
        XCTAssertEqual(3, try graph.backwardsPlan(key("a", "3")).count)
        assertThrows("a.1", try graph.ensureNotCyclic())
    }

    func test_ensureNotCyclic_acceptsAGraphWithSharedAncestors() throws {
        let graph = MigrationGraph<Void>()
        for name in ["1", "2", "3", "4"] {
            try graph.addNode(key("a", name), ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("a", "3"), key("a", "1"))
        try graph.addDependency(nil, key("a", "4"), key("a", "2"))
        try graph.addDependency(nil, key("a", "4"), key("a", "3"))
        XCTAssertNoThrow(try graph.ensureNotCyclic())
        XCTAssertNoThrow(try MigrationGraph<Void>().ensureNotCyclic())
    }

    func test_generatePlan_doesNotRepeatMigrations() throws {
        let graph = MigrationGraph<Void>()
        for node in [key("a", "1"), key("a", "2"), key("b", "1")] {
            try graph.addNode(node, ())
        }
        try graph.addDependency(nil, key("a", "2"), key("a", "1"))
        try graph.addDependency(nil, key("b", "1"), key("a", "2"))
        let nodes = [key("a", "2"), key("b", "1")]
        XCTAssertEqual([key("a", "1"), key("a", "2"), key("b", "1")], try graph.generatePlan(nodes, atEnd: true))
        XCTAssertEqual([key("a", "1")], try graph.generatePlan(nodes, atEnd: false))
        XCTAssertEqual([], try graph.generatePlan([], atEnd: true))
        assertThrows("Node ('c', '1') not a valid node", try graph.generatePlan([key("c", "1")], atEnd: true))
    }

    func test_missingMigrationError_namesTheNode() {
        let graph = MigrationGraph<Void>()
        graph.addDummyNode(key("a", "1"), origin: key("b", "1"), errorMessage: "needed by b.1")
        XCTAssertEqual(.nodeNotFound("needed by b.1", node: key("a", "1"), origin: key("b", "1")),
                       graph.missingMigrationError(key("a", "1")))
        XCTAssertEqual(.nodeNotFound("Node ('a', '2') not a valid node", node: key("a", "2")),
                       graph.missingMigrationError(key("a", "2")))
    }
}

class MigrationGraphStateTests: XCTestCase {
    private func graph() throws -> MigrationGraph<Migration> {
        let first = Migration("0001_initial").bound(to: "books").creating("Author", "id", "name")
        let second = Migration("0002_book").bound(to: "books").creating("Book", "id", "title")
        let other = Migration("0001_initial").bound(to: "shop").creating("Order", "id")
        let graph = MigrationGraph<Migration>()
        for migration in [first, second, other] {
            try graph.addNode(migration.key, migration)
        }
        try graph.addDependency(second.key, second.key, first.key)
        return graph
    }

    func test_makeState_runsEveryLeafByDefault() throws {
        let state = try graph().makeState(realApps: ["legacy"])
        XCTAssertEqual(["Author", "Book", "Order"], state.orderedModels.map(\.name))
        XCTAssertEqual(["books", "books", "shop"], state.orderedModels.map(\.appLabel))
        XCTAssertEqual(["legacy"], state.realApps)
    }

    func test_makeState_stopsAtTheGivenNodes() throws {
        let graph = try graph()
        XCTAssertEqual(["Author"], try graph.makeState(nodes: [key("books", "0001_initial")]).orderedModels.map(\.name))
        XCTAssertEqual(["Author"],
                       try graph.makeState(nodes: [key("books", "0002_book")], atEnd: false).orderedModels.map(\.name))
        XCTAssertTrue(try graph.makeState(nodes: [key("books", "0001_initial")], atEnd: false).orderedModels.isEmpty)
    }

    func test_makeState_ofNothingIsEmpty() throws {
        XCTAssertEqual(ProjectState(), try MigrationGraph<Migration>().makeState(realApps: ["legacy"]))
        XCTAssertEqual(ProjectState(), try graph().makeState(nodes: [], realApps: ["legacy"]))
    }

    func test_makeState_reportsADummyNodeInThePlan() throws {
        let graph = try graph()
        try graph.addDependency(key("shop", "0001_initial"), key("shop", "0001_initial"), key("shop", "0000_gone"),
                                skipValidation: true)
        assertThrows("Migration shop.0001_initial dependencies reference nonexistent parent node ('shop', '0000_gone')",
                     try graph.makeState())
    }

    func test_makeState_passesOnTheErrorsOfOperations() throws {
        let graph = MigrationGraph<Migration>()
        let broken = Migration("0001_initial").bound(to: "books").appending(StubDeleteModel(name: "Missing"))
        try graph.addNode(broken.key, broken)
        assertThrows("No installed app with label 'books' has a model named 'Missing'.", try graph.makeState())
    }
}
