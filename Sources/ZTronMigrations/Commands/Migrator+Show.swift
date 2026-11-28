import SQLite

// Django: django.core.management.commands.showmigrations.Command
extension Migrator {
    // Django: django.core.management.commands.showmigrations.Command._validate_app_names
    /// Throws a command error with exit code 2 that names every label no app has.
    private func validateAppNames(_ names: [String]) throws {
        let unknown = names.filter { app(labelled: $0) == nil }
        if !unknown.isEmpty {
            throw MigrationError.command(
                unknown.map { "No installed app with label '\($0)'." }.joined(separator: "\n"), exitCode: 2
            )
        }
    }

    // Django: django.core.management.commands.showmigrations.Command.show_list
    /// Every migration of the named apps (or of every app with migrations, in alphabetical order)
    /// from oldest to newest, with its applied state.
    func listStatuses(_ db: Connection, _ apps: [String]) throws -> [(app: String, statuses: [MigrationStatus])] {
        try validate()
        // Load migrations from disk/DB.
        let recorder = MigrationRecorder(db, table: historyTableName, now: now)
        let loader = try MigrationLoader(self, connection: db, recorder: recorder, ignoreNoMigrations: true)
        let recorded = try recorder.appliedMigrations()
        let graph = loader.graph
        // If we were passed a list of apps, validate it. Otherwise, show all apps in alphabetic order.
        try validateAppNames(apps)
        let names = apps.isEmpty ? loader.migratedApps.sorted(by: pythonLess) : apps
        return try names.map { name in
            var shown = Set<MigrationKey>()
            var statuses = [MigrationStatus]()
            // The app's migrations in order from oldest (roots) to newest (leaves).
            for node in graph.leafNodes(name) {
                for key in try graph.forwardsPlan(node) where key.app == name && shown.insert(key).inserted {
                    let replaced = graph[key]?.replaces.count ?? 0
                    if !loader.appliedMigrations.contains(key) {
                        statuses.append(MigrationStatus(key: key, mark: .pending, replacedCount: replaced))
                    } else if recorded.contains(key) {
                        statuses.append(MigrationStatus(key: key, mark: .applied, appliedAt: recorded[key] ?? nil,
                                                        replacedCount: replaced))
                    } else {
                        statuses.append(MigrationStatus(key: key, mark: .softApplied, replacedCount: replaced))
                    }
                }
            }
            return (name, statuses)
        }
    }

    /// The text of `showmigrations --list`.
    package func listText(_ db: Connection, _ apps: [String]) throws -> String {
        var lines = [String]()
        for (app, statuses) in try listStatuses(db, apps) {
            lines.append(app)
            for status in statuses {
                // Give it a nice title if it's a squashed one.
                var title = status.key.name
                if status.replacedCount > 0 {
                    title += " (\(status.replacedCount) squashed migrations)"
                }
                switch status.mark {
                case .pending:
                    lines.append(" [ ] \(title)")
                case .softApplied:
                    lines.append(" [-] \(title) Run 'migrate' to finish recording.")
                case .applied:
                    let applied = verbosity >= 2 ? status.appliedAt.map { " (applied at \(Self.timestamp($0)))" } : nil
                    lines.append(" [X] \(title)\(applied ?? "")")
                }
            }
            // If we didn't print anything, then a small message.
            if statuses.isEmpty {
                lines.append(" (no migrations)")
            }
        }
        return lines.map { $0 + "\n" }.joined()
    }

    // Django: django.core.management.commands.showmigrations.Command.show_plan
    /// The text of `showmigrations --plan`: all known migrations, or those the named apps need, in
    /// the order they will be applied.
    package func planText(_ db: Connection, _ apps: [String]) throws -> String {
        try validate()
        // Load migrations from disk/DB.
        let loader = try MigrationLoader(self, connection: db)
        let graph = loader.graph
        try validateAppNames(apps)
        let targets = apps.isEmpty ? graph.leafNodes() : graph.leafNodes().filter { apps.contains($0.app) }
        // Generate the plan.
        var plan = [MigrationKey]()
        var seen = Set<MigrationKey>()
        for target in targets {
            for key in try graph.forwardsPlan(target) where seen.insert(key).inserted {
                plan.append(key)
            }
        }
        // Output.
        var lines = plan.map { key in
            var dependencies = ""
            if verbosity >= 2 {
                let parents = graph.parents(of: key).sorted().map(\.description)
                dependencies = parents.isEmpty ? "" : " ... (\(parents.joined(separator: ", ")))"
            }
            return "\(loader.appliedMigrations.contains(key) ? "[X]" : "[ ]")  \(key)\(dependencies)"
        }
        if plan.isEmpty {
            lines.append("(no migrations)")
        }
        return lines.map { $0 + "\n" }.joined()
    }
}
