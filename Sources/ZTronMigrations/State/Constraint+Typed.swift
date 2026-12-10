import SQLite

extension Constraint {
    /// A unique constraint on columns, optionally limited to the rows that satisfy a condition.
    ///
    ///     .unique("gallery_title_uniq", title, where: position >= 0)   // .unique("gallery_title_uniq", ["title"], where: position >= 0)
    ///
    /// A constraint does not know its model's table, so each column is bare; a column that is not is
    /// recorded in `issues` and left out.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - column: The first column.
    ///   - more: The other columns that are unique together with it.
    ///   - condition: When given, the constraint becomes a partial unique index.
    public static func unique(_ name: String, _ column: any ExpressionType, _ more: any ExpressionType...,
                              where condition: Expressible? = nil) -> Constraint {
        var issues: [String] = []
        let fields = ForkName.fields([column] + more, of: "constraint \(pythonRepr(name))", table: nil, issues: &issues)
        return unique(name, fields, where: condition).with { $0.issues = issues + $0.issues }
    }

    /// `CONSTRAINT "name" FOREIGN KEY (columns) REFERENCES table (toColumns)`, of any arity, to the model a
    /// plain `Table` names.
    ///
    ///     Constraint.foreignKey("fk", [toolName], references: tool, [tool[name]])   // .foreignKey("fk", ["tool"], references: "TOOL", ["name"])
    ///
    /// The referencing columns are bare, because a constraint does not know its table; the referenced
    /// ones are bare or qualified by `table`. Without `app:` the model's name resolves in the app of the
    /// declaring model. A column that names no field is recorded in `issues` and left out, and so are a
    /// table with a database, an alias or a clause, a name with a `.`, and a label that is empty or
    /// contains a `.`.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - columns: The referencing columns of the model.
    ///   - table: The referenced model's table.
    ///   - app: The referenced model's app, or `nil` for the app of the declaring model.
    ///   - toColumns: The referenced columns, one per referencing column.
    ///   - onUpdate: The `ON UPDATE` action.
    ///   - onDelete: The `ON DELETE` action.
    ///   - deferrable: When the constraint is checked. `nil` means immediately.
    public static func foreignKey(_ name: String, _ columns: [any ExpressionType], references table: Table,
                                  app: String? = nil, _ toColumns: [any ExpressionType],
                                  onUpdate: TableBuilder.Dependency? = nil, onDelete: TableBuilder.Dependency? = nil,
                                  deferrable: Deferrable? = nil) -> Constraint {
        typedForeignKey(name, columns, of: "constraint \(pythonRepr(name))", references: table, app: app, toColumns,
                        onUpdate: onUpdate, onDelete: onDelete, deferrable: deferrable)
    }

    /// The typed foreign key of `Constraint` and `Model`, which differ only in how they read the
    /// referencing columns. Issues are recorded in the order of the arguments: the referencing columns,
    /// the table, the referenced columns.
    ///
    /// - Parameters:
    ///   - owner: The owner's words for the referencing columns: `constraint 'fk'`, `model GALLERY`.
    ///   - table: The table a referencing column may be qualified by, or `nil` when only a bare one reads.
    package static func typedForeignKey(_ name: String, _ columns: [any ExpressionType], of owner: String,
                                        table: String? = nil, references target: Table, app: String? = nil,
                                        _ toColumns: [any ExpressionType], onUpdate: TableBuilder.Dependency? = nil,
                                        onDelete: TableBuilder.Dependency? = nil,
                                        deferrable: Deferrable? = nil) -> Constraint {
        var issues: [String] = []
        let fields = ForkName.fields(columns, of: owner, table: table, issues: &issues)
        let reference = ForkName.reference(target, app: app, issues: &issues) ?? ""
        let toFields = ForkName.fields(toColumns, of: "model \(reference)", table: ForkName.table(target), issues: &issues)
        return foreignKey(name, fields, references: reference, toFields, onUpdate: onUpdate, onDelete: onDelete,
                          deferrable: deferrable).with { $0.issues = issues }
    }

    package func with(_ change: (inout Constraint) -> Void) -> Constraint {
        var copy = self
        change(&copy)
        return copy
    }
}
