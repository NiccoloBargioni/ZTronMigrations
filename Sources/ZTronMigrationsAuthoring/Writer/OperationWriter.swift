import SQLite
import ZTronMigrations

// Django: django.db.migrations.writer.OperationWriter
/// Writes an operation as the chained call that creates it: `.addField("Gallery", "rating", ...)`.
package enum OperationWriter {
    /// The source of one operation.
    ///
    /// - Parameters:
    ///   - operation: The operation.
    ///   - indent: The indentation of the call; nested lines get four spaces more.
    /// - Throws: `MigrationError.invalid` for an operation that cannot be written, such as one that
    ///   runs an anonymous closure.
    package static func source(_ operation: any MigrationOperation, indent: String) throws -> String {
        if let source = try model(operation, indent) ?? field(operation) ?? indexOrConstraint(operation) {
            return indent + source
        }
        if let source = try special(operation, indent) ?? `extension`(operation, indent) {
            return indent + source
        }
        throw MigrationError.invalid("Cannot serialize: \(operation)")
    }

    /// The sources of a list of operations, one call per line.
    package static func sources(_ operations: [any MigrationOperation], indent: String) throws -> [String] {
        try operations.map { try source($0, indent: indent) }
    }

    private static func quote(_ value: String) -> String {
        SwiftSource.string(value)
    }

    private static func optional(_ value: String?) -> String {
        value.map(quote) ?? "nil"
    }

    private static func sets(_ values: [[String]]) -> String {
        "[" + values.map { SwiftSource.array($0) }.joined(separator: ", ") + "]"
    }

    // MARK: - Models

    private static func model(_ operation: any MigrationOperation, _ indent: String) throws -> String? {
        switch operation {
        case let operation as CreateModel:
            let source = try SwiftSource.model(operation.model, indent: indent)
            return ".createModel(" + source.dropFirst(indent.count) + ")"
        case let operation as DeleteModel:
            return ".deleteModel(\(quote(operation.name)))"
        case let operation as RenameModel:
            return ".renameModel(\(quote(operation.oldName)), to: \(quote(operation.newName)))"
        case let operation as AlterModelTable:
            return ".alterModelTable(\(quote(operation.name)), to: \(optional(operation.table)))"
        case let operation as AlterModelTableComment:
            return ".alterModelTableComment(\(quote(operation.name)), to: \(optional(operation.tableComment)))"
        case let operation as AlterUniqueTogether:
            return ".alterUniqueTogether(\(quote(operation.name)), \(sets(operation.uniqueTogether)))"
        case let operation as AlterIndexTogether:
            return ".alterIndexTogether(\(quote(operation.name)), \(sets(operation.indexTogether)))"
        case let operation as AlterOrderWithRespectTo:
            return ".alterOrderWithRespectTo(\(quote(operation.name)), \(optional(operation.orderWithRespectTo)))"
        case let operation as AlterModelOptions:
            let options = operation.options.keys.sorted().compactMap { key in
                operation.options[key].map { "\(quote(key)): \(SwiftSource.option($0))" }
            }
            return ".alterModelOptions(\(quote(operation.name)), [\(options.isEmpty ? ":" : options.joined(separator: ", "))])"
        default:
            return nil
        }
    }

    // MARK: - Fields

    private static func field(_ operation: any MigrationOperation) throws -> String? {
        switch operation {
        case let operation as AddField:
            return ".addField(\(quote(operation.modelName)), \(quote(operation.name)), " +
                "\(try SwiftSource.field(operation.field))\(operation.preserveDefault ? "" : ", preserveDefault: false"))"
        case let operation as RemoveField:
            return ".removeField(\(quote(operation.modelName)), \(quote(operation.name)))"
        case let operation as AlterField:
            return ".alterField(\(quote(operation.modelName)), \(quote(operation.name)), " +
                "\(try SwiftSource.field(operation.field))\(operation.preserveDefault ? "" : ", preserveDefault: false"))"
        case let operation as RenameField:
            return ".renameField(\(quote(operation.modelName)), \(quote(operation.oldName)), " +
                "to: \(quote(operation.newName)))"
        default:
            return nil
        }
    }

    // MARK: - Indexes and constraints

    private static func indexOrConstraint(_ operation: any MigrationOperation) throws -> String? {
        switch operation {
        case let operation as AddIndex:
            return ".addIndex(\(quote(operation.modelName)), \(try SwiftSource.index(operation.index)))"
        case let operation as RemoveIndex:
            return ".removeIndex(\(quote(operation.modelName)), \(quote(operation.name)))"
        case let operation as RenameIndex:
            if let fields = operation.oldFields {
                return ".renameIndex(\(quote(operation.modelName)), fields: \(SwiftSource.array(fields)), " +
                    "to: \(quote(operation.newName)))"
            }
            return ".renameIndex(\(quote(operation.modelName)), \(quote(operation.oldName ?? "")), " +
                "to: \(quote(operation.newName)))"
        case let operation as AddConstraint:
            return ".addConstraint(\(quote(operation.modelName)), \(try SwiftSource.constraint(operation.constraint)))"
        case let operation as RemoveConstraint:
            return ".removeConstraint(\(quote(operation.modelName)), \(quote(operation.name)))"
        case let operation as AlterConstraint:
            return ".alterConstraint(\(quote(operation.modelName)), \(quote(operation.name)), " +
                "\(try SwiftSource.constraint(operation.constraint)))"
        default:
            return nil
        }
    }

    // MARK: - SQL, Swift, and state apart from database

    private static func special(_ operation: any MigrationOperation, _ indent: String) throws -> String? {
        switch operation {
        case let operation as SeparateDatabaseAndState:
            let inner = indent + "    "
            return [
                ".separate(",
                inner + "database: " + (try list(operation.databaseOperations, inner)) + ",",
                inner + "state: " + (try list(operation.stateOperations, inner)),
                indent + ")"
            ].joined(separator: "\n")
        case let operation as RunSQL:
            return try runSQL(operation, indent)
        case let operation as RunSwift:
            var arguments = [try code(operation.code)]
            arguments += try operation.reverseCode.map { ["reverse: \(try code($0))"] } ?? []
            arguments += operation.isAtomic.map { ["atomic: \($0)"] } ?? []
            arguments += trailing(operation.hints, operation.isElidable)
            return ".runSwift(\(arguments.joined(separator: ", ")))"
        default:
            return nil
        }
    }

    /// `Operations()` followed by its calls, each on a line of its own.
    private static func list(_ operations: [any MigrationOperation], _ indent: String) throws -> String {
        (["Operations()"] + (try sources(operations, indent: indent + "    "))).joined(separator: "\n")
    }

    private static func runSQL(_ operation: RunSQL, _ indent: String) throws -> String {
        var arguments = try scriptArguments(operation, indent) ?? statementListArguments(operation, indent)
        if !operation.stateOperations.isEmpty {
            arguments.append("state: " + (try list(operation.stateOperations, indent)))
        }
        arguments += trailing(operation.hints, operation.isElidable)
        return ".runSQL(\(arguments.joined(separator: ", ")))"
    }

    /// The SQL and reverse arguments of the forms that take a script or one statement with its
    /// bindings: `.runSQL("...")`, `.runSQL("...", [5], reverse: "")`. `nil` when the operation needs
    /// the list form.
    private static func scriptArguments(_ operation: RunSQL, _ indent: String) throws -> [String]? {
        var arguments = [String]()
        switch operation.sql {
        case .script(let script):
            arguments.append(SwiftSource.string(script, wrappedFor: indent + "    "))
        case .statements(let statements):
            guard statements.count == 1, let statement = statements.first else {
                return nil
            }
            arguments.append(SwiftSource.string(statement.sql, wrappedFor: indent + "    "))
            arguments.append("[\(try statement.bindings.map(SwiftSource.binding).joined(separator: ", "))]")
        }
        switch operation.reverseSQL {
        case nil:
            break
        case .script(let script)?:
            arguments.append("reverse: \(SwiftSource.string(script, wrappedFor: indent + "    "))")
        case .statements?:
            return nil
        }
        return arguments
    }

    /// The SQL and reverse arguments of the list form, Django's list of `(sql, params)` pairs:
    /// `.runSQL(bound: [("...", [5]), ("...", [])], reverse: [...])`.
    private static func statementListArguments(_ operation: RunSQL, _ indent: String) throws -> [String] {
        var arguments = ["bound: " + (try statementList(operation.sql, indent))]
        if let reverse = operation.reverseSQL {
            arguments.append("reverse: " + (try statementList(reverse, indent)))
        }
        return arguments
    }

    /// An array literal of `(sql, bindings)` pairs, one per line. The empty script is `[]`, which
    /// the list form reads as `noop`.
    private static func statementList(_ script: SQLScript, _ indent: String) throws -> String {
        let statements: [SQLStatement]
        switch script {
        case .statements(let list):
            statements = list
        case .script(let text):
            guard text.isEmpty else {
                throw MigrationError.invalid("Cannot serialize: RunSQL that pairs a script with bound statements")
            }
            statements = []
        }
        let inner = indent + "    "
        let pairs = try statements.map { statement in
            let bindings = try statement.bindings.map(SwiftSource.binding).joined(separator: ", ")
            return inner + "(" + SwiftSource.string(statement.sql, wrappedFor: inner + "    ") + ", [" + bindings + "])"
        }
        return pairs.isEmpty ? "[]" : "[\n" + pairs.joined(separator: ",\n") + "\n" + indent + "]"
    }

    private static func code(_ code: MigrationCode) throws -> String {
        guard let reference = code.reference else {
            // Django: "Cannot serialize function: lambda"
            throw MigrationError.invalid("Cannot serialize function: anonymous closure")
        }
        return code == .noop ? ".noop" : "MigrationCode(\(quote(reference)), \(reference))"
    }

    private static func trailing(_ hints: [String: String], _ elidable: Bool) -> [String] {
        var arguments = [String]()
        if !hints.isEmpty {
            let pairs = hints.keys.sorted().compactMap { key in hints[key].map { "\(quote(key)): \(quote($0))" } }
            arguments.append("hints: [\(pairs.joined(separator: ", "))]")
        }
        if elidable {
            arguments.append("elidable: true")
        }
        return arguments
    }

    // MARK: - Triggers and views

    private static func `extension`(_ operation: any MigrationOperation, _ indent: String) throws -> String? {
        func dependsOn(_ models: [String]) -> String {
            models.isEmpty ? "" : ", dependsOn: \(SwiftSource.array(models))"
        }
        switch operation {
        case let operation as CreateTrigger:
            return ".createTrigger(\(quote(operation.name)), on: \(quote(operation.model)), " +
                "\(SwiftSource.string(operation.sql, wrappedFor: indent + "    "))\(dependsOn(operation.dependsOn)))"
        case let operation as DeleteTrigger:
            return ".deleteTrigger(\(quote(operation.name)))"
        case let operation as CreateView:
            return ".createView(\(quote(operation.name)), " +
                "\(SwiftSource.string(operation.sql, wrappedFor: indent + "    "))\(dependsOn(operation.dependsOn)))"
        case let operation as DeleteView:
            return ".deleteView(\(quote(operation.name)))"
        default:
            return nil
        }
    }
}

extension SwiftSource {
    /// A string literal that is split into concatenated pieces when it is long or spans lines, so
    /// that generated code stays within the line length the lint configuration allows.
    ///
    /// - Parameters:
    ///   - value: The text.
    ///   - indent: The indentation of the continuation lines.
    package static func string(_ value: String, wrappedFor indent: String) -> String {
        let limit = 90
        var pieces = [String]()
        var current = ""
        for character in value {
            current.append(character)
            if character == "\n" || (current.count >= limit && character == " ") {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty || pieces.isEmpty {
            pieces.append(current)
        }
        guard pieces.count > 1 else {
            return string(value)
        }
        return pieces.map(string).joined(separator: " +\n" + indent)
    }
}
