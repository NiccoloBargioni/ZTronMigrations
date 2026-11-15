/// A dictionary that iterates in insertion order, like a Python dict.
///
/// Django's relations map is a dict of dicts of dicts whose order reaches generated migrations, so the
/// port needs the same order. Two dictionaries are equal when they hold the same keys and values,
/// whatever their order, which is how Python compares dicts.
package struct OrderedDictionary<Key: Hashable, Value> {
    /// The keys in insertion order.
    package private(set) var keys: [Key] = []

    private var storage: [Key: Value] = [:]

    package init() {}

    package var count: Int {
        keys.count
    }

    package var isEmpty: Bool {
        keys.isEmpty
    }

    /// Reads a value, replaces one in place, appends a new one, or removes one by assigning `nil`.
    package subscript(key: Key) -> Value? {
        get {
            storage[key]
        }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: key) == nil {
                    keys.append(key)
                }
            } else {
                removeValue(forKey: key)
            }
        }
    }

    package func contains(_ key: Key) -> Bool {
        storage[key] != nil
    }

    /// Removes and returns a value. Python: `d.pop(key, None)`.
    @discardableResult
    package mutating func removeValue(forKey key: Key) -> Value? {
        guard let value = storage.removeValue(forKey: key) else {
            return nil
        }
        keys.removeAll { $0 == key }
        return value
    }

    /// Moves a value to a new key, at the end. Python: `d[new] = d.pop(old)`. Does nothing when `old` is missing.
    package mutating func rename(_ old: Key, to new: Key) {
        if let value = removeValue(forKey: old) {
            self[new] = value
        }
    }

    /// Changes the value of a key in place, starting from `defaultValue` when the key is new.
    /// Python: `d.setdefault(key, default)` followed by a mutation.
    package mutating func update<Output>(_ key: Key, default defaultValue: @autoclosure () -> Value,
                                         _ body: (inout Value) throws -> Output) rethrows -> Output {
        if storage[key] == nil {
            keys.append(key)
        }
        return try body(&storage[key, default: defaultValue()])
    }

    /// The values in insertion order.
    package var values: [Value] {
        keys.compactMap { storage[$0] }
    }

    /// The entries in insertion order.
    package var pairs: [(key: Key, value: Value)] {
        keys.compactMap { key in
            storage[key].map { (key, $0) }
        }
    }
}

extension OrderedDictionary: Sequence {
    package func makeIterator() -> IndexingIterator<[(key: Key, value: Value)]> {
        pairs.makeIterator()
    }
}

extension OrderedDictionary: Equatable where Value: Equatable {
    package static func == (lhs: OrderedDictionary, rhs: OrderedDictionary) -> Bool {
        lhs.storage == rhs.storage
    }
}

extension OrderedDictionary: Sendable where Key: Sendable, Value: Sendable {}
