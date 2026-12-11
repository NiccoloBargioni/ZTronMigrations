import SQLite

/// The target of a typed relation, lowered to the strings the String API takes.
///
/// The model is read with `ForkName.reference(_:app:issues:)`, which records S1, S4 and S5. The column is
/// read bare or qualified by the referenced table; anything else records S2, whose owner is the
/// referenced model. A `?` in either name records nothing here: a reference only looks a model and its
/// field up, and their own declaration reports it.
///
///     RelationTarget(tool, gallery[name], app: "guides", issues: &issues)   // model "guides.TOOL"; issues [S2]
package struct RelationTarget {
    /// `"TOOL"`, or `"guides.TOOL"` with `app:`; empty after S1, S4 or S5.
    package let model: String

    /// The referenced column's name; `nil` for the primary key, empty after S2.
    package let field: String?

    /// Reads a relation's target.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - column: The referenced column, or `nil` for the primary key.
    ///   - app: The referenced model's app, or `nil` for the app of the referencing model.
    ///   - issues: Where the issues are appended.
    package init(_ table: Table, _ column: (any Expressible)?, app: String?, issues: inout [String]) {
        model = ForkName.reference(table, app: app, issues: &issues) ?? ""
        guard let column else {
            field = nil
            return
        }
        let owner = ForkName.table(table)
        guard let name = ForkName.column(column, of: owner) else {
            issues.append(DeclarationIssue.notAColumn(column, of: "model \(model)", table: owner))
            field = ""
            return
        }
        field = name
    }
}

// MARK: - Constructors

extension Field {
    /// A foreign key to the primary key of the model a plain `Table` names. Django: `ForeignKey`.
    ///
    ///     Field.foreignKey(tool)   // .foreignKey("TOOL")
    ///
    /// The model is named by its table, which is its name up to case. Without `app:` the name resolves in
    /// the app of the declaring model, the model itself included. A table with a database, an alias or a
    /// clause, a name with a `.`, or a label that is empty or contains a `.` is recorded in `issues`.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    public static func foreignKey(_ table: Table, app: String? = nil) -> Field {
        related(table, nil, app: app) { .foreignKey($0, $1) }
    }

    /// A foreign key to a column of the model a plain `Table` names. Django: `ForeignKey(to_field=...)`.
    ///
    ///     Field.foreignKey(tool, name, app: "ztron")   // .foreignKey("ztron.TOOL", "name")
    ///
    /// The column is bare or qualified by the referenced table, `tool[name]`; anything else is recorded in
    /// `issues`, as for `foreignKey(_:app:)`.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - column: The referenced column.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    public static func foreignKey<V: Value>(_ table: Table, _ column: SQLite.Expression<V>, app: String? = nil) -> Field {
        related(table, column, app: app) { .foreignKey($0, $1) }
    }

    /// A unique foreign key to the primary key of the model a plain `Table` names. Django: `OneToOneField`.
    ///
    ///     Field.oneToOne(tool)   // .oneToOne("TOOL")
    ///
    /// It reads its arguments as `foreignKey(_:app:)` does.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    public static func oneToOne(_ table: Table, app: String? = nil) -> Field {
        related(table, nil, app: app) { .oneToOne($0, $1) }
    }

    /// A unique foreign key to a column of the model a plain `Table` names. Django:
    /// `OneToOneField(to_field=...)`.
    ///
    ///     Field.oneToOne(tool, name)   // .oneToOne("TOOL", "name")
    ///
    /// It reads its arguments as `foreignKey(_:_:app:)` does.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - column: The referenced column.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    public static func oneToOne<V: Value>(_ table: Table, _ column: SQLite.Expression<V>, app: String? = nil) -> Field {
        related(table, column, app: app) { .oneToOne($0, $1) }
    }

    /// `GENERATED ALWAYS AS (expression) STORED | VIRTUAL`, declared as the expression's type. Django:
    /// `GeneratedField`.
    ///
    ///     Field.generated(name.uppercaseString, stored: true)   // .generated(name.uppercaseString, as: Field(String.self), stored: true)
    ///
    /// - Parameters:
    ///   - expression: The expression, written with the SQLite.swift DSL. Its type is the column's.
    ///   - stored: `true` for `STORED`, `false` for `VIRTUAL`.
    public static func generated<V: Value>(_ expression: SQLite.Expression<V>, stored: Bool = false) -> Field {
        generated(expression, as: Field(V.self), stored: stored)
    }

    /// `GENERATED ALWAYS AS (expression) STORED | VIRTUAL`, declared as the expression's type and
    /// allowing `NULL`, so that the column is read as `SQLite.Expression<V?>`. Django: `GeneratedField`.
    ///
    ///     Field.generated(rating * 2, stored: true)   // .generated(rating * 2, as: Field(Double.self), stored: true).null()
    ///
    /// - Parameters:
    ///   - expression: The expression, written with the SQLite.swift DSL. Its type is the column's.
    ///   - stored: `true` for `STORED`, `false` for `VIRTUAL`.
    public static func generated<V: Value>(_ expression: SQLite.Expression<V?>, stored: Bool = false) -> Field {
        generated(expression, as: Field(V.self), stored: stored).null()
    }

    private static func related(_ table: Table, _ column: (any Expressible)?, app: String?,
                                _ make: (String, String?) -> Field) -> Field {
        var issues: [String] = []
        let target = RelationTarget(table, column, app: app, issues: &issues)
        return make(target.model, target.field).with { $0.issues += issues }
    }
}

// MARK: - Modifiers

extension Field {
    /// A backfill value computed when the migration runs, of any SQLite.swift value type.
    ///
    ///     Field(Date.self).default("Defaults.now", Defaults.now)   // static let now: @Sendable () -> Date
    ///
    /// - Parameters:
    ///   - reference: The Swift expression that names `body`, for example `"Defaults.now"`. Generated
    ///     migrations are written with it, because a closure cannot be written to a file.
    ///   - body: Produces the value, which is stored as its `datatypeValue`.
    /// - Returns: A copy of the field.
    public func `default`<V: Value>(_ reference: String, _ body: @escaping @Sendable () -> V) -> Field {
        with { $0.defaultValue = .callable(reference: reference) { body().datatypeValue } }
    }

    /// A backfill value computed when the migration runs, of any SQLite.swift value type or `nil`.
    ///
    ///     Field(Date.self).null().default("Defaults.none", Defaults.none)   // static let none: @Sendable () -> Date?
    ///
    /// - Parameters:
    ///   - reference: The Swift expression that names `body`, for example `"Defaults.none"`.
    ///   - body: Produces the value, which is stored as its `datatypeValue`, or `nil`.
    /// - Returns: A copy of the field.
    public func `default`<V: Value>(_ reference: String, _ body: @escaping @Sendable () -> V?) -> Field {
        with { $0.defaultValue = .callable(reference: reference) { body()?.datatypeValue } }
    }

    /// Names the column by a column expression. Without it the column is named after the field.
    ///
    ///     Model("Gallery").field("position", Field(Int.self).column(pos))   // .column("POS")
    ///
    /// A field does not know its table, so only a bare column is accepted; anything else is recorded in
    /// `issues` and leaves the column unset. A name with a `?`, and a column type whose affinity
    /// disagrees with the declared type, are recorded too. Name the column only when it differs from
    /// the field's name: naming the field's own column still sets it.
    ///
    /// - Parameter column: The column, `SQLite.Expression<V>(name)`.
    /// - Returns: A copy of the field.
    public func column<V: Value>(_ column: SQLite.Expression<V>) -> Field {
        typedColumn(column, as: V.self)
    }

    /// Names the column by an optional column expression, as `column(_:)` does. Optionality is not
    /// compared: declare it with `null(_:)`.
    ///
    ///     Model("Gallery").field("rating", Field(Double.self).null().column(score))   // .column("SCORE")
    ///
    /// - Parameter column: The column, `SQLite.Expression<V?>(name)`.
    /// - Returns: A copy of the field.
    public func column<V: Value>(_ column: SQLite.Expression<V?>) -> Field {
        typedColumn(column, as: V.self)
    }

    /// Adds a `COLLATE` clause.
    ///
    ///     Field(String.self).collate(.nocase)   // .collate("NOCASE")
    ///
    /// A custom name is stored as given, not quoted; a custom name with a `?` is recorded in `issues`.
    ///
    /// - Parameter collation: The collating sequence.
    /// - Returns: A copy of the field.
    public func collate(_ collation: Collation) -> Field {
        switch collation {
        case .binary:
            collate("BINARY")
        case .nocase:
            collate("NOCASE")
        case .rtrim:
            collate("RTRIM")
        case .custom(let name):
            collate(name).with {
                if name.contains("?") {
                    $0.issues.append(DeclarationIssue.questionMark(name, kind: "collation"))
                }
            }
        }
    }

    /// Makes the column a foreign key to the primary key of the model a plain `Table` names.
    ///
    ///     Field(String.self).references(tool)   // .references("TOOL")
    ///
    /// It reads its arguments as `Field.foreignKey(_:app:)` does.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    /// - Returns: A copy of the field.
    public func references(_ table: Table, app: String? = nil) -> Field {
        var issues: [String] = []
        let target = RelationTarget(table, nil, app: app, issues: &issues)
        return references(target.model, target.field).with { $0.issues += issues }
    }

    /// Makes the column a foreign key to a column of the model a plain `Table` names.
    ///
    ///     Field(String.self).references(tool, name).onUpdate(.cascade)   // .references("TOOL", "name").onUpdate(.cascade)
    ///
    /// It reads its arguments as `Field.foreignKey(_:_:app:)` does. The field keeps its declared type, so
    /// a column type whose affinity disagrees with it is recorded in `issues`; a field without a
    /// declared type is not compared.
    ///
    /// - Parameters:
    ///   - table: The referenced model's table.
    ///   - column: The referenced column.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    /// - Returns: A copy of the field.
    public func references<V: Value>(_ table: Table, _ column: SQLite.Expression<V>, app: String? = nil) -> Field {
        var issues: [String] = []
        let target = RelationTarget(table, column, app: app, issues: &issues)
        if let datatype, !SQLiteAffinity.agree(datatype, readAs: V.declaredDatatype) {
            let referenced = "\(target.model).\(target.field ?? "")"
            issues.append(DeclarationIssue.cannotReference(referenced, declared: datatype, readAs: V.declaredDatatype))
        }
        return references(target.model, target.field).with { $0.issues += issues }
    }

    private func typedColumn<V: Value>(_ column: any Expressible, as type: V.Type) -> Field {
        guard let name = ForkName.column(column, of: nil) else {
            return with { $0.issues.append(DeclarationIssue.notBare(column)) }
        }
        var issues: [String] = []
        if name.contains("?") {
            issues.append(DeclarationIssue.questionMark(name, kind: "column"))
        }
        readIssue("The field of column \(pythonRepr(name))", as: V.self, optional: nil, issues: &issues)
        return self.column(name).with { $0.issues += issues }
    }
}
