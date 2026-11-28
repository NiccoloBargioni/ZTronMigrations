import ZTronMigrations

/// The arguments of one command line, taken apart.
package struct ParsedCommand: Equatable, Sendable {
    /// The command: `migrate`, `showmigrations`, `sqlmigrate`, `makemigrations`, `squashmigrations`
    /// or `optimizemigration`.
    package var name: String

    /// The arguments that are not options, in order.
    package var positionals: [String] = []

    /// The switches that were given, by their long name without dashes: `fake-initial`, `plan`, ...
    package var switches: Set<String> = []

    /// The options that take a value, by their long name without dashes: `database`, `name`, ...
    package var values: [String: String] = [:]

    package init(name: String) {
        self.name = name
    }

    /// `true` when a switch was given.
    package func has(_ name: String) -> Bool {
        switches.contains(name)
    }

    /// `--verbosity`, which is 1 on the command line as in Django.
    package var verbosity: Int {
        values["verbosity"].flatMap { Int($0) } ?? 1
    }
}

/// Parses the command lines of Django's six migration commands: exactly the flags of
/// `manage.py`, with the same spellings and aliases.
package enum CommandLineParser {
    /// The grammar of one command.
    private struct Grammar {
        /// The names of the positional arguments, in order; a trailing `...` allows any number.
        let positionals: [String]

        /// The positionals that must be given, in order.
        let required: [String]
        let switches: Set<String>
        let options: Set<String>
    }

    private static let commonSwitches: Set<String> = ["no-color", "force-color", "traceback", "help"]
    private static let commonOptions: Set<String> = ["verbosity"]

    /// Other spellings of an option.
    private static let aliases = [
        "-v": "--verbosity", "-h": "--help", "-n": "--name", "-l": "--list", "-p": "--plan",
        "--noinput": "--no-input"
    ]

    private static let grammars: [String: Grammar] = [
        "migrate": Grammar(
            positionals: ["app_label", "migration_name"], required: [],
            switches: ["no-input", "fake", "fake-initial", "plan", "run-syncdb", "check", "prune"],
            options: ["database"]
        ),
        "showmigrations": Grammar(
            positionals: ["app_label..."], required: [], switches: ["list", "plan"], options: ["database"]
        ),
        "sqlmigrate": Grammar(
            positionals: ["app_label", "migration_name"], required: ["app_label", "migration_name"],
            switches: ["backwards"], options: ["database"]
        ),
        "makemigrations": Grammar(
            positionals: ["app_label..."], required: [],
            switches: ["dry-run", "merge", "empty", "no-input", "no-header", "check", "scriptable", "update"],
            options: ["name"]
        ),
        "squashmigrations": Grammar(
            positionals: ["app_label", "start_migration_name", "migration_name"],
            required: ["app_label", "migration_name"],
            switches: ["no-optimize", "no-input", "no-header"], options: ["squashed-name"]
        ),
        "optimizemigration": Grammar(
            positionals: ["app_label", "migration_name"], required: ["app_label", "migration_name"],
            switches: ["check"], options: []
        )
    ]

    /// The names of the commands, in the order help lists them.
    package static let commands = [
        "migrate", "showmigrations", "sqlmigrate", "makemigrations", "squashmigrations", "optimizemigration"
    ]

    /// Parses the arguments that follow the program name.
    ///
    /// - Parameter arguments: The command and its arguments.
    /// - Returns: The command taken apart.
    /// - Throws: `MigrationError.command` with exit code 2 and argparse's wording for a command line
    ///   that does not fit the grammar.
    package static func parse(_ arguments: [String]) throws -> ParsedCommand {
        guard let name = arguments.first else {
            throw usage("a command is required: \(commands.joined(separator: ", "))")
        }
        guard let grammar = grammars[name] else {
            throw usage("Unknown command: \(pythonRepr(name))")
        }
        var command = ParsedCommand(name: name)
        var rest = arguments.dropFirst()
        var onlyPositionals = false
        while let argument = rest.popFirst() {
            if onlyPositionals || !argument.hasPrefix("-") || argument == "-" {
                command.positionals.append(argument)
            } else if argument == "--" {
                onlyPositionals = true
            } else {
                try option(argument, grammar, &command, &rest)
            }
        }
        if command.has("help") {
            return command
        }
        try checkPositionals(command, grammar)
        if let verbosity = command.values["verbosity"], !["0", "1", "2", "3"].contains(verbosity) {
            throw usage("argument -v/--verbosity: invalid choice: \(pythonRepr(verbosity)) (choose from 0, 1, 2, 3)",
                        name)
        }
        return command
    }

    private static func option(_ argument: String, _ grammar: Grammar, _ command: inout ParsedCommand,
                               _ rest: inout ArraySlice<String>) throws {
        // `--name=value` carries its value; `-v2` does too, for the one short option that takes one.
        var spelling = argument
        var attached: String?
        if argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") {
            spelling = String(argument[..<equals])
            attached = String(argument[argument.index(after: equals)...])
        } else if !argument.hasPrefix("--"), argument.count > 2 {
            spelling = String(argument.prefix(2))
            attached = String(argument.dropFirst(2))
        }
        let long = try unabbreviated(aliases[spelling] ?? spelling, grammar, command.name)
        let key = String(long.dropFirst(2))
        if grammar.switches.contains(key) || commonSwitches.contains(key), long.hasPrefix("--") {
            guard attached == nil else {
                throw usage("argument \(spelling): ignored explicit argument \(pythonRepr(attached ?? ""))", command.name)
            }
            command.switches.insert(key)
        } else if grammar.options.contains(key) || commonOptions.contains(key), long.hasPrefix("--") {
            guard let value = attached ?? rest.popFirst() else {
                throw usage("argument \(spelling): expected one argument", command.name)
            }
            command.values[key] = value
        } else {
            throw usage("unrecognized arguments: \(argument)", command.name)
        }
    }

    // Python: argparse.ArgumentParser._get_option_tuples, with `allow_abbrev`
    /// A long option given by a prefix that only one option of the command starts with, written out.
    /// Anything else is returned as it is.
    ///
    /// - Throws: A usage error when several options start with the prefix. argparse lists them in
    ///   the order they were added; here they are sorted.
    private static func unabbreviated(_ long: String, _ grammar: Grammar, _ command: String) throws -> String {
        let known = grammar.switches.union(grammar.options).union(commonSwitches).union(commonOptions)
        guard long.hasPrefix("--"), !known.contains(String(long.dropFirst(2))) else {
            return long
        }
        let spellings = known.map { "--\($0)" } + aliases.keys.filter { $0.hasPrefix("--") }
        let matches = spellings.filter { $0.hasPrefix(long) }.sorted()
        let options = Set(matches.map { aliases[$0] ?? $0 })
        if options.count > 1 {
            throw usage("ambiguous option: \(long) could match \(matches.joined(separator: ", "))", command)
        }
        return options.first ?? long
    }

    private static func checkPositionals(_ command: ParsedCommand, _ grammar: Grammar) throws {
        let unlimited = grammar.positionals.last?.hasSuffix("...") == true
        if command.positionals.count < grammar.required.count {
            let missing = grammar.required.suffix(grammar.required.count - command.positionals.count)
            throw usage("the following arguments are required: \(missing.joined(separator: ", "))", command.name)
        }
        if !unlimited, command.positionals.count > grammar.positionals.count {
            let extra = command.positionals.dropFirst(grammar.positionals.count)
            throw usage("unrecognized arguments: \(extra.joined(separator: " "))", command.name)
        }
    }

    private static func usage(_ message: String, _ command: String? = nil) -> MigrationError {
        .command((command.map { "\($0): " } ?? "") + "error: " + message, exitCode: 2)
    }

    /// The help text of a command: its arguments and options.
    package static func help(_ name: String) -> String {
        guard let grammar = grammars[name] else {
            return "Commands: \(commands.joined(separator: ", "))\n"
        }
        let positionals = grammar.positionals.map { positional in
            grammar.required.contains(positional) ? positional : "[\(positional)]"
        }
        let switches = grammar.switches.union(commonSwitches).sorted().map { "--\($0)" }
        let options = grammar.options.union(commonOptions).sorted().map { "--\($0) \($0.uppercased())" }
        return (["usage: \(name) [options] \(positionals.joined(separator: " "))", "", "options:"] +
            (switches + options).map { "  \($0)" }).joined(separator: "\n") + "\n"
    }
}
