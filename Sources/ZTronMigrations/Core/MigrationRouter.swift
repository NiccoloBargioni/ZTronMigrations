// Django: the `allow_migrate` method of a database router
/// Decides which models are migrated on which database.
///
/// Conform a type to it and hand it to `Migrator.router(_:)` when one schema is spread over several
/// database files.
public protocol MigrationRouter: Sendable {
    /// Whether a model, or an operation with hints, may be migrated on a database.
    ///
    /// - Parameters:
    ///   - database: The alias given to `Migrator.databaseAlias(_:)`.
    ///   - app: The label of the app.
    ///   - model: The model's name in lower case; for a `runSQL` or `runSwift` operation its
    ///     `model_name` hint; `nil` otherwise.
    ///   - hints: The hints of a `runSQL` or `runSwift` operation.
    /// - Returns: `true` or `false` to decide, `nil` to leave the decision to the next router.
    func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool?
}

// Django: django.db.utils.ConnectionRouter.allow_migrate, allow_migrate_model and Options.can_migrate
/// The routers of a migrator, asked in order, together with the facts they decide on.
package struct MigrationRouting: Sendable {
    /// The alias of the database being migrated.
    package var alias: String

    package var routers: [any MigrationRouter]

    /// Setting name to `"app.Model"`: which model fills each swappable slot.
    package var swappables: [String: String]

    package init(alias: String = "default", routers: [any MigrationRouter] = [], swappables: [String: String] = [:]) {
        self.alias = alias
        self.routers = routers
        self.swappables = swappables
    }

    /// The first opinion among the routers, or `true` when none has one.
    package func allowMigrate(app: String, model: String? = nil, hints: [String: String] = [:]) -> Bool {
        // Django passes the hints as keyword arguments, so a `model_name` hint is the model argument.
        let model = model ?? hints["model_name"]
        for router in routers {
            if let allowed = router.allowMigrate(database: alias, app: app, model: model, hints: hints) {
                return allowed
            }
        }
        return true
    }

    // Django: django.db.models.options.Options.swapped
    /// The model that replaces `model`, when its swappable setting names another one. An empty
    /// setting names none, as in Django.
    package func swapped(_ model: Model) -> String? {
        guard let setting = model.swappable, let replacement = swappables[setting], !replacement.isEmpty else {
            return nil
        }
        let key = resolveRelation(replacement, app: model.appLabel, model: model.name)
        return key == model.key ? nil : replacement
    }

    // Django: django.db.migrations.operations.base.Operation.allow_migrate_model
    /// Whether a model's table is touched at all: not when it is unmanaged, swapped out, or routed elsewhere.
    package func allowMigrateModel(_ model: Model) -> Bool {
        guard model.managed, swapped(model) == nil else {
            return false
        }
        return allowMigrate(app: model.appLabel, model: model.nameLower)
    }
}
