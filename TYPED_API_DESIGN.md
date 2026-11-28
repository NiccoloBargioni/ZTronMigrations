# Design: a ZTronSQLiteSwift-typed API for ZTronMigrations

Status: **in progress**, not yet implemented. Written 2026-11-18.

This file is a progress snapshot. It records the decisions the section drafts are built on, the facts
those decisions rest on, and the plan of the document. Sections 2 to 7 are being drafted and verified,
and the decisions are under review. Until both are done, every decision here is a working decision.

Sources this design is derived from, read at these revisions:

| Source | Revision | Role |
|---|---|---|
| ZTronMigrations | `main`, commit `624bbf2` | The API this design mirrors: 300 public declarations. |
| ZTronSQLiteSwift | `main`, commit `d5b4f3c`, the revision `Package.resolved` pins | The types and expressions the typed API takes. |
| Django | tag `6.1.3` | Still the normative reference for behaviour. Nothing here changes behaviour. |

---

## 0. Summary

Today the public API names schema objects with strings:

```swift
Model("Gallery")
    .field("name", Field(String.self))
    .table("GALLERY")

Migration("0002_gallery_rating")
    .addField("Gallery", "rating", Field(Double.self).null())
```

The client already has the same schema as ZTronSQLiteSwift values (`Table("GALLERY")`,
`SQLite.Expression<Double?>("rating")`), because those are what it queries with. The proposal adds a
typed overload next to each string method that names a schema object or carries SQL. The overload
takes those values and lowers them, when it is called, to exactly what the string method builds:

```swift
static let gallery = Table("GALLERY")
static let name = SQLite.Expression<String>("name")
static let rating = SQLite.Expression<Double?>("rating")

Model(gallery)
    .field(name)

Migration("0002_gallery_rating")
    .addField(gallery, rating)
```

Here `Model(gallery).field(name)` builds the same value as
`Model("GALLERY").table("GALLERY").field("name", Field(String.self))`. Model keys are lower-cased, so
that is the same model as today's `Model("Gallery")` with table `GALLERY` (see D2). The engine is
unchanged. State, schema editor, optimizer, autodetector, loader and writer keep working on names, and
generated migrations keep the string form.

## 1. Working decisions

**D1. Overloads that lower.** Each typed method is a new public overload that keeps the base name and
argument labels of the string method it mirrors. When called, it builds exactly the values the string
method builds: `Field`, `Model`, `Index`, `Constraint` and the operation structs. Two things follow:

- A typed call and its string twin build `==` values. That equality is the test of every overload.
- `makeMigrations`, `squash`, `optimize` and `updating()` write the string form, so nothing typed is
  ever written to a file.

**D2. Models are named by a `Table`.** A plain `Table("GALLERY")` (no database, no alias, no clauses)
names the model `GALLERY`. `Model(gallery)` builds the same value as `Model("GALLERY").table("GALLERY")`,
and every verb that takes a model name gets an overload that takes a `Table`. `ModelKey` lower-cases
names, so `Table("GALLERY")` also addresses an existing `Model("Gallery").table("GALLERY")`. It cannot
address `Model("Gallery").table("ZTRON_GALLERY")`. Views are named by a `View` the same way.
*Under review:* resolving a `Table` by its `db_table` when the state is built, instead of by name.

**D3. Fields are named by a column expression.** `SQLite.Expression<V>("title")` names the field
`title`, which is also its column. `V` gives the type, `Field(V.self)`, and `SQLite.Expression<V?>`
adds `.null()`. An overload that takes a column and a `Field` checks two things and reports any
disagreement as an issue:

- V's SQLite affinity agrees with the field's declared type. This is the rule
  `MigrationContext.column(_:_:as:)` already applies.
- The column's optionality agrees with `null`.

A column qualified by its own table (`gallery[title]`) is accepted. A column qualified by another
table, or anything that is not a bare column (`title.lowercaseString`), is an issue.

**D4. `Field` keeps chaining.** Typed overloads are added only where a string names a schema object
or carries SQL:

- `references`, `foreignKey` and `oneToOne`
- `column`
- `collate`, which takes a `Collation`
- `generated`, whose output type comes from the expression
- the `default` closure, which returns `V`

The labels of the fork's `TableBuilder.column` (`unique:check:defaultValue:collate:references:`) are
not mirrored. *Under review.*

**D5. Lists of columns take column expressions only, never `Expressible`.** `String` is a `Value`, and
`Value` refines `Expressible`. A parameter typed `Expressible` would therefore take a string as a bound
`?`, and would compete with the string overloads. The mechanism is still under review: parameter
packs, `any ExpressionType` lists, or typed tuples like the fork's `TableBuilder.foreignKey`. Orderings
(`.desc`) appear only where an order exists, in index fields.

**D6. References.** A `Table` carries no app label. A typed reference to a model of another app takes
`app:` and lowers to `"app.NAME"`. Without `app:` it lowers to the bare name, which resolves in the
referencing model's app, as with the string API. *Under review:* whether a self reference lowers to the
bare name or to `"self"`.

**D7. Mistakes are issues, never traps or throws.** Some things a typed method cannot lower:

- a `Table` that is not plain
- a column that is not a bare quoted identifier
- a type disagreement
- a name containing `?`
- a fragment with fewer bindings than `?`

Each is recorded and reported as `MigrationError.badMigration` by the first verb that runs. The
plumbing works like this:

- `Field`, `Index` and `Constraint` gain `package var issues: [String]`, like `Model`'s, and `Model`
  copies the issues of the parts it is given.
- The operations that carry parts (`CreateModel`, `AddField`, `AlterField`, `AddIndex`,
  `AddConstraint`, `AlterConstraint`) throw the first part issue from `validate()`.
- A verb whose model or field argument cannot be read appends a package `InvalidDeclaration` operation,
  whose `validate()` throws.
- Every check that guards a precondition in a fork builder runs before that builder is called.
- Two shared helpers do the reading. `ForkName.table(_:)` returns the name of a plain `Table` or `View`,
  or `nil`. `ForkName.column(_:of:)` returns the name of a bare or own-table-qualified column, or `nil`.

**D8. Triggers and views go through the fork's builders.**

- The typed `createTrigger` and `Migrator.trigger` take the arguments of `Table.createTrigger`: the
  timing, the event, `when:`, the `@TriggerBodyBuilder` body, and `insteadOf` on a `View`. They also
  take `dependsOn: [Table]`.
- The typed `createView` and `Migrator.view` take a `View` and a `QueryType`.
- When called, they call the fork's builder and store the returned SQL in the existing `CreateTrigger`
  or `CreateView`.
- `deleteTrigger` keeps its string name, because triggers have no fork type. `deleteView` takes a
  `View`.

**D9. Typed `runSQL`.** It takes the fork's statement values: `Insert`, `Update`, `Delete`, and
`Select` through the public `TriggerStatement` protocol.

- It lowers them to `RunSQL` with `.statements([SQLStatement(template, bindings)])`, keeping bindings
  as bindings. The reverse is typed the same way.
- The writer writes only the string form (D1), so it learns to write several bound statements and a
  bound reverse, through a string-level call that the generated code makes.
- DDL from the fork's builders is a `String` and keeps using the string `runSQL`.

**D10. Typed `MigrationContext`.** Typed accessors mirror `table(_:)` and `column(_:_:as:)`. They take
the current-schema `Table` and `SQLite.Expression<V>`, and return the historical ones as of that point
of the history. `execute` gets an overload that takes a fork statement and runs it through the schema
editor, so that `sqlmigrate` collects it.

### 1.1 Facts the decisions rest on

These were verified with probes against `d5b4f3c` and `624bbf2`.

| Value | Template |
|---|---|
| `Table("GALLERY").expression` | `SELECT * FROM "GALLERY"` |
| `Table("GALLERY", database: "aux").expression` | `SELECT * FROM "aux"."GALLERY"` |
| `Table("GALLERY").alias("g").expression` | `SELECT * FROM "GALLERY" AS "g"` |
| a filtered table | ends in ` WHERE (...)`, with bindings |
| `Table("GALLERY")[*]` | `"GALLERY".*` |
| `SQLite.Expression<String?>("title")` | `"title"` |
| `gallery[title]` | `"GALLERY"."title"` |
| `title.desc` | `"title" DESC`, an `Expressible` rather than an `ExpressionType` |

- The name inside a `Table` (`QueryClauses.from`) is internal to the fork. The package can read it
  only from these templates, unless the fork gains a public accessor.
- `protocol Value: Expressible`. A `String` passed where `Expressible` is expected becomes a bound `?`.
- The fork renders DDL with its internal `asSQL()`. That function preconditions that every `?` in the
  template has a binding, so a name or fragment with an unmatched `?` traps. This applies to
  `Table.create`, `addColumn`, `createIndex`, `Table.createTrigger`, `View.create` and `dropTrigger`.
  `TableBuilder.foreignKey` also preconditions equal column counts.
- `TriggerStatement` is public and is adopted by `Insert`, `Update`, `Delete` and `Select`.
  `TriggerBodyBuilder` also accepts `SQLite.Expression<T>` and `QueryType`.
- On the package side:
  - `Model` already has `package var issues`. `Field`, `Index`, `Constraint` and `Migrator` have none.
  - `ModelKey` lower-cases model names.
  - The writer refuses a `RunSQL` with more than one bound statement, and a reverse with bindings.
    Squash, `optimizemigration` and `--update` rewrite migrations through the writer.
  - Django's `RenameModel` keeps an explicit `db_table`, and the port follows it.
- Adding typed overloads next to string ones leaves the string overloads winning for string literals,
  zero-argument variadic calls and `[]`. This was checked with a mock; each overload is re-checked
  against the real module.

## Plan of the document

| § | Area | Sources | Public declarations |
|---|---|---|---:|
| 2 | Shared machinery: reading names, reporting issues | new | – |
| 3 | Fields | `State/Field.swift`, `State/Field+Constructors.swift` | 45 |
| 4 | Models, indexes and constraints | `State/Model.swift`, `State/Index.swift`, `State/Constraint.swift` | 37 |
| 5 | Operation verbs | `Core/Operations.swift`, `Operations/OperationChain+Verbs.swift` up to line 229 | 25 |
| 6 | SQL, Swift, triggers and views | `OperationChain+Verbs.swift` from line 230, `Operations/MigrationContext.swift`, `Migrator.trigger` and `Migrator.view`, the writer | 21 |
| 7 | Migrator, migrations, authoring and the rest | everything else, including ZTronMigrationsAuthoring and ZTronMigrationsUI | 172 |
| 8 | Where the code goes, and the lint budget | – | – |
| 9 | Tests and coverage | – | – |
| 10 | Open questions | – | – |
| A | Coverage: every public declaration and where it is handled | – | 300 |

Each entry gives the existing declaration, the proposed one, what it lowers to, what it reports, and an
example. A declaration that keeps no typed counterpart is listed with the reason.

## Questions under review

- **D2.** Is naming a model by its table sound? The alternative resolves a `Table` by `db_table`.
  Adoption is the hard case: an app whose models are named differently from their tables, or whose
  fields have a `.column(_:)` different from their name. The review also asks whether switching the
  declarations to typed calls makes `makeMigrations` write anything, and what `alterModelTable` means
  when the table names the model.
- **`renameModel(Table, to: Table)`.** It lowers to `RenameModel` plus `AlterModelTable`, because
  `RenameModel` keeps an explicit table. Is that sound for the optimizer, squash, `makemigrations` and
  `sqlmigrate`?
- **The writer.** What text should it generate for typed `runSQL` with several statements or a bound
  reverse, and which string-level API does that text call?
- **Overloads.** Do existing call shapes and writer-generated code still resolve to the string
  overloads? That covers literals, string variables, `[]`, `nil`, zero-argument variadics and trailing
  closures.
- **Traps.** Which pre-checks keep the fork's builders from trapping?
- **Validation.** Does every entry point validate declarations before using them? That includes
  `migrate`, `plan`, `sqlmigrate`, the authoring commands and the SwiftUI runner.
- **References.** For cross-app and self references: bare name, `"app.NAME"`, or `"self"`, given that
  renames rewrite references and the autodetector compares them?
- **Lists and optionals.** How should lists of columns be typed (packs, existentials or tuples)? And
  how should an optional typed parameter accept `nil`, given that a generic parameter cannot be
  inferred from `nil`?
- **Reading names.** Should the package parse templates, or should the fork expose the name?

## Progress

- **Done:**
  - the inventory of the 300 public declarations;
  - the working decisions above;
  - a probe setup that compiles proposed signatures inside the real module, built outside the
    repository.
- **Running:** sections 2 to 7.
  - Each section is drafted, then verified by a second pass that compiles the proposed signatures and
    tries hostile inputs.
  - Two reviews rule on the decisions, one on semantics and one on Swift mechanics.
  - A completeness check then confirms that every public declaration is covered once and that the
    sections agree.
- **Next:** reconcile the reviews, write sections 2 to 10 and the coverage appendix here, proofread
  against the code, and remove this section.
