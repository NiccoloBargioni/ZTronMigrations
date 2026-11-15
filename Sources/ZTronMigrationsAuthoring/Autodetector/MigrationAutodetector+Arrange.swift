import ZTronMigrations

// Turning the generated operations into migrations: sorting, chopping into migrations, optimizing,
// and fitting the result to the graph of the migrations on disk.

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector._sort_migrations
    /// Reorders to make things possible. Reordering may be needed so foreign keys work nicely inside
    /// the same app.
    ///
    /// The sort is CPython's `graphlib.TopologicalSorter.static_order()` over the operations of each
    /// app, so operations no dependency orders keep the order the generators gave them. The
    /// operations that drop triggers and views then go in front and those that create them behind,
    /// so that they bracket every table change of the run whatever the sort did.
    ///
    /// - Throws: `MigrationError.circularDependency` when the dependencies of an app's operations
    ///   form a cycle.
    func sortMigrations() throws {
        for app in generatedOperations.keys.sorted(by: pythonLess) {
            let operations = generatedOperations[app] ?? []
            var sorter = TopologicalSorter<Int>()
            for (index, generated) in operations.enumerated() {
                sorter.add(index)
                for dependency in generated.dependencies {
                    // Resolve intra-app dependencies to handle circular references involving a
                    // swappable model.
                    let resolved = try resolveDependency(dependency).dependency
                    guard resolved.appLabel == app else {
                        continue
                    }
                    try sorter.add(index, operations.indices.filter { try checkDependency(operations[$0].operation, resolved) })
                }
            }
            do {
                generatedOperations[app] = try sorter.staticOrder().map { operations[$0] }
            } catch let error as TopologicalSorter<Int>.CycleError {
                let cycle = error.cycle.map { operations[$0].operation.description }.joined(separator: ", ")
                throw MigrationError.circularDependency("('nodes are in a cycle', [\(cycle)])")
            }
        }
        for app in leadingOperations.keys + trailingOperations.keys.filter({ !leadingOperations.contains($0) }) {
            generatedOperations[app] = (leadingOperations[app] ?? []) + (generatedOperations[app] ?? [])
                + (trailingOperations[app] ?? [])
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._build_migration_list
    /// Chops the lists of operations up into migrations with dependencies on each other.
    ///
    /// Does this by going through an app's list of operations until one is found that has an outgoing
    /// dependency that isn't in another app's migration yet (hasn't been chopped off its list). Then
    /// chops off the operations before it into a migration and moves onto the next app. If the loop
    /// completes without doing anything, there's a circular dependency (which _should_ be impossible
    /// as the operations are all split at this point so they can't depend and be depended on).
    ///
    /// - Parameter leafNodes: The leaf migrations of an app in the graph on disk, when there is a graph.
    func buildMigrationList(_ leafNodes: ((String) -> [MigrationKey])?) throws {
        migrations = OrderedDictionary()
        var remaining = pendingOperationCount
        var chopMode = false
        while remaining > 0 {
            // On every iteration, we step through all the apps and see if there is a completed set of
            // operations. If we find that a subset of the operations are complete we can try to chop
            // it off from the rest and continue, but we only do this if we've already been through
            // the list once before without any chopping and nothing has changed.
            for app in generatedOperations.keys.sorted(by: pythonLess) {
                try chop(app, &chopMode, leafNodes)
            }
            let newCount = pendingOperationCount
            if newCount == remaining {
                guard !chopMode else {
                    throw MigrationError.invalid("Cannot resolve operation dependencies: \(pendingOperationsRepr)")
                }
                chopMode = true
            }
            remaining = newCount
        }
    }

    private var pendingOperationCount: Int {
        generatedOperations.values.reduce(0) { $0 + $1.count }
    }

    /// Python's `repr` of the operations that are still to be put into a migration, by app.
    private var pendingOperationsRepr: String {
        let apps = generatedOperations.pairs.map { app, operations in
            "\(pythonRepr(app)): [\(operations.map { $0.operation.description }.joined(separator: ", "))]"
        }
        return "{\(apps.joined(separator: ", "))}"
    }

    /// Moves the operations at the head of an app's list whose dependencies are satisfied into a
    /// migration, or puts them back when the list could not be emptied and nothing forces a cut yet.
    private func chop(_ app: String, _ chopMode: inout Bool, _ leafNodes: ((String) -> [MigrationKey])?) throws {
        var chopped = [Generated]()
        var dependencies = [MigrationDependency]()
        for generated in generatedOperations[app] ?? [] {
            guard let needed = try migrationDependencies(of: generated, in: app, chopMode, leafNodes) else {
                break
            }
            chopped.append(generated)
            dependencies += needed.filter { !dependencies.contains($0) }
            generatedOperations.update(app, default: []) { $0.removeFirst(1) }
        }
        // Make a migration! Well, only if there's stuff to put in it
        guard !chopped.isEmpty else {
            return
        }
        let rest = generatedOperations[app] ?? []
        guard rest.isEmpty || chopMode else {
            generatedOperations[app] = chopped + rest
            return
        }
        var migration = Migration("auto_\((migrations[app] ?? []).count + 1)")
        migration.appLabel = app
        migration.dependencies = dependencies
        migration.operationList = Operations(chopped.map { $0.operation })
        migration.initial = !existingApps.contains(app)
        migrations.update(app, default: []) { $0.append(migration) }
        chopMode = false
    }

    // Django: the loop over `operation._auto_deps` in
    // django.db.migrations.autodetector.MigrationAutodetector._build_migration_list
    /// The migrations an operation needs from other apps, or `nil` while something it depends on is
    /// still waiting in another app's list.
    private func migrationDependencies(of generated: Generated, in app: String, _ chopMode: Bool,
                                       _ leafNodes: ((String) -> [MigrationKey])?) throws -> [MigrationDependency]? {
        var result = [MigrationDependency]()
        for original in generated.dependencies {
            // Temporarily resolve the swappable dependency to prevent circular references. While
            // keeping the dependency checks on the resolved model, add the swappable dependencies.
            let (dependency, isSwappable) = try resolveDependency(original)
            guard dependency.appLabel != app else {
                continue
            }
            // External app dependency. See if it's not yet satisfied.
            let others = generatedOperations[dependency.appLabel] ?? []
            if try others.contains(where: { try checkDependency($0.operation, dependency) }) {
                return nil
            }
            let needed: MigrationDependency
            if isSwappable {
                needed = .swappable(setting: original.modelName)
            } else if let last = migrations[dependency.appLabel]?.last {
                needed = .migration(MigrationKey(dependency.appLabel, last.name))
            } else if chopMode {
                // If we can't find the other app, we add a first/last dependency, but only if we've
                // already been through once and checked everything. If the app already exists, we add
                // a dependency on the last migration, as we don't know which migration contains the
                // target field. If it's not yet migrated or has no migrations, we use __first__.
                needed = .migration(leafNodes?(dependency.appLabel).first ?? MigrationKey(dependency.appLabel, "__first__"))
            } else {
                return nil
            }
            if !result.contains(needed) {
                result.append(needed)
            }
        }
        return result
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._optimize_migrations
    /// Chains the migrations of each app, removes duplicate dependencies and optimizes the operations.
    ///
    /// A Python set has no order, so the dependencies are sorted. What the client declared for an app
    /// as a whole (`DependencyDeclaration.migration`) is added to the app's first migration.
    func optimizeMigrations() {
        for (app, generated) in migrations.pairs {
            var chained = generated
            // Add in internal dependencies among the migrations
            for index in chained.indices.dropFirst() {
                chained[index].dependencies.append(.migration(MigrationKey(app, chained[index - 1].name)))
            }
            if let first = chained.indices.first {
                chained[first].dependencies += declarations.compactMap { declaration in
                    if case .migration(app, let needed) = declaration {
                        return .migration(needed)
                    }
                    return nil
                }
            }
            migrations[app] = chained.map { migration in
                migration.with {
                    // De-dupe dependencies
                    $0.dependencies = sortedWithoutDuplicates($0.dependencies)
                    // Optimize migrations
                    $0.operationList = Operations(MigrationOptimizer.optimize($0.operationList.list, app))
                }
            }
        }
    }

    private func sortedWithoutDuplicates(_ dependencies: [MigrationDependency]) -> [MigrationDependency] {
        var result = [MigrationDependency]()
        for dependency in dependencies where !result.contains(dependency) {
            result.append(dependency)
        }
        return result.sorted { lhs, rhs in
            let (left, right) = (tuple(lhs), tuple(rhs))
            return left.app != right.app ? pythonLess(left.app, right.app) : pythonLess(left.name, right.name)
        }
    }

    /// A dependency as the tuple Django keeps: `(app_label, migration_name)`, or `("__setting__", name)`.
    func tuple(_ dependency: MigrationDependency) -> (app: String, name: String) {
        switch dependency {
        case .migration(let key): (key.app, key.name)
        case .swappable(let setting): (OperationDependency.settingLabel, setting)
        }
    }
}

// MARK: - Dependencies

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector._resolve_dependency
    /// Returns the resolved dependency and a boolean denoting whether or not it was swappable.
    ///
    /// - Throws: `MigrationError.invalid` for a swappable setting no model fills.
    func resolveDependency(_ dependency: OperationDependency) throws -> (dependency: OperationDependency, isSwappable: Bool) {
        guard dependency.appLabel == OperationDependency.settingLabel else {
            return (dependency, false)
        }
        let model = try swappableModel(dependency.modelName)
        return (OperationDependency(model.app, model.name, dependency.fieldName, dependency.kind), true)
    }

    // Django: `getattr(settings, dependency.model_name)` in
    // django.db.migrations.autodetector.MigrationAutodetector._resolve_dependency
    /// The model a swappable setting names. A setting that was not given names the model that
    /// declares it, as a Django setting does by default.
    private func swappableModel(_ setting: String) throws -> ModelKey {
        if let model = swappables[setting] {
            return resolveRelation(model, app: "", model: "")
        }
        let declaring = toState.modelKeys.filter { toState.models[$0]?.swappable == setting }
            + toState.realModels.filter { $0.value.swappable == setting }.map { $0.key }
        guard let model = declaring.min() else {
            throw MigrationError.invalid(
                "An operation depends on the swappable setting \(pythonRepr(setting)), which was never given to " +
                    "swappable(_:_:)."
            )
        }
        return model
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.check_dependency
    /// Returns `true` if the given operation depends on the given dependency, `false` otherwise.
    ///
    /// - Throws: `MigrationError.invalid` for a dependency on a whole model that is neither its
    ///   creation nor its removal.
    func checkDependency(_ operation: any MigrationOperation, _ dependency: OperationDependency) throws -> Bool {
        let model = dependency.modelName
        guard let field = dependency.fieldName else {
            switch dependency.kind {
            case .create:
                // Created model
                return (operation as? CreateModel)?.model.nameLower == model
            case .remove:
                // Removed model
                return (operation as? DeleteModel)?.name.lowercased() == model
            default:
                // Unknown dependency. Raise an error.
                throw MigrationError.invalid("Can't handle dependency \(dependency)")
            }
        }
        return checkFieldDependency(operation, dependency.kind, model, field)
    }

    private func checkFieldDependency(_ operation: any MigrationOperation, _ kind: OperationDependency.Kind,
                                      _ model: String, _ field: String) -> Bool {
        switch kind {
        case .create:
            // Created field
            if let operation = operation as? CreateModel {
                return operation.model.nameLower == model && operation.model.fields.names.contains { $0.lowercased() == field }
            }
            return matches(operation as? AddField, \.modelName, model, \.name, field)
        case .remove:
            // Removed field
            return matches(operation as? RemoveField, \.modelName, model, \.name, field)
        case .alter:
            // Field being altered
            return matches(operation as? AlterField, \.modelName, model, \.name, field)
        case .removeOrderWithRespectTo:
            // order_with_respect_to being unset for a field
            return (operation as? AlterOrderWithRespectTo).map {
                $0.name.lowercased() == model && ($0.orderWithRespectTo ?? "").lowercased() != field
            } ?? false
        case .alterFooTogether:
            // Field is removed and part of an index/unique_together
            return (operation as? AlterUniqueTogether)?.name.lowercased() == model
                || (operation as? AlterIndexTogether)?.name.lowercased() == model
        case .removeIndexOrConstraint:
            // Field is removed and part of an index/constraint.
            return (operation as? RemoveIndex)?.modelName.lowercased() == model
                || (operation as? RemoveConstraint)?.modelName.lowercased() == model
        }
    }

    /// Whether an operation is of the expected type and names the model and the field, in any case.
    private func matches<Operation>(_ operation: Operation?, _ modelName: KeyPath<Operation, String>, _ model: String,
                                    _ fieldName: KeyPath<Operation, String>, _ field: String) -> Bool {
        operation.map { $0[keyPath: modelName].lowercased() == model && $0[keyPath: fieldName].lowercased() == field } ?? false
    }
}

// MARK: - Fitting the graph

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.arrange_for_graph
    /// Takes a result from `detectChanges()` and a graph, and fixes the names and dependencies of the
    /// changes so they extend the graph from the leaf nodes for each app.
    ///
    /// - Parameters:
    ///   - changes: The migrations of each app, as `detectChanges()` returned them.
    ///   - graph: The graph of the migrations on disk.
    ///   - migrationName: A name for the migrations instead of the suggested one.
    ///   - initialApps: The apps without migrations for which an initial migration is wanted. The
    ///     migrations of any other app without migrations are dropped, and what depended on them
    ///     depends on the app's `__first__` migration. Django: `questioner.ask_initial`.
    /// - Returns: The migrations of each app under their final names.
    package func arrangeForGraph<Payload>(_ changes: OrderedDictionary<String, [Migration]>, _ graph: MigrationGraph<Payload>,
                                          migrationName: String? = nil,
                                          initialApps: Set<String>) -> OrderedDictionary<String, [Migration]> {
        let leaves = graph.leafNodes()
        var nameMap = [MigrationKey: MigrationKey]()
        var arranged = changes
        for (app, migrations) in changes.pairs where !migrations.isEmpty {
            // Find the app label's current leaf node
            let appLeaf = leaves.first { $0.app == app }
            // Do they want an initial migration for this app?
            if appLeaf == nil, !initialApps.contains(app) {
                // They don't.
                for migration in migrations {
                    nameMap[migration.key] = MigrationKey(app, "__first__")
                }
                arranged[app] = nil
                continue
            }
            // Work out the next number in the sequence
            var nextNumber = appLeaf.map { (Self.parseNumber($0.name) ?? 0) + 1 } ?? 1
            // Name each migration
            arranged[app] = migrations.enumerated().map { index, migration in
                let name = name(of: migration, at: index, number: nextNumber, after: appLeaf, migrationName)
                nameMap[migration.key] = MigrationKey(app, name)
                nextNumber += 1
                return migration.with {
                    if index == 0, let appLeaf {
                        $0.dependencies.append(.migration(appLeaf))
                    }
                    $0.name = name
                }
            }
        }
        // Now fix dependencies
        for (app, migrations) in arranged.pairs {
            arranged[app] = migrations.map { migration in
                migration.with {
                    $0.dependencies = $0.dependencies.map { dependency in
                        if case .migration(let key) = dependency, let renamed = nameMap[key] {
                            return .migration(renamed)
                        }
                        return dependency
                    }
                }
            }
        }
        return arranged
    }

    // Django: the naming in django.db.migrations.autodetector.MigrationAutodetector.arrange_for_graph
    /// The final name of a migration: its number, then the given name, `initial` for the first
    /// migration of an app that had none, or what the migration suggests.
    private func name(of migration: Migration, at index: Int, number: Int, after appLeaf: MigrationKey?,
                      _ migrationName: String?) -> String {
        let digits = String(number)
        let padded = String(repeating: "0", count: max(0, 4 - digits.count)) + digits
        if let migrationName {
            return "\(padded)_\(migrationName)"
        }
        if index == 0, appLeaf == nil {
            return "\(padded)_initial"
        }
        return "\(padded)_\(suggestedName(migration).prefix(100))"
    }

    // Django: django.db.migrations.migration.Migration.suggest_name
    /// Stands in for `Migration.suggestName` until the operations work package provides it.
    private func suggestedName(_ migration: Migration) -> String {
        if migration.initial == true {
            return "initial"
        }
        let fragments = migration.operationList.list.compactMap { $0.migrationNameFragment }
        return fragments.isEmpty ? "auto" : fragments.joined(separator: "_")
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._trim_to_apps
    /// Takes changes from `arrangeForGraph` and a set of app labels, and returns a modified set of
    /// changes which trims out as many migrations that are not in `appLabels` as possible. Note that
    /// some other migrations may still be present as they may be required dependencies.
    package func trimToApps(_ changes: OrderedDictionary<String, [Migration]>,
                            _ appLabels: Set<String>) -> OrderedDictionary<String, [Migration]> {
        // Gather other app dependencies in a first pass
        var appDependencies = [String: Set<String>]()
        for (app, migrations) in changes.pairs {
            for dependency in migrations.flatMap({ $0.dependencies }) {
                appDependencies[app, default: []].insert(tuple(dependency).app)
            }
        }
        var requiredApps = appLabels
        // Keep resolving till there's no change
        var oldRequiredApps: Set<String>?
        while oldRequiredApps != requiredApps {
            let current = requiredApps
            oldRequiredApps = current
            for app in current {
                requiredApps.formUnion(appDependencies[app] ?? [])
            }
        }
        // Remove all migrations that aren't needed
        var trimmed = changes
        for app in changes.keys where !requiredApps.contains(app) {
            trimmed[app] = nil
        }
        return trimmed
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.parse_number
    /// Given a migration name, tries to extract a number from the beginning of it. For a squashed
    /// migration such as `0001_squashed_0004...`, returns the second number. If no number is found,
    /// returns `nil`.
    package static func parseNumber(_ name: String) -> Int? {
        // `re.search(r".*_squashed_(\d+)", name)`: the greedy prefix finds the last marker that
        // digits follow.
        let characters = Array(name)
        let marker = Array("_squashed_")
        for start in stride(from: characters.count - marker.count, through: 0, by: -1)
        where characters[start...].starts(with: marker) {
            let digits = characters[(start + marker.count)...].prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty {
                return Int(String(digits))
            }
        }
        // `re.match(r"^\d+", name)`
        let digits = name.prefix { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
}
