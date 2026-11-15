import XCTest
@testable import ZTronMigrations

class OrderedDictionaryTests: XCTestCase {
    private func make(_ pairs: KeyValuePairs<String, Int>) -> OrderedDictionary<String, Int> {
        var dictionary = OrderedDictionary<String, Int>()
        for (key, value) in pairs {
            dictionary[key] = value
        }
        return dictionary
    }

    func test_dictionary_keepsInsertionOrder() {
        var dictionary = make(["b": 2, "a": 1])
        dictionary["c"] = 3
        dictionary["b"] = 20
        XCTAssertEqual(["b", "a", "c"], dictionary.keys)
        XCTAssertEqual([20, 1, 3], dictionary.values)
        XCTAssertEqual(["b", "a", "c"], dictionary.pairs.map(\.key))
        XCTAssertEqual(["b20", "a1", "c3"], dictionary.map { "\($0.key)\($0.value)" })
        XCTAssertEqual(3, dictionary.count)
        XCTAssertFalse(dictionary.isEmpty)
        XCTAssertTrue(OrderedDictionary<String, Int>().isEmpty)
        XCTAssertTrue(dictionary.contains("a"))
        XCTAssertFalse(dictionary.contains("z"))
        XCTAssertEqual(1, dictionary["a"])
        XCTAssertNil(dictionary["z"])
    }

    func test_dictionary_removesByAssignmentOrByKey() {
        var dictionary = make(["a": 1, "b": 2, "c": 3])
        dictionary["b"] = nil
        dictionary["missing"] = nil
        XCTAssertEqual(["a", "c"], dictionary.keys)
        XCTAssertEqual(1, dictionary.removeValue(forKey: "a"))
        XCTAssertNil(dictionary.removeValue(forKey: "a"))
        XCTAssertEqual(["c"], dictionary.keys)
    }

    func test_rename_movesTheValueToTheEnd() {
        var dictionary = make(["a": 1, "b": 2, "c": 3])
        dictionary.rename("a", to: "z")
        XCTAssertEqual(["b", "c", "z"], dictionary.keys)
        XCTAssertEqual(1, dictionary["z"])
        dictionary.rename("missing", to: "y")
        XCTAssertEqual(["b", "c", "z"], dictionary.keys)
        // Python: d[new] = d.pop(old) keeps the position of an existing key and replaces its value.
        dictionary.rename("z", to: "b")
        XCTAssertEqual(["b", "c"], dictionary.keys)
        XCTAssertEqual(1, dictionary["b"])
        dictionary.rename("b", to: "b")
        XCTAssertEqual(["c", "b"], dictionary.keys)
    }

    func test_update_changesInPlaceStartingFromTheDefault() {
        var dictionary = OrderedDictionary<String, [Int]>()
        dictionary.update("a", default: []) { $0.append(1) }
        let count = dictionary.update("a", default: [9]) { values -> Int in
            values.append(2)
            return values.count
        }
        XCTAssertEqual(2, count)
        XCTAssertEqual([1, 2], dictionary["a"])
        dictionary.update("b", default: [9]) { $0.append(3) }
        XCTAssertEqual(["a", "b"], dictionary.keys)
        XCTAssertEqual([9, 3], dictionary["b"])
    }

    func test_equality_ignoresOrderLikeAPythonDict() {
        XCTAssertEqual(make(["a": 1, "b": 2]), make(["b": 2, "a": 1]))
        XCTAssertNotEqual(make(["a": 1, "b": 2]), make(["a": 1, "b": 3]))
        XCTAssertNotEqual(make(["a": 1]), make(["a": 1, "b": 2]))
    }
}

class RelationsCacheTests: XCTestCase {
    private func relations(_ name: String) -> Relations {
        var relations = Relations()
        relations.add(.foreignKey("Tool"), named: name, of: ModelKey("ztron", "gallery"))
        return relations
    }

    func test_cache_computesOnce() {
        let cache = RelationsCache()
        XCTAssertNil(cache.current)
        var computations = 0
        for _ in 0..<3 {
            let resolved = cache.resolved {
                computations += 1
                return relations("tool")
            }
            XCTAssertEqual(relations("tool"), resolved)
        }
        XCTAssertEqual(1, computations)
        XCTAssertEqual(relations("tool"), cache.current)
    }

    func test_cache_updatesOnlyWhatHasBeenComputed() {
        let cache = RelationsCache()
        cache.update { _ in XCTFail("nothing to update") }
        XCTAssertNil(cache.current)
        let computed = RelationsCache(relations("tool"))
        computed.update { $0.add(.foreignKey("Tool"), named: "other", of: ModelKey("ztron", "label")) }
        XCTAssertEqual([ModelKey("ztron", "gallery"), ModelKey("ztron", "label")],
                       computed.current?[ModelKey("ztron", "tool")].keys)
    }

    func test_copy_isIndependent() {
        let cache = RelationsCache(relations("tool"))
        let copy = cache.copy()
        copy.update { $0.removeModel(ModelKey("ztron", "gallery")) }
        XCTAssertEqual(true, copy.current?.isEmpty)
        XCTAssertEqual(relations("tool"), cache.current)
        XCTAssertNil(RelationsCache().copy().current)
    }

    func test_cache_isSafeToReadFromManyThreads() {
        let cache = RelationsCache()
        let expected = relations("tool")
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            XCTAssertEqual(expected, cache.resolved { expected })
        }
        XCTAssertEqual(expected, cache.current)
    }
}
