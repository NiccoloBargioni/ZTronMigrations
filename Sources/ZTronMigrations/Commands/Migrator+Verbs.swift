import SQLite

// The verbs of a migrator: what Django's `migrate`, `showmigrations` and `sqlmigrate` commands do.

extension Migrator {
    /// Applies every migration that is not applied yet. Django: `migrate`.
    ///
    /// - Parameter db: The database to migrate. Call outside `Connection.transaction`.
    /// - Returns: The steps that ran, in order. Empty when the database was up to date.
    /// - Throws: `MigrationError`, or the `SQLite.Result` of a failing statement. A failing atomic
    ///   migration leaves schema, rows and history as they were before it.
    @discardableResult
    public func migrate(_ db: Connection) throws -> [MigrationStep] {
        try performMigrate(db, app: nil, name: nil, planOnly: false)
    }

    /// Brings one app to a migration, applying or unapplying as needed. Django: `migrate app [name]`.
    ///
    /// - Parameters:
    ///   - db: The database to migrate. Call outside `Connection.transaction`.
    ///   - app: The label of the app.
    ///   - name: The migration to end at: its name, a unique prefix of it, or `zero` to unapply
    ///     everything. `nil` means the app's latest migration.
    /// - Returns: The steps that ran, in order.
    /// - Throws: `MigrationError`, or the `SQLite.Result` of a failing statement.
    @discardableResult
    public func migrate(_ db: Connection, _ app: String, to name: String? = nil) throws -> [MigrationStep] {
        try performMigrate(db, app: app, name: name, planOnly: false)
    }

    /// The steps `migrate(_:)` would run, without running them. Django: `migrate --plan`.
    ///
    /// An empty plan means the database is up to date, which is what `migrate --check` tests.
    ///
    /// - Parameter db: The database to inspect.
    /// - Returns: The steps, in order.
    /// - Throws: `MigrationError` for inconsistent declarations or history.
    public func plan(_ db: Connection) throws -> [MigrationStep] {
        try performMigrate(db, app: nil, name: nil, planOnly: true)
    }

    /// The steps `migrate(_:_:to:)` would run, without running them. Django: `migrate app [name] --plan`.
    ///
    /// - Parameters:
    ///   - db: The database to inspect.
    ///   - app: The label of the app.
    ///   - name: The migration to end at, as for `migrate(_:_:to:)`.
    /// - Returns: The steps, in order.
    /// - Throws: `MigrationError` for inconsistent declarations or history.
    public func plan(_ db: Connection, _ app: String, to name: String? = nil) throws -> [MigrationStep] {
        try performMigrate(db, app: app, name: name, planOnly: true)
    }

    /// Deletes the history rows of an app's migrations that are no longer registered.
    /// Django: `migrate app --prune`.
    ///
    /// - Parameters:
    ///   - db: The database whose history is pruned.
    ///   - app: The label of the app.
    /// - Returns: The keys whose rows were deleted. Empty when a squash still has to be recorded
    ///   first, which is written to the output as Django writes it.
    /// - Throws: `MigrationError` for inconsistent declarations or history.
    @discardableResult
    public func prune(_ db: Connection, _ app: String) throws -> [MigrationKey] {
        try performPrune(db, app)
    }

    /// Every registered migration with its applied state: apps in alphabetical order, as
    /// `showmigrations --list` shows them, and each app's migrations from oldest to newest.
    ///
    /// - Parameter db: The database to inspect.
    /// - Returns: One status per migration.
    /// - Throws: `MigrationError` for inconsistent declarations.
    public func status(_ db: Connection) throws -> [MigrationStatus] {
        try listStatuses(db, []).flatMap(\.statuses)
    }

    /// The text of `showmigrations --list`.
    ///
    /// - Parameters:
    ///   - db: The database to inspect.
    ///   - apps: The apps to show; all of them when empty.
    /// - Returns: The listing, one line per migration under a line per app.
    /// - Throws: `MigrationError.command` for an unknown app label, and `MigrationError` for
    ///   inconsistent declarations.
    public func show(_ db: Connection, _ apps: String...) throws -> String {
        try listText(db, apps)
    }

    /// The text of `showmigrations --plan`.
    ///
    /// - Parameters:
    ///   - db: The database to inspect.
    ///   - apps: The apps whose migrations the plan must reach; all of them when empty.
    /// - Returns: The plan, one line per migration in the order they would be applied.
    /// - Throws: `MigrationError.command` for an unknown app label, and `MigrationError` for
    ///   inconsistent declarations.
    public func showPlan(_ db: Connection, _ apps: String...) throws -> String {
        try planText(db, apps)
    }

    /// The SQL a migration runs, without running it. Django: `sqlmigrate`.
    ///
    /// - Parameters:
    ///   - db: A database with the schema the migration starts from; nothing is changed.
    ///   - app: The label of the app.
    ///   - name: The migration's name, or a unique prefix of it.
    ///   - backwards: `true` for the SQL that unapplies the migration.
    /// - Returns: The statements, each on its own line, with Django's comment lines.
    /// - Throws: `MigrationError.command` for an unknown or ambiguous migration.
    public func sql(_ db: Connection, _ app: String, _ name: String, backwards: Bool = false) throws -> String {
        try sqlText(db, app, name, backwards: backwards)
    }
}
