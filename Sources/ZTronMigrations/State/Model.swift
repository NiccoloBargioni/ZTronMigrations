import SQLite

/// A table, described by chaining.
///
///     Model("Gallery")
///         .field("name", Field(String.self))
///         .field("position", Field(Int.self))
///         .field("tool", Field(String.self))
///         .primaryKey("name", "tool")
///         .table("GALLERY")
///         .check("gallery_position_gte_0", position >= 0)
///
/// A model is Django's `ModelState`: what a migration creates, and what the app declares as its
/// current schema. Declaring never throws; mistakes are reported when the model is registered.
public struct Model: Equatable, Sendable {
    /// The label of the app the model belongs to. Set when the model enters a state.
    package var appLabel = ""

    package var name: String
    package var fields = FieldList()

    /// Django: `Meta.db_table`. `nil` means `<app>_<model>`, lower case.
    package var dbTable: String?

    package var managed = true
    package var indexes: [Index] = []
    package var constraints: [Constraint] = []
    package var uniqueTogether: [[String]] = []
    package var indexTogether: [[String]] = []
    package var orderWithRespectTo: String?
    package var dbTableComment: String?
    package var swappable: String?
    package var isWithoutRowid = false
    package var isStrict = false

    /// Options without a schema effect (Django's `ordering`, `verbose_name`, ...): stored, diffed and
    /// written, never interpreted.
    package var extras: [String: OptionValue] = [:]

    /// Models this one inherits from, as `"app.Model"` or a bare name of the same app.
    package var bases: [String] = []

    /// Mistakes found while chaining, reported by `validate()`.
    package var issues: [String] = []

    /// Starts the declaration of a model.
    ///
    /// - Parameter name: The model's name, for example `Gallery`. Its table is `<app>_<name>` in lower
    ///   case unless `table(_:)` names it.
    public init(_ name: String) {
        self.name = name
    }
}

// MARK: - Chaining

extension Model {
    /// Adds a column.
    ///
    /// - Parameters:
    ///   - name: The name of the field, which is also the name of the column unless the field names one.
    ///   - field: The field.
    /// - Returns: A copy of the model.
    public func field(_ name: String, _ field: Field) -> Model {
        with {
            // The field's issues first: Python evaluates the field before CreateModel checks the names.
            $0.issues += field.issues
            if $0.fields.contains(name) {
                $0.issues.append("Found duplicate value \(name) in CreateModel fields argument.")
            }
            $0.fields[name] = field
        }
    }

    /// Declares a primary key made of several columns.
    ///
    /// A single-column key is declared on its field with `Field.primaryKey()`.
    ///
    /// - Parameter fields: The member fields, in key order.
    /// - Returns: A copy of the model.
    public func primaryKey(_ fields: String...) -> Model {
        field("pk", .compositePrimaryKey(fields))
    }

    /// Names the table.
    ///
    /// - Parameter name: The table name. An empty name leaves the default table, `app_model`, as an
    ///   empty `db_table` does in Django.
    /// - Returns: A copy of the model.
    public func table(_ name: String) -> Model {
        with { $0.dbTable = name }
    }

    /// Adds an index.
    ///
    /// - Parameter index: The index.
    /// - Returns: A copy of the model.
    public func index(_ index: Index) -> Model {
        with {
            $0.issues += index.issues
            $0.indexes.append(index)
        }
    }

    /// Adds a table constraint.
    ///
    /// - Parameter constraint: The constraint.
    /// - Returns: A copy of the model.
    public func constraint(_ constraint: Constraint) -> Model {
        with {
            $0.issues += constraint.issues
            $0.constraints.append(constraint)
        }
    }

    /// Adds `CONSTRAINT "name" CHECK (condition)`.
    ///
    /// SQL that is one bound value, which is what a Swift value such as a `String` passed here
    /// becomes, is recorded in `issues`: a bound value is not parsed as SQL.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - condition: The condition, written with the SQLite.swift DSL.
    /// - Returns: A copy of the model.
    public func check(_ name: String, _ condition: Expressible) -> Model {
        constraint(.check(name, condition))
    }

    /// Adds `CONSTRAINT "name" UNIQUE (fields)`.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - fields: The fields that are unique together.
    /// - Returns: A copy of the model.
    public func unique(_ name: String, _ fields: String...) -> Model {
        constraint(.unique(name, fields))
    }

    /// Adds a foreign key of any arity.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - fields: The referencing fields of this model.
    ///   - model: `"app.Model"`, a model of the same app by its bare name, or `"self"`.
    ///   - toFields: The referenced fields, one per referencing field.
    ///   - onUpdate: The `ON UPDATE` action.
    ///   - onDelete: The `ON DELETE` action.
    ///   - deferrable: When the constraint is checked. `nil` means immediately.
    /// - Returns: A copy of the model.
    public func foreignKey(_ name: String, _ fields: [String], references model: String, _ toFields: [String],
                           onUpdate: TableBuilder.Dependency? = nil, onDelete: TableBuilder.Dependency? = nil,
                           deferrable: Deferrable? = nil) -> Model {
        constraint(.foreignKey(name, fields, references: model, toFields, onUpdate: onUpdate, onDelete: onDelete,
                               deferrable: deferrable))
    }

    /// Adds a set of fields that are unique together, enforced by a unique index. Django: `unique_together`.
    ///
    /// - Parameter fields: The fields.
    /// - Returns: A copy of the model.
    public func uniqueTogether(_ fields: String...) -> Model {
        adding(fields, to: \.uniqueTogether)
    }

    /// Adds a set of fields that are indexed together. Django: `index_together`, kept for historical migrations.
    ///
    /// - Parameter fields: The fields.
    /// - Returns: A copy of the model.
    public func indexTogether(_ fields: String...) -> Model {
        adding(fields, to: \.indexTogether)
    }

    /// Adds a set of fields to `uniqueTogether` or `indexTogether`, unless it is there already.
    package func adding(_ fields: [String], to sets: WritableKeyPath<Model, [[String]]>) -> Model {
        with {
            if !$0[keyPath: sets].contains(fields) {
                $0[keyPath: sets].append(fields)
            }
        }
    }

    /// Orders rows with respect to a foreign key through an `_order` column. Django: `order_with_respect_to`.
    ///
    /// - Parameter field: The foreign key field.
    /// - Returns: A copy of the model.
    public func orderWithRespectTo(_ field: String) -> Model {
        with { $0.orderWithRespectTo = field }
    }

    /// Attaches a comment. SQLite has no table comments, so it is kept in state only.
    ///
    /// - Parameter text: The comment.
    /// - Returns: A copy of the model.
    public func comment(_ text: String) -> Model {
        with { $0.dbTableComment = text }
    }

    /// Leaves the table alone: it is tracked in state and never created, altered or dropped. Django: `managed = False`.
    ///
    /// - Returns: A copy of the model.
    public func unmanaged() -> Model {
        with { $0.managed = false }
    }

    /// Lets another model stand in for this one when a setting names it. Django: `swappable`.
    ///
    /// - Parameter setting: The name of the setting, for example `AUTH_USER_MODEL`.
    /// - Returns: A copy of the model.
    public func swappable(_ setting: String) -> Model {
        with { $0.swappable = setting }
    }

    /// Creates the table `WITHOUT ROWID`.
    ///
    /// - Returns: A copy of the model.
    public func withoutRowid() -> Model {
        with { $0.isWithoutRowid = true }
    }

    /// Creates the table `STRICT`. Needs SQLite 3.37.
    ///
    /// - Returns: A copy of the model.
    public func strict() -> Model {
        with { $0.isStrict = true }
    }

    /// Declares the models this one inherits from.
    ///
    /// - Parameter models: `"app.Model"`, or a model of the same app by its bare name.
    /// - Returns: A copy of the model.
    public func inheriting(_ models: String...) -> Model {
        with {
            for model in models {
                if $0.bases.contains(where: { $0.lowercased() == model.lowercased() }) {
                    $0.issues.append("Found duplicate value \(model.lowercased()) in CreateModel bases argument.")
                }
                $0.bases.append(model)
            }
        }
    }

    /// Stores an option that has no effect on the schema, such as Django's `ordering` or `verbose_name`.
    ///
    /// - Parameters:
    ///   - key: The option's name.
    ///   - value: The option's value.
    /// - Returns: A copy of the model.
    public func option(_ key: String, _ value: OptionValue) -> Model {
        with { $0.extras[key] = value }
    }

    package func with(_ change: (inout Model) -> Void) -> Model {
        var copy = self
        change(&copy)
        return copy
    }
}

// MARK: - Derived values

extension Model {
    /// Django: `ModelState.name_lower`.
    package var nameLower: String {
        name.lowercased()
    }

    /// The model's key in a project state.
    package var key: ModelKey {
        ModelKey(appLabel, nameLower)
    }

    /// `app.Model`, the form Django's messages use.
    package var label: String {
        "\(appLabel).\(name)"
    }

    // Django: Options.contribute_to_class, which takes an empty db_table for unset
    /// The name of the model's table: `dbTable`, or `app_model` when it is unset or empty.
    package var tableName: String {
        if let dbTable, !dbTable.isEmpty {
            return dbTable
        }
        return "\(appLabel)_\(nameLower)".lowercased()
    }

    // Django: django.db.migrations.state.ModelState.get_field
    /// The field called `name`. `_order` resolves to the field named by `orderWithRespectTo`.
    package func field(named name: String) -> Field? {
        if name == "_order", let orderWithRespectTo {
            return fields[orderWithRespectTo]
        }
        return fields[name]
    }

    /// The fields as a rendered Django model would have them: an implicit `id` in front when no primary
    /// key is declared, and `_order` at the end when `orderWithRespectTo` is set.
    package var effectiveFields: FieldList {
        var pairs = fields.pairs.map { ($0.name, $0.field) }
        if !pairs.contains(where: { $0.1.primaryKey }) {
            pairs.insert(("id", Field.bigAuto().with { $0.autoCreated = true }), at: 0)
        }
        if orderWithRespectTo != nil, !fields.contains("_order") {
            pairs.append(("_order", .orderWithRespectTo()))
        }
        return FieldList(pairs)
    }

    /// The primary key: a column, or the composite key.
    package var primaryKeyField: (name: String, field: Field)? {
        effectiveFields.pairs.first { $0.field.primaryKey }
    }

    // Django: django.db.migrations.state.ModelState.get_index_by_name
    package func index(named name: String) throws -> Index {
        guard let index = indexes.first(where: { $0.name == name }) else {
            throw MigrationError.invalid("No index named \(name) on model \(self.name)")
        }
        return index
    }

    // Django: django.db.migrations.state.ModelState.get_constraint_by_name
    package func constraint(named name: String) throws -> Constraint {
        guard let constraint = constraints.first(where: { $0.name == name }) else {
            throw MigrationError.invalid("No constraint named \(name) on model \(self.name)")
        }
        return constraint
    }

    // Django: django.db.migrations.state.ModelState.__init__ and operations.models.CreateModel.__init__
    /// The checks Django performs when a `ModelState` or a `CreateModel` is constructed.
    package func validate() throws {
        if let issue = issues.first {
            throw MigrationError.badMigration(issue)
        }
        if name.isEmpty {
            throw MigrationError.badMigration("A model needs a name.")
        }
        for index in indexes where index.name.isEmpty {
            throw MigrationError.badMigration(
                "Indexes passed to ModelState require a name attribute. <Index: fields=" +
                    "\(pythonRepr(index.fields))> doesn't have one."
            )
        }
        for index in indexes where !index.fields.isEmpty && !index.expressions.isEmpty {
            throw MigrationError.badMigration("Index.fields and expressions are mutually exclusive.")
        }
        try validateParts()
        let fragments = indexes.flatMap { $0.expressions + ($0.condition.map { [$0] } ?? []) } +
            constraints.flatMap(\.fragments) +
            fields.pairs.compactMap { $0.field.generated?.expression } +
            fields.pairs.compactMap { $0.field.dbDefault?.fragment }
        for fragment in fragments where !fragment.isValid {
            throw MigrationError.badMigration(
                "The SQL fragment \(pythonRepr(fragment.template)) of model \(name) must contain exactly one " +
                    "'?' per bound value, and only as a placeholder."
            )
        }
    }

    /// The checks Django performs when the parts of a model are constructed: its indexes, its
    /// composite primary key, its foreign keys and its constraints.
    private func validateParts() throws {
        // Django: django.db.models.indexes.Index.__init__, which AddIndex runs for the index it carries.
        for index in indexes {
            try index.validate()
        }
        // Django: django.db.models.fields.composite.CompositePrimaryKey.__init__
        for members in fields.pairs.compactMap(\.field.compositeFields) {
            if members.isEmpty || Set(members).count != members.count {
                throw MigrationError.badMigration("CompositePrimaryKey args must be unique strings.")
            }
            if members.count == 1 {
                throw MigrationError.badMigration("CompositePrimaryKey must include at least two fields.")
            }
        }
        for (fieldName, field) in fields.pairs {
            try field.requireReferences(fieldName, model: name)
        }
        // What AddConstraint checks about the constraint it carries: the two sides of a foreign key.
        for constraint in constraints {
            try constraint.validate(model: name)
        }
    }
}

// MARK: - Keys, references and option values

/// `(app_label, model_name)` with the model name in lower case, the key of `ProjectState.models`.
package struct ModelKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    package let app: String
    package let name: String

    package init(_ app: String, _ name: String) {
        self.app = app
        self.name = name.lowercased()
    }

    package static func < (lhs: ModelKey, rhs: ModelKey) -> Bool {
        lhs.app != rhs.app ? pythonLess(lhs.app, rhs.app) : pythonLess(lhs.name, rhs.name)
    }

    package var description: String {
        "\(app).\(name)"
    }
}

// Django: django.db.migrations.utils.resolve_relation
/// Turns a model reference into a key.
///
/// - Parameters:
///   - reference: `"app.Model"`, a bare model name, or `"self"`.
///   - app: The app that scopes a bare name.
///   - model: The model that `"self"` refers to.
package func resolveRelation(_ reference: String, app: String, model: String) -> ModelKey {
    if reference == "self" {
        return ModelKey(app, model)
    }
    if let dot = reference.firstIndex(of: ".") {
        return ModelKey(String(reference[..<dot]), String(reference[reference.index(after: dot)...]))
    }
    return ModelKey(app, reference)
}

/// The value of a model option that has no schema effect.
public enum OptionValue: Hashable, Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral {
    /// A string.
    case string(String)
    /// An integer.
    case integer(Int)
    /// A floating point number.
    case double(Double)
    /// A boolean.
    case bool(Bool)
    /// A list of values.
    case list([OptionValue])

    public init(stringLiteral value: String) {
        self = .string(value)
    }

    public init(integerLiteral value: Int) {
        self = .integer(value)
    }

    public init(floatLiteral value: Double) {
        self = .double(value)
    }

    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }

    public init(arrayLiteral elements: OptionValue...) {
        self = .list(elements)
    }
}
