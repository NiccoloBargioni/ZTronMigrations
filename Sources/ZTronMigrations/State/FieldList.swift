/// The fields of a model: ordered like a Python dict, with constant-time lookup by name.
package struct FieldList: Equatable, Sendable, Sequence {
    package private(set) var names: [String] = []
    private var storage: [String: Field] = [:]

    package init() {}

    package init(_ pairs: [(String, Field)]) {
        for (name, field) in pairs {
            self[name] = field
        }
    }

    package var count: Int {
        names.count
    }

    package var isEmpty: Bool {
        names.isEmpty
    }

    /// Reads a field, replaces one in place, appends a new one, or removes one by assigning `nil`.
    package subscript(name: String) -> Field? {
        get {
            storage[name]
        }
        set {
            if let newValue {
                if storage.updateValue(newValue, forKey: name) == nil {
                    names.append(name)
                }
            } else if storage.removeValue(forKey: name) != nil {
                names.removeAll { $0 == name }
            }
        }
    }

    package func contains(_ name: String) -> Bool {
        storage[name] != nil
    }

    /// Removes and returns a field. Django: `fields.pop(name)`.
    @discardableResult
    package mutating func remove(_ name: String) -> Field? {
        let field = storage[name]
        self[name] = nil
        return field
    }

    /// The fields in declaration order.
    package var pairs: [(name: String, field: Field)] {
        names.compactMap { name in
            storage[name].map { (name, $0) }
        }
    }

    package func makeIterator() -> IndexingIterator<[(name: String, field: Field)]> {
        pairs.makeIterator()
    }

    package static func == (lhs: FieldList, rhs: FieldList) -> Bool {
        lhs.names == rhs.names && lhs.storage == rhs.storage
    }
}
