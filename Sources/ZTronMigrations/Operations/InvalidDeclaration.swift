/// What a typed verb appends in place of its operations when it cannot read its model or field
/// argument: the first issue it recorded.
///
/// It fails every step with `MigrationError.badMigration(message)`, so registration reports the
/// mistake before anything runs. It keeps the conservative answers of the protocol to the optimizer:
/// it may reference any model, and it blocks a reduction unless a neighbour is elidable, so nothing is
/// moved across it. It is never written: loading validates first, and the writer cannot serialize it.
package struct InvalidDeclaration: MigrationOperation, Equatable {
    /// The issue the verb recorded first.
    package let message: String

    package init(_ message: String) {
        self.message = message
    }

    package var reversible: Bool {
        false
    }

    package func validate() throws {
        throw MigrationError.badMigration(message)
    }

    package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        throw MigrationError.badMigration(message)
    }

    package func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                  to: ProjectState) throws {
        throw MigrationError.badMigration(message)
    }

    package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                   to: ProjectState) throws {
        throw MigrationError.badMigration(message)
    }

    package func describe() -> String {
        "Invalid declaration: \(message)"
    }
}
