import SQLite

// MARK: - Triggers and views that depend on a table

// Django remakes a table without looking at the objects that depend on it: the table's own triggers
// are lost with it, and with `legacy_alter_table` off the rename of the new table fails with
// "error in view v: no such table" as soon as a view, or a trigger on another table, refers to the
// dropped one. The editor therefore takes those objects down before the swap and puts them back
// after it.
extension SchemaEditor {
    /// The triggers and views that would not survive a remake of `table`, in the order they were
    /// created: every trigger on the table, every trigger and view whose statement mentions the
    /// table, and whatever depends on a view found that way.
    ///
    /// A mention is an identifier token of the statement. The scan is conservative on purpose: a
    /// false match costs one unnecessary drop and create, and a correctly written reference cannot
    /// be missed.
    func dependents(of table: String) throws -> [Introspection.SchemaObject] {
        let objects = try introspection.triggersAndViews()
        let identifiers = objects.map { sqlIdentifiers(in: $0.sql) }
        var names: Set<String> = [existingTableName(table).lowercased()]
        var captured = Set<Int>()
        var grew = true
        while grew {
            grew = false
            for (index, object) in objects.enumerated() where !captured.contains(index) {
                let isOnCaptured = object.type == "trigger" && names.contains(object.table.lowercased())
                guard isOnCaptured || !identifiers[index].isDisjoint(with: names) else {
                    continue
                }
                captured.insert(index)
                grew = true
                // What depends on a view that goes down has to go down with it.
                if object.type == "view" {
                    names.insert(object.name.lowercased())
                }
            }
        }
        return objects.indices.filter(captured.contains).map { objects[$0] }
    }

    /// Refuses a remake that renames or removes a column which a dependent object mentions:
    /// putting the object back would only fail later, when the trigger fires or the view is read.
    func requireNoRewrite(of dependents: [Introspection.SchemaObject], for columns: [String]) throws {
        for object in dependents {
            let identifiers = sqlIdentifiers(in: object.sql)
            for column in columns where identifiers.contains(column.lowercased()) {
                throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: column)
            }
        }
    }

    /// Drops the objects: triggers first, because dropping a view takes its triggers with it.
    func drop(_ dependents: [Introspection.SchemaObject]) throws {
        for object in dependents.filter({ $0.type == "trigger" }) + dependents.filter({ $0.type == "view" }) {
            let statement = join([keyword(object.type == "trigger" ? "DROP TRIGGER" : "DROP VIEW"), column(object.name)])
            try execute(statement.template)
        }
    }

    /// Creates the objects again, from the statements SQLite stored for them, in their original order.
    func recreate(_ dependents: [Introspection.SchemaObject]) throws {
        for object in dependents {
            try execute(object.sql)
        }
    }
}
