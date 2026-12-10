import SQLite

/// Reads the names of tables and columns out of fork values.
///
/// The fork keeps a table's name in its internal query clauses, so the name is read back from the
/// SQL template the fork renders for the value. A reading is accepted only when rendering the name
/// again gives the same template, scalar for scalar: whatever a parse takes by accident fails there.
/// Templates are read by Unicode scalar, as the fork quotes them, because a doubled `"` followed by a
/// combining mark is one Character.
package enum ForkName {
    /// The name of a plain table, view or virtual table: one without a database, an alias or a clause.
    ///
    ///     ForkName.table(Table("GALLERY"))   // "GALLERY"; nil for Table("GALLERY", database: "aux")
    ///
    /// - Returns: The name, or `nil` for anything that does not render as `SELECT * FROM "name"`.
    package static func table<T: SchemaType>(_ table: T) -> String? {
        let expression = table.expression
        let prefix = Array("SELECT * FROM ".unicodeScalars)
        let scalars = Array(expression.template.unicodeScalars)
        guard expression.bindings.isEmpty, scalars.starts(with: prefix),
              let (name, end) = identifier(scalars, from: prefix.count), end == scalars.count,
              same(T(name, database: nil).expression, expression) else {
            return nil
        }
        return name
    }

    /// The name of a column, bare or qualified by its owner's table.
    ///
    ///     ForkName.column(gallery[title], of: "GALLERY")   // "title"; nil with of: nil, and for tool[title]
    ///
    /// - Parameters:
    ///   - column: The column expression.
    ///   - table: The owner's table, or `nil` where it is unknown and only a bare column reads.
    /// - Returns: The name, or `nil` for anything else: a column of another table, an expression, a value.
    package static func column(_ column: any Expressible, of table: String?) -> String? {
        let expression = column.expression
        guard expression.bindings.isEmpty else {
            return nil
        }
        if let name = bare(expression.template) {
            return name
        }
        let scalars = Array(expression.template.unicodeScalars)
        guard let table, let (first, end) = identifier(scalars, from: 0), same(first, table),
              end < scalars.count, scalars[end] == ".",
              let (name, last) = identifier(scalars, from: end + 1), last == scalars.count,
              same(Table(table)[SQLite.Expression<Void>(name)].expression, expression) else {
            return nil
        }
        return name
    }

    /// The name of an index field and whether it is descending: a bare column, alone or followed by
    /// ` DESC` or ` ASC`, as `.desc` and `.asc` render.
    ///
    ///     ForkName.indexField(position.desc)   // ("position", true)
    ///
    /// The suffix is taken off only when the rest reads as a bare column, so a column named `x DESC`
    /// reads as `("x DESC", false)`.
    package static func indexField(_ column: any Expressible) -> (name: String, descending: Bool)? {
        let expression = column.expression
        guard expression.bindings.isEmpty else {
            return nil
        }
        if let name = bare(expression.template) {
            return (name, false)
        }
        for (suffix, descending) in [(" DESC", true), (" ASC", false)] where expression.template.hasSuffix(suffix) {
            if let name = bare(String(expression.template.dropLast(suffix.count))) {
                return (name, descending)
            }
        }
        return nil
    }

    /// The name of the model a plain `Table` names, recording S1 for a table that is not plain and S4
    /// for a name with a `.`.
    ///
    /// - Returns: The name, or `nil` when it recorded an issue.
    package static func modelName(_ table: Table, issues: inout [String]) -> String? {
        guard let name = Self.table(table) else {
            issues.append(DeclarationIssue.notPlain(table, naming: "model"))
            return nil
        }
        guard !name.contains(".") else {
            issues.append(DeclarationIssue.dottedModelName(name))
            return nil
        }
        return name
    }

    /// A reference to the model a plain `Table` names: the bare name, which resolves in the
    /// referencing model's app, or `"app.NAME"` with `app:`. Records S1 and S4 as `modelName` does, and
    /// S5 for a label that is empty or contains a `.`.
    ///
    ///     ForkName.reference(tool, app: "guides", issues: &issues)   // "guides.TOOL"
    ///
    /// - Returns: The reference, or `nil` when it recorded an issue.
    package static func reference(_ table: Table, app: String?, issues: inout [String]) -> String? {
        let name = modelName(table, issues: &issues)
        guard let app else {
            return name
        }
        guard !app.isEmpty, !app.contains(".") else {
            issues.append(DeclarationIssue.badAppLabel(app))
            return nil
        }
        return name.map { "\(app).\($0)" }
    }

    /// The names of a list of columns, each bare or qualified by `table`. A column that names no field
    /// is left out and recorded as S2.
    ///
    /// - Parameters:
    ///   - columns: The column expressions.
    ///   - owner: The owner's words for S2: `model GALLERY`, `index 'i'`, `constraint 'fk'`.
    ///   - table: The owner's table, or `nil` where only a bare column reads.
    package static func fields(_ columns: [any Expressible], of owner: String, table: String?,
                               issues: inout [String]) -> [String] {
        columns.compactMap { column in
            guard let name = Self.column(column, of: table) else {
                issues.append(DeclarationIssue.notAColumn(column, of: owner, table: table))
                return nil
            }
            return name
        }
    }

    /// The name of a template that is one double-quoted identifier, as the fork quotes a bare column.
    private static func bare(_ template: String) -> String? {
        let scalars = Array(template.unicodeScalars)
        guard let (name, end) = identifier(scalars, from: 0), end == scalars.count,
              same(SQLite.Expression<Void>(name).template, template) else {
            return nil
        }
        return name
    }

    /// The double-quoted identifier that starts at `start`, in which `""` is a `"`, and the position
    /// after its closing quote.
    private static func identifier(_ scalars: [Unicode.Scalar], from start: Int) -> (String, Int)? {
        guard start < scalars.count, scalars[start] == "\"" else {
            return nil
        }
        var name = String.UnicodeScalarView()
        var index = start + 1
        while index < scalars.count {
            if scalars[index] == "\"" {
                guard index + 1 < scalars.count, scalars[index + 1] == "\"" else {
                    return (String(name), index + 1)
                }
                index += 1
            }
            name.append(scalars[index])
            index += 1
        }
        return nil
    }

    private static func same(_ lhs: SQLite.Expression<Void>, _ rhs: SQLite.Expression<Void>) -> Bool {
        lhs.bindings.isEmpty && same(lhs.template, rhs.template)
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.unicodeScalars.elementsEqual(rhs.unicodeScalars)
    }
}

// MARK: - Fields

/// Reads a column that names a field of a model, as the typed `Model.field` and the field verbs do.
///
/// - The column is read bare or qualified by `table`; otherwise S2, of `model <model>`, and the name is
///   empty.
/// - A name with a `?` is S3.
/// - Without a field, the field is `Field(V.self)`, with `.null()` when the column is optional: the
///   column-only form.
/// - With a field, S8 when its `column(_:)` names another column, then `readIssue` with the subject
///   `<model>.<name>`, which records S6 and S7.
///
/// - Parameters:
///   - column: The column expression.
///   - type: The column's value type.
///   - optional: `true` for an `SQLite.Expression<V?>`.
///   - field: The field the column names, or `nil` for the column-only form.
///   - model: The model's name, which the messages show.
///   - table: The table a column may be qualified by, or `nil` when only a bare column reads.
///   - issues: Where the issues are appended.
/// - Returns: The field's name and the field.
package func readField<V: Value>(_ column: any Expressible, as type: V.Type, optional: Bool, // swiftlint:disable:this function_parameter_count
                                 _ field: Field?, of model: String, table: String?,
                                 issues: inout [String]) -> (name: String, field: Field) {
    guard let name = ForkName.column(column, of: table) else {
        issues.append(DeclarationIssue.notAColumn(column, of: "model \(model)", table: table))
        return ("", field ?? Field(V.self))
    }
    if name.contains("?") {
        issues.append(DeclarationIssue.questionMark(name, kind: "column"))
    }
    guard let field else {
        return (name, Field(V.self).null(optional))
    }
    if let dbColumn = field.dbColumn, dbColumn != name {
        issues.append(DeclarationIssue.otherColumn(model, name, column: dbColumn))
    }
    field.readIssue("\(model).\(name)", as: V.self, optional: optional, issues: &issues)
    return (name, field)
}

extension Field {
    /// Checks that the field can be read as `V`: S6 when the affinities of its declared type and of
    /// `V` disagree, and S7 when `optional` is given and is not the field's `null`. A field without a
    /// declared type, a relation or the composite key, is not compared.
    ///
    /// - Parameters:
    ///   - subject: What the messages call the field: `GALLERY.rating`, `The field of column 'POS'`.
    ///   - type: The type the column is read as.
    ///   - optional: `true` for an `SQLite.Expression<V?>`, or `nil` to leave optionality unchecked.
    ///   - issues: Where the issues are appended.
    package func readIssue<V: Value>(_ subject: String, as type: V.Type, optional: Bool?, issues: inout [String]) {
        if let datatype, !SQLiteAffinity.agree(datatype, readAs: V.declaredDatatype) {
            issues.append(DeclarationIssue.typeMismatch(subject, declared: datatype, readAs: V.declaredDatatype))
        }
        if let optional, optional != null {
            let readAs = "SQLite.Expression<\(Field.sourceName(of: V.self))\(optional ? "?" : "")>"
            issues.append(DeclarationIssue.nullability(subject, null: null, readAs: readAs))
        }
    }
}
