/// A dictionary keyed by migration that iterates in insertion order, like the Python dicts Django
/// keys by `(app_label, migration_name)`.
///
/// Lookup, insertion and removal take constant time. Assigning to an existing key keeps its
/// position; a key that was removed and is set again goes to the end.
package struct MigrationMap<Value>: Sequence {
    /// The keys in insertion order. A removed key leaves `nil` behind until the next compaction.
    private var order: [MigrationKey?] = []

    private var storage: [MigrationKey: (index: Int, value: Value)] = [:]

    package init() {}

    package var count: Int {
        storage.count
    }

    package var isEmpty: Bool {
        storage.isEmpty
    }

    /// The keys in insertion order.
    package var keys: [MigrationKey] {
        order.compactMap { $0 }
    }

    package func contains(_ key: MigrationKey) -> Bool {
        storage[key] != nil
    }

    /// The value stored for `key`, or `nil` when the key is absent.
    package subscript(key: MigrationKey) -> Value? {
        storage[key]?.value
    }

    /// Stores a value. Django: `mapping[key] = value`.
    package mutating func set(_ value: Value, for key: MigrationKey) {
        if let index = storage[key]?.index {
            storage[key] = (index, value)
        } else {
            storage[key] = (order.count, value)
            order.append(key)
        }
    }

    /// Removes a key and returns its value. Django: `mapping.pop(key, None)`.
    @discardableResult
    package mutating func remove(_ key: MigrationKey) -> Value? {
        guard let entry = storage.removeValue(forKey: key) else {
            return nil
        }
        order[entry.index] = nil
        if order.count > 32, order.count > 2 * storage.count {
            compact()
        }
        return entry.value
    }

    private mutating func compact() {
        order = order.filter { $0 != nil }
        for (index, key) in order.enumerated() {
            if let key, let value = storage[key]?.value {
                storage[key] = (index, value)
            }
        }
    }

    /// The entries in insertion order.
    package var entries: [(key: MigrationKey, value: Value)] {
        order.compactMap { key in
            guard let key, let value = storage[key]?.value else {
                return nil
            }
            return (key, value)
        }
    }

    package func makeIterator() -> IndexingIterator<[(key: MigrationKey, value: Value)]> {
        entries.makeIterator()
    }
}

extension MigrationMap: Sendable where Value: Sendable {}
