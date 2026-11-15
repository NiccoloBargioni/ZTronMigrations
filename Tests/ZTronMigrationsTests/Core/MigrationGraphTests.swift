import XCTest
@testable import ZTronMigrations

// Ports django/tests/migrations/test_graph.py (GraphTests and NodeTests), test for test, under the
// names in the comments. Django's graph tests use `None` as payload; these use `Void`.

private func key(_ app: String, _ name: String) -> MigrationKey {
    MigrationKey(app, name)
}

class MigrationGraphTests: XCTestCase {
    private func graph(nodes: [MigrationKey]) throws -> MigrationGraph<Void> {
        let graph = MigrationGraph<Void>()
        for node in nodes {
            try graph.addNode(node, ())
        }
        return graph
    }

    // test_simple_graph
    //
    // app_a:  0001 <-- 0002 <--- 0003 <-- 0004
    //                          /
    // app_b:  0001 <-- 0002 <-/
    func test_plans_followASimpleGraph() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_a", "0002"), key("app_a", "0003"),
                                      key("app_a", "0004"), key("app_b", "0001"), key("app_b", "0002")])
        try graph.addDependency(key("app_a", "0004"), key("app_a", "0004"), key("app_a", "0003"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_a", "0002"))
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_b", "0002"))
        try graph.addDependency(key("app_b", "0002"), key("app_b", "0002"), key("app_b", "0001"))
        // Root migration case.
        XCTAssertEqual([key("app_a", "0001")], try graph.forwardsPlan(key("app_a", "0001")))
        // Branch B only.
        XCTAssertEqual([key("app_b", "0001"), key("app_b", "0002")], try graph.forwardsPlan(key("app_b", "0002")))
        // Whole graph.
        XCTAssertEqual([key("app_b", "0001"), key("app_b", "0002"), key("app_a", "0001"), key("app_a", "0002"),
                        key("app_a", "0003"), key("app_a", "0004")], try graph.forwardsPlan(key("app_a", "0004")))
        // Reverse to b:0002.
        XCTAssertEqual([key("app_a", "0004"), key("app_a", "0003"), key("app_b", "0002")],
                       try graph.backwardsPlan(key("app_b", "0002")))
        // Roots and leaves.
        XCTAssertEqual([key("app_a", "0001"), key("app_b", "0001")], graph.rootNodes())
        XCTAssertEqual([key("app_a", "0004"), key("app_b", "0002")], graph.leafNodes())
    }

    // test_complex_graph
    //
    // app_a:  0001 <-- 0002 <--- 0003 <-- 0004
    //               \        \ /         /
    // app_b:  0001 <-\ 0002 <-X         /
    //               \          \       /
    // app_c:         \ 0001 <-- 0002 <-
    func test_plans_followAComplexGraph() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_a", "0002"), key("app_a", "0003"),
                                      key("app_a", "0004"), key("app_b", "0001"), key("app_b", "0002"),
                                      key("app_c", "0001"), key("app_c", "0002")])
        try graph.addDependency(key("app_a", "0004"), key("app_a", "0004"), key("app_a", "0003"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_a", "0002"))
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_b", "0002"))
        try graph.addDependency(key("app_b", "0002"), key("app_b", "0002"), key("app_b", "0001"))
        try graph.addDependency(key("app_a", "0004"), key("app_a", "0004"), key("app_c", "0002"))
        try graph.addDependency(key("app_c", "0002"), key("app_c", "0002"), key("app_c", "0001"))
        try graph.addDependency(key("app_c", "0001"), key("app_c", "0001"), key("app_b", "0001"))
        try graph.addDependency(key("app_c", "0002"), key("app_c", "0002"), key("app_a", "0002"))
        // Branch C only.
        XCTAssertEqual([key("app_b", "0001"), key("app_c", "0001"), key("app_a", "0001"), key("app_a", "0002"),
                        key("app_c", "0002")], try graph.forwardsPlan(key("app_c", "0002")))
        // Whole graph.
        XCTAssertEqual([key("app_b", "0001"), key("app_c", "0001"), key("app_a", "0001"), key("app_a", "0002"),
                        key("app_c", "0002"), key("app_b", "0002"), key("app_a", "0003"), key("app_a", "0004")],
                       try graph.forwardsPlan(key("app_a", "0004")))
        // Reverse to b:0001.
        XCTAssertEqual([key("app_a", "0004"), key("app_c", "0002"), key("app_c", "0001"), key("app_a", "0003"),
                        key("app_b", "0002"), key("app_b", "0001")], try graph.backwardsPlan(key("app_b", "0001")))
        // Roots and leaves.
        XCTAssertEqual([key("app_a", "0001"), key("app_b", "0001"), key("app_c", "0001")], graph.rootNodes())
        XCTAssertEqual([key("app_a", "0004"), key("app_b", "0002"), key("app_c", "0002")], graph.leafNodes())
    }

    // test_circular_graph
    func test_ensureNotCyclic_reportsACircularGraph() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_a", "0002"), key("app_a", "0003"),
                                      key("app_b", "0001"), key("app_b", "0002")])
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_a", "0002"))
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        try graph.addDependency(key("app_a", "0001"), key("app_a", "0001"), key("app_b", "0002"))
        try graph.addDependency(key("app_b", "0002"), key("app_b", "0002"), key("app_b", "0001"))
        try graph.addDependency(key("app_b", "0001"), key("app_b", "0001"), key("app_a", "0003"))
        // V12: the search starts from the smallest key, so the cycle is always reported from there.
        XCTAssertThrowsError(try graph.ensureNotCyclic()) { error in
            XCTAssertEqual(.circularDependency("app_a.0001, app_a.0002, app_a.0003, app_b.0001, app_b.0002"),
                           error as? MigrationError)
        }
    }

    // test_circular_graph_2
    func test_ensureNotCyclic_reportsACycleBesideOtherNodes() throws {
        let graph = try graph(nodes: [key("A", "0001"), key("C", "0001"), key("B", "0001")])
        try graph.addDependency(key("A", "0001"), key("A", "0001"), key("B", "0001"))
        try graph.addDependency(key("B", "0001"), key("B", "0001"), key("A", "0001"))
        try graph.addDependency(key("C", "0001"), key("C", "0001"), key("B", "0001"))
        assertThrows("A.0001, B.0001", try graph.ensureNotCyclic())
    }

    // test_iterative_dfs
    func test_iterativeDFS_followsALongChain() throws {
        let graph = MigrationGraph<Void>()
        let root = key("app_a", "1")
        try graph.addNode(root, ())
        var expected = [root]
        for index in 2..<750 {
            let child = key("app_a", String(index))
            try graph.addNode(child, ())
            try graph.addDependency(child, child, key("app_a", String(index - 1)))
            expected.append(child)
        }
        XCTAssertEqual(expected, try graph.forwardsPlan(expected[expected.count - 1]))
        XCTAssertEqual(Array(expected.reversed()), try graph.backwardsPlan(root))
    }

    // test_iterative_dfs_complexity
    func test_iterativeDFS_visitsEachNodeOnceAcrossMerges() throws {
        let count = 50
        let graph = MigrationGraph<Void>()
        for index in 1...count {
            for app in ["app_a", "app_b", "app_c"] {
                try graph.addNode(key(app, String(index)), ())
            }
        }
        for index in 1..<count {
            try graph.addDependency(nil, key("app_b", String(index)), key("app_a", String(index)))
            try graph.addDependency(nil, key("app_c", String(index)), key("app_a", String(index)))
            try graph.addDependency(nil, key("app_a", String(index + 1)), key("app_b", String(index)))
            try graph.addDependency(nil, key("app_a", String(index + 1)), key("app_c", String(index)))
        }
        let before = graph.traversalSteps
        let plan = try graph.forwardsPlan(key("app_a", String(count)))
        let expected = (1..<count).flatMap { index in
            ["app_a", "app_c", "app_b"].map { key($0, String(index)) }
        } + [key("app_a", String(count))]
        XCTAssertEqual(expected, plan)
        // 148 nodes and 196 edges are reached. The stack is popped once for the start, once for
        // every edge and once more for every node, however many paths lead to it.
        XCTAssertEqual(1 + 196 + 148, graph.traversalSteps - before)
    }

    // test_plan_invalid_node
    func test_plans_refuseAnUnknownNode() {
        let graph = MigrationGraph<Void>()
        let message = "Node ('app_b', '0001') not a valid node"
        assertThrows(message, try graph.forwardsPlan(key("app_b", "0001")))
        assertThrows(message, try graph.backwardsPlan(key("app_b", "0001")))
    }

    // test_missing_parent_nodes
    func test_addDependency_reportsAMissingParent() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_a", "0002"), key("app_a", "0003"),
                                      key("app_b", "0001")])
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_a", "0002"))
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        assertThrows("Migration app_a.0001 dependencies reference nonexistent parent node ('app_b', '0002')",
                     try graph.addDependency(key("app_a", "0001"), key("app_a", "0001"), key("app_b", "0002")))
    }

    // test_missing_child_nodes
    func test_addDependency_reportsAMissingChild() throws {
        let graph = try graph(nodes: [key("app_a", "0001")])
        assertThrows("Migration app_a.0002 dependencies reference nonexistent child node ('app_a', '0002')",
                     try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001")))
    }

    // test_validate_consistency_missing_parent
    func test_validateConsistency_reportsAMissingParent() throws {
        let graph = try graph(nodes: [key("app_a", "0001")])
        try graph.addDependency(key("app_a", "0001"), key("app_a", "0001"), key("app_b", "0002"), skipValidation: true)
        XCTAssertThrowsError(try graph.validateConsistency()) { error in
            XCTAssertEqual(
                .nodeNotFound("Migration app_a.0001 dependencies reference nonexistent parent node ('app_b', '0002')",
                              node: key("app_b", "0002"), origin: key("app_a", "0001")),
                error as? MigrationError
            )
        }
    }

    // test_validate_consistency_missing_child
    func test_validateConsistency_reportsAMissingChild() throws {
        let graph = try graph(nodes: [key("app_b", "0002")])
        try graph.addDependency(key("app_b", "0002"), key("app_a", "0001"), key("app_b", "0002"), skipValidation: true)
        assertThrows("Migration app_b.0002 dependencies reference nonexistent child node ('app_a', '0001')",
                     try graph.validateConsistency())
    }

    // test_validate_consistency_no_error
    func test_validateConsistency_acceptsACompleteGraph() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_b", "0002")])
        try graph.addDependency(key("app_a", "0001"), key("app_a", "0001"), key("app_b", "0002"), skipValidation: true)
        XCTAssertNoThrow(try graph.validateConsistency())
    }

    // test_validate_consistency_dummy
    func test_validateConsistency_reportsAnIsolatedDummyNode() {
        let message = "app_a.0001 (req'd by app_b.0002) is missing!"
        let graph = MigrationGraph<Void>()
        graph.addDummyNode(key("app_a", "0001"), origin: key("app_b", "0002"), errorMessage: message)
        assertThrows(message, try graph.validateConsistency())
    }

    // test_remove_replaced_nodes
    func test_removeReplacedNodes_remapsDependencies() throws {
        // Some dummy nodes to be replaced.
        let graph = MigrationGraph<Void>()
        graph.addDummyNode(key("app_a", "0001"), origin: key("app_a", "0002"), errorMessage: "BAD!")
        graph.addDummyNode(key("app_a", "0002"), origin: key("app_b", "0001"), errorMessage: "BAD!")
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"), skipValidation: true)
        // Some normal parent and child nodes to test dependency remapping.
        try graph.addNode(key("app_c", "0001"), ())
        try graph.addNode(key("app_b", "0001"), ())
        try graph.addDependency(key("app_a", "0001"), key("app_a", "0001"), key("app_c", "0001"), skipValidation: true)
        try graph.addDependency(key("app_b", "0001"), key("app_b", "0001"), key("app_a", "0002"), skipValidation: true)
        // Replacing before the replacement node exists.
        let replacement = key("app_a", "0001_squashed_0002")
        let replaced = [key("app_a", "0001"), key("app_a", "0002")]
        assertThrows(
            "Unable to find replacement node ('app_a', '0001_squashed_0002'). It was either never added to the " +
                "migration graph, or has been removed.",
            try graph.removeReplacedNodes(replacement, replaced)
        )
        try graph.addNode(replacement, ())
        // validateConsistency() still throws at this stage.
        assertThrows("BAD!", try graph.validateConsistency())
        // Remove the dummy nodes.
        try graph.removeReplacedNodes(replacement, replaced)
        // The graph is now consistent and the dependencies have been remapped.
        XCTAssertNoThrow(try graph.validateConsistency())
        XCTAssertEqual([key("app_c", "0001")], graph.parents(of: replacement))
        XCTAssertEqual([replacement], graph.children(of: key("app_c", "0001")))
        XCTAssertEqual([key("app_b", "0001")], graph.children(of: replacement))
        XCTAssertEqual([replacement], graph.parents(of: key("app_b", "0001")))
    }

    // test_remove_replacement_node
    func test_removeReplacementNode_remapsChildren() throws {
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_a", "0002")])
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        // Removing the replacement node before it exists.
        let replacement = key("app_a", "0001_squashed_0002")
        let replaced = [key("app_a", "0001"), key("app_a", "0002")]
        assertThrows(
            "Unable to remove replacement node ('app_a', '0001_squashed_0002'). It was either never added to the " +
                "migration graph, or has been removed already.",
            try graph.removeReplacementNode(replacement, replaced)
        )
        try graph.addNode(replacement, ())
        // A child node to test dependency remapping.
        try graph.addNode(key("app_b", "0001"), ())
        try graph.addDependency(key("app_b", "0001"), key("app_b", "0001"), replacement)
        // Remove the replacement node.
        try graph.removeReplacementNode(replacement, replaced)
        // The graph is consistent and the child dependency has been remapped.
        XCTAssertNoThrow(try graph.validateConsistency())
        XCTAssertEqual([key("app_b", "0001")], graph.children(of: key("app_a", "0002")))
        XCTAssertEqual([key("app_a", "0002")], graph.parents(of: key("app_b", "0001")))
        // The child dependency has not also been remapped to the other replaced node.
        XCTAssertEqual([key("app_a", "0002")], graph.children(of: key("app_a", "0001")))
        XCTAssertFalse(graph.contains(replacement))
    }

    // test_infinite_loop
    //
    // app_a:        0001 <-
    //                      \
    // app_b:        0001 <- x 0002 <-
    //                /               \
    // app_c:   0001<-  <------------- x 0002
    //
    // with squashing applied on app_c.
    func test_ensureNotCyclic_reportsACycleThroughASquash() throws {
        let squashed = key("app_c", "0001_squashed_0002")
        let graph = try graph(nodes: [key("app_a", "0001"), key("app_b", "0001"), key("app_b", "0002"), squashed])
        try graph.addDependency(key("app_b", "0001"), key("app_b", "0001"), squashed)
        try graph.addDependency(key("app_b", "0002"), key("app_b", "0002"), key("app_a", "0001"))
        try graph.addDependency(key("app_b", "0002"), key("app_b", "0002"), key("app_b", "0001"))
        try graph.addDependency(squashed, squashed, key("app_b", "0002"))
        assertThrows("app_b.0002, app_c.0001_squashed_0002, app_b.0001", try graph.ensureNotCyclic())
    }

    // test_stringify
    func test_description_countsNodesAndEdges() throws {
        let graph = MigrationGraph<Void>()
        XCTAssertEqual("Graph: 0 nodes, 0 edges", graph.description)
        for node in [key("app_a", "0001"), key("app_a", "0002"), key("app_a", "0003"), key("app_b", "0001"),
                     key("app_b", "0002")] {
            try graph.addNode(node, ())
        }
        try graph.addDependency(key("app_a", "0002"), key("app_a", "0002"), key("app_a", "0001"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_a", "0002"))
        try graph.addDependency(key("app_a", "0003"), key("app_a", "0003"), key("app_b", "0002"))
        XCTAssertEqual("Graph: 5 nodes, 3 edges", graph.description)
        XCTAssertEqual("<MigrationGraph: nodes=5, edges=3>", graph.debugDescription)
    }

    // NodeTests.test_node_repr, test_node_str, test_dummynode_repr
    func test_nodeDescription_followsDjangosRepr() throws {
        let graph = try graph(nodes: [key("app_a", "0001")])
        graph.addDummyNode(key("app_a", "0002"), origin: key("app_a", "0001"), errorMessage: "x is missing")
        XCTAssertEqual("<Node: ('app_a', '0001')>", graph.nodeDescription(key("app_a", "0001")))
        XCTAssertEqual("('app_a', '0001')", key("app_a", "0001").tupleDescription)
        XCTAssertEqual("<DummyNode: ('app_a', '0002')>", graph.nodeDescription(key("app_a", "0002")))
        XCTAssertNil(graph.nodeDescription(key("app_a", "0003")))
    }
}
