import Foundation
import SQLite

// What the trigger and the view operations share: both keep a rendered statement, name the models
// it depends on, and are dropped by a statement the fork builds.

/// The model name of a reference: `Label` for `ztron.Label` and for `Label`.
func modelReferenceName(_ reference: String) -> String {
    reference.firstIndex(of: ".").map { String(reference[reference.index(after: $0)...]) } ?? reference
}

/// Whether one of `references` names the model `name` of `appLabel`. A bare reference is a model of
/// `appLabel`, as for a relation.
func modelReferences(_ references: [String], include name: String, _ appLabel: String) -> Bool {
    references.contains { resolveRelation($0, app: appLabel, model: $0) == ModelKey(appLabel, name) }
}

extension MigrationOperation {
    // Django: django.db.migrations.operations.models.ModelOperation.reduce and can_reduce_through
    /// The reduction of an operation that depends on `references` with one that follows it: the
    /// elidable rule first, then "optimize through" unless the other operation may touch one of
    /// those models.
    ///
    /// Only models of `appLabel` count, because the operations of an app's migrations alter that
    /// app's models.
    func reduceThrough(_ operation: any MigrationOperation, _ appLabel: String, references: [String]) -> Reduction {
        let elidable = elidableReduction(operation)
        if case .replace = elidable {
            return elidable
        }
        let touched = references.contains { reference in
            let key = resolveRelation(reference, app: appLabel, model: reference)
            return key.app == appLabel && operation.referencesModel(key.name, appLabel)
        }
        return touched ? .blocked : .optimizeThrough
    }
}

/// Refuses a name that is empty or contains `?`. The fork renders a `?` inside a quoted name as text,
/// but the package keeps the editor's rule (`SchemaEditor.requireRenderable`): a `?` in a schema
/// statement is only ever a placeholder.
func validateSchemaObjectName(_ kind: String, _ name: String) throws {
    if name.isEmpty {
        throw MigrationError.badMigration("A \(kind) needs a name.")
    }
    if name.contains("?") {
        throw MigrationError.badMigration(
            "The \(kind) name \(pythonRepr(name)) contains '?', which cannot be written into a schema statement."
        )
    }
}

/// Refuses an object without a name or a statement, and a statement that does not mention the object.
func validateSchemaObject(_ kind: String, _ name: String, _ sql: String) throws {
    try validateSchemaObjectName(kind, name)
    if sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw MigrationError.badMigration("The \(kind) \(pythonRepr(name)) needs the statement that creates it.")
    }
    if !sqlMentions(sql, name) {
        throw MigrationError.badMigration(
            "The statement of \(kind) \(pythonRepr(name)) does not create it: it does not mention that name."
        )
    }
    // Only the first statement of a text is prepared, so a second one would be dropped without a word.
    if splitSQLStatements(sql).count != 1 {
        throw MigrationError.badMigration("The \(kind) \(pythonRepr(name)) must be created by exactly one statement.")
    }
}

extension SchemaEditor {
    /// Makes sure a statement that was executed as it is created what its operation declares.
    /// Nothing is checked while SQL is only collected, because nothing ran.
    ///
    /// - Parameters:
    ///   - type: `trigger` or `view`, as `sqlite_master` spells it.
    ///   - name: The name the operation declares.
    /// - Throws: `MigrationError.badMigration` when the database has no such object.
    func requireObject(_ type: String, _ name: String) throws {
        guard !collectSQL else {
            return
        }
        guard try introspection.objectExists(type: type, name: name) else {
            throw MigrationError.badMigration(
                "The statement of \(type) \(pythonRepr(name)) ran, but the database has no \(type) of that name."
            )
        }
    }
}
