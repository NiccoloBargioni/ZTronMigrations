import SQLite

extension Migrator {
    // Django: django.core.management.commands.sqlmigrate.Command.handle
    /// The SQL a migration runs, without running it.
    func sqlText(_ db: Connection, _ app: String, _ name: String, backwards: Bool) throws -> String {
        try validate()
        // Load up a loader to get all the migration data, but don't replace migrations.
        let loader = try MigrationLoader(self, connection: db, replaceMigrations: false)
        // Resolve the arguments into a migration.
        try requireApp(app)
        guard loader.migratedApps.contains(app) else {
            throw MigrationError.command("App '\(app)' does not have migrations")
        }
        let migration = try findMigration(loader, app, name, hint: " Is it in INSTALLED_APPS?")
        // Make a plan that represents just the requested migration and show SQL for it.
        let statements = try collectSQL(db, loader, [(migration, backwards)])
        if statements.isEmpty {
            write("No operations found.", .error)
            return ""
        }
        // Show begin/end around output for atomic migrations.
        let lines = migration.atomic ? ["BEGIN;"] + statements + ["COMMIT;"] : statements
        return lines.joined(separator: "\n")
    }

    // Django: django.db.migrations.loader.MigrationLoader.collect_sql
    /// The statements that represent the best-efforts version of a plan, collected instead of executed.
    func collectSQL(_ db: Connection, _ loader: MigrationLoader, _ plan: MigrationExecutor.Plan) throws -> [String] {
        var statements = [String]()
        var state: ProjectState?
        for (migration, backwards) in plan {
            // Deferred statements are collected when the session ends, so the editor is read afterwards.
            var session: SchemaEditor?
            try db.schemaEditor(routing: routing, atomic: migration.atomic, collectSQL: true) { editor in
                session = editor
                let before = try state ?? loader.projectState(nodes: [migration.key], atEnd: false)
                state = try backwards
                    ? migration.unapply(before, editor, collectSQL: true)
                    : migration.apply(before, editor, collectSQL: true)
            }
            statements += session?.collectedSQL ?? []
        }
        return statements
    }
}
