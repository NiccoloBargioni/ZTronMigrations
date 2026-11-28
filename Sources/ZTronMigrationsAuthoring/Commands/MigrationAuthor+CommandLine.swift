import Foundation
import SQLite
import ZTronMigrations

// Django: django.core.management.base.BaseCommand.run_from_argv, and the `handle` of each command
extension MigrationAuthor {
    /// Runs one command line and reports like `manage.py`: output to `console`, a `CommandError` as
    /// one line on its error stream, and the exit code as the result.
    ///
    /// - Parameters:
    ///   - arguments: The process arguments, program name first.
    ///   - databases: Alias to connection.
    ///   - console: Where output goes; `nil` writes to the terminal, coloured as the flags say.
    ///   - prompt: The terminal that questions are asked on.
    func runCommandLine(_ arguments: [String], databases: [String: Connection], console: (any MigrationOutput)? = nil,
                        prompt: any PromptIO = TerminalPrompt()) -> Int32 {
        let fallback = console ?? ConsoleOutput()
        // Django: django.core.management.ManagementUtility.execute and fetch_command, which answer
        // before any command parses its arguments: no command is `help`, and an unknown one exits with 1.
        let rest = Array(arguments.dropFirst())
        let asksForHelp = rest.isEmpty || rest.first == "help" || rest == ["--help"] || rest == ["-h"]
        let named = rest.first == "help" ? rest.dropFirst().first : (asksForHelp ? nil : rest.first)
        if let named, !CommandLineParser.commands.contains(named) {
            let program = arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "manage.py"
            fallback.write("Unknown command: \(pythonRepr(named))\nType '\(program) help' for usage.", style: .error,
                           terminator: "\n")
            return 1
        }
        if asksForHelp {
            fallback.write(CommandLineParser.help(named ?? ""), style: .plain, terminator: "")
            return 0
        }
        do {
            let command = try CommandLineParser.parse(rest)
            let colours: Bool? = command.has("force-color") ? true : (command.has("no-color") ? false : nil)
            // With `--scriptable` the log goes to the error stream, and Django removes that stream's style.
            let output = console ?? ConsoleOutput(coloured: command.has("scriptable") ? false : colours)
            if command.has("help") {
                output.write(CommandLineParser.help(command.name), style: .plain, terminator: "")
                return 0
            }
            return try dispatch(command, databases, output, prompt)
        } catch MigrationError.command(let message, let exitCode) {
            if !message.isEmpty {
                fallback.write(exitCode == 2 ? message : "CommandError: \(message)", style: .error, terminator: "\n")
            }
            return exitCode
        } catch {
            fallback.write("\(type(of: error)): \(error)", style: .error, terminator: "\n")
            return 1
        }
    }

    private func dispatch(_ command: ParsedCommand, _ databases: [String: Connection], _ output: any MigrationOutput,
                          _ prompt: any PromptIO) throws -> Int32 {
        switch command.name {
        case "migrate":
            return try migrate(command, try database(command, databases), output)
        case "showmigrations":
            return try showMigrations(command, try database(command, databases), output)
        case "sqlmigrate":
            return try sqlMigrate(command, try database(command, databases), output)
        case "makemigrations":
            return try makeMigrations(command, databases["default"], output, prompt)
        case "squashmigrations":
            return try squashMigrations(command, output, prompt)
        default:
            return try optimizeMigration(command, output)
        }
    }

    /// The connection `--database` names.
    private func database(_ command: ParsedCommand, _ databases: [String: Connection]) throws -> Connection {
        let alias = command.values["database"] ?? "default"
        guard let connection = databases[alias] else {
            throw MigrationError.command("The connection '\(alias)' doesn't exist.")
        }
        return connection
    }

    /// The migrator a command works with: its alias and output set from the command line, and the
    /// hint about unmigrated changes switched on.
    private func commandMigrator(_ command: ParsedCommand, _ output: any MigrationOutput) -> Migrator {
        migrator.databaseAlias(command.values["database"] ?? "default").output(output, verbosity: command.verbosity)
            .with { $0.changeDetector = changeDetector }
    }

    // Django: django.core.management.commands.migrate.Command.handle, the flags
    private func migrate(_ command: ParsedCommand, _ db: Connection, _ output: any MigrationOutput) throws -> Int32 {
        var migrator = commandMigrator(command, output)
        if command.has("fake") {
            migrator = migrator.fake()
        }
        if command.has("fake-initial") {
            migrator = migrator.fakeInitial()
        }
        if command.has("run-syncdb") {
            migrator = migrator.syncingUnmigrated()
        }
        let app = command.positionals.first
        let name = command.positionals.dropFirst().first
        if command.has("prune") {
            guard let app else {
                throw MigrationError.command("Migrations can be pruned only when an app is specified.")
            }
            try migrator.prune(db, app)
            return 0
        }
        if command.has("plan") || command.has("check") {
            // `--check` alone says nothing; `--plan` prints at any verbosity.
            let quiet = command.has("plan") ? migrator : migrator.output(output, verbosity: -1)
            let plan = try app.map { try quiet.plan(db, $0, to: name) } ?? quiet.plan(db)
            return command.has("check") && !plan.isEmpty ? 1 : 0
        }
        _ = try app.map { try migrator.migrate(db, $0, to: name) } ?? migrator.migrate(db)
        return 0
    }

    // Django: django.core.management.commands.showmigrations.Command.handle
    private func showMigrations(_ command: ParsedCommand, _ db: Connection,
                                _ output: any MigrationOutput) throws -> Int32 {
        let migrator = commandMigrator(command, output)
        let text = try command.has("plan")
            ? migrator.planText(db, command.positionals)
            : migrator.listText(db, command.positionals)
        output.write(text, style: .plain, terminator: "")
        return 0
    }

    // Django: django.core.management.commands.sqlmigrate.Command.handle
    private func sqlMigrate(_ command: ParsedCommand, _ db: Connection, _ output: any MigrationOutput) throws -> Int32 {
        let text = try commandMigrator(command, output).sql(db, command.positionals[0], command.positionals[1],
                                                            backwards: command.has("backwards"))
        if !text.isEmpty {
            output.write(text, style: .plain, terminator: "\n")
        }
        return 0
    }

    /// The author a command works with: its output and modes set from the command line.
    private func commandAuthor(_ command: ParsedCommand, _ output: any MigrationOutput) -> MigrationAuthor {
        with {
            $0.output = output
            $0.verbosity = command.verbosity
            $0.includesHeader = $0.includesHeader && !command.has("no-header")
        }
    }

    // Django: django.core.management.commands.makemigrations.Command.handle, the flags
    private func makeMigrations(_ command: ParsedCommand, _ db: Connection?, _ output: any MigrationOutput,
                                _ prompt: any PromptIO) throws -> Int32 {
        // `--scriptable` diverts log output and input prompts to the error stream, writing only the
        // paths of generated migration files to the output.
        let scriptable = command.has("scriptable")
        let log: any MigrationOutput = scriptable ? DivertedOutput(wrapped: output) : output
        var author = commandAuthor(command, log).with {
            // `--check` implies `--dry-run`.
            $0.isDryRun = $0.isDryRun || command.has("dry-run") || command.has("check")
            $0.merges = $0.merges || command.has("merge")
            $0.isEmpty = $0.isEmpty || command.has("empty")
            $0.updates = $0.updates || command.has("update")
            $0.migrationName = command.values["name"] ?? $0.migrationName
        }
        let asks = author.questioner == nil && !command.has("no-input")
        if author.questioner == nil {
            author.questioner = asks
                ? InteractiveQuestioner(scriptable ? DivertedPrompt(wrapped: prompt, output: log) : prompt)
                : NonInteractiveQuestioner(output: log)
        }
        do {
            let result = try author.runMakeMigrations(checking: db, command.positionals)
            // Django prints a path where it describes the migration, and that of a merge migration
            // where it was written.
            if scriptable, command.verbosity >= 1, !(author.merges && author.isDryRun) {
                for key in result.written {
                    output.write(author.store.location(of: key.name + ".swift", app: key.app), style: .plain,
                                 terminator: "\n")
                }
            }
            return command.has("check") && result.hasChanges ? 1 : 0
        } catch MigrationError.command(let message, exitCode: 3) {
            // Django's questioners end the command themselves: the one that asks nobody logs why
            // first, the one that asks was told to quit.
            if !asks, command.verbosity > 0 {
                log.write(message, style: .plain, terminator: "\n")
            }
            return 3
        } catch MigrationError.command("Cancelled.", exitCode: 1) where asks {
            return 1
        }
    }

    // Django: django.core.management.commands.squashmigrations.Command.handle, the flags and the question
    private func squashMigrations(_ command: ParsedCommand, _ output: any MigrationOutput,
                                  _ prompt: any PromptIO) throws -> Int32 {
        let author = commandAuthor(command, output).with {
            $0.optimizes = $0.optimizes && !command.has("no-optimize")
            $0.migrationName = command.values["squashed-name"] ?? $0.migrationName
        }
        let positionals = command.positionals
        let start = positionals.count == 3 ? positionals[1] : nil
        let candidates = try author.squashCandidates(positionals[0], from: start, through: positionals[positionals.count - 1],
                                                     asks: !command.has("no-input"))
        if !command.has("no-input") {
            var answer: String?
            repeat {
                prompt.write("Do you wish to proceed? [y/N] ")
                answer = prompt.readLine()?.prefix(1).lowercased()
            } while answer.map { !$0.isEmpty && $0 != "y" && $0 != "n" } ?? false
            if answer != "y" {
                return 0
            }
        }
        _ = try author.performSquash(candidates)
        return 0
    }

    // Django: django.core.management.commands.optimizemigration.Command.handle
    private func optimizeMigration(_ command: ParsedCommand, _ output: any MigrationOutput) throws -> Int32 {
        let author = commandAuthor(command, output).with { $0.isDryRun = $0.isDryRun || command.has("check") }
        let optimized = try author.performOptimize(command.positionals[0], command.positionals[1])
        return command.has("check") && optimized ? 1 : 0
    }
}

/// Sends everything to the error stream. Django: the `log_output` of `makemigrations --scriptable`.
private struct DivertedOutput: MigrationOutput {
    let wrapped: any MigrationOutput

    func write(_ text: String, style: OutputStyle, terminator: String) {
        wrapped.write(text, style: .error, terminator: terminator)
    }
}

/// Shows prompts on the error stream. Django: the `prompt_output` of `makemigrations --scriptable`.
private struct DivertedPrompt: PromptIO {
    let wrapped: any PromptIO
    let output: any MigrationOutput

    func write(_ text: String) {
        output.write(text, style: .error, terminator: "")
    }

    func readLine() -> String? {
        wrapped.readLine()
    }
}
