import Foundation

// MARK: - Running

extension Migration {
    // Django: django.db.migrations.migration.Migration.apply
    /// Applies the migration to a database, operation by operation, in forwards order.
    ///
    /// - Parameters:
    ///   - state: The state of every migration before this one.
    ///   - editor: The schema editor of a live database, or one that collects SQL.
    ///   - collectSQL: `true` to also write the comment lines `sqlmigrate` prints around each
    ///     operation into the editor's collected SQL.
    /// - Returns: The state after the migration, for the migration that follows.
    /// - Throws: Whatever an operation throws. What has run so far is undone by whoever owns the
    ///   transaction: the editor's session for an atomic migration.
    package func apply(_ state: ProjectState, _ editor: SchemaEditor, collectSQL: Bool = false) throws -> ProjectState {
        var projectState = state
        for operation in operationList.list {
            var collectedBefore: Int?
            if collectSQL {
                // If this operation cannot be represented as SQL, place a comment there instead.
                guard introduce(operation, editor) else {
                    continue
                }
                collectedBefore = editor.collectedSQL.count
            }
            // Save the state before the operation has run.
            let oldState = projectState
            try operation.stateForwards(appLabel, &projectState)
            try perform(operation, editor) {
                try operation.databaseForwards(appLabel, editor, from: oldState, to: projectState)
            }
            if collectedBefore == editor.collectedSQL.count {
                editor.collectedSQL.append("-- (no-op)")
            }
        }
        return projectState
    }

    // Django: django.db.migrations.migration.Migration.unapply
    /// Unapplies the migration: its operations run backwards, in reverse order.
    ///
    /// It has two phases. First the states from right before the first operation until right after
    /// the last one are computed. Then the operations run in reverse order, each between the two
    /// states that surround it.
    ///
    /// - Parameters:
    ///   - state: The state of every migration before this one.
    ///   - editor: The schema editor of a live database, or one that collects SQL.
    ///   - collectSQL: `true` to also write the comment lines `sqlmigrate` prints around each
    ///     operation into the editor's collected SQL.
    /// - Returns: `state`, which is the state the database is in afterwards.
    /// - Throws: `MigrationError.irreversible` before anything runs when an operation cannot be
    ///   reversed, and whatever an operation throws.
    package func unapply(_ state: ProjectState, _ editor: SchemaEditor, collectSQL: Bool = false) throws -> ProjectState {
        // Construct all the intermediate states we need for a reverse migration.
        var toRun = [(operation: any MigrationOperation, toState: ProjectState, fromState: ProjectState)]()
        var newState = state
        // Phase 1
        for operation in operationList.list {
            // If it's irreversible, error out.
            guard operation.reversible else {
                throw MigrationError.irreversible("Operation \(operation) in \(self) is not reversible")
            }
            let oldState = newState
            try operation.stateForwards(appLabel, &newState)
            toRun.insert((operation, oldState, newState), at: 0)
        }
        // Phase 2
        for (operation, toState, fromState) in toRun {
            var collectedBefore: Int?
            if collectSQL {
                guard introduce(operation, editor) else {
                    continue
                }
                collectedBefore = editor.collectedSQL.count
            }
            try perform(operation, editor) {
                try operation.databaseBackwards(appLabel, editor, from: fromState, to: toState)
            }
            if collectedBefore == editor.collectedSQL.count {
                editor.collectedSQL.append("-- (no-op)")
            }
        }
        return state
    }

    /// Writes the comment that introduces an operation in collected SQL.
    ///
    /// - Returns: `false` for an operation that cannot be written as SQL. It gets a comment that
    ///   says so and is skipped, state effect included, as in Django.
    private func introduce(_ operation: any MigrationOperation, _ editor: SchemaEditor) -> Bool {
        editor.collectedSQL += ["--", "-- \(operation.describe())", "--"]
        guard operation.reducesToSQL else {
            editor.collectedSQL.append("-- THIS OPERATION CANNOT BE WRITTEN AS SQL")
            return false
        }
        return true
    }

    // Django: the `atomic_operation` rule of Migration.apply and Migration.unapply
    /// Runs the database side of one operation, in a transaction of its own when the operation asks
    /// for one, or follows an atomic migration, and the editor's session is not a transaction already.
    private func perform(_ operation: any MigrationOperation, _ editor: SchemaEditor,
                         _ body: () throws -> Void) throws {
        let atomicOperation = operation.atomic == true || (atomic && operation.atomic != false)
        if !editor.atomicMigration && atomicOperation {
            // Force a transaction on an atomic operation inside a non-atomic migration.
            try editor.atomically(body)
        } else {
            try body()
        }
    }
}

// MARK: - Naming

extension Migration {
    // Django: django.db.migrations.migration.Migration.suggest_name
    /// Suggests a name for what the migration's operations do, without its number.
    ///
    /// Names are not guaranteed to be unique. The fallback contains the time, to make a clash between
    /// two branches unlikely.
    ///
    /// - Parameters:
    ///   - now: The time the fallback name `auto_<timestamp>` is made from.
    ///   - timeZone: The time zone the timestamp is written in. Django uses local time.
    /// - Returns: `initial`, the name fragments of the operations joined by `_`, or `auto_<timestamp>`
    ///   when an operation has no fragment.
    package func suggestName(now: Date, timeZone: TimeZone = .current) -> String {
        if initial == true {
            return "initial"
        }
        let operations = operationList.list
        let fragments = operations.compactMap(\.migrationNameFragment).filter { !$0.isEmpty }.map(Self.wordsOnly)
        if fragments.isEmpty || fragments.count != operations.count {
            return "auto_\(Self.nameTimestamp(now, timeZone: timeZone))"
        }
        var name = fragments[0]
        for fragment in fragments.dropFirst() {
            let newName = "\(name)_\(fragment)"
            if newName.unicodeScalars.count > 52 {
                name = "\(name)_and_more"
                break
            }
            name = newName
        }
        return name
    }

    // Django: django.db.migrations.utils.get_migration_name_timestamp
    /// The time as `yyyyMMdd_HHmm`, the form a generated migration name carries.
    package static func nameTimestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmm"
        return formatter.string(from: date)
    }

    /// Python: `re.sub(r"\W+", "_", name)`. Every run of characters that are not letters, digits or
    /// underscores becomes one underscore.
    private static func wordsOnly(_ name: String) -> String {
        var result = ""
        var inRun = false
        for character in name {
            if character.isLetter || character.isNumber || character == "_" {
                result.append(character)
                inRun = false
            } else if !inRun {
                result.append("_")
                inRun = true
            }
        }
        return result
    }
}
