import Foundation
import ZTronMigrations

extension MigrationAuthor {
    /// One of the conflicting leaf migrations of an app, and how it got there.
    private struct Branch {
        let migration: Migration

        /// The migrations of the app that lead to the leaf, the leaf last.
        let ancestry: [MigrationKey]
    }

    // Django: django.core.management.commands.makemigrations.Command.handle_merge
    /// Handles merging together conflicted migrations, if the questioner agrees; the branches are
    /// printed first, so that whoever answers can see whether they touch the same things.
    ///
    /// - Parameters:
    ///   - loader: The loaded registry.
    ///   - conflicts: The apps with more than one leaf migration, and the names of those.
    /// - Returns: The keys of the merge migrations, written or not.
    func handleMerge(_ loader: MigrationLoader, _ conflicts: [(app: String, names: [String])]) throws -> [MigrationKey] {
        var written = [MigrationKey]()
        for (app, names) in conflicts {
            // Grab out the migrations in question, and work out their common ancestor.
            let branches = try names.map { name in
                let migration = try loader.getMigration(app, name)
                return Branch(migration: migration,
                              ancestry: try loader.graph.forwardsPlan(migration.key).filter { $0.app == migration.appLabel })
            }
            let generations = branches.map(\.ancestry.count).min() ?? 0
            let commonAncestorCount = (0..<generations).prefix { generation in
                branches.allSatisfy { $0.ancestry[generation] == branches[0].ancestry[generation] }
            }.count
            guard commonAncestorCount > 0 else {
                throw MigrationError.command("Could not find common ancestor of \(names.joined(separator: ", "))")
            }
            // Now work out the operations along each divergent branch
            write("Merging \(app)", .heading)
            for branch in branches {
                write("  Branch \(branch.migration.name)", .label)
                for key in branch.ancestry[commonAncestorCount...] {
                    for operation in try loader.getMigration(key.app, key.name).operations.list {
                        write("    \(operation.formattedDescription())")
                    }
                }
            }
            // In future, this could use some of the Optimizer code (can_optimize_through) to
            // automatically see if they're mergeable. For now, we always just prompt the user.
            guard shouldMerge(app) else {
                continue
            }
            // If they still want to merge it, then write out an empty file depending on the
            // migrations needing merging.
            let merge = Migration(mergeName(branches.map(\.migration.name))).bound(to: app).with {
                $0.dependencies = branches.map { .migration($0.migration.key) }
            }
            try rehearseMerge(merge, loader)
            if !isDryRun {
                // Write the merge migrations file to the disk
                let location = try store(merge)
                write("\nCreated new merge migration \(location)")
            } else if verbosity == 3 {
                // Alternatively, makemigrations --merge --dry-run --verbosity 3 will log the merge
                // migrations rather than saving the file to the disk.
                let writer = try writer(for: merge)
                write("Full merge migrations file '\(writer.fileName)':", .heading)
                let source = try writer.source()
                write(source, terminator: source.hasSuffix("\n") ? "" : "\n")
            }
            written.append(merge.key)
        }
        return written
    }

    // Django: the questioner makemigrations.Command.handle_merge chooses
    /// Whether the branches of an app are merged: a questioner that asks is asked, and without one
    /// the answer is yes, as with `--merge --no-input`.
    private func shouldMerge(_ app: String) -> Bool {
        guard let questioner, !(questioner is NonInteractiveQuestioner) else {
            return true
        }
        return questioner.askMerge(app)
    }

    // Django: the name makemigrations.Command.handle_merge builds
    /// `<number>_merge_<leaf names>`, with a timestamp in place of names that are too long, or
    /// `<number>_<name>` with `named(_:)`. The number follows the biggest of the leaves.
    private func mergeName(_ leafNames: [String]) -> String {
        let biggestNumber = leafNames.compactMap { MigrationAutodetector.parseNumber($0) }.max() ?? 1
        let digits = String(biggestNumber + 1)
        var parts = [String(repeating: "0", count: max(0, 4 - digits.count)) + digits]
        if let migrationName {
            parts.append(migrationName)
        } else {
            parts.append("merge")
            let joined = leafNames.sorted(by: pythonLess).joined(separator: "_")
            parts.append(joined.unicodeScalars.count > 47 ? Migration.nameTimestamp(migrator.now()) : joined)
        }
        return parts.joined(separator: "_")
    }

    /// Builds the tables that both branches together produce. A merge migration has no operations
    /// of its own, so what can fail is the combination: branches that do not combine into one
    /// schema are reported before anything is written.
    private func rehearseMerge(_ merge: Migration, _ loader: MigrationLoader) throws {
        let leaves = merge.dependencies.compactMap { dependency -> MigrationKey? in
            if case .migration(let key) = dependency {
                return key
            }
            return nil
        }
        do {
            try Rehearsal.run([merge], from: loader.projectState(nodes: leaves), routing: migrator.routing)
        } catch {
            throw MigrationError.command(
                "The branches of '\(merge.appLabel)' do not combine into one schema: \(error). Nothing was written."
            )
        }
    }
}
