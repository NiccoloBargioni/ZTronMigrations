import SQLite

/// A column of a model, described by chaining.
///
///     Field(String.self).null().unique()
///     Field.char(30).default("untitled")
///     Field.foreignKey("ztron.Tool").onDelete(.cascade)
///
/// Two vocabularies produce the same value: `Field(V.self)` for any SQLite.swift value type, and the
/// Django-named factories (`.integer()`, `.char(_:)`, ...) that reproduce Django's SQLite column types.
public struct Field: Equatable, Sendable {
    /// What the field was created as. The writer emits the same call again.
    package indirect enum Kind: Hashable, Sendable {
        case value(String)
        case sql(String)
        case auto, bigAuto, smallAuto
        case integer, bigInteger, smallInteger
        case positiveInteger, positiveBigInteger, positiveSmallInteger
        case boolean
        case char(Int?)
        case slug(Int)
        case text, json
        case float, decimal
        case date, dateTime, time, duration
        case binary, uuid
        case foreignKey, oneToOne
        case generated(Kind)
        case compositePrimaryKey
    }

    /// The check Django's SQLite backend attaches to a column of some types.
    package enum DataTypeCheck: Equatable, Sendable {
        /// `"col" >= 0`
        case nonNegative
        /// `(JSON_VALID("col") OR "col" IS NULL)`
        case jsonValid
    }

    package var kind: Kind

    /// The declared SQL type. `nil` for a relation that takes the type of the column it points at.
    package var datatype: String?

    /// Django's `rel_db_type`: the type a foreign key to this field gets, when it differs.
    package var relatedDatatype: String?

    package var null = false
    package var blank = false

    /// Django's per-class `empty_strings_allowed`.
    package var emptyStringsAllowed = false

    package var defaultValue = FieldDefault.notProvided
    package var dbDefault: DatabaseDefault?
    package var primaryKey = false
    package var autoIncrement = false
    package var unique = false
    package var dbIndex = false
    package var dbColumn: String?
    package var dbCollation: String?
    package var dbComment: String?
    package var dataTypeCheck: DataTypeCheck?
    package var generated: GeneratedColumn?
    package var relation: FieldRelation?

    /// The member fields of a composite primary key.
    package var compositeFields: [String]?

    /// `true` for the `id` a model gets when it declares no primary key.
    package var autoCreated = false

    /// What a typed form could not lower, in the order it was found. The operation that carries the
    /// field throws the first one.
    package var issues: [String] = []

    package init(kind: Kind, datatype: String?) {
        self.kind = kind
        self.datatype = datatype
    }
}

// MARK: - Modifiers

extension Field {
    /// Allows `NULL`.
    ///
    /// - Parameter allowed: Pass `false` to make the column `NOT NULL` again.
    /// - Returns: A copy of the field.
    public func null(_ allowed: Bool = true) -> Field {
        with { $0.null = allowed }
    }

    /// Declares that an empty string is an acceptable value, which lets a `NOT NULL` text column be
    /// added to a table that already has rows without asking for a default.
    ///
    /// - Parameter allowed: Pass `false` to undo.
    /// - Returns: A copy of the field.
    public func blank(_ allowed: Bool = true) -> Field {
        with { $0.blank = allowed }
    }

    /// The value existing rows get when the column is added or becomes `NOT NULL`.
    ///
    /// As in Django, the value backfills rows and is then dropped from the column, unless
    /// `dbDefault(_:)` is set as well.
    ///
    /// - Parameter value: The backfill value.
    /// - Returns: A copy of the field.
    public func `default`<V: Value>(_ value: V) -> Field {
        with { $0.defaultValue = .value(value.datatypeValue) }
    }

    /// A backfill value computed when the migration runs.
    ///
    /// - Parameters:
    ///   - reference: The Swift expression that names `body`, for example `"Defaults.now"`. Generated
    ///     migrations are written with it, because a closure cannot be written to a file.
    ///   - body: Produces the value.
    /// - Returns: A copy of the field.
    public func `default`(_ reference: String, _ body: @escaping @Sendable () -> Binding?) -> Field {
        with { $0.defaultValue = .callable(reference: reference, body: body) }
    }

    /// A `DEFAULT` that stays on the column.
    ///
    /// - Parameter value: A literal.
    /// - Returns: A copy of the field.
    public func dbDefault<V: Value>(_ value: V) -> Field {
        with { $0.dbDefault = .literal(value.datatypeValue) }
    }

    /// A `DEFAULT` that stays on the column and is computed by SQLite, such as `CURRENT_TIMESTAMP`.
    ///
    /// - Parameter expression: The default expression.
    /// - Returns: A copy of the field.
    public func dbDefault(expression: Expressible) -> Field {
        with { $0.dbDefault = .expression(SQLFragment(expression)) }
    }

    /// Makes the column the primary key of its table.
    ///
    /// - Parameter isKey: Pass `false` to undo.
    /// - Returns: A copy of the field.
    public func primaryKey(_ isKey: Bool = true) -> Field {
        with { $0.primaryKey = isKey }
    }

    /// Adds a `UNIQUE` constraint to the column.
    ///
    /// - Parameter isUnique: Pass `false` to undo.
    /// - Returns: A copy of the field.
    public func unique(_ isUnique: Bool = true) -> Field {
        with { $0.unique = isUnique }
    }

    /// Creates an index on the column.
    ///
    /// - Parameter isIndexed: Pass `false` to undo, for example on a foreign key, which is indexed by default.
    /// - Returns: A copy of the field.
    public func indexed(_ isIndexed: Bool = true) -> Field {
        with { $0.dbIndex = isIndexed }
    }

    /// Names the column. Without it the column is named after the field.
    ///
    /// - Parameter name: The column name.
    /// - Returns: A copy of the field.
    public func column(_ name: String) -> Field {
        with { $0.dbColumn = name }
    }

    /// Adds a `COLLATE` clause.
    ///
    /// - Parameter collation: The name of the collating sequence, for example `NOCASE`.
    /// - Returns: A copy of the field.
    public func collate(_ collation: String) -> Field {
        with { $0.dbCollation = collation }
    }

    /// Attaches a comment. SQLite has no column comments, so it is kept in state only.
    ///
    /// - Parameter text: The comment.
    /// - Returns: A copy of the field.
    public func comment(_ text: String) -> Field {
        with { $0.dbComment = text }
    }

    /// Makes the column a foreign key.
    ///
    /// - Parameters:
    ///   - model: `"app.Model"`, a model of the same app by its bare name, or `"self"`.
    ///   - field: The referenced field. `nil` means the primary key.
    /// - Returns: A copy of the field.
    public func references(_ model: String, _ field: String? = nil) -> Field {
        with {
            var relation = $0.relation ?? FieldRelation(to: model)
            relation.to = model
            relation.toField = field
            $0.relation = relation
        }
    }

    /// The `ON DELETE` action of a foreign key.
    ///
    /// - Parameter action: The action, or `nil` for none.
    /// - Returns: A copy of the field.
    public func onDelete(_ action: TableBuilder.Dependency?) -> Field {
        withRelation { $0.onDelete = action }
    }

    /// The `ON UPDATE` action of a foreign key.
    ///
    /// - Parameter action: The action, or `nil` for none.
    /// - Returns: A copy of the field.
    public func onUpdate(_ action: TableBuilder.Dependency?) -> Field {
        withRelation { $0.onUpdate = action }
    }

    /// When a foreign key is checked. The default is `DEFERRABLE INITIALLY DEFERRED`, as Django emits.
    ///
    /// - Parameter mode: The mode, or `nil` for a constraint that is checked immediately.
    /// - Returns: A copy of the field.
    public func deferrable(_ mode: Deferrable?) -> Field {
        withRelation { $0.deferrable = mode }
    }

    /// Keeps the relation in state but emits no `REFERENCES` clause. Django: `db_constraint=False`.
    ///
    /// - Returns: A copy of the field.
    public func unconstrained() -> Field {
        withRelation { $0.dbConstraint = false }
    }

    /// Changes a clause of the foreign key. A clause may be written before `references(_:_:)`: it is
    /// kept on a relation without a target, which `references` then completes. A field that is left
    /// with such a relation is a mistake `requireReferences` reports.
    private func withRelation(_ change: (inout FieldRelation) -> Void) -> Field {
        with {
            var relation = $0.relation ?? FieldRelation(to: "")
            change(&relation)
            $0.relation = relation
        }
    }

    /// Refuses a field with foreign key clauses that never got `references(_:_:)`.
    func requireReferences(_ name: String, model: String) throws {
        if relation?.to.isEmpty == true {
            throw MigrationError.badMigration(
                "The field \(pythonRepr(name)) of model \(model) has foreign key clauses (onDelete, onUpdate, " +
                    "deferrable or unconstrained) but no references(_:_:)."
            )
        }
    }

    package func with(_ change: (inout Field) -> Void) -> Field {
        var copy = self
        change(&copy)
        return copy
    }
}

// MARK: - Derived values

extension Field {
    /// The name of the column for a field called `name`.
    package func column(named name: String) -> String {
        dbColumn ?? name
    }

    /// Django: `Field.has_default()`.
    package var hasDefault: Bool {
        defaultValue != .notProvided
    }

    /// `true` for a field that maps to a column.
    package var isConcrete: Bool {
        compositeFields == nil
    }

    /// Django: `field.remote_field is not None`.
    package var isRelation: Bool {
        relation != nil
    }
}

// MARK: - Parts

/// The backfill value of a field. Django: `Field.default`.
package enum FieldDefault: Equatable, Sendable {
    /// Django: `NOT_PROVIDED`.
    case notProvided

    /// A fixed value.
    case value(Binding?)

    /// A value computed at migration time. `reference` is the Swift expression that names `body`.
    case callable(reference: String, body: @Sendable () -> Binding?)

    package static func == (lhs: FieldDefault, rhs: FieldDefault) -> Bool {
        switch (lhs, rhs) {
        case (.notProvided, .notProvided):
            true
        case (.value(let left), .value(let right)):
            sameLiteral(left, right)
        case (.callable(let left, _), .callable(let right, _)):
            left == right
        default:
            false
        }
    }
}

/// The `DEFAULT` clause of a column. Django: `Field.db_default`.
package enum DatabaseDefault: Equatable, Sendable {
    /// A constant. Only this form can be added with `ALTER TABLE ... ADD COLUMN`.
    case literal(Binding?)

    /// An expression SQLite evaluates.
    case expression(SQLFragment)

    package static func == (lhs: DatabaseDefault, rhs: DatabaseDefault) -> Bool {
        switch (lhs, rhs) {
        case (.literal(let left), .literal(let right)):
            sameLiteral(left, right)
        case (.expression(let left), .expression(let right)):
            left == right
        default:
            false
        }
    }

    /// The default as a fragment for a column definition.
    package var fragment: SQLFragment {
        switch self {
        case .literal(let value): SQLFragment(sql: "?", [value])
        case .expression(let fragment): fragment
        }
    }
}

/// `GENERATED ALWAYS AS (expression) STORED | VIRTUAL`. Django: `GeneratedField`.
package struct GeneratedColumn: Equatable, Sendable {
    package var expression: SQLFragment
    package var stored: Bool
}

/// The foreign key side of a field. Django: `ForeignKey.remote_field`.
package struct FieldRelation: Equatable, Sendable {
    /// `"app.Model"`, a bare model name of the same app, or `"self"`.
    package var to: String

    /// The referenced field. `nil` means the primary key.
    package var toField: String?

    package var onDelete: TableBuilder.Dependency?
    package var onUpdate: TableBuilder.Dependency?
    package var dbConstraint = true
    package var deferrable: Deferrable? = .initiallyDeferred
    package var oneToOne = false

    package init(to: String) {
        self.to = to
    }
}
