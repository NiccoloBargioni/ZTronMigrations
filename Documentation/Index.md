# ZTronMigrations Documentation

Django's migration framework for [ZTronSQLiteSwift][], with a chained Swift interface and a
SwiftUI front end.

  - [Installation](#installation)
  - [The Interface in One Page](#the-interface-in-one-page)
  - [Declaring a Schema](#declaring-a-schema)
    - [Fields](#fields)
    - [Models](#models)
    - [Indexes and Constraints](#indexes-and-constraints)
  - [Writing Migrations](#writing-migrations)
    - [Dependencies](#dependencies)
    - [Operations](#operations)
    - [Running SQL and Swift](#running-sql-and-swift)
    - [Triggers and Views](#triggers-and-views)
  - [Running Migrations](#running-migrations)
    - [The Migrator](#the-migrator)
    - [Verbs](#verbs)
    - [Modes](#modes)
    - [Observing and Printing](#observing-and-printing)
    - [Several Databases](#several-databases)
    - [Errors](#errors)
  - [SwiftUI](#swiftui)
  - [Authoring Migrations](#authoring-migrations)
    - [Declaring Dependencies](#declaring-dependencies)
    - [Making Migrations](#making-migrations)
    - [Squashing and Optimizing](#squashing-and-optimizing)
    - [The Command Line](#the-command-line)
  - [Boundary Protocols](#boundary-protocols)
  - [Differences from Django](#differences-from-django)

[ZTronSQLiteSwift]: ../../ZTronSQLiteSwift


## Installation

```swift
dependencies: [
    .package(path: "../ZTronMigrations")
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "ZTronMigrations", package: "ZTronMigrations"),      // what the app ships
        .product(name: "ZTronMigrationsUI", package: "ZTronMigrations")     // SwiftUI front end
    ]),
    .executableTarget(name: "MyAppMigrations", dependencies: [
        .product(name: "ZTronMigrationsAuthoring", package: "ZTronMigrations")  // development only
    ])
]
```

The package depends on ZTronSQLiteSwift only, whose module is still called `SQLite`. No package
in the same graph may also depend on upstream SQLite.swift.


## The Interface in One Page

There are no configuration objects. Everything is declared by chaining calls on four values
(`Field`, `Model`, `Migration`, `Migrator`), and every call returns a copy.

```swift
import SQLite
import ZTronMigrations

enum ZTronSchema {
    static let position = SQLite.Expression<Int>("position")

    static let tool = Model("Tool")
        .field("name", Field(String.self))
        .field("tab", Field(String.self))
        .primaryKey("name", "tab")
        .table("TOOL")

    static let gallery = Model("Gallery")
        .field("name", Field(String.self))
        .field("position", Field(Int.self))
        .field("tool", Field(String.self))
        .field("tab", Field(String.self))
        .primaryKey("name", "tool", "tab")
        .table("GALLERY")
        .check("gallery_position_gte_0", position >= 0)
        .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"],
                    onUpdate: .cascade, onDelete: .cascade)

    static let initial = Migration("0001_initial")
        .initial()
        .createModel(tool)
        .createModel(gallery)

    static let galleryRating = Migration("0002_gallery_rating")
        .after("0001_initial")
        .addField("Gallery", "rating", Field(Double.self).null())

    static let migrator = Migrator()
        .app("ztron", initial, galleryRating)
}

// At launch, the equivalent of `manage.py migrate`:
try ZTronSchema.migrator.migrate(db)
```

Declarations never throw and never trap, so they can be `static let` constants. Every mistake
(a duplicate field, a dependency on a migration that does not exist, an unnamed index) is
reported as a `MigrationError` by the first verb that runs, or by `try migrator.validate()` in a
unit test.

`Expression` is written `SQLite.Expression` throughout, because Foundation exports a type of
the same name.


## Declaring a Schema

### Fields

A `Field` is a column. Two vocabularies produce the same value.

`Field(V.self)` works for any SQLite.swift value type, including your own. A field declared as
`Field(String.self)` is read with `SQLite.Expression<String>`:

```swift
Field(String.self)                         // "name" TEXT NOT NULL
Field(Double.self).null()                  // "rating" REAL
Field(Int.self).default(0)                 // backfills existing rows with 0
Field(sql: "varchar(30)")                  // any declared type
```

The Django-named factories reproduce Django's SQLite column types, for databases shared with
Django and for porting Django migrations:

| Factory | Declared type | Extra |
|---|---|---|
| `.auto()`, `.bigAuto()`, `.smallAuto()` | `integer` | `PRIMARY KEY AUTOINCREMENT` |
| `.integer()`, `.bigInteger()`, `.smallInteger()` | `integer`, `bigint`, `smallint` | |
| `.positiveInteger()`, `.positiveBigInteger()`, `.positiveSmallInteger()` | `integer unsigned`, `bigint unsigned`, `smallint unsigned` | `CHECK ("col" >= 0)` |
| `.boolean()` | `bool` | |
| `.char(_:)`, `.slug(_:)` | `varchar(n)` | a slug is indexed |
| `.text()`, `.json()` | `text` | JSON: `CHECK (JSON_VALID("col") OR "col" IS NULL)` |
| `.float()`, `.decimal()` | `real`, `decimal` | |
| `.date()`, `.dateTime()`, `.time()`, `.duration()` | `date`, `datetime`, `time`, `bigint` | |
| `.binary()`, `.uuid()` | `BLOB`, `char(32)` | |
| `.foreignKey(_:_:)`, `.oneToOne(_:_:)` | the type of the column it points at | `REFERENCES ... DEFERRABLE INITIALLY DEFERRED`, indexed; one-to-one is unique |
| `.generated(_:as:stored:)` | the type of the `as` field | `GENERATED ALWAYS AS (...) STORED` or `VIRTUAL` |

Modifiers chain on either form:

| Modifier | Effect |
|---|---|
| `.null()` | allows `NULL` |
| `.blank()` | an empty string is an acceptable backfill for a `NOT NULL` text column |
| `.default(_:)` | the value existing rows get when the column is added or becomes `NOT NULL`; dropped afterwards, as in Django |
| `.default(_:_:)` | the same, computed when the migration runs; the first argument is the Swift expression that names the closure |
| `.dbDefault(_:)`, `.dbDefault(expression:)` | a `DEFAULT` that stays on the column |
| `.primaryKey()`, `.unique()`, `.indexed()` | constraints and a single-column index |
| `.column(_:)` | names the column; otherwise it is named after the field |
| `.collate(_:)`, `.comment(_:)` | collation; a comment kept in state only |
| `.references(_:_:)` | makes any field a foreign key, keeping its declared type |
| `.onDelete(_:)`, `.onUpdate(_:)`, `.deferrable(_:)`, `.unconstrained()` | the foreign key's clauses, before or after `.references(_:_:)` |

```swift
Field.foreignKey("ztron.Tool").onDelete(.cascade)
Field(String.self).references("Tool", "name").onUpdate(.cascade).deferrable(nil)
Field.generated(name.uppercaseString, as: .text(), stored: true)
```

A model reference is `"app.Model"`, a bare model name of the same app, or `"self"`.

### Models

A `Model` is a table. Its name is the name migrations refer to; its table is `<app>_<model>` in
lower case unless `table(_:)` names it.

| Call | Effect |
|---|---|
| `.field(_:_:)` | adds a column |
| `.primaryKey(_:)` | a primary key of several columns; a single-column key is `Field.primaryKey()`. A model without any gets `"id" integer PRIMARY KEY AUTOINCREMENT` |
| `.table(_:)` | names the table |
| `.index(_:)`, `.constraint(_:)` | adds an index or a constraint |
| `.check(_:_:)`, `.unique(_:_:)`, `.foreignKey(_:_:references:_:onUpdate:onDelete:deferrable:)` | shorthand for the three constraints |
| `.uniqueTogether(_:)`, `.indexTogether(_:)` | Django's legacy options, enforced by indexes |
| `.orderWithRespectTo(_:)` | adds the `_order` column |
| `.withoutRowid()`, `.strict()` | SQLite table options (`STRICT` needs SQLite 3.37) |
| `.unmanaged()` | tracked in state, never created or altered |
| `.swappable(_:)`, `.inheriting(_:)`, `.comment(_:)`, `.option(_:_:)` | Django's `swappable`, `bases`, table comment and options without a schema effect |

### Indexes and Constraints

```swift
Index("gallery_tool_position_idx", on: "tool", "-position")       // "-" means DESC
Index("gallery_active_idx", on: "tool").where(position >= 0)      // partial
Index("gallery_lower_name_idx", expressions: name.lowercaseString)

Constraint.check("gallery_position_gte_0", position >= 0)
Constraint.unique("gallery_tool_position_uniq", "tool", "position")
Constraint.unique("gallery_tool_active_uniq", ["tool"], where: position >= 0)   // a partial unique index
Constraint.foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"],
                      onUpdate: .cascade, onDelete: .cascade)
```

Conditions and expressions are written with the SQLite.swift DSL and stored as a template plus
bindings. A value never reaches SQL text by interpolation.


## Writing Migrations

A `Migration` is a name followed by a chain: where it sits in the history, then what it does.
It belongs to the app it is registered under.

### Dependencies

| Call | Django |
|---|---|
| `.after("0001_initial")` | `dependencies = [(this app, "0001_initial")]` |
| `.after("guides", "0003_x")` | a dependency on another app; the name may be `__first__` or `__latest__` |
| `.after(swappable: "AUTH_USER_MODEL")` | `swappable_dependency(settings.AUTH_USER_MODEL)` |
| `.before("guides", "0004_y")` | `run_before` |
| `.replacing("0001_initial", "0002_gallery_rating")` | `replaces`, for a squash; `.replacing("0003_x", in: "old")` for a migration of another app |
| `.initial()` | `initial = True` |
| `.nonAtomic()` | `atomic = False` |

Dependencies are always stated by the client; nothing is inferred from the operations.

### Operations

Every operation of Django's (but `AlterModelManagers`) is a verb. The verbs are extensions of
`OperationChain`, so they chain on a `Migration` and on a bare `Operations` list alike.

| Verb | Django operation |
|---|---|
| `.createModel(_:)` | `CreateModel` |
| `.deleteModel(_:)` | `DeleteModel` |
| `.renameModel(_:to:)` | `RenameModel` |
| `.alterModelTable(_:to:)` | `AlterModelTable` |
| `.alterModelTableComment(_:to:)` | `AlterModelTableComment` |
| `.alterUniqueTogether(_:_:)` | `AlterUniqueTogether` |
| `.alterIndexTogether(_:_:)` | `AlterIndexTogether` |
| `.alterOrderWithRespectTo(_:_:)` | `AlterOrderWithRespectTo` |
| `.alterModelOptions(_:_:)` | `AlterModelOptions` |
| `.addField(_:_:_:preserveDefault:)` | `AddField` |
| `.removeField(_:_:)` | `RemoveField` |
| `.alterField(_:_:_:preserveDefault:)` | `AlterField` |
| `.renameField(_:_:to:)` | `RenameField` |
| `.addIndex(_:_:)` | `AddIndex` |
| `.removeIndex(_:_:)` | `RemoveIndex` |
| `.renameIndex(_:_:to:)`, `.renameIndex(_:fields:to:)` | `RenameIndex` with `old_name` or `old_fields` |
| `.addConstraint(_:_:)` | `AddConstraint` |
| `.removeConstraint(_:_:)` | `RemoveConstraint` |
| `.alterConstraint(_:_:_:)` | `AlterConstraint` |
| `.separate(database:state:)` | `SeparateDatabaseAndState` |
| `.runSQL(_:reverse:state:hints:elidable:)`, `.runSQL(_:_:reverse:state:hints:elidable:)` | `RunSQL` |
| `.runSwift(_:reverse:atomic:hints:elidable:)` | `RunPython` |
| `.createTrigger(_:on:_:dependsOn:)`, `.deleteTrigger(_:)` | none |
| `.createView(_:_:dependsOn:)`, `.deleteView(_:)` | none |

```swift
Migration("0003_gallery_cleanup")
    .after("0002_gallery_rating")
    .renameField("Gallery", "position", to: "ordinal")
    .addIndex("Gallery", Index("gallery_tool_ordinal_idx", on: "tool", "ordinal"))
    .removeField("Gallery", "rating")
```

On SQLite an operation becomes a direct statement where SQLite has one (`ADD COLUMN`,
`DROP COLUMN`, `RENAME COLUMN`, `CREATE INDEX`) and a table remake otherwise, by Django's rules.
A remake keeps the triggers and views that depend on the table.

A renamed column is renamed everywhere the model mentions it: in its indexes and unique
constraints, and in the SQL of checks, of index conditions and of generated columns. The check
`position >= 0` of the example above reads `"ordinal" >= 0` after the migration, in the
database and in the state. A column that such SQL still mentions cannot be removed: the editor
refuses with the name of the constraint or index, which has to be removed first.

### Running SQL and Swift

```swift
Migration("0004_backfill")
    .after("0003_gallery_cleanup")
    .runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = 0 WHERE \"ordinal\" IS NULL", reverse: "")
    .runSQL("UPDATE \"GALLERY\" SET \"ordinal\" = ? WHERE \"name\" = ?", [5, "intro"], reverse: "")
    .runSwift(MigrationCode("Backfill.ordinals", Backfill.ordinals), reverse: .noop)
```

A `runSQL` script is split into statements, comments are stripped, and each statement is
executed separately. `reverse: ""` is Django's `RunSQL.noop`; without `reverse` the operation
cannot be unapplied.

Swift code receives a `MigrationContext`: the connection, and the tables and columns as they
are at that point of the history, which is the purpose of Django's `apps.get_model`.

```swift
enum Backfill {
    static let ordinals: @Sendable (MigrationContext) throws -> Void = { context in
        let gallery = try context.table("Gallery")
        let ordinal: SQLite.Expression<Int> = try context.column("Gallery", "ordinal")
        try context.connection.run(gallery.filter(ordinal < 0).update(ordinal <- 0))
    }
}
```

`MigrationCode` pairs the closure with the Swift expression that names it, so that the writer
can write the migration to a file. `.runSwift { context in ... }` takes an anonymous closure,
which runs just the same but cannot be written to a file.

`.separate(database:state:)` takes two `Operations` lists:

```swift
.separate(database: Operations().runSQL("ALTER TABLE \"GALLERY\" ADD COLUMN \"rating\" REAL",
                                        reverse: "ALTER TABLE \"GALLERY\" DROP COLUMN \"rating\""),
          state: Operations().addField("Gallery", "rating", Field(Double.self).null()))
```

### Triggers and Views

The statement comes from the fork's builders (`Table.createTrigger`, `View.create`), which
return a `String`:

```swift
let galleries = Table("GALLERY")
let forbidEmptyNameSQL = galleries.createTrigger("forbid_empty_name", .before, .insert, when: NEW[name] == "") {
    raise(.abort, "a gallery needs a name")
}
let gallerySummarySQL = View("gallery_summary").create(galleries.select(name, ordinal))

Migration("0005_extras")
    .after("0004_backfill")
    .createTrigger("forbid_empty_name", on: "Gallery", forbidEmptyNameSQL)
    .createView("gallery_summary", gallerySummarySQL, dependsOn: ["Gallery"])
```

`dependsOn` is a declaration used to order generated operations. Nothing is parsed out of
trigger bodies or view queries.


## Running Migrations

### The Migrator

A `Migrator` holds what Django spreads over `INSTALLED_APPS`, settings and management
commands.

| Call | Meaning |
|---|---|
| `.app(_:_:)` | registers an app and its migrations; repeat it to add more |
| `.models(_:_:)` | the app's current schema, for [authoring](#authoring-migrations) |
| `.trigger(_:_:on:_:dependsOn:)`, `.view(_:_:_:dependsOn:)` | the app's current triggers and views |
| `.unmigrated(_:_:)` | an app without migrations, created by `syncingUnmigrated()` |
| `.historyTable(_:)` | the table of applied migrations; `ztron_migrations` by default, and `django_migrations` to share a file with Django |
| `.databaseAlias(_:)`, `.router(_:)`, `.swappable(_:_:)` | see [Several Databases](#several-databases) |
| `.foreignKeyCheck(_:)` | `.full` (default, as Django) or `.affectedTables` |
| `.observer(_:)`, `.output(_:verbosity:)` | see [Observing and Printing](#observing-and-printing) |

### Verbs

| Verb | Django |
|---|---|
| `try migrator.migrate(db)` | `migrate` |
| `try migrator.migrate(db, "ztron")` | `migrate ztron` |
| `try migrator.migrate(db, "ztron", to: "0002")` | `migrate ztron 0002` (a unique prefix is enough) |
| `try migrator.migrate(db, "ztron", to: "zero")` | `migrate ztron zero` |
| `try migrator.plan(db)` and the same arguments | `migrate --plan`; changes nothing |
| `try migrator.prune(db, "ztron")` | `migrate ztron --prune` |
| `try migrator.status(db)` | the facts behind `showmigrations` |
| `try migrator.show(db)`, `try migrator.showPlan(db)` | `showmigrations --list`, `showmigrations --plan` |
| `try migrator.sql(db, "ztron", "0002")` | `sqlmigrate ztron 0002`; `backwards: true` for `--backwards` |
| `try migrator.validate()` | checks the declarations without a database |

`migrate` and `plan` return the steps as `[MigrationStep]`; an empty plan means the database is
up to date, which is what `migrate --check` tests. `show`, `showPlan` and `sql` return text.

`status` returns one `MigrationStatus` per migration: its key, its mark (`applied`, `pending`,
or `softApplied` for a squash that only needs recording), when it was applied and how many
migrations it squashes. Apps come in alphabetical order and each app's migrations from oldest
to newest, as `showmigrations` lists them. `prune` returns the keys whose history rows it
deleted. While a registered squash still lists them it deletes nothing, writes Django's two
notices and returns an empty list.

Each atomic migration runs in one transaction together with its history row. If it fails, the
schema, the rows and the history are exactly as they were. Call `migrate` outside
`Connection.transaction`: `PRAGMA foreign_keys` cannot be changed inside one.

### Modes

Modes are chained in front of a verb.

| Mode | Django |
|---|---|
| `migrator.fake().migrate(db)` | `--fake` |
| `migrator.fakeInitial().migrate(db)` | `--fake-initial` |
| `migrator.syncingUnmigrated().migrate(db)` | `--run-syncdb` |

### Observing and Printing

`observer(_:)` takes a `MigrationObserver`, which receives every `MigrationEvent`: the plan
before anything runs, each migration as it starts and finishes, and the end of the run.
`output(_:verbosity:)` takes a `MigrationOutput` and prints what `manage.py` prints.
`ConsoleOutput()` writes to the terminal and `BufferedOutput()` collects text.

```swift
try migrator.output(ConsoleOutput(), verbosity: 1).migrate(db)
// Operations to perform:
//   Apply all migrations: ztron
// Running migrations:
//   Applying ztron.0001_initial... OK
```

### Several Databases

`databaseAlias(_:)` names the database being migrated and `router(_:)` adds a `MigrationRouter`,
Django's `allow_migrate`. `swappable(_:_:)` states which model fills a swappable slot.

### Errors

Everything thrown by the package is a `MigrationError`, with Django's message where Django has
one: `.nodeNotFound`, `.circularDependency`, `.inconsistentHistory`, `.ambiguity`,
`.irreversible`, `.badMigration`, `.command`, and others. Errors of SQLite itself pass through
as `SQLite.Result`.


## SwiftUI

`ZTronMigrationsUI` runs a migrator off the main thread and shows the app when it is done.

```swift
import ZTronMigrationsUI

@main
struct ZombieTronApp: App {
    var body: some Scene {
        WindowGroup {
            MigrationGate(ZTronSchema.migrator, on: DatabaseFile(path)) {
                RootView()
            }
            .progress { progress in ProgressView(progress.title, value: progress.fraction) }
            .failure { error, retry in FailureView(error, retry: retry) }
        }
    }
}
```

| Piece | Role |
|---|---|
| `MigrationGate` | a view that migrates when it appears, shows progress, then its content; `.progress { }` and `.failure { }` replace the default views |
| `.migrated(by:on:)` | the same as a view modifier, with the default views |
| `MigrationRunner` | the `ObservableObject` behind the gate, for a custom interface: `phase` (`idle`, `migrating`, `finished`, `failed`) and `run()`, which also retries after a failure |
| `MigrationProgress` | what a progress view shows: `plan`, `completed`, `current`, `fraction`, `title` |
| `MigrationProgressView`, `MigrationFailureView` | the default progress and failure views of the gate, usable on their own |
| `MigrationList`, `MigrationRow` | a list of every app's migrations with their applied state, for a debug screen |
| `MigrationDatabase` | the boundary protocol that hands the runner a connection; `DatabaseFile` opens a file on first use and confines the connection to a queue of its own |

Views read the runner from the environment with `@EnvironmentObject`.

A SQLite.swift `Connection` belongs to one thread, so the interface never holds it. It asks a
`MigrationDatabase` to run work with the connection and awaits the result; the same value
serves the app afterwards:

```swift
let database = DatabaseFile(path)
let count = try await database.withConnection { db in try db.scalar("SELECT count(*) FROM \"GALLERY\"") as? Int64 }
```

An app that already has a type that owns its connection conforms that type instead:

```swift
extension Storage: MigrationDatabase {
    func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        try await perform { connection in try body(connection) }
    }
}
```

SwiftUI and SQLite.swift both export types called `View`, `Table` and `Binding`. A file that
builds views needs `ZTronMigrationsUI` and `ZTronMigrations` only, so the clash does not arise
there; keep the schema declarations, which import `SQLite`, in files of their own.


## Authoring Migrations

`ZTronMigrationsAuthoring` is the development-time product: the autodetector, the questioner,
the writer and the three authoring commands. It is not linked into the shipped app.

```swift
import ZTronMigrationsAuthoring

let author = ZTronSchema.migrator
    .models("ztron", ZTronSchema.tool, ZTronSchema.gallery)
    .authoring()
    .writing("ztron", to: migrationsDirectory, extending: "ZTronSchema")

try author.makeMigrations()
```

For the schema of [The Interface in One Page](#the-interface-in-one-page) and no migrations yet,
that writes `0001_initial.swift` into the directory, and `Migrations.swift`, which lists the
app's migrations:

```swift
// Generated by ZTronMigrations 0.1.0 on 2026-11-15 10:30

import SQLite
import ZTronMigrations

extension ZTronSchema {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .createModel(Model("Tool")
            .field("name", Field(String.self))
            .field("tab", Field(String.self))
            .primaryKey("name", "tab")
            .table("TOOL"))
        .createModel(Model("Gallery")
            .field("name", Field(String.self))
            .field("position", Field(Int.self))
            .field("tool", Field(String.self))
            .field("tab", Field(String.self))
            .primaryKey("name", "tool", "tab")
            .table("GALLERY")
            .check("gallery_position_gte_0", SQLite.Expression<Bool>("(\"position\" >= ?)", [0]))
            .foreignKey("gallery_tool_fk", ["tool", "tab"], references: "Tool", ["name", "tab"], onUpdate: .cascade, onDelete: .cascade))
}
```

```swift
// Generated by ZTronMigrations. Lists the migrations of app "ztron".

import ZTronMigrations

extension ZTronSchema {
    static let migrations: [Migration] = [
        migration0001Initial
    ]
}
```

The app then registers `Migrator().app("ztron", ZTronSchema.migrations)`. When `Gallery` gains a
`rating`, the next `makeMigrations()` writes `0002_gallery_rating.swift` with
`.after("0001_initial")` and `.addField("gallery", "rating", Field(Double.self).null())`, and
adds it to the list.

### Declaring Dependencies

The autodetector takes the order of its operations from the client. Sources chain on the
author, and their answers are united.

```swift
author
    .depending("ztron", "Gallery", on: "ztron", "Tool")                 // a model on a model
    .depending("ztron", "Label", field: "image", on: "ztron", "VisualMedia")
    .depending("guides", onMigration: "ztron", "0007_gallery_rating")   // a migration dependency
    .inferringDependencies()                                             // Django's derivation from relations
```

Without any of them, operations keep the autodetector's own order, which is enough for the
common single-app change; the order of a generated column and the columns it uses is always
worked out from its SQL. Whatever is produced is rehearsed on an in-memory database before
anything is written, and refused if it does not apply.

### Making Migrations

| Call | Django |
|---|---|
| `try author.makeMigrations()` | `makemigrations` |
| `try author.makeMigrations("ztron")` | `makemigrations ztron` |
| `author.named("add_rating")` | `--name` |
| `author.dryRun()` | `--dry-run` |
| `author.empty()` | `--empty` |
| `author.merging()` | `--merge` |
| `author.updating()` | `--update` |
| `author.withoutHeader()` | `--no-header` |
| `try author.makeMigrations(checking: db)` | first checks the history of a database for consistency, as `makemigrations` does; with `updating()` the database also says what is applied |
| `try author.hasChanges()` | `makemigrations --check`; writes nothing and asks nobody |
| `author.questioner(_:)` | answers the questions; non-interactive by default, `InteractiveQuestioner()` asks on the terminal |
| `author.files(_:)` | where files go; the directories given to `writing(_:to:extending:)` by default, `MemoryFiles()` in a test |
| `try author.rehearse()` | applies every registered migration to an in-memory database, for a unit test |
| `author.output(_:verbosity:)` | prints what `manage.py makemigrations` prints |

`makeMigrations` returns the keys of the migrations it wrote, or would write under `dryRun()`.
A migration is written as one Swift file, in the chained form shown above, as an extension of
the type named by `extending:`. `Migrations.swift` in the same directory lists the app's
migrations in order and is rewritten on every write.

**What is compared.** The models, triggers and views declared on the migrator are compared
with the state the registered migrations produce. Declare the models of every app that has
migrations: an app with migrations and no declared models reads as an app whose tables were
all removed.

**Initial migrations.** An app registered without any migration (`.models("ztron", ...)` alone)
gets `0001_initial`. An app registered with `unmigrated(_:_:)` gets one only when it is named,
as in `makeMigrations("legacy")`.

**Questions.** Without a questioner nobody is asked: a rename reads as a removal and an
addition, and a new `NOT NULL` column without a default ends the call with
`MigrationError.command` and exit code 3, as `--no-input` does. `InteractiveQuestioner()` asks
with Django's prompts and takes a one-off default as one SQL literal. Under `dryRun()` a
questioner that asks is not asked for defaults.

**Merging.** `merging()` writes `<number>_merge_<leaf names>` for every app with more than one
leaf migration, after printing what each branch does. A questioner that asks is asked first;
without one the merge is written, as with `--merge --no-input`.

**Updating.** `updating()` folds the changes into the app's latest migration, optimizes it,
writes it under a new name and deletes the old file. It refuses a squash, a migration another
one depends on, and (when `checking:` names a database) a migration that is applied.

**Rehearsal.** Whatever `makeMigrations`, `squash` and `optimize` produce is first applied to an
in-memory database built from the state it starts from; `runSQL` and `runSwift` are skipped,
because they are about rows that are not there. A migration that does not apply is reported
with the operation that failed, and nothing is written.

### Squashing and Optimizing

```swift
try author.squash("ztron", through: "0005")                 // squashmigrations ztron 0005
try author.squash("ztron", from: "0002", through: "0005")   // squashmigrations ztron 0002 0005
try author.optimize("ztron", "0003")                        // optimizemigration ztron 0003
```

`author.withoutOptimizing()` is `--no-optimize`, `author.named(_:)` is `--squashed-name`, and
`author.dryRun().optimize(_:_:)` is `optimizemigration --check`. `squash` returns the key of the
migration it wrote and refuses to overwrite one that exists; `optimize` returns whether there
was anything to optimize. Only the command line asks "Do you wish to proceed?".

### The Command Line

A six-line executable gives the project Django's commands with Django's flags:

```swift
import Foundation
import SQLite
import ZTronMigrationsAuthoring

let db = try Connection(path)
exit(author.commandLine(CommandLine.arguments, databases: ["default": db]))
```

```sh
swift run MyAppMigrations makemigrations --dry-run
swift run MyAppMigrations migrate ztron 0003
swift run MyAppMigrations showmigrations --plan
```

| Command | Arguments and flags |
|---|---|
| `migrate` | `[app_label] [migration_name]`, `--database`, `--fake`, `--fake-initial`, `--plan`, `--run-syncdb`, `--check`, `--prune`, `--noinput` |
| `showmigrations` | `[app_label ...]`, `--database`, `--list` / `-l`, `--plan` / `-p` |
| `sqlmigrate` | `app_label migration_name`, `--database`, `--backwards` |
| `makemigrations` | `[app_label ...]`, `--dry-run`, `--merge`, `--empty`, `--noinput`, `--name` / `-n`, `--no-header`, `--check`, `--scriptable`, `--update` |
| `squashmigrations` | `app_label [start_migration_name] migration_name`, `--no-optimize`, `--noinput`, `--squashed-name`, `--no-header` |
| `optimizemigration` | `app_label migration_name`, `--check` |

Every command also takes `--verbosity` / `-v` (0 to 3, 1 by default), `--no-color`,
`--force-color` and `--help` / `-h`. `--database` picks a connection of the `databases`
dictionary by its alias.

The exit code is Django's: 0 for success and for help (`help`, `help <command>`, `--help`,
`-h`, or no command at all), 1 for a `CommandError` (printed on standard error as
`CommandError: ...`), for an unknown command and for `--check` when there is something to do, 2
for a command line that does not parse and for an unknown app given to `showmigrations` or
`makemigrations`, and 3 when a questioner gave up. A long option may be shortened to any prefix
that only one option of the command starts with (`--dry` for `--dry-run`). `migrate` ends with
Django's hint when the declared models have changes that no migration reflects yet, and
`makemigrations --scriptable` prints only the paths of the files it wrote on standard output.


## Boundary Protocols

The package meets the outside world through protocols, each with one job.

| Protocol | Product | Crosses the boundary to |
|---|---|---|
| `MigrationObserver` | runtime | progress interfaces, logging, tests |
| `MigrationOutput` | runtime | the terminal, or a text buffer |
| `MigrationRouter` | runtime | the policy that maps models to databases |
| `OperationChain` | runtime | anything that collects operations (`Migration`, `Operations`) |
| `MigrationDatabase` | UI | the code that owns the connection and its thread |
| `MigrationQuestioner` | authoring | whoever answers the autodetector's questions |
| `PromptIO` | authoring | the terminal the interactive questioner talks to |
| `MigrationFiles` | authoring | the file system migrations are written to |


## Differences from Django

Behaviour follows Django 6.1.3 on its `sqlite3` backend. The deliberate differences:

Declaring and loading

  - Migrations and models are registered in code instead of being discovered on disk. Whether
    an app without migrations gets an initial one is read from the registry, where Django's
    questioner looks for an empty migrations package.
  - A foreign key field's column is named after the field, not `<field>_id`.
  - A model without a primary key gets `"id" integer PRIMARY KEY AUTOINCREMENT`; there is no
    `DEFAULT_AUTO_FIELD` setting, because a different key is simply declared.
  - `validate()` also rejects what Django leaves to the database or to Python: a SQL fragment
    whose `?` do not match its bindings, a foreign key constraint whose column lists differ in
    length, and field names that collide after an optimizer merge.
  - The history table is `ztron_migrations` by default, and the minimum SQLite is 3.35.0.

Applying

  - The schema editor works on model states; there is no ORM underneath.
  - For an atomic migration the history row is written inside the migration's transaction.
  - When a migration body throws, the editor rolls back and rethrows that error.
  - On exit the editor restores `foreign_keys` and `legacy_alter_table` to what they were.
  - A table remake preserves the triggers and views that depend on the table.
  - DDL clause order follows the fork's builder.
  - `renameModel` remakes each table that refers to the renamed one once, from the new state,
    instead of altering it field by field, and leaves alone a referring model that is unmanaged,
    swapped out or routed to another database.
  - Undoing `deleteModel` brings the indexes of `indexTogether` back with the table. It also
    brings back the triggers on the table, which SQLite drops with it; `deleteModel` takes them
    out of the state.
  - `renameField`, and an `alterField` that moves a field to another column, rename the column in
    the model's indexes, unique constraints and SQL (checks, index conditions and expressions,
    generated columns), as SQLite does in the table. Django leaves them to a `RemoveIndex` or
    `RemoveConstraint` before and an `AddIndex` or `AddConstraint` after.
  - SQL that names a column the table does not have is refused when the table or index is
    written. SQLite would read the quoted name as a string and accept it.
  - `fakeInitial()` compares table and column names as SQLite does, ignoring case for the
    letters A to Z only. Django casefolds, and takes `ÄRGER` for `ärger`.
  - The statements the state keeps for triggers and views follow `renameField`, `renameModel`,
    `alterModelTable` and an `alterField` that moves a field to another column. SQLite itself
    rewrites them, on an in-memory database with the state's tables, so that undoing
    `deleteTrigger` or `deleteView` creates a statement that fits the schema.
  - A remake refuses to remove or rename a column that a trigger or view refers to. What refers
    to a column is decided by SQLite, through a rename that is rolled back, not by the spelling
    of words.
  - A `model_name` hint of `runSQL` or `runSwift` reaches the router as its `model` argument
    and stays among the hints.

Optimizing

  - A `createModel` that absorbs a `renameField` also renames the field inside a composite
    primary key and inside foreign key constraints, and in the model's own foreign keys to that
    field, and one that absorbs an `alterField` to another column renames that column in the
    model's SQL, so the merged state equals the unmerged one.
  - An operation that carries a composite primary key counts as referring to the key's fields.
  - A `renameField` or `renameModel` is not moved past an operation that names what is renamed,
    under its old or its new name: a generated column that uses the field, a foreign key or
    foreign key constraint that points at the field or the model, a model that takes the old
    name. Django asks one of the two operations about one of the names, and can leave such an
    operation naming something that is gone.
  - A `renameModel` followed by the rename back is dropped. Django merges the two into a rename
    of the model to its own name.
  - `renameField` renames the field in `orderWithRespectTo` too, in the state as in a merged
    `createModel`; Django's state leaves it.
  - An operation that carries a generated column counts as referring to every field of its
    model, and no field operation of that model changes places with it: its SQL names columns,
    which need not be named after their fields.

Authoring

  - Dependencies are declared by the client. Django's derivation from relations is available
    as `inferringDependencies()` and is off by default.
  - `makemigrations`, `squashmigrations` and `optimizemigration` rehearse their output on an
    in-memory database before writing it.
  - The interactive questioner asks for a SQL literal where Django asks for a Python expression.
  - The autodetector proposes renames in key order and writes the dependencies of a generated
    migration in key order, where Django's order follows the iteration of a set.
  - A foreign key repointed to a model that is renamed in the same run is detected as altered.
    Django compares it with the old field's target and misses the change.
  - A generated column waits for the new columns of its own table that its SQL mentions, and a
    column goes after the generated columns that use it, with or without
    `inferringDependencies()`: no declaration could say so. Django reads the fields its
    expression object refers to and also waits for every relation field added in the run.
  - `makemigrations` refuses a change of `WITHOUT ROWID` or `STRICT` on an existing table,
    because no operation expresses it.
  - A migration name given with `named(_:)` must be an identifier; the message does not say
    "Python identifier".
  - Messages that name `python manage.py <command>` name `<command>`.
  - Migrations are written as Swift source in the chained form, one file each, with a
    `Migrations.swift` index per app. As in Django's writer, a migration says `initial()` or
    nothing. Code is written by the name it was given
    (`MigrationCode("Backfill.ordinals", ...)`); an anonymous closure cannot be written.
  - `updating()` learns what is applied from the database given to `makeMigrations(checking:)`.
  - An expression index is described by its SQL (`abs("weight")`), not by a Python expression.
  - A `deleteModel` waits for the removal of the foreign keys that point at the model, with or
    without `inferringDependencies()`: the other order applies but cannot be unapplied.
  - The command line lists the candidates of an ambiguous abbreviation in alphabetical order,
    and does not suggest a command for an unknown one.

Not ported, because their only consumer is the ORM: managers, proxy models, implicit
many-to-many tables, `auto_now`, validation messages.
