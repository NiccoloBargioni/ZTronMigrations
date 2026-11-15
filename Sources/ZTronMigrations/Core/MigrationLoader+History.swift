import Foundation
import SQLite

extension MigrationLoader {
    // MARK: - Replacements

    // Django: django.db.migrations.loader.MigrationLoader._resolve_replaced_migration_keys
    /// The migrations a replacing migration stands for, with the replaced migrations that are
    /// themselves replacing migrations expanded into what they replace.
    package func resolveReplacedMigrationKeys(_ migration: Migration) -> Set<MigrationKey> {
        var path: Set<MigrationKey> = [migration.key]
        return resolveReplacedMigrationKeys(migration, &path)
    }

    /// `path` holds the migrations being expanded. A migration on it is not expanded again, which
    /// ends the recursion for replacements that refer to each other.
    private func resolveReplacedMigrationKeys(_ migration: Migration,
                                              _ path: inout Set<MigrationKey>) -> Set<MigrationKey> {
        var resolved = Set<MigrationKey>()
        for key in Set(migration.replaces) {
            if let entry = diskMigrations[key], !entry.replaces.isEmpty, path.insert(key).inserted {
                resolved.formUnion(resolveReplacedMigrationKeys(entry, &path))
                path.remove(key)
            } else {
                resolved.insert(key)
            }
        }
        return resolved
    }

    // Django: django.db.migrations.loader.MigrationLoader.replace_migration
    /// Puts a replacing migration in the place of the migrations it replaces, or takes it out of the
    /// graph when only some of them are applied.
    func replaceMigration(_ key: MigrationKey, _ migration: Migration) throws {
        if let completed = replacementsProgress[key] {
            if completed {
                return
            }
            // Called before but not finished: the replacements refer to each other.
            throw MigrationError.command("Cyclical squash replacement found, starting at \(key.tupleDescription)")
        }
        replacementsProgress[key] = false
        // Process the squashed migrations this migration replaces first.
        for replaced in migration.replaces {
            if let replacedMigration = replacements[replaced] {
                try replaceMigration(replaced, replacedMigration)
            }
        }
        let appliedStatuses = resolveReplacedMigrationKeys(migration).map { appliedMigrations.contains($0) }
        let allApplied = !appliedStatuses.contains(false)
        // The replacing migration is only marked as applied if all of its replacement targets are.
        if allApplied {
            appliedMigrations.set(nil, for: key)
        } else {
            appliedMigrations.remove(key)
        }
        // A replacing migration can be used if either all or none of its targets have been applied.
        if allApplied || !appliedStatuses.contains(true) {
            try graph.removeReplacedNodes(key, migration.replaces)
        } else {
            // It is partially applied and cannot be used. Remove it from the graph and remap the
            // dependencies on it (Django ticket #25945).
            try graph.removeReplacementNode(key, migration.replaces)
        }
        replacementsProgress[key] = true
    }

    // Django: django.db.migrations.loader.MigrationLoader.build_graph, its NodeNotFoundError handler
    /// Ensures the graph is consistent. When the missing node could have been replaced by a squash
    /// migration that was partially applied, the error says so (Django ticket #23556).
    func validateConsistency() throws {
        do {
            try graph.validateConsistency()
        } catch MigrationError.nodeNotFound(let message, let node, let origin) {
            let candidates = replacements.entries.filter { $0.value.replaces.contains(node) }.map(\.key)
            guard !candidates.isEmpty, !candidates.contains(where: graph.contains) else {
                throw MigrationError.nodeNotFound(message, node: node, origin: origin)
            }
            let tries = candidates.map { "\($0.app).\($0.name)" }.joined(separator: ", ")
            throw MigrationError.nodeNotFound(
                "Migration \(originName(origin)) depends on nonexistent node " +
                    "('\(node.app)', '\(node.name)'). Django tried to replace migration \(node.app).\(node.name) " +
                    "with any of [\(tries)] but wasn't able to because some of the replaced migrations are " +
                    "already applied.",
                node: node
            )
        }
    }

    // MARK: - History

    // Django: django.db.migrations.loader.MigrationLoader.check_consistent_history
    /// Throws `MigrationError.inconsistentHistory` if an applied migration has an unapplied dependency.
    ///
    /// - Parameter connection: The database to check, which need not be the loader's own.
    package func checkConsistentHistory(_ connection: Connection) throws {
        let shared = connection === self.connection ? recorder : nil
        let recorder = shared ?? MigrationRecorder(connection, table: migrator.historyTableName, now: migrator.now)
        let recorded = try recorder.appliedMigrations().keys
        let applied = Set(recorded)
        // A migration the graph does not know is skipped.
        for migration in recorded where graph.contains(migration) {
            for parent in graph.parents(of: migration) where !applied.contains(parent) {
                // Skip unapplied squashed migrations that have all of their `replaces` applied.
                if allReplacedApplied(parent, applied) {
                    continue
                }
                throw MigrationError.inconsistentHistory(
                    "Migration \(migration.app).\(migration.name) is applied before its dependency " +
                        "\(parent.app).\(parent.name) on database '\(migrator.routing.alias)'."
                )
            }
        }
    }

    // Django: django.db.migrations.loader.MigrationLoader.all_replaced_applied
    /// Checks, recursively, whether everything a replacing migration replaces is applied.
    package func allReplacedApplied(_ key: MigrationKey, _ applied: Set<MigrationKey>) -> Bool {
        var path: Set<MigrationKey> = [key]
        return allReplacedApplied(key, applied, &path)
    }

    /// `path` holds the migrations being checked, so that replacements that refer to each other end
    /// with `false` instead of recursing forever.
    private func allReplacedApplied(_ key: MigrationKey, _ applied: Set<MigrationKey>,
                                    _ path: inout Set<MigrationKey>) -> Bool {
        guard let migration = replacements[key] else {
            return false
        }
        for replaced in migration.replaces where !applied.contains(replaced) {
            guard path.insert(replaced).inserted, allReplacedApplied(replaced, applied, &path) else {
                return false
            }
            path.remove(replaced)
        }
        return true
    }

    // Django: django.db.migrations.loader.MigrationLoader.detect_conflicts
    /// The apps with more than one leaf migration, each with the names of its leaves, both sorted.
    package func detectConflicts() -> [(app: String, names: [String])] {
        var seen = [(app: String, names: [String])]()
        for leaf in graph.leafNodes() {
            if let index = seen.firstIndex(where: { $0.app == leaf.app }) {
                seen[index].names.append(leaf.name)
            } else {
                seen.append((leaf.app, [leaf.name]))
            }
        }
        return seen.filter { $0.names.count > 1 }
    }
}
