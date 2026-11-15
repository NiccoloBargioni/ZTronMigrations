import SQLite

// MARK: - Fields as columns

extension SchemaEditor {
    // Django: django.db.models.fields.Field.unique, which is also true for a primary key
    static func isUnique(_ field: Field) -> Bool {
        field.unique || field.primaryKey
    }

    // Django: BaseDatabaseSchemaEditor._field_should_be_indexed
    static func shouldBeIndexed(_ field: Field) -> Bool {
        field.dbIndex && !isUnique(field)
    }

    /// `true` when the field carries a foreign key constraint in the database.
    static func hasForeignKeyConstraint(_ field: Field) -> Bool {
        field.relation?.dbConstraint == true
    }

    // Django: django.db.models.options.Options.get_field, then Field.column
    /// The column of the field called `name`.
    ///
    /// - Throws: `MigrationError.invalid`, with the message of Django's `FieldDoesNotExist`.
    func columnName(_ name: String, in fields: FieldList, of model: Model) throws -> String {
        guard let field = fields[name], field.isConcrete else {
            throw MigrationError.invalid("\(model.name) has no field named \(pythonRepr(name))")
        }
        return field.column(named: name)
    }

    // Django: BaseDatabaseSchemaEditor._effective_default and effective_default
    /// The value existing rows get for a field: its default, or an empty string for a `NOT NULL`
    /// field that accepts blanks. `nil` is Python's `None`.
    static func effectiveDefault(_ field: Field) -> Binding? {
        switch field.defaultValue {
        case .value(let value):
            return value
        case .callable(_, let body):
            return body()
        case .notProvided:
            guard field.generated == nil, !field.null, field.blank, field.emptyStringsAllowed else {
                return nil
            }
            let isBinary = field.kind == .binary || field.datatype?.uppercased().contains("BLOB") == true
            return isBinary ? Blob(bytes: []) : ""
        }
    }

    // Django: BaseDatabaseSchemaEditor.db_default_sql
    /// The database default as it is written into an expression: a literal as it is, anything else
    /// in parentheses.
    static func databaseDefaultSQL(_ field: Field) -> SQLFragment? {
        switch field.dbDefault {
        case .none:
            nil
        case .literal(let value):
            SQLFragment(sql: "?", [value])
        case .expression(let fragment):
            SQLFragment(sql: "(\(fragment.template))", fragment.bindings)
        }
    }

    // Django: DatabaseWrapper.data_type_check_constraints
    /// The check Django's SQLite backend attaches to a column of some types.
    static func dataTypeCheck(_ field: Field, column: String) -> SQLite.Expression<Void>? {
        let name = quoteName(column)
        switch field.dataTypeCheck {
        case .none:
            return nil
        case .nonNegative:
            return SQLite.Expression<Void>("\(name) >= 0", [])
        case .jsonValid:
            return SQLite.Expression<Void>("(JSON_VALID(\(name)) OR \(name) IS NULL)", [])
        }
    }

    // Django: DatabaseSchemaEditor._collate_sql
    static func collation(_ name: String) -> Collation {
        switch name.uppercased() {
        case "BINARY":
            .binary
        case "NOCASE":
            .nocase
        case "RTRIM":
            .rtrim
        default:
            .custom(name)
        }
    }

    // Django: BaseDatabaseSchemaEditor.column_sql, and the column parts of table_sql and add_field
    /// The definition of a field's column, or `nil` for a field that is not a column.
    ///
    /// The clauses are Django's; their order is the fork's builder's.
    ///
    /// - Parameters:
    ///   - name: The field's name.
    ///   - field: The field.
    ///   - model: The model the field belongs to, which scopes relative model references.
    ///   - state: The state that holds the models the field refers to.
    func columnSpec(_ name: String, _ field: Field, of model: Model, in state: ProjectState) throws -> ColumnSpec? {
        guard field.isConcrete, let datatype = try state.datatype(of: field, in: model) else {
            return nil
        }
        let column = field.column(named: name)
        try Self.requireRenderable(column)
        try Self.requireRenderable(datatype)
        let defaultValue = field.dbDefault?.fragment
        let generated = field.generated?.expression
        for fragment in [defaultValue, generated].compactMap({ $0 }) {
            try Self.requireRenderable(fragment)
        }
        let collation = try collationName(of: field, in: model, state)
        if let collation {
            try Self.requireRenderable(collation)
        }
        return ColumnSpec(
            column,
            datatype: datatype,
            primaryKey: field.primaryKey ? (field.autoIncrement ? .autoincrement : .default) : nil,
            // Django writes no NOT NULL for a generated column.
            null: field.null || generated != nil,
            unique: field.unique && !field.primaryKey,
            check: Self.dataTypeCheck(field, column: column),
            defaultValue: defaultValue,
            collate: collation.map(Self.collation),
            generatedAs: generated,
            stored: field.generated?.stored ?? false,
            references: try columnReference(field, of: model, in: state)
        )
    }

    // Django: Field.db_parameters and ForeignKey.db_parameters, which hands on the collation of its target
    /// The collation of a field's column: its own, or for a foreign key the collation of the column
    /// it points at.
    func collationName(of field: Field, in model: Model, _ state: ProjectState) throws -> String? {
        var (field, model) = (field, model)
        for _ in 0..<32 {
            guard field.dbCollation == nil, let relation = field.relation else {
                break
            }
            let related = try state.relatedField(of: relation, from: model)
            (field, model) = (related.field, related.model)
        }
        return field.dbCollation
    }

    // Django: DatabaseSchemaEditor.sql_create_inline_fk
    /// The `REFERENCES` clause of a foreign key field that has a database constraint.
    private func columnReference(_ field: Field, of model: Model, in state: ProjectState) throws -> ColumnReference? {
        guard let relation = field.relation, relation.dbConstraint else {
            return nil
        }
        let related = try state.relatedField(of: relation, from: model)
        try Self.requireRenderable(related.model.tableName)
        try Self.requireRenderable(related.column)
        return ColumnReference(Table(related.model.tableName), column(related.column), update: relation.onUpdate,
                               delete: relation.onDelete, deferrable: relation.deferrable)
    }
}

// MARK: - Comparing fields

extension SchemaEditor {
    // Django: BaseDatabaseSchemaEditor._field_should_be_altered
    /// Whether two definitions of a field differ in a way the database can see.
    ///
    /// Attributes without an effect on the column are ignored (Django's `non_db_attrs`: here `blank`
    /// and the column name, which is compared separately), and so is the target of a relation when
    /// the table it points at stays the same.
    func fieldShouldBeAltered(_ model: Model, from old: (name: String, field: Field, state: ProjectState),
                              to new: (name: String, field: Field, state: ProjectState)) -> Bool {
        guard old.field.isConcrete || new.field.isConcrete else {
            return false
        }
        if old.field.isConcrete, new.field.isConcrete,
           old.field.column(named: old.name) != new.field.column(named: new.name) {
            return true
        }
        return Self.schemaRelevant(old.field, of: model, in: old.state) !=
            Self.schemaRelevant(new.field, of: model, in: new.state)
    }

    /// The field without the attributes that have no effect on its column.
    private static func schemaRelevant(_ field: Field, of model: Model, in state: ProjectState) -> Field {
        var relevant = field
        relevant.blank = false
        relevant.dbColumn = nil
        relevant.relation = normalizedRelation(field, of: model, in: state)
        return relevant
    }

    /// The relation with its target written as the table it resolves to, and a reference to the
    /// target's primary key written as no reference, so that equal relations compare equal however
    /// they were declared.
    private static func normalizedRelation(_ field: Field, of model: Model, in state: ProjectState) -> FieldRelation? {
        guard var relation = field.relation else {
            return nil
        }
        guard let related = try? state.relatedField(of: relation, from: model) else {
            relation.to = resolveRelation(relation.to, app: model.appLabel, model: model.name).description
            return relation
        }
        relation.to = related.model.tableName
        if related.field.primaryKey {
            relation.toField = nil
        }
        return relation
    }

    // Django: the definition BaseDatabaseSchemaEditor.column_sql returns, which DatabaseSchemaEditor._alter_field
    // compares to decide that only the column's name changed
    /// Whether two fields have the same column definition, the name aside.
    func sameColumnDefinition(_ model: Model, _ old: (field: Field, state: ProjectState),
                              _ new: (field: Field, state: ProjectState)) throws -> Bool {
        func definition(_ field: Field, _ state: ProjectState) throws -> [String?] {
            [
                try state.datatype(of: field, in: model),
                try collationName(of: field, in: model, state),
                Self.databaseDefaultSQL(field)?.sql,
                field.generated.map { "\($0.expression.sql) \($0.stored)" },
                field.generated == nil ? "\(field.null)" : nil,
                field.primaryKey ? "PRIMARY KEY" : (field.unique ? "UNIQUE" : nil)
            ]
        }
        return try definition(old.field, old.state) == definition(new.field, new.state)
    }
}
