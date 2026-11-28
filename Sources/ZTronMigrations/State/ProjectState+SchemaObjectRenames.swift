import Foundation
import SQLite

// MARK: - Triggers and views follow a rename

// SQLite rewrites the statements it stores for triggers and views when a table or a column they
// refer to is renamed (with `legacy_alter_table` off, the editor's setting). The state keeps those
// statements too, to create the objects again when a `deleteTrigger`, a `deleteView` or a
// `deleteModel` is unapplied, so it has to follow the same renames. Which tokens of a statement
// refer to the renamed table or column is a question of name resolution, and the state lets SQLite
// answer it, on an in-memory database that has the state's tables as stand-ins without rows.

extension ProjectState {
    /// Rewrites the statements of the triggers and views as SQLite rewrites the stored ones when a
    /// column is renamed. Call it before the model changes: the stand-in tables come from the state.
    mutating func renameColumnInSchemaObjects(_ table: String, _ old: String, to new: String) {
        guard old != new else {
            return
        }
        renameInSchemaObjects("ALTER TABLE \(quoteName(table)) RENAME COLUMN \(quoteName(old)) TO \(quoteName(new))")
    }

    /// Rewrites the statements of the triggers and views as SQLite rewrites the stored ones when a
    /// table is renamed. Like the editor, it does nothing for names that differ only in case.
    mutating func renameTableInSchemaObjects(_ old: String, to new: String) {
        guard old.lowercased() != new.lowercased() else {
            return
        }
        renameInSchemaObjects("ALTER TABLE \(quoteName(old)) RENAME TO \(quoteName(new))")
    }

    /// A statement SQLite cannot resolve against the models of the state, such as one that reads a
    /// table made by `runSQL`, is left as it is.
    private mutating func renameInSchemaObjects(_ alter: String) {
        guard !triggers.isEmpty || !views.isEmpty else {
            return
        }
        let tables = orderedModels.map { model in
            SchemaObjectRenamer.Table(
                name: model.tableName,
                columns: model.effectiveFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) }
            )
        }
        let objects = views.map { SchemaObjectRenamer.Object(type: "view", name: $0.name, sql: $0.sql) }
            + triggers.map { SchemaObjectRenamer.Object(type: "trigger", name: $0.name, sql: $0.sql) }
        let rewritten = SchemaObjectRenamer.rewrite(objects, tables: tables, alter: alter)
        for index in views.indices {
            views[index].sql = rewritten[index] ?? views[index].sql
        }
        for index in triggers.indices {
            triggers[index].sql = rewritten[views.count + index] ?? triggers[index].sql
        }
    }

    /// Points the triggers and views that name a renamed model at its new name.
    mutating func renameModelInSchemaObjects(_ oldKey: ModelKey, to newName: String) {
        func renamed(_ reference: String, _ app: String) -> String {
            guard resolveRelation(reference, app: app, model: reference) == oldKey else {
                return reference
            }
            return reference.contains(".") ? "\(oldKey.app).\(newName)" : newName
        }
        for index in triggers.indices {
            let app = triggers[index].app
            triggers[index].model = renamed(triggers[index].model, app)
            triggers[index].dependsOn = triggers[index].dependsOn.map { renamed($0, app) }
        }
        for index in views.indices {
            let app = views[index].app
            views[index].dependsOn = views[index].dependsOn.map { renamed($0, app) }
        }
    }

    /// The triggers on a model, in creation order. SQLite drops them together with the table.
    package func triggers(on key: ModelKey) -> [TriggerState] {
        triggers.filter { resolveRelation($0.model, app: $0.app, model: $0.model) == key }
    }
}

/// Lets SQLite rewrite `CREATE TRIGGER` and `CREATE VIEW` statements for a rename.
enum SchemaObjectRenamer {
    struct Table {
        var name: String
        var columns: [String]
    }

    struct Object {
        /// `trigger` or `view`, as `sqlite_master` spells it.
        var type: String
        var name: String
        var sql: String
    }

    /// The statements after `alter`, or `nil` for each one SQLite left alone or could not read.
    ///
    /// - Parameters:
    ///   - objects: The triggers and views, views first.
    ///   - tables: Every table the statements may refer to, by name and columns.
    ///   - alter: The `ALTER TABLE ... RENAME` statement.
    static func rewrite(_ objects: [Object], tables: [Table], alter: String) -> [String?] {
        let untouched = [String?](repeating: nil, count: objects.count)
        guard let database = try? Connection() else {
            return untouched
        }
        func stored(_ object: Object) -> String? {
            let sql = try? database.scalar("SELECT sql FROM sqlite_master WHERE type = ? AND name = ? COLLATE NOCASE",
                                           object.type, object.name)
            return sql as? String
        }
        do {
            // With the flag on, renaming a table does not rewrite the references to it.
            try database.execute("PRAGMA legacy_alter_table = OFF")
            for table in tables where !table.columns.isEmpty {
                let columns = table.columns.map { quoteName($0) }.joined(separator: ", ")
                try? database.execute("CREATE TABLE IF NOT EXISTS \(quoteName(table.name)) (\(columns))")
            }
            for object in objects {
                try? database.execute(object.sql)
            }
            let before = objects.map(stored)
            try rename(alter, in: database, around: objects)
            return objects.indices.map { index in
                guard let old = before[index], let new = stored(objects[index]), new != old else {
                    return nil
                }
                return splice(objects[index], old, new)
            }
        } catch {
            return untouched
        }
    }

    /// Runs `alter`. A trigger or view SQLite cannot resolve fails the whole rename ("error in view
    /// v: no such table"), so it is dropped from the stand-in database and the rename is tried again:
    /// that statement stays as it is, and the others are still rewritten.
    private static func rename(_ alter: String, in database: Connection, around objects: [Object]) throws {
        for _ in objects {
            do {
                return try database.execute(alter)
            } catch {
                let message = "\(error)".lowercased()
                guard let broken = objects.first(where: { object in
                    let label = "error in \(object.type) \(object.name.lowercased())"
                    return message.contains(label + ":") || message.contains(label + " after rename:")
                }) else {
                    throw error
                }
                try database.execute("DROP \(broken.type.uppercased()) \(quoteName(broken.name))")
            }
        }
        try database.execute(alter)
    }

    /// SQLite stores `CREATE VIEW ` or `CREATE TRIGGER ` followed by the statement from its name on.
    /// The rewritten part goes back into the statement as it was declared, which keeps what stands
    /// before the name (`IF NOT EXISTS`) and after the end (`;`).
    private static func splice(_ object: Object, _ old: String, _ new: String) -> String {
        let head = "CREATE \(object.type.uppercased()) "
        guard old.hasPrefix(head), new.hasPrefix(head),
              let range = object.sql.range(of: String(old.dropFirst(head.count)), options: [.literal, .backwards]) else {
            return new
        }
        return object.sql.replacingCharacters(in: range, with: new.dropFirst(head.count))
    }
}
