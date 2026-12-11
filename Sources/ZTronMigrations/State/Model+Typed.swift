import SQLite

// The typed declarations of a model: a model is named by its table, and a field by its column. Each
// overload builds the value its String twin builds, and records what it cannot read in `issues`, which
// `validate()` reports.
extension Model {
    /// Starts the declaration of a model named by a plain `Table`, whose table has the model's name.
    ///
    ///     Model(gallery)   // Model("GALLERY").table("GALLERY")
    ///
    /// Model names are compared without case, so `Model(Table("GALLERY"))` is the model
    /// `Model("Gallery").table("GALLERY")` declares. A model whose name is not its table's keeps its
    /// String name and takes `table(_:)`. A table with a database, an alias or a clause, and a name with
    /// a `.` or a `?`, are recorded in `issues`.
    ///
    /// - Parameter table: The model's table.
    public init(_ table: Table) {
        var issues: [String] = []
        guard let name = ForkName.modelName(table, issues: &issues) else {
            self.init("")
            self.issues = issues
            return
        }
        if name.contains("?") {
            issues.append(DeclarationIssue.questionMark(name, kind: "table"))
        }
        self.init(name)
        dbTable = name
        self.issues = issues
    }

    /// Names the table by a plain `Table`, keeping the model's name.
    ///
    ///     Model("VisualMedia").table(visualMedia)   // Model("VisualMedia").table("VISUAL_MEDIA")
    ///
    /// A table with a database, an alias or a clause is recorded in `issues` and leaves the table as it
    /// was; a name with a `?` is recorded too.
    ///
    /// - Parameter table: The table.
    /// - Returns: A copy of the model.
    public func table(_ table: Table) -> Model {
        guard let name = ForkName.table(table) else {
            return with { $0.issues.append(DeclarationIssue.notPlain(table, naming: "table")) }
        }
        return self.table(name).with {
            if name.contains("?") {
                $0.issues.append(DeclarationIssue.questionMark(name, kind: "table"))
            }
        }
    }

    /// Adds a column, declared as `Field(V.self)`: the column-only form, for new fields.
    ///
    ///     Model(gallery).field(title)   // .field("title", Field(String.self))
    ///
    /// The column is bare, or qualified by the table named so far. A column that is not names no field:
    /// it is recorded in `issues`, and no field is added. A name with a `?` is recorded too.
    ///
    /// - Parameter column: The column, `SQLite.Expression<V>(name)`, which names the field.
    /// - Returns: A copy of the model.
    public func field<V: Value>(_ column: SQLite.Expression<V>) -> Model {
        typedField(column, as: V.self, optional: false, nil)
    }

    /// Adds a column that allows `NULL`, declared as `Field(V.self).null()`: the column-only form, for new
    /// fields.
    ///
    ///     Model(gallery).field(rating)   // .field("rating", Field(Double.self).null())
    ///
    /// - Parameter column: The column, `SQLite.Expression<V?>(name)`, which names the field.
    /// - Returns: A copy of the model.
    public func field<V: Value>(_ column: SQLite.Expression<V?>) -> Model {
        typedField(column, as: V.self, optional: true, nil)
    }

    /// Adds a column named by its column expression, with its field.
    ///
    ///     Model(gallery).field(title, .char(30))   // .field("title", .char(30))
    ///
    /// The column is read as for `field(_:)`. A field that names another column, a declared type whose
    /// affinity disagrees with `V`'s, and a field that allows `NULL` are recorded in `issues`; a field
    /// without a declared type, such as a relation, is not compared. A field whose name is not its
    /// column keeps its String name, with `Field.column(_:)`.
    ///
    /// - Parameters:
    ///   - column: The column, `SQLite.Expression<V>(name)`, which names the field.
    ///   - field: The field.
    /// - Returns: A copy of the model.
    public func field<V: Value>(_ column: SQLite.Expression<V>, _ field: Field) -> Model {
        typedField(column, as: V.self, optional: false, field)
    }

    /// Adds a column that allows `NULL`, named by its column expression, with its field.
    ///
    ///     Model(gallery).field(rating, .float().null())   // .field("rating", .float().null())
    ///
    /// It reads its arguments as `field(_:_:)` does, and records a field that is `NOT NULL`.
    ///
    /// - Parameters:
    ///   - column: The column, `SQLite.Expression<V?>(name)`, which names the field.
    ///   - field: The field.
    /// - Returns: A copy of the model.
    public func field<V: Value>(_ column: SQLite.Expression<V?>, _ field: Field) -> Model {
        typedField(column, as: V.self, optional: true, field)
    }

    /// Declares a primary key made of several columns.
    ///
    ///     Model(gallery).field(name).field(toolName).primaryKey(name, toolName)   // .primaryKey("name", "tool")
    ///
    /// Each column is read as for `field(_:)`; a column that names no field is recorded in `issues` and
    /// left out.
    ///
    /// - Parameters:
    ///   - column: The first member column.
    ///   - more: The other member columns, in key order.
    /// - Returns: A copy of the model.
    public func primaryKey(_ column: any ExpressionType, _ more: any ExpressionType...) -> Model {
        var issues: [String] = []
        let names = ForkName.fields([column] + more, of: "model \(name)", table: dbTable, issues: &issues)
        return with { $0.issues += issues }.field("pk", .compositePrimaryKey(names))
    }

    /// Adds `CONSTRAINT "name" UNIQUE (columns)`.
    ///
    ///     .unique("gallery_name_title_uniq", name, title)   // .unique("gallery_name_title_uniq", "name", "title")
    ///
    /// Each column is read as for `field(_:)`; a column that names no field is recorded in `issues` and
    /// left out.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - column: The first column.
    ///   - more: The other columns that are unique together with it.
    /// - Returns: A copy of the model.
    public func unique(_ name: String, _ column: any ExpressionType, _ more: any ExpressionType...) -> Model {
        var issues: [String] = []
        let names = ForkName.fields([column] + more, of: "model \(self.name)", table: dbTable, issues: &issues)
        return with { $0.issues += issues }.constraint(.unique(name, names))
    }

    /// Adds a foreign key of any arity to the model a plain `Table` names.
    ///
    ///     .foreignKey("gallery_tool_fk", [toolName, tab], references: tool, app: "guides", [name, tab], onDelete: .cascade)
    ///
    /// The referencing columns are read as for `field(_:)`, and the referenced ones bare or qualified by
    /// `table`. Without `app:` the model's name resolves in this model's app. A column that names no
    /// field is recorded in `issues` and left out, and so are a table with a database, an alias or a
    /// clause, a name with a `.`, and a label that is empty or contains a `.`.
    ///
    /// - Parameters:
    ///   - name: The name of the constraint.
    ///   - columns: The referencing columns of this model.
    ///   - table: The referenced model's table.
    ///   - app: The referenced model's app, or `nil` for this model's app.
    ///   - toColumns: The referenced columns, one per referencing column.
    ///   - onUpdate: The `ON UPDATE` action.
    ///   - onDelete: The `ON DELETE` action.
    ///   - deferrable: When the constraint is checked. `nil` means immediately.
    /// - Returns: A copy of the model.
    public func foreignKey(_ name: String, _ columns: [any ExpressionType], references table: Table, app: String? = nil,
                           _ toColumns: [any ExpressionType], onUpdate: TableBuilder.Dependency? = nil,
                           onDelete: TableBuilder.Dependency? = nil, deferrable: Deferrable? = nil) -> Model {
        constraint(.typedForeignKey(name, columns, of: "model \(self.name)", table: dbTable, references: table, app: app,
                                    toColumns, onUpdate: onUpdate, onDelete: onDelete, deferrable: deferrable))
    }

    /// Adds a set of columns that are unique together, enforced by a unique index. Django: `unique_together`.
    ///
    ///     .uniqueTogether(name, tab)   // .uniqueTogether("name", "tab")
    ///
    /// Each column is read as for `field(_:)`; a column that names no field is recorded in `issues` and
    /// left out. A set that is there already is not added again.
    ///
    /// - Parameters:
    ///   - column: The first column.
    ///   - more: The other columns.
    /// - Returns: A copy of the model.
    public func uniqueTogether(_ column: any ExpressionType, _ more: any ExpressionType...) -> Model {
        var issues: [String] = []
        let names = ForkName.fields([column] + more, of: "model \(name)", table: dbTable, issues: &issues)
        return with { $0.issues += issues }.adding(names, to: \.uniqueTogether)
    }

    /// Adds a set of columns that are indexed together. Django: `index_together`, kept for historical
    /// migrations.
    ///
    ///     .indexTogether(toolName, tab)   // .indexTogether("tool", "tab")
    ///
    /// Each column is read as for `field(_:)`; a column that names no field is recorded in `issues` and
    /// left out. A set that is there already is not added again.
    ///
    /// - Parameters:
    ///   - column: The first column.
    ///   - more: The other columns.
    /// - Returns: A copy of the model.
    public func indexTogether(_ column: any ExpressionType, _ more: any ExpressionType...) -> Model {
        var issues: [String] = []
        let names = ForkName.fields([column] + more, of: "model \(name)", table: dbTable, issues: &issues)
        return with { $0.issues += issues }.adding(names, to: \.indexTogether)
    }

    /// Orders rows with respect to a foreign key through an `_order` column. Django: `order_with_respect_to`.
    ///
    ///     Model(gallery).field(parent, .foreignKey("GALLERY").null()).orderWithRespectTo(parent)   // .orderWithRespectTo("parent")
    ///
    /// The column is read as for `field(_:)`; a column that names no field is recorded in `issues`, and
    /// the model is otherwise unchanged.
    ///
    /// - Parameter column: The foreign key's column, of any type.
    /// - Returns: A copy of the model.
    public func orderWithRespectTo<V>(_ column: SQLite.Expression<V>) -> Model {
        guard let field = ForkName.column(column, of: dbTable) else {
            return with { $0.issues.append(DeclarationIssue.notAColumn(column, of: "model \($0.name)", table: dbTable)) }
        }
        return orderWithRespectTo(field)
    }

    /// Declares the models this one inherits from, each named by a plain `Table`.
    ///
    ///     Model(gallery).inheriting(Table("BASE"), app: "core")   // .inheriting("core.BASE")
    ///
    /// Without `app:` a name resolves in this model's app; chain another call for bases of another app.
    /// A table with a database, an alias or a clause, a name with a `.`, and a label that is empty or
    /// contains a `.` are recorded in `issues`.
    ///
    /// - Parameters:
    ///   - table: The first base's table.
    ///   - more: The other bases' tables, in order.
    ///   - app: The bases' app, or `nil` for this model's app.
    /// - Returns: A copy of the model.
    public func inheriting(_ table: Table, _ more: Table..., app: String? = nil) -> Model {
        ([table] + more).reduce(self) { model, table in
            var issues: [String] = []
            let reference = ForkName.reference(table, app: app, issues: &issues)
            let next = model.with { $0.issues += issues }
            return reference.map { next.inheriting($0) } ?? next
        }
    }

    private func typedField<V: Value>(_ column: any Expressible, as type: V.Type, optional: Bool,
                                      _ field: Field?) -> Model {
        var issues: [String] = []
        let read = readField(column, as: V.self, optional: optional, field, of: name, table: dbTable, issues: &issues)
        let model = with { $0.issues += issues }
        guard ForkName.column(column, of: dbTable) != nil else {
            return model
        }
        return model.field(read.name, read.field)
    }
}
