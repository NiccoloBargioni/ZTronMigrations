import Foundation
import ZTronMigrations

extension MigrationAuthor {
    /// Writes text to the author's output when its verbosity is at least `level`.
    func write(_ text: String, _ style: OutputStyle = .plain, terminator: String = "\n", at level: Int = 1) {
        guard verbosity >= level, let output else {
            return
        }
        output.write(text, style: style, terminator: terminator)
    }

    /// Where files go: the store given with `files(_:)`, else the directories given with
    /// `writing(_:to:extending:)`.
    var store: any MigrationFiles {
        fileStore ?? DirectoryFiles(directories)
    }

    /// The type the generated constants of an app are added to.
    func namespace(of app: String) throws -> String {
        guard let namespace = namespaces[app] else {
            throw MigrationError.command(
                "No type to extend with the migrations of app '\(app)'. Name one with writing(_:to:extending:)."
            )
        }
        return namespace
    }

    // Django: django.apps.registry.Apps.get_app_config, as the commands use it to validate a label
    /// Throws Django's `LookupError` text as a command error when no app has the label.
    func requireApp(_ label: String) throws {
        guard migrator.app(labelled: label) != nil else {
            throw MigrationError.command("No installed app with label '\(label)'.")
        }
    }

    // Django: squashmigrations.Command.find_migration, and the same lookup in optimizemigration
    /// The migration of an app whose name starts with `prefix`.
    func findMigration(_ loader: MigrationLoader, _ app: String, _ prefix: String) throws -> Migration {
        do {
            return try loader.getMigrationByPrefix(app, prefix)
        } catch MigrationError.ambiguity {
            throw MigrationError.command(
                "More than one migration matches '\(prefix)' in app '\(app)'. Please be more specific."
            )
        } catch MigrationError.invalid {
            throw MigrationError.command("Cannot find a migration matching '\(prefix)' from app '\(app)'.")
        }
    }

    /// The writer for a migration of this author.
    func writer(for migration: Migration) throws -> MigrationWriter {
        MigrationWriter(migration, extending: try namespace(of: migration.appLabel), includesHeader: includesHeader,
                        date: migrator.now())
    }

    /// Stores a migration's file and rewrites the app's `Migrations.swift`. Under `dryRun()` nothing is stored.
    ///
    /// - Parameters:
    ///   - migration: The migration to write, bound to its app.
    ///   - removed: Names of migrations of the same app whose files are deleted and which leave the list.
    ///   - added: Names of the other migrations of the same app that are written in the same run.
    /// - Returns: How the written file is shown in messages.
    @discardableResult
    func store(_ migration: Migration, removing removed: [String] = [], alongside added: [String] = []) throws -> String {
        let writer = try writer(for: migration)
        let app = migration.appLabel
        let source = try writer.source()
        if !isDryRun {
            try store.write(source, to: writer.fileName, app: app)
            for name in removed where name != migration.name {
                try store.remove(name + ".swift", app: app)
            }
            let registered = migrator.app(labelled: app)?.migrations?.map(\.name) ?? []
            let names = Set(registered).subtracting(removed).union(added).union([migration.name]).sorted(by: pythonLess)
            try store.write(MigrationWriter.index(of: names, extending: writer.namespace, app: app),
                            to: MigrationWriter.indexFileName, app: app)
        }
        return store.location(of: writer.fileName, app: app)
    }
}
