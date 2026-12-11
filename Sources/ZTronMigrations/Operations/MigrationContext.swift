import SQLite

/// Swift code a migration runs, paired with the Swift expression that names it.
///
///     .runSwift(MigrationCode("Backfill.ordinals", Backfill.ordinals), reverse: .noop)
///
/// The name is what the writer puts into a generated file, because a closure cannot be written out.
public struct MigrationCode: Sendable, Equatable {
    /// The expression that names `body`, or `nil` for an anonymous closure.
    package let reference: String?

    package let body: @Sendable (MigrationContext) throws -> Void

    /// Pairs code with its name.
    ///
    /// - Parameters:
    ///   - reference: The Swift expression that evaluates to `body`, for example `"Backfill.ordinals"`.
    ///   - body: The code. It receives the connection and the schema as it is at that point of the history.
    public init(_ reference: String, _ body: @escaping @Sendable (MigrationContext) throws -> Void) {
        self.reference = reference
        self.body = body
    }

    /// Wraps a closure that has no name. It runs, but a migration that contains it cannot be written to a file.
    package init(anonymous body: @escaping @Sendable (MigrationContext) throws -> Void) {
        self.reference = nil
        self.body = body
    }

    /// Does nothing. Makes an operation reversible without undoing anything. Django: `RunPython.noop`.
    public static let noop = MigrationCode("MigrationCode.noop") { _ in }

    /// Named code is equal when the names are; anonymous code is equal to nothing.
    public static func == (lhs: MigrationCode, rhs: MigrationCode) -> Bool {
        lhs.reference != nil && lhs.reference == rhs.reference
    }
}

/// What Swift code receives while a migration runs: the connection, and the schema as it is at that
/// point of the history. Django passes `apps` and `schema_editor` for the same purpose.
///
///     let gallery = try context.table("Gallery")
///     let ordinal: SQLite.Expression<Int> = try context.column("Gallery", "ordinal")
///     try context.connection.run(gallery.filter(ordinal < 0).update(ordinal <- 0))
public final class MigrationContext {
    /// The connection the migration runs on, inside the migration's transaction.
    public let connection: Connection

    /// The app of the migration, which scopes bare model names.
    package let appLabel: String

    /// The state the code sees: after the operation when applying, before it when unapplying.
    package let state: ProjectState

    package let editor: SchemaEditor

    package init(appLabel: String, state: ProjectState, editor: SchemaEditor) {
        self.connection = editor.connection
        self.appLabel = appLabel
        self.state = state
        self.editor = editor
    }

    /// The table of a model, under the name it has at this point of the history.
    ///
    /// - Parameter model: `"app.Model"`, or a model of the migration's app by its bare name.
    /// - Returns: The table, for use with the SQLite.swift query API.
    /// - Throws: `MigrationError.invalid` when the state has no such model.
    public func table(_ model: String) throws -> Table {
        Table(try historicalModel(model).tableName)
    }

    /// A typed column of a model.
    ///
    /// - Parameters:
    ///   - model: `"app.Model"`, or a model of the migration's app by its bare name.
    ///   - field: The name of the field.
    ///   - type: The Swift type to read the column as.
    /// - Returns: The column expression.
    /// - Throws: `QueryError.noSuchColumn` for an unknown field, `MigrationError.typeMismatch` when
    ///   the type's SQLite affinity differs from the column's.
    public func column<V: Value>(_ model: String, _ field: String,
                                 as type: V.Type = V.self) throws -> SQLite.Expression<V> {
        SQLite.Expression<V>(try columnName(model, field, V.declaredDatatype))
    }

    /// A typed column of a model that may hold `NULL`.
    ///
    /// - Parameters:
    ///   - model: `"app.Model"`, or a model of the migration's app by its bare name.
    ///   - field: The name of the field.
    ///   - type: The Swift type to read the column as.
    /// - Returns: The column expression.
    /// - Throws: `QueryError.noSuchColumn` for an unknown field, `MigrationError.typeMismatch` when
    ///   the type's SQLite affinity differs from the column's.
    public func column<V: Value>(_ model: String, _ field: String,
                                 as type: V?.Type = V?.self) throws -> SQLite.Expression<V?> {
        SQLite.Expression<V?>(try columnName(model, field, V.declaredDatatype))
    }

    /// Executes one statement through the schema editor.
    ///
    /// - Parameters:
    ///   - sql: The statement, with `?` placeholders.
    ///   - bindings: One value per placeholder.
    /// - Throws: `MigrationError.binding` when placeholders and bindings do not match.
    public func execute(_ sql: String, _ bindings: [Binding?] = []) throws {
        try editor.execute(sql, bindings)
    }

    // Django: django.db.migrations.state.StateApps.get_model
    /// The model a reference names: a historical one, or the declared model of an app without migrations.
    private func historicalModel(_ reference: String) throws -> Model {
        let key = resolveRelation(reference, app: appLabel, model: reference)
        guard let model = state.renderedModel(key) else {
            // Throws the lookup error, with the name as the caller wrote it.
            return try state.model(key.app, modelReferenceName(reference))
        }
        return model
    }

    private func columnName(_ reference: String, _ fieldName: String, _ declaredDatatype: String) throws -> String {
        let model = try historicalModel(reference)
        let fields = model.effectiveFields
        // A field without a declared type is not a column: the composite primary key.
        guard let field = fields[fieldName], let datatype = try state.datatype(of: field, in: model) else {
            throw QueryError.noSuchColumn(name: fieldName, columns: fields.pairs.filter(\.field.isConcrete).map(\.name))
        }
        guard SQLiteAffinity.agree(datatype, readAs: declaredDatatype) else {
            throw MigrationError.typeMismatch(
                DeclarationIssue.typeMismatch("\(model.label).\(fieldName)", declared: datatype, readAs: declaredDatatype)
            )
        }
        return field.column(named: fieldName)
    }
}

// https://sqlite.org/datatype3.html#determination_of_column_affinity
/// The affinity SQLite derives from a declared column type.
package enum SQLiteAffinity: String, Sendable {
    case integer = "INTEGER"
    case text = "TEXT"
    case blob = "BLOB"
    case real = "REAL"
    case numeric = "NUMERIC"

    package init(_ declaredType: String) {
        let type = declaredType.uppercased()
        if type.contains("INT") {
            self = .integer
        } else if type.contains("CHAR") || type.contains("CLOB") || type.contains("TEXT") {
            self = .text
        } else if type.contains("BLOB") || type.isEmpty {
            self = .blob
        } else if type.contains("REAL") || type.contains("FLOA") || type.contains("DOUB") {
            self = .real
        } else {
            self = .numeric
        }
    }

    /// `true` when a column of type `datatype` can be read as a type declared `declaredDatatype`: the
    /// same affinity, or `NUMERIC` on either side.
    ///
    /// - Parameters:
    ///   - datatype: The column's declared type.
    ///   - declaredDatatype: The declared type of the Swift type it is read as, `V.declaredDatatype`.
    package static func agree(_ datatype: String, readAs declaredDatatype: String) -> Bool {
        let (wanted, actual) = (SQLiteAffinity(declaredDatatype), SQLiteAffinity(datatype))
        return wanted == actual || wanted == .numeric || actual == .numeric
    }
}
