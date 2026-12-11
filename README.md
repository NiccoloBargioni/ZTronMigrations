# ZTronMigrations

Django's migration framework for [ZTronSQLiteSwift](../ZTronSQLiteSwift), the fork of
SQLite.swift: the dependency graph, the history table, forwards and backwards plans, squashing,
Django's operations, the optimizer, the autodetector and the commands, with a chained Swift
interface and a SwiftUI front end.

```swift
import SQLite
import ZTronMigrations

enum ZTronSchema {
    static let initial = Migration("0001_initial")
        .initial()
        .createModel(Model("Tool")
            .field("name", Field(String.self).primaryKey())
            .table("TOOL"))

    static let toolRating = Migration("0002_tool_rating")
        .after("0001_initial")
        .addField("Tool", "rating", Field(Double.self).null())

    static let migrator = Migrator()
        .app("ztron", initial, toolRating)

    /// The model as it is declared now, which `makeMigrations` compares with the history.
    static let tool = Model("Tool")
        .field("name", Field(String.self).primaryKey())
        .field("rating", Field(Double.self).null())
        .field("notes", Field(String.self).null())
        .table("TOOL")
}

try ZTronSchema.migrator.migrate(db)
```

The same declarations also take the fork's own values, a `Table` for a model and a column
expression for a field, and lower to these calls; see
[Documentation/Index.md](Documentation/Index.md#declaring-a-schema). Generated migrations are
written in the String form shown here.

```swift
import ZTronMigrationsUI

MigrationGate(ZTronSchema.migrator, on: DatabaseFile(path)) {
    RootView()
}
```

```swift
import ZTronMigrationsAuthoring

// At development time: write the migration that brings the history up to the declared models.
try ZTronSchema.migrator
    .models("ztron", ZTronSchema.tool)
    .authoring()
    .writing("ztron", to: migrationsDirectory, extending: "ZTronSchema")
    .makeMigrations()
```

There are no configuration objects: fields, models, migrations and the migrator are values
built by chaining calls, and the package meets its surroundings through a handful of boundary
protocols.

| Product | For |
|---|---|
| `ZTronMigrations` | what an app ships: declaring and applying migrations |
| `ZTronMigrationsUI` | SwiftUI: a gate that migrates before showing the app, a progress model, a debug list |
| `ZTronMigrationsAuthoring` | development: `makemigrations`, `squashmigrations`, `optimizemigration`, a command line |

See [Documentation/Index.md](Documentation/Index.md).

## Requirements

Swift 6.1, SQLite 3.35 or later, iOS 15, macOS 12, watchOS 9, tvOS 15, visionOS 1. The only
dependency is ZTronSQLiteSwift, expected next to this package at `../ZTronSQLiteSwift`.

## Development

```sh
make test         # swift test
make lint         # SwiftLint 0.63.1, --strict
make diagnostics  # a chain of String verbs with one wrong link reports that link's error
make coverage     # line coverage gate: 97.5% per library target, 90% per file
```

## License

MIT. The design, the algorithms and the messages are ported from Django, which is BSD
licensed; see [LICENSE.txt](LICENSE.txt).
