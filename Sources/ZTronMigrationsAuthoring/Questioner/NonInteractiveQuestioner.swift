import SQLite
import ZTronMigrations

// Django: django.db.migrations.questioner.NonInteractiveMigrationQuestioner
/// Answers without asking anybody, the way `makemigrations --no-input` does: no renames, no
/// merges, no one-off defaults.
public struct NonInteractiveQuestioner: MigrationQuestioner {
    private let output: (any MigrationOutput)?

    /// Creates the questioner.
    ///
    /// - Parameter output: Receives the note about a field that is left without a default.
    public init(output: (any MigrationOutput)? = nil) {
        self.output = output
    }

    // Django: NonInteractiveMigrationQuestioner.ask_not_null_addition, log_lack_of_migration
    /// Gives up: a `NOT NULL` column cannot be added without a default.
    public func askNotNullAddition(_ field: String, model: String) throws -> Binding? {
        throw MigrationError.command(
            "Field '\(field)' on model '\(model)' not migrated: it is impossible to add a non-nullable field " +
                "without specifying a default.",
            exitCode: 3
        )
    }

    // Django: NonInteractiveMigrationQuestioner.ask_not_null_alteration
    /// Provides nothing, and says so.
    public func askNotNullAlteration(_ field: String, model: String) -> QuestionerDefault {
        output?.write("Field '\(field)' on model '\(model)' given a default of NOT PROVIDED and must be corrected.",
                      style: .plain, terminator: "\n")
        return .notProvided
    }

    /// `false`: a removed and an added field are two fields.
    public func askRename(_ model: String, from old: String, to new: String, kind: String) -> Bool {
        false
    }

    /// `false`: a removed and an added model are two models.
    public func askRenameModel(_ app: String, from old: String, to new: String) -> Bool {
        false
    }

    /// `false`: conflicts are reported, not merged.
    public func askMerge(_ app: String) -> Bool {
        false
    }

    /// Continues.
    public func askUniqueCallableDefaultAddition(_ field: String, model: String) {}
}
