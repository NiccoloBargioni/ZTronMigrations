extension Model {
    // Django: django.db.migrations.state.ModelState.__eq__
    /// Whether two models describe the same state.
    ///
    /// Django compares the fields of two model states sorted by name, so the order they were declared
    /// in does not count, and keeps `unique_together` and `index_together` as sets. `==` on `Model` is
    /// stricter: it is the equality of two declarations, which an operation such as `createModel`
    /// needs, and there the order of the fields is part of the value.
    package func hasSameState(as other: Model) -> Bool {
        normalizedForComparison == other.normalizedForComparison
    }

    private var normalizedForComparison: Model {
        func precedes(_ lhs: [String], _ rhs: [String]) -> Bool {
            lhs.lexicographicallyPrecedes(rhs, by: pythonLess)
        }
        return with { model in
            model.fields = FieldList(fields.pairs.sorted { pythonLess($0.name, $1.name) }.map { ($0.name, $0.field) })
            model.uniqueTogether = uniqueTogether.sorted(by: precedes)
            model.indexTogether = indexTogether.sorted(by: precedes)
        }
    }
}
