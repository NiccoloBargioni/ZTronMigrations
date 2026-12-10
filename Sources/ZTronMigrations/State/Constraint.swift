import SQLite

/// A table constraint of a model.
///
///     .check("gallery_position_gte_0", position >= 0)
///     .unique("gallery_tool_position_uniq", "tool", "position")
///     .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "ztron.Tool", ["name", "tab"],
///                 onUpdate: .cascade, onDelete: .cascade)
public struct Constraint: Equatable, Sendable {
    package enum Kind: Equatable, Sendable {
        /// Django: `CheckConstraint`.
        case check(SQLFragment)

        /// Django: `UniqueConstraint`. With a condition or expressions it is a unique index.
        case unique(fields: [String], expressions: [SQLFragment], condition: SQLFragment?)

        /// A composite foreign key, which Django does not model.
        case foreignKey(ForeignKey)
    }

    /// A table-level `FOREIGN KEY (...) REFERENCES ...`.
    package struct ForeignKey: Equatable, Sendable {
        package var fields: [String]

        /// `"app.Model"`, a bare model name of the same app, or `"self"`.
        package var to: String
        package var toFields: [String]
        package var onUpdate: TableBuilder.Dependency?
        package var onDelete: TableBuilder.Dependency?
        package var deferrable: Deferrable?

        package init(fields: [String], to: String, toFields: [String], onUpdate: TableBuilder.Dependency? = nil,
                     onDelete: TableBuilder.Dependency? = nil, deferrable: Deferrable? = nil) {
            self.fields = fields
            self.to = to
            self.toFields = toFields
            self.onUpdate = onUpdate
            self.onDelete = onDelete
            self.deferrable = deferrable
        }
    }

    package var name: String
    package var kind: Kind

    /// What a typed form could not lower, in the order it was found. The operation that carries the
    /// constraint throws the first one.
    package var issues: [String] = []

    package init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }

    /// `CONSTRAINT "name" CHECK (condition)`.
    ///
    /// SQL that is one bound value, which is what a Swift value such as a `String` passed here
    /// becomes, is recorded in `issues`: a bound value is not parsed as SQL.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - condition: The condition, written with the SQLite.swift DSL.
    public static func check(_ name: String, _ condition: Expressible) -> Constraint {
        Constraint(name: name, kind: .check(SQLFragment(condition))).recordingBoundValues([condition])
    }

    /// `CONSTRAINT "name" UNIQUE (fields)`.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - fields: The fields that are unique together.
    public static func unique(_ name: String, _ fields: String...) -> Constraint {
        Constraint(name: name, kind: .unique(fields: fields, expressions: [], condition: nil))
    }

    /// A unique constraint on fields, optionally limited to the rows that satisfy a condition.
    ///
    /// SQL that is one bound value, which is what a Swift value such as a `String` passed here
    /// becomes, is recorded in `issues`: a bound value is not parsed as SQL.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - fields: The fields that are unique together.
    ///   - condition: When given, the constraint becomes a partial unique index.
    public static func unique(_ name: String, _ fields: [String], where condition: Expressible? = nil) -> Constraint {
        Constraint(name: name, kind: .unique(fields: fields, expressions: [],
                                             condition: condition.map { SQLFragment($0) }))
            .recordingBoundValues([condition].compactMap { $0 })
    }

    /// A unique index on expressions.
    ///
    /// SQL that is one bound value, which is what a Swift value such as a `String` passed here
    /// becomes, is recorded in `issues`: a bound value is not parsed as SQL.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - expressions: The expressions that are unique together.
    ///   - condition: When given, the index is partial.
    public static func unique(_ name: String, expressions: [Expressible],
                              where condition: Expressible? = nil) -> Constraint {
        Constraint(name: name, kind: .unique(fields: [], expressions: expressions.map { SQLFragment($0) },
                                             condition: condition.map { SQLFragment($0) }))
            .recordingBoundValues(expressions + [condition].compactMap { $0 })
    }

    /// `CONSTRAINT "name" FOREIGN KEY (fields) REFERENCES model (toFields)`, of any arity.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - fields: The referencing fields of this model.
    ///   - model: `"app.Model"`, a model of the same app by its bare name, or `"self"`.
    ///   - toFields: The referenced fields, one per referencing field.
    ///   - onUpdate: The `ON UPDATE` action.
    ///   - onDelete: The `ON DELETE` action.
    ///   - deferrable: When the constraint is checked. `nil` means immediately.
    public static func foreignKey(_ name: String, _ fields: [String], references model: String, _ toFields: [String],
                                  onUpdate: TableBuilder.Dependency? = nil, onDelete: TableBuilder.Dependency? = nil,
                                  deferrable: Deferrable? = nil) -> Constraint {
        Constraint(name: name, kind: .foreignKey(ForeignKey(fields: fields, to: model, toFields: toFields,
                                                            onUpdate: onUpdate, onDelete: onDelete,
                                                            deferrable: deferrable)))
    }

    /// Records S10 for each piece of SQL that is one bound value: a Swift value passed where SQL is expected.
    private func recordingBoundValues(_ sql: [any Expressible]) -> Constraint {
        var copy = self
        copy.issues += sql.filter(DeclarationIssue.isBoundValue).map {
            DeclarationIssue.boundValue($0, of: "constraint \(pythonRepr(name))")
        }
        return copy
    }

    /// The foreign key, when the constraint is one.
    package var foreignKey: ForeignKey? {
        if case .foreignKey(let foreignKey) = kind {
            return foreignKey
        }
        return nil
    }

    /// Every SQL fragment the constraint carries, for validation and identifier scans.
    package var fragments: [SQLFragment] {
        switch kind {
        case .check(let condition):
            [condition]
        case .unique(_, let expressions, let condition):
            expressions + (condition.map { [$0] } ?? [])
        case .foreignKey:
            []
        }
    }
}
