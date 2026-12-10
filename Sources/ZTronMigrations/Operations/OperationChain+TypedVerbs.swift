import SQLite

// The verbs of a migration, with the model named by a plain `Table` and a field by its column. Each
// overload appends the operations its String twin appends, so the optimizer and the writer never see a
// typed argument. A verb that cannot read an argument appends one declaration that fails validation
// with the first issue, in place of its operations. Every overload is `@_disfavoredOverload`, so that a
// chain of String calls with one wrong link still reports that link.

// MARK: - Models

extension OperationChain {
    /// Drops the table of the model a plain `Table` names. Django: `DeleteModel`.
    ///
    ///     .deleteModel(gallery)   // .deleteModel("GALLERY")
    ///
    /// A table with a database, an alias or a clause, and a name with a `.`, cannot name a model; the
    /// chain then holds the issue instead, which validation reports.
    ///
    /// - Parameter table: The model's table, whose name is the model's.
    /// - Returns: A copy with what `deleteModel(_:)` appends for the model's name.
    @_disfavoredOverload
    public func deleteModel(_ table: Table) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([DeleteModel(name: name)], unless: issues)
    }

    /// Renames a model named by its table, and moves its table to the new name. Django: `RenameModel`,
    /// then `AlterModelTable`.
    ///
    ///     .renameModel(gallery, to: picture)   // .renameModel("GALLERY", to: "PICTURE").alterModelTable("PICTURE", to: "PICTURE")
    ///
    /// A renamed model keeps its table, so the model's table follows its name in a second operation,
    /// which renames the table and leaves the foreign keys of other tables pointing at it. Each table
    /// is read as by `deleteModel(_:)`, and a new name with a `?`, which becomes a table name, is an
    /// issue too.
    ///
    /// - Parameters:
    ///   - table: The model's current table.
    ///   - newTable: The model's new table, whose name is the model's new name.
    /// - Returns: A copy with what `renameModel(_:to:)` and `alterModelTable(_:to:)` append for the two names.
    @_disfavoredOverload
    public func renameModel(_ table: Table, to newTable: Table) -> Self {
        var issues: [String] = []
        let oldName = ForkName.modelName(table, issues: &issues) ?? ""
        let newName = ForkName.modelName(newTable, issues: &issues) ?? ""
        checkTableName(newName, &issues)
        return appending([RenameModel(oldName: oldName, newName: newName),
                          AlterModelTable(name: newName, table: newName)], unless: issues)
    }

    /// Moves a model's table to the one a plain `Table` names, keeping the model's name. Django:
    /// `AlterModelTable`.
    ///
    ///     .alterModelTable("VisualMedia", to: visualMedia)   // .alterModelTable("VisualMedia", to: "VISUAL_MEDIA")
    ///
    /// This is the verb of a model whose name is not its table's, as `Model.table(_:)` declares it. A
    /// table with a database, an alias or a clause, and a name with a `?`, are issues. `nil`, which goes
    /// back to `<app>_<model>`, takes the String form.
    ///
    /// - Parameters:
    ///   - name: The model's name.
    ///   - table: The new table.
    /// - Returns: A copy with what `alterModelTable(_:to:)` appends for the table's name.
    @_disfavoredOverload
    public func alterModelTable(_ name: String, to table: Table) -> Self {
        var issues: [String] = []
        let tableName = ForkName.table(table)
        if tableName == nil {
            issues.append(DeclarationIssue.notPlain(table, naming: "table"))
        }
        checkTableName(tableName ?? "", &issues)
        return appending([AlterModelTable(name: name, table: tableName)], unless: issues)
    }

    /// Changes the comment on the table of the model a plain `Table` names, in state only. Django:
    /// `AlterModelTableComment`.
    ///
    ///     .alterModelTableComment(gallery, to: "Photos")   // .alterModelTableComment("GALLERY", to: "Photos")
    ///
    /// The table is read as by `deleteModel(_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - comment: The new comment, or `nil` for none.
    /// - Returns: A copy with what `alterModelTableComment(_:to:)` appends for the model's name.
    @_disfavoredOverload
    public func alterModelTableComment(_ table: Table, to comment: String?) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([AlterModelTableComment(name: name, tableComment: comment)], unless: issues)
    }

    /// Replaces the options of the model a plain `Table` names that have no schema effect, and
    /// `managed`. Django: `AlterModelOptions`.
    ///
    ///     .alterModelOptions(gallery, ["verbose_name": "photo"])   // .alterModelOptions("GALLERY", ["verbose_name": "photo"])
    ///
    /// The table is read as by `deleteModel(_:)`. The options are stored as given.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - options: Option name to value. An option that is left out is removed.
    /// - Returns: A copy with what `alterModelOptions(_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func alterModelOptions(_ table: Table, _ options: [String: OptionValue]) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([AlterModelOptions(name: name, options: options)], unless: issues)
    }

    /// Changes the sets of fields that are unique together, each field named by its column. Django:
    /// `AlterUniqueTogether`.
    ///
    ///     .alterUniqueTogether(gallery, [[name, title], [tab, position]])   // .alterUniqueTogether("GALLERY", [["name", "title"], ["tab", "position"]])
    ///
    /// The table is read as by `deleteModel(_:)`. Each column is bare, or qualified by the model's
    /// table; anything else names no field and is an issue.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - sets: The new sets, each a list of columns; empty removes them all.
    /// - Returns: A copy with what `alterUniqueTogether(_:_:)` appends for the names.
    @_disfavoredOverload
    public func alterUniqueTogether(_ table: Table, _ sets: [[any ExpressionType]]) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        let fields = sets.map { ForkName.fields($0, of: "model \(name)", table: name, issues: &issues) }
        return appending([AlterUniqueTogether(name: name, uniqueTogether: fields)], unless: issues)
    }

    /// Changes the sets of fields that are indexed together, each field named by its column. Django:
    /// `AlterIndexTogether`, kept for historical migrations.
    ///
    ///     .alterIndexTogether(gallery, [[gallery[toolName], tab]])   // .alterIndexTogether("GALLERY", [["tool", "tab"]])
    ///
    /// The table and the columns are read as by `alterUniqueTogether(_:_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - sets: The new sets, each a list of columns; empty removes them all.
    /// - Returns: A copy with what `alterIndexTogether(_:_:)` appends for the names.
    @_disfavoredOverload
    public func alterIndexTogether(_ table: Table, _ sets: [[any ExpressionType]]) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        let fields = sets.map { ForkName.fields($0, of: "model \(name)", table: name, issues: &issues) }
        return appending([AlterIndexTogether(name: name, indexTogether: fields)], unless: issues)
    }

    /// Adds or removes the `_order` column of the model a plain `Table` names. Django:
    /// `AlterOrderWithRespectTo`.
    ///
    ///     .alterOrderWithRespectTo(gallery, parent)   // .alterOrderWithRespectTo("GALLERY", "parent")
    ///
    /// The table and the column are read as by `alterUniqueTogether(_:_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column of the foreign key rows are ordered with respect to, or `nil` to stop ordering.
    /// - Returns: A copy with what `alterOrderWithRespectTo(_:_:)` appends for the names.
    @_disfavoredOverload
    public func alterOrderWithRespectTo(_ table: Table, _ column: (any ExpressionType)?) -> Self {
        var issues: [String] = []
        let name = ForkName.modelName(table, issues: &issues) ?? ""
        let field = column.map { ForkName.fields([$0], of: "model \(name)", table: name, issues: &issues).first ?? "" }
        return appending([AlterOrderWithRespectTo(name: name, orderWithRespectTo: field)], unless: issues)
    }

    /// Records S3 for a table name with a `?`, which a schema statement cannot hold.
    private func checkTableName(_ name: String, _ issues: inout [String]) {
        if name.contains("?") {
            issues.append(DeclarationIssue.questionMark(name, kind: "table"))
        }
    }
}

// MARK: - Fields

/// What a field verb read: the model's name, the field's name and the field, and the issues recorded.
private typealias FieldArguments = (model: String, name: String, field: Field, issues: [String])

extension OperationChain {
    /// Adds a column to the model a plain `Table` names, declared as `Field(V.self)`: the column-only
    /// form, for new fields. Django: `AddField`.
    ///
    ///     .addField(gallery, position)   // .addField("GALLERY", "position", Field(Int.self))
    ///
    /// The field is `NOT NULL` without a default, so it cannot be added to a table that has rows; such a
    /// field takes the form with a field and a default. The table is read as by `deleteModel(_:)`. The
    /// column is bare, or qualified by the model's table; anything else names no field. A column name
    /// with a `?` cannot be written into the schema. Each is an issue.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V>(name)`, which names the field.
    /// - Returns: A copy with what `addField(_:_:_:preserveDefault:)` appends for the names and `Field(V.self)`.
    @_disfavoredOverload
    public func addField<V: Value>(_ table: Table, _ column: SQLite.Expression<V>) -> Self {
        addingField(fieldArguments(table, column, as: V.self, optional: false, nil), preserveDefault: true)
    }

    /// Adds a column that allows `NULL` to the model a plain `Table` names, declared as
    /// `Field(V.self).null()`: the column-only form, for new fields. Django: `AddField`.
    ///
    ///     .addField(gallery, rating)   // .addField("GALLERY", "rating", Field(Double.self).null())
    ///
    /// The table and the column are read as by `addField(_:_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V?>(name)`, which names the field.
    /// - Returns: A copy with what `addField(_:_:_:preserveDefault:)` appends for the names and
    ///   `Field(V.self).null()`.
    @_disfavoredOverload
    public func addField<V: Value>(_ table: Table, _ column: SQLite.Expression<V?>) -> Self {
        addingField(fieldArguments(table, column, as: V.self, optional: true, nil), preserveDefault: true)
    }

    /// Adds a column to the model a plain `Table` names, with its field. Django: `AddField`.
    ///
    ///     .addField(gallery, position, Field(Int.self).default(0))   // .addField("GALLERY", "position", Field(Int.self).default(0))
    ///
    /// The table and the column are read as by `addField(_:_:)`. A field whose `column(_:)` names
    /// another column, a declared type whose affinity disagrees with `V`'s, and a field that allows
    /// `NULL` are issues too; a field without a declared type, such as a relation, is not compared. A
    /// field whose name is not its column keeps the String form.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V>(name)`, which names the field.
    ///   - field: The field. A `NOT NULL` field needs a default to backfill existing rows.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with what `addField(_:_:_:preserveDefault:)` appends for the names and the field.
    @_disfavoredOverload
    public func addField<V: Value>(_ table: Table, _ column: SQLite.Expression<V>, _ field: Field,
                                   preserveDefault: Bool = true) -> Self {
        addingField(fieldArguments(table, column, as: V.self, optional: false, field), preserveDefault: preserveDefault)
    }

    /// Adds a column that allows `NULL` to the model a plain `Table` names, with its field. Django:
    /// `AddField`.
    ///
    ///     .addField(gallery, rating, .float().null())   // .addField("GALLERY", "rating", .float().null())
    ///
    /// It reads its arguments as `addField(_:_:_:preserveDefault:)` does, and records a field that is
    /// `NOT NULL`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V?>(name)`, which names the field.
    ///   - field: The field.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with what `addField(_:_:_:preserveDefault:)` appends for the names and the field.
    @_disfavoredOverload
    public func addField<V: Value>(_ table: Table, _ column: SQLite.Expression<V?>, _ field: Field,
                                   preserveDefault: Bool = true) -> Self {
        addingField(fieldArguments(table, column, as: V.self, optional: true, field), preserveDefault: preserveDefault)
    }

    /// Removes a column of the model a plain `Table` names. Django: `RemoveField`.
    ///
    ///     .removeField(gallery, rating)   // .removeField("GALLERY", "rating")
    ///
    /// The table is read as by `deleteModel(_:)`, and the column as by `addField(_:_:)`. Its type is
    /// not checked: a removal needs only the field's name.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, of any type, which names the field.
    /// - Returns: A copy with what `removeField(_:_:)` appends for the names.
    @_disfavoredOverload
    public func removeField<V>(_ table: Table, _ column: SQLite.Expression<V>) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        let name = ForkName.fields([column], of: "model \(model)", table: model, issues: &issues).first ?? ""
        return appending([RemoveField(modelName: model, name: name)], unless: issues)
    }

    /// Replaces the definition of a field named by its column. Django: `AlterField`.
    ///
    ///     .alterField(gallery, position, .integer().default(0))   // .alterField("GALLERY", "position", .integer().default(0))
    ///
    /// It reads its arguments as `addField(_:_:_:preserveDefault:)` does, so it cannot move a field to
    /// another column: that takes the String form. There is no column-only form, which would replace
    /// the whole field with the bare type.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V>(name)`, which names the field.
    ///   - field: The field as it is from now on.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with what `alterField(_:_:_:preserveDefault:)` appends for the names and the field.
    @_disfavoredOverload
    public func alterField<V: Value>(_ table: Table, _ column: SQLite.Expression<V>, _ field: Field,
                                     preserveDefault: Bool = true) -> Self {
        alteringField(fieldArguments(table, column, as: V.self, optional: false, field), preserveDefault: preserveDefault)
    }

    /// Replaces the definition of a field that allows `NULL`, named by its column. Django: `AlterField`.
    ///
    ///     .alterField(gallery, rating, .float().null())   // .alterField("GALLERY", "rating", .float().null())
    ///
    /// It reads its arguments as `alterField(_:_:_:preserveDefault:)` does, and records a field that is
    /// `NOT NULL`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The column, `SQLite.Expression<V?>(name)`, which names the field.
    ///   - field: The field as it is from now on.
    ///   - preserveDefault: `false` when the default is a one-off that the model does not declare.
    /// - Returns: A copy with what `alterField(_:_:_:preserveDefault:)` appends for the names and the field.
    @_disfavoredOverload
    public func alterField<V: Value>(_ table: Table, _ column: SQLite.Expression<V?>, _ field: Field,
                                     preserveDefault: Bool = true) -> Self {
        alteringField(fieldArguments(table, column, as: V.self, optional: true, field), preserveDefault: preserveDefault)
    }

    /// Renames a field named by its column, and whatever refers to it. Django: `RenameField`.
    ///
    ///     .renameField(gallery, name, to: title)   // .renameField("GALLERY", "name", to: "title")
    ///
    /// A field without `Field.column(_:)` keeps its column in its name, so the rename moves both. The
    /// two columns share their type, as a rename keeps the field's. The table is read as by
    /// `deleteModel(_:)`, and each column as by `addField(_:_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - column: The field's current column.
    ///   - newColumn: The field's new column.
    /// - Returns: A copy with what `renameField(_:_:to:)` appends for the names.
    @_disfavoredOverload
    public func renameField<V>(_ table: Table, _ column: SQLite.Expression<V>,
                               to newColumn: SQLite.Expression<V>) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        let oldName = ForkName.fields([column], of: "model \(model)", table: model, issues: &issues).first ?? ""
        let newName = ForkName.fields([newColumn], of: "model \(model)", table: model, issues: &issues).first ?? ""
        if newName.contains("?") {
            issues.append(DeclarationIssue.questionMark(newName, kind: "column"))
        }
        return appending([RenameField(modelName: model, oldName: oldName, newName: newName)], unless: issues)
    }

    /// Reads the model, the column and the field of `addField` and `alterField`, the model's name
    /// serving as its table.
    private func fieldArguments<V: Value>(_ table: Table, _ column: any Expressible, as type: V.Type, optional: Bool,
                                          _ field: Field?) -> FieldArguments {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        let read = readField(column, as: V.self, optional: optional, field, of: model, table: model, issues: &issues)
        return (model, read.name, read.field, issues)
    }

    private func addingField(_ arguments: FieldArguments, preserveDefault: Bool) -> Self {
        appending([AddField(modelName: arguments.model, name: arguments.name, field: arguments.field,
                            preserveDefault: preserveDefault)], unless: arguments.issues)
    }

    private func alteringField(_ arguments: FieldArguments, preserveDefault: Bool) -> Self {
        appending([AlterField(modelName: arguments.model, name: arguments.name, field: arguments.field,
                              preserveDefault: preserveDefault)], unless: arguments.issues)
    }
}

// MARK: - Indexes and constraints

extension OperationChain {
    /// Creates an index of the model a plain `Table` names. Django: `AddIndex`.
    ///
    ///     .addIndex(gallery, Index("gallery_tool_tab_idx", on: toolName, tab))   // .addIndex("GALLERY", Index(…, on: "tool", "tab"))
    ///
    /// The table is read as by `deleteModel(_:)`. The index keeps its own issues, which the operation
    /// reports.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - index: The index.
    /// - Returns: A copy with what `addIndex(_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func addIndex(_ table: Table, _ index: Index) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([AddIndex(modelName: model, index: index)], unless: issues)
    }

    /// Drops an index of the model a plain `Table` names. Django: `RemoveIndex`.
    ///
    ///     .removeIndex(gallery, "gallery_tool_tab_idx")   // .removeIndex("GALLERY", "gallery_tool_tab_idx")
    ///
    /// The table is read as by `deleteModel(_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - name: The index's name.
    /// - Returns: A copy with what `removeIndex(_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func removeIndex(_ table: Table, _ name: String) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([RemoveIndex(modelName: model, name: name)], unless: issues)
    }

    /// Renames an index of the model a plain `Table` names. Django: `RenameIndex` with `old_name`.
    ///
    ///     .renameIndex(gallery, "gallery_tool_idx", to: "gallery_tool_tab_idx")   // .renameIndex("GALLERY", …)
    ///
    /// The table is read as by `deleteModel(_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - oldName: The index's current name.
    ///   - newName: The index's new name.
    /// - Returns: A copy with what `renameIndex(_:_:to:)` appends for the model's name.
    @_disfavoredOverload
    public func renameIndex(_ table: Table, _ oldName: String, to newName: String) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([RenameIndex(modelName: model, newName: newName, oldName: oldName)], unless: issues)
    }

    /// Names the unnamed index of an `indexTogether` set of the model a plain `Table` names, each field
    /// named by its column. Django: `RenameIndex` with `old_fields`.
    ///
    ///     .renameIndex(gallery, fields: [toolName, tab], to: "gallery_tool_tab_idx")   // .renameIndex("GALLERY", fields: ["tool", "tab"], to: …)
    ///
    /// The table and the columns are read as by `alterUniqueTogether(_:_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - fields: The columns of the fields the index covers.
    ///   - newName: The index's new name.
    /// - Returns: A copy with what `renameIndex(_:fields:to:)` appends for the names.
    @_disfavoredOverload
    public func renameIndex(_ table: Table, fields: [any ExpressionType], to newName: String) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        let names = ForkName.fields(fields, of: "model \(model)", table: model, issues: &issues)
        return appending([RenameIndex(modelName: model, newName: newName, oldFields: names)], unless: issues)
    }

    /// Adds a table constraint to the model a plain `Table` names. Django: `AddConstraint`.
    ///
    ///     .addConstraint(gallery, .unique("gallery_title_uniq", title))   // .addConstraint("GALLERY", .unique("gallery_title_uniq", "title"))
    ///
    /// The table is read as by `deleteModel(_:)`. The constraint keeps its own issues, which the
    /// operation reports.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - constraint: The constraint.
    /// - Returns: A copy with what `addConstraint(_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func addConstraint(_ table: Table, _ constraint: Constraint) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([AddConstraint(modelName: model, constraint: constraint)], unless: issues)
    }

    /// Removes a table constraint of the model a plain `Table` names. Django: `RemoveConstraint`.
    ///
    ///     .removeConstraint(gallery, "gallery_title_uniq")   // .removeConstraint("GALLERY", "gallery_title_uniq")
    ///
    /// The table is read as by `deleteModel(_:)`.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - name: The constraint's name.
    /// - Returns: A copy with what `removeConstraint(_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func removeConstraint(_ table: Table, _ name: String) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([RemoveConstraint(modelName: model, name: name)], unless: issues)
    }

    /// Replaces a constraint of the model a plain `Table` names in state, without touching the
    /// database. Django: `AlterConstraint`.
    ///
    ///     .alterConstraint(gallery, "gallery_title_uniq", .unique("gallery_title_uniq", title))   // .alterConstraint("GALLERY", …)
    ///
    /// The table is read as by `deleteModel(_:)`. The constraint keeps its own issues, which the
    /// operation reports.
    ///
    /// - Parameters:
    ///   - table: The model's table.
    ///   - name: The constraint's name.
    ///   - constraint: The constraint as it is from now on.
    /// - Returns: A copy with what `alterConstraint(_:_:_:)` appends for the model's name.
    @_disfavoredOverload
    public func alterConstraint(_ table: Table, _ name: String, _ constraint: Constraint) -> Self {
        var issues: [String] = []
        let model = ForkName.modelName(table, issues: &issues) ?? ""
        return appending([AlterConstraint(modelName: model, name: name, constraint: constraint)], unless: issues)
    }
}
