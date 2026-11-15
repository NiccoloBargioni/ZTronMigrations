import SQLite
import ZTronMigrations

// Django: django.db.migrations.questioner.MigrationQuestioner
/// Answers the questions the autodetector cannot answer from the two schemas alone: the boundary
/// between `makeMigrations` and whoever decides.
///
/// `NonInteractiveQuestioner` (the default) answers the way `makemigrations --no-input` does,
/// `InteractiveQuestioner` asks on a terminal, and a test conforms a type of its own.
public protocol MigrationQuestioner: Sendable {
    /// The value existing rows get in a new `NOT NULL` column that declares no default.
    ///
    /// - Parameters:
    ///   - field: The name of the field.
    ///   - model: The name of the model.
    /// - Returns: The one-off default; it is not kept on the column.
    /// - Throws: `MigrationError.command` to give up, with exit code 3 as Django.
    func askNotNullAddition(_ field: String, model: String) throws -> Binding?

    /// What happens to rows that hold `NULL` in a column that becomes `NOT NULL` without a default.
    ///
    /// - Parameters:
    ///   - field: The name of the field.
    ///   - model: The name of the model.
    /// - Returns: A one-off default, or `.notProvided` to leave the rows to the migration's author.
    /// - Throws: `MigrationError.command` to give up, with exit code 3 as Django.
    func askNotNullAlteration(_ field: String, model: String) throws -> QuestionerDefault

    /// Whether a field that disappeared and one that appeared are one field that was renamed.
    ///
    /// - Parameters:
    ///   - model: The name of the model.
    ///   - old: The name of the field that disappeared.
    ///   - new: The name of the field that appeared.
    ///   - kind: What kind of field it is, for example `CharField`.
    func askRename(_ model: String, from old: String, to new: String, kind: String) -> Bool

    /// Whether a model that disappeared and one that appeared are one model that was renamed.
    ///
    /// - Parameters:
    ///   - app: The label of the app both belong to.
    ///   - old: The name of the model that disappeared.
    ///   - new: The name of the model that appeared.
    func askRenameModel(_ app: String, from old: String, to new: String) -> Bool

    /// Whether the conflicting leaf migrations of an app should be merged.
    ///
    /// - Parameter app: The label of the app.
    func askMerge(_ app: String) -> Bool

    /// Called for a new unique field whose default is computed: every existing row would get the same value.
    ///
    /// - Parameters:
    ///   - field: The name of the field.
    ///   - model: The name of the model.
    /// - Throws: `MigrationError.command` to give up, with exit code 3 as Django.
    func askUniqueCallableDefaultAddition(_ field: String, model: String) throws
}

/// The answer to a question about a one-off default.
public enum QuestionerDefault: Sendable {
    /// Use this value for existing rows, once.
    case value(Binding?)

    /// Provide nothing. Django: `NOT_PROVIDED`, "ignore for now".
    case notProvided
}

// Django: the `if not self.dry_run:` guards of InteractiveMigrationQuestioner
/// What a questioner becomes under `dryRun()`: nobody is asked for a default, because nothing is
/// written; questions about renames and merges still reach the wrapped questioner.
package struct DryRunQuestioner: MigrationQuestioner {
    package let wrapped: any MigrationQuestioner

    package init(_ wrapped: any MigrationQuestioner) {
        self.wrapped = wrapped
    }

    package func askNotNullAddition(_ field: String, model: String) -> Binding? {
        nil
    }

    package func askNotNullAlteration(_ field: String, model: String) -> QuestionerDefault {
        .value(nil)
    }

    package func askRename(_ model: String, from old: String, to new: String, kind: String) -> Bool {
        wrapped.askRename(model, from: old, to: new, kind: kind)
    }

    package func askRenameModel(_ app: String, from old: String, to new: String) -> Bool {
        wrapped.askRenameModel(app, from: old, to: new)
    }

    package func askMerge(_ app: String) -> Bool {
        wrapped.askMerge(app)
    }

    package func askUniqueCallableDefaultAddition(_ field: String, model: String) {}
}
