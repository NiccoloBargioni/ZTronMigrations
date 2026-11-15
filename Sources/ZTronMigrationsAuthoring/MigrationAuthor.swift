import Foundation
import SQLite
import ZTronMigrations

extension Migrator {
    /// The development-time side of a migrator: writing, squashing and optimizing migrations.
    ///
    ///     let author = ZTronSchema.migrator
    ///         .models("ztron", ZTronSchema.tool, ZTronSchema.gallery)
    ///         .authoring()
    ///         .writing("ztron", to: migrationsDirectory, extending: "ZTronSchema")
    ///
    ///     try author.makeMigrations()
    ///
    /// - Returns: An author for this migrator's apps, models and migrations.
    public func authoring() -> MigrationAuthor {
        MigrationAuthor(self)
    }
}

/// Writes migrations: Django's `makemigrations`, `squashmigrations` and `optimizemigration`.
///
/// An author is a value built by chaining, like the migrator it comes from. Modes go in front of a
/// verb: `author.dryRun().named("add_rating").makeMigrations("ztron")`.
public struct MigrationAuthor: Sendable {
    /// The apps, their migrations and their current schema.
    package var migrator: Migrator

    /// App label to the directory its migration files live in.
    package var directories = [String: URL]()

    /// App label to the type generated code extends.
    package var namespaces = [String: String]()

    package var declarations = [DependencyDeclaration]()
    package var infersDependencies = false
    package var providers = [any OperationDependencyProvider]()

    /// Who answers the autodetector's questions; `nil` means the non-interactive questioner.
    package var questioner: (any MigrationQuestioner)?

    /// Where files go; `nil` means the directories given to `writing(_:to:extending:)`.
    package var fileStore: (any MigrationFiles)?

    package var output: (any MigrationOutput)?
    package var verbosity = 0
    package var migrationName: String?
    package var isDryRun = false
    package var isEmpty = false
    package var merges = false
    package var updates = false
    package var includesHeader = true
    package var optimizes = true

    package init(_ migrator: Migrator) {
        self.migrator = migrator
    }

    package func with(_ change: (inout MigrationAuthor) -> Void) -> MigrationAuthor {
        var copy = self
        change(&copy)
        return copy
    }
}

// MARK: - Where and how

extension MigrationAuthor {
    /// States where an app's migration files live and which type they extend.
    ///
    /// Each migration is written as `<name>.swift` holding `extension <type> { static let ... }`, and
    /// `Migrations.swift` in the same directory lists them in order.
    ///
    /// - Parameters:
    ///   - app: The label of the app.
    ///   - directory: The directory of the app's migration files.
    ///   - type: The name of the type the generated constants are added to, for example `ZTronSchema`.
    /// - Returns: A copy of the author.
    public func writing(_ app: String, to directory: URL, extending type: String) -> MigrationAuthor {
        with {
            $0.directories[app] = directory
            $0.namespaces[app] = type
        }
    }

    /// Replaces the file system with another store, for example `MemoryFiles` in a test.
    ///
    /// - Parameter files: Where generated files go.
    /// - Returns: A copy of the author.
    public func files(_ files: any MigrationFiles) -> MigrationAuthor {
        with { $0.fileStore = files }
    }

    /// Chooses who answers the autodetector's questions. Without it nobody is asked, as with `--no-input`.
    ///
    /// - Parameter questioner: For example `InteractiveQuestioner()`.
    /// - Returns: A copy of the author.
    public func questioner(_ questioner: any MigrationQuestioner) -> MigrationAuthor {
        with { $0.questioner = questioner }
    }

    /// Prints what Django's authoring commands print.
    ///
    /// - Parameters:
    ///   - output: Where the text goes.
    ///   - verbosity: `0` prints nothing, `1` what `manage.py` prints by default, `2` and `3` more.
    /// - Returns: A copy of the author.
    public func output(_ output: any MigrationOutput, verbosity: Int = 1) -> MigrationAuthor {
        with {
            $0.output = output
            $0.verbosity = verbosity
        }
    }
}

// MARK: - Dependencies

extension MigrationAuthor {
    /// States that a model needs another model to exist first, for example because a trigger or a
    /// foreign key constraint of it refers to the other.
    ///
    /// - Parameters:
    ///   - app: The label of the dependent model's app.
    ///   - model: The dependent model.
    ///   - otherApp: The label of the needed model's app.
    ///   - otherModel: The needed model.
    /// - Returns: A copy of the author.
    public func depending(_ app: String, _ model: String, on otherApp: String, _ otherModel: String) -> MigrationAuthor {
        with { $0.declarations.append(.model(ModelKey(app, model), needs: ModelKey(otherApp, otherModel))) }
    }

    /// States that a field needs another model to exist first.
    ///
    /// - Parameters:
    ///   - app: The label of the field's app.
    ///   - model: The field's model.
    ///   - field: The field.
    ///   - otherApp: The label of the needed model's app.
    ///   - otherModel: The needed model.
    /// - Returns: A copy of the author.
    public func depending(_ app: String, _ model: String, field: String, on otherApp: String,
                          _ otherModel: String) -> MigrationAuthor {
        with {
            $0.declarations.append(.field(ModelKey(app, model), field: field, needs: ModelKey(otherApp, otherModel)))
        }
    }

    /// Adds a dependency on a migration to whatever is generated for an app.
    ///
    /// - Parameters:
    ///   - app: The label of the app whose new migrations get the dependency.
    ///   - otherApp: The label of the needed migration's app.
    ///   - name: The name of the needed migration.
    /// - Returns: A copy of the author.
    public func depending(_ app: String, onMigration otherApp: String, _ name: String) -> MigrationAuthor {
        with { $0.declarations.append(.migration(app: app, needs: MigrationKey(otherApp, name))) }
    }

    /// Derives dependencies from the relations the models declare, as Django does. Declarations made
    /// with `depending(...)` stay in force and are still needed for what the models cannot show:
    /// trigger bodies, views and raw SQL.
    ///
    /// - Returns: A copy of the author.
    public func inferringDependencies() -> MigrationAuthor {
        with { $0.infersDependencies = true }
    }

    /// Adds another source of dependencies.
    package func dependencies(_ provider: any OperationDependencyProvider) -> MigrationAuthor {
        with { $0.providers.append(provider) }
    }
}

// MARK: - Modes

extension MigrationAuthor {
    /// Names the migration that is written. Django: `--name`, and `--squashed-name` for `squash`.
    ///
    /// - Parameter name: The name without its number, for example `add_rating`.
    /// - Returns: A copy of the author.
    public func named(_ name: String) -> MigrationAuthor {
        with { $0.migrationName = name }
    }

    /// Reports what would be written without writing it. Django: `--dry-run`.
    ///
    /// - Returns: A copy of the author.
    public func dryRun() -> MigrationAuthor {
        with { $0.isDryRun = true }
    }

    /// Writes a migration without operations, to be filled in by hand. Django: `--empty`.
    ///
    /// - Returns: A copy of the author.
    public func empty() -> MigrationAuthor {
        with { $0.isEmpty = true }
    }

    /// Resolves conflicting leaf migrations with a merge migration. Django: `--merge`.
    ///
    /// - Returns: A copy of the author.
    public func merging() -> MigrationAuthor {
        with { $0.merges = true }
    }

    /// Folds the changes into the app's latest migration instead of adding one. Django: `--update`.
    ///
    /// - Returns: A copy of the author.
    public func updating() -> MigrationAuthor {
        with { $0.updates = true }
    }

    /// Leaves the "Generated by" comment out of written files. Django: `--no-header`.
    ///
    /// - Returns: A copy of the author.
    public func withoutHeader() -> MigrationAuthor {
        with { $0.includesHeader = false }
    }

    /// Keeps the operations of a squash as they are. Django: `--no-optimize`.
    ///
    /// - Returns: A copy of the author.
    public func withoutOptimizing() -> MigrationAuthor {
        with { $0.optimizes = false }
    }
}

// MARK: - Verbs

// The bodies are provided by the authoring command work package; until then every verb reports that.
extension MigrationAuthor {
    private var pending: MigrationError {
        .notSupported("This verb is not implemented yet.")
    }

    /// Writes the migrations that bring the registered history up to the declared models.
    /// Django: `makemigrations`.
    ///
    /// - Parameters:
    ///   - db: A database to check the history of for consistency first, as Django does. Optional.
    ///   - apps: The apps to write migrations for; all of them when empty.
    /// - Returns: The keys of the migrations that were written, or would be with `dryRun()`.
    /// - Throws: `MigrationError.command` for a conflict, an unknown app, or output that does not apply.
    @discardableResult
    public func makeMigrations(checking db: Connection? = nil, _ apps: String...) throws -> [MigrationKey] {
        throw pending
    }

    /// Whether the declared models differ from what the migrations produce. Django: `makemigrations --check`.
    ///
    /// - Parameter apps: The apps to look at; all of them when empty.
    /// - Returns: `true` when `makeMigrations` would write something.
    /// - Throws: `MigrationError.command` for a conflict or an unknown app.
    public func hasChanges(_ apps: String...) throws -> Bool {
        throw pending
    }

    /// Writes one migration that replaces a run of an app's migrations. Django: `squashmigrations`.
    ///
    /// - Parameters:
    ///   - app: The label of the app.
    ///   - start: The first migration to squash, by name or unique prefix. `nil` starts at the app's first.
    ///   - end: The last migration to squash, by name or unique prefix.
    /// - Returns: The key of the squash migration.
    /// - Throws: `MigrationError.command` when the migrations cannot be found or squashed.
    @discardableResult
    public func squash(_ app: String, from start: String? = nil, through end: String) throws -> MigrationKey {
        guard let key = try performSquash(app, from: start, through: end) else {
            throw MigrationError.command("Cancelled.")
        }
        return key
    }

    /// Rewrites a migration with its operations optimized. Django: `optimizemigration`.
    ///
    /// - Parameters:
    ///   - app: The label of the app.
    ///   - name: The migration, by name or unique prefix.
    /// - Returns: `true` when the migration could be optimized. With `dryRun()` nothing is written,
    ///   which is `optimizemigration --check`.
    /// - Throws: `MigrationError.command` when the migration cannot be found.
    @discardableResult
    public func optimize(_ app: String, _ name: String) throws -> Bool {
        try performOptimize(app, name)
    }

    /// Applies every registered migration to an in-memory database, so that a unit test catches a
    /// migration that does not apply before a device does.
    ///
    /// - Throws: The error of the first migration that fails.
    public func rehearse() throws {
        try migrator.migrate(Connection())
    }

    /// Runs one of Django's commands with Django's arguments: `migrate`, `showmigrations`,
    /// `sqlmigrate`, `makemigrations`, `squashmigrations`, `optimizemigration`.
    ///
    ///     exit(author.commandLine(CommandLine.arguments, databases: ["default": db]))
    ///
    /// - Parameters:
    ///   - arguments: The process arguments, program name first.
    ///   - databases: Alias to connection; `--database` picks one, `default` otherwise.
    /// - Returns: The exit code: 0 for success, and Django's codes otherwise.
    public func commandLine(_ arguments: [String], databases: [String: Connection]) -> Int32 {
        2
    }
}
