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

    /// The objects as a remake puts them back. While SQL is collected, a rename of the table has not
    /// run, so the database still has their statements under the table's old name; SQLite rewrites
    /// them the way the rename will, and the rename is taken back.
    func afterCollectedRename(_ dependents: [Introspection.SchemaObject], of table: String) -> [Introspection.SchemaObject] {
        let existing = existingTableName(table)
        guard existing != table, !dependents.isEmpty, !existing.contains("?"), !table.contains("?"),
              let renamed = schemaObjects(after: Table(existing).rename(Table(table))) else {
            return dependents
        }
        return dependents.map { object in
            renamed.first { $0.type == object.type && $0.name == object.name } ?? object
        }
    }

    /// Refuses a remake that renames or removes a column which a dependent object refers to:
    /// putting the object back would only fail later, when the trigger fires or the view is read.
    ///
    /// SQLite says what refers to a column: it rewrites the statement of every trigger and view that
    /// does when the column is renamed, so the column is renamed, the statements are compared, and
    /// the rename is taken back. A word that only looks like the column, such as the `END` of a
    /// trigger next to a column called `end`, is no reference. When SQLite cannot be asked, any
    /// mention of the name as an identifier token counts, which can refuse too much but never too little.
    func requireNoRewrite(of dependents: [Introspection.SchemaObject], for columns: [String],
                          in table: String) throws {
        guard !dependents.isEmpty else {
            return
        }
        let existing = existingTableName(table)
        for name in columns {
            // A name with a `?` breaks the editor's rule for schema statements (requireRenderable), so
            // no statement is built with it, and its tokens decide.
            let renderable = !name.contains("?") && !existing.contains("?")
            let probe = renderable ? Table(existing).renameColumn(column(name), to: column(Self.probeColumn)) : nil
            if let renamed = probe.flatMap(schemaObjects(after:)) {
                for object in dependents {
                    let after = renamed.first { $0.type == object.type && $0.name == object.name }
                    if after?.sql != object.sql {
                        throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: name)
                    }
                }
            } else {
                for object in dependents where sqlIdentifiers(in: object.sql).contains(name.lowercased()) {
                    throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: name)
                }
            }
        }
    }

    /// A column name no table has, for the rename that asks SQLite what refers to a column.
    private static let probeColumn = "ztron_migrations_probe_column"

    /// The name of the savepoint around a statement that is run only to see what SQLite makes of it.
    private static let probeSavepoint = "ztron_schema_probe"

    /// The triggers and views as they would be after `alter`, an `ALTER TABLE ... RENAME` that is
    /// run and taken back, or `nil` when it cannot run here.
    ///
    /// The statement goes to the connection directly, also while SQL is collected: nothing of it stays.
    func schemaObjects(after alter: String) -> [Introspection.SchemaObject]? {
        guard (try? connection.execute("SAVEPOINT \(Self.probeSavepoint)")) != nil else {
            return nil
        }
        defer {
            try? connection.execute("ROLLBACK TO SAVEPOINT \(Self.probeSavepoint)")
            try? connection.execute("RELEASE SAVEPOINT \(Self.probeSavepoint)")
        }
        guard (try? connection.execute(alter)) != nil else {
            return nil
        }
        return try? introspection.triggersAndViews()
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
