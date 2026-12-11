import SQLite

/// The messages of what a typed declaration cannot lower, one function per code.
///
/// A typed call records its mistakes instead of throwing or trapping, and the first verb that runs
/// reports the first one as `MigrationError.badMigration`. Every message is built here, so a mistake
/// reads the same wherever it is made. Names are shown with `pythonRepr`, and fork values with
/// `sql(_:)`, never with `"\(value)"`, whose rendering traps on a placeholder without a value.
package enum DeclarationIssue {
    /// A fork value as SQL, with its values inlined as literals.
    ///
    /// The placeholders are counted and filled as SQLite numbers them, outside quoted names, string
    /// literals and comments, as the fork renders them since `7823129`: `("NEW"."a?" = ?)` with the
    /// value `x` shows `("NEW"."a?" = 'x')`. When the count and the values disagree, or a value cannot
    /// be rendered, it falls back to `SQLFragment.sql`, which leaves a `?` without a value as it is.
    package static func sql(_ value: any Expressible) -> String {
        let fragment = SQLFragment(value)
        return inliningSQLParameters(fragment.template, fragment.bindings) ?? fragment.sql
    }

    /// S1: a `Table` or `View` with a database, an alias or a clause.
    ///
    /// - Parameters:
    ///   - value: The table or view.
    ///   - kind: What it was to name: `model`, `table`, `view` or `history table`.
    package static func notPlain<T: SchemaType>(_ value: T, naming kind: String) -> String {
        "\(pythonRepr(sql(value))) does not name a \(kind): a \(kind) is named by a plain \(T.self)(name), " +
            "without a database, an alias or a clause."
    }

    /// S2: a column that is not bare, or that is qualified by another table than `table`.
    ///
    /// - Parameters:
    ///   - column: The column expression.
    ///   - owner: Whose field it was to name: `model GALLERY`, `index 'i'`, `constraint 'fk'`.
    ///   - table: The table a column may be qualified by, or `nil` when only a bare column reads.
    package static func notAColumn(_ column: any Expressible, of owner: String, table: String?) -> String {
        "\(pythonRepr(sql(column))) does not name a field of \(owner): a field is named by its column, " +
            "SQLite.Expression<V>(name), bare" + (table.map { " or qualified by \(pythonRepr($0))." } ?? ".")
    }

    /// S3: a name with a `?`, in the words of the String form's check of schema object names.
    ///
    /// - Parameters:
    ///   - name: The name.
    ///   - kind: What it names: `table`, `column`, `collation`, `trigger`, ...
    package static func questionMark(_ name: String, kind: String) -> String {
        "The \(kind) name \(pythonRepr(name)) contains '?', which cannot be written into a schema statement."
    }

    /// S4: a model name with a `.`, which a reference would split as `app.Model`.
    package static func dottedModelName(_ name: String) -> String {
        "The model name \(pythonRepr(name)) contains '.', which a reference reads as 'app.Model'."
    }

    /// S5: an `app:` label that is empty or contains a `.`.
    package static func badAppLabel(_ label: String) -> String {
        "\(pythonRepr(label)) is not an app label: a label is not empty and contains no '.'."
    }

    /// S6: a column read as a type whose affinity disagrees with the field's declared type, in the
    /// words of `MigrationContext`'s check.
    ///
    /// - Parameters:
    ///   - subject: What is read: `GALLERY.rating`, or `The field of column 'position'`.
    ///   - declared: The field's declared type.
    ///   - readAs: The declared type of the type the column is read as.
    package static func typeMismatch(_ subject: String, declared: String, readAs: String) -> String {
        "\(subject) is declared \(pythonRepr(declared)) (\(SQLiteAffinity(declared).rawValue) affinity) " +
            "and cannot be read as \(readAs) (\(SQLiteAffinity(readAs).rawValue) affinity)."
    }

    /// S7: a column whose optionality is not the field's `null`.
    ///
    /// - Parameters:
    ///   - subject: What is read, as for S6.
    ///   - null: Whether the field allows `NULL`.
    ///   - readAs: The expression type the column is read as, `SQLite.Expression<String?>`.
    package static func nullability(_ subject: String, null: Bool, readAs: String) -> String {
        "\(subject) \(null ? "allows NULL" : "is NOT NULL") and cannot be read as \(readAs)."
    }

    /// S8: a column that names a field whose `column(_:)` is another column.
    ///
    /// - Parameters:
    ///   - model: The model's name.
    ///   - name: The field the column names.
    ///   - column: The column the field names.
    package static func otherColumn(_ model: String, _ name: String, column: String) -> String {
        "\(model).\(name) is named by the column \(pythonRepr(name)), but its field names the column " +
            "\(pythonRepr(column))."
    }

    /// S9: an index column whose name starts with `-`, which an index field reads as descending.
    ///
    /// - Parameters:
    ///   - field: The column's name.
    ///   - index: The index's name.
    package static func leadingMinus(_ field: String, index: String) -> String {
        "The index \(pythonRepr(index)) cannot name the field \(pythonRepr(field)) by its column: a leading '-' " +
            "reads as descending order."
    }

    /// S10: SQL that is one bound value, which is what a Swift value passed as SQL becomes.
    ///
    /// - Parameters:
    ///   - value: The SQL, one `?` and its value.
    ///   - owner: Whose SQL it is: `constraint 'c'`, `index 'i'`, `model Gallery`.
    package static func boundValue(_ value: any Expressible, of owner: String) -> String {
        "The SQL of \(owner) is the bound value \(sql(value)), not an expression: a Swift value passed as SQL " +
            "is bound, not parsed. Write it with the SQLite.swift DSL."
    }

    /// S11: a fragment whose `?` and values disagree, or with a value SQLite cannot bind, in the words of
    /// the String form's check of fragments.
    ///
    /// - Parameters:
    ///   - fragment: The fragment, shown as its template.
    ///   - owner: Whose fragment it is: `trigger 'touch'`, `view 'v'`.
    package static func unrenderable(_ fragment: any Expressible, of owner: String) -> String {
        "The SQL fragment \(pythonRepr(fragment.expression.template)) of \(owner) must contain exactly one '?' " +
            "per bound value, and only as a placeholder."
    }

    /// S12: a reference whose column is read as a type whose affinity disagrees with the field's
    /// declared type.
    ///
    /// - Parameters:
    ///   - target: The referenced column: `TOOL.name`.
    ///   - declared: The field's declared type.
    ///   - readAs: The declared type of the referenced column's type.
    package static func cannotReference(_ target: String, declared: String, readAs: String) -> String {
        "The field is declared \(pythonRepr(declared)) (\(SQLiteAffinity(declared).rawValue) affinity) and cannot " +
            "reference \(target), which is read as \(readAs) (\(SQLiteAffinity(readAs).rawValue) affinity)."
    }

    /// S13: `Field.column(_:)` given anything but a bare column.
    package static func notBare(_ column: any Expressible) -> String {
        "Field.column(_:) takes a bare column, such as SQLite.Expression<V>(\"title\"); got \(pythonRepr(sql(column)))."
    }

    /// S15: a fragment with a numbered parameter, `?` followed by digits. The fork's builders fill it
    /// with the next value and keep the digits, so `x = ?1` with the value 5 renders `x = 51`.
    ///
    /// - Parameters:
    ///   - fragment: The fragment, shown as its template.
    ///   - parameter: The numbered parameter, `?1`.
    ///   - owner: Whose fragment it is: `trigger 'touch'`, `view 'v'`.
    package static func numberedParameter(_ fragment: any Expressible, _ parameter: String, of owner: String) -> String {
        "The SQL fragment \(pythonRepr(fragment.expression.template)) of \(owner) contains the numbered parameter " +
            "\(pythonRepr(parameter)): the SQLite.swift builders fill a '?' with the next bound value and keep the " +
            "digits after it. Write one bare '?' per bound value."
    }

    /// The checks that guard a fork builder called at declaration: S3 for each name with a `?`, then,
    /// fragment by fragment, S11 for one whose `?` and values disagree and S15 for each numbered
    /// parameter.
    ///
    /// The count is `SQLFragment.isValid`'s, which counts every `?`, also one inside quotes: the
    /// fork's trigger builder joins its pieces before it renders them, so a quote one piece leaves open
    /// runs into the next.
    ///
    /// - Parameters:
    ///   - names: What each name names, and the name: `["trigger": "touch", "table": "GALLERY"]`.
    ///   - fragments: The fragments the builder renders, in the order they are read.
    ///   - owner: Whose fragments they are: `trigger 'touch'`.
    /// - Returns: The issues, empty when the builder can run.
    package static func rendering(_ names: KeyValuePairs<String, String>, _ fragments: [any Expressible],
                                  of owner: String) -> [String] {
        var issues = names.filter { $0.value.contains("?") }.map { questionMark($0.value, kind: $0.key) }
        for fragment in fragments {
            if !SQLFragment(fragment).isValid {
                issues.append(unrenderable(fragment, of: owner))
            }
            for token in SQLTokenizer.tokens(fragment.expression.template)
            where token.kind == .parameter && token.text.hasPrefix("?") && token.text.count > 1 {
                issues.append(numberedParameter(fragment, token.text, of: owner))
            }
        }
        return issues
    }

    /// `true` for SQL that is one bound value and nothing else, which is what a Swift value passed
    /// where SQL is expected becomes: `"position >= 0"` is, `position >= 0` is not.
    package static func isBoundValue(_ sql: any Expressible) -> Bool {
        let expression = sql.expression
        return expression.template == "?" && expression.bindings.count == 1
    }
}
