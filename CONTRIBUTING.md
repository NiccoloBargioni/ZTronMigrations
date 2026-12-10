# Contributing to ZTronMigrations

The package ports Django's migration framework (reference: Django 6.1.3, `sqlite3` backend) to
Swift on top of ZTronSQLiteSwift. These are the rules its code follows.

## Interface

  - No configuration, settings or option objects. A value is built by chaining calls that each
    return a copy; a mode goes in front of a verb (`migrator.fakeInitial().migrate(db)`).
  - The public surface stays small. Engine types are `package`, so that the three targets share
    them without publishing them.
  - Where the package meets its surroundings it defines a protocol with one job
    (`MigrationObserver`, `MigrationOutput`, `MigrationRouter`, `MigrationDatabase`,
    `MigrationQuestioner`, `PromptIO`, `MigrationFiles`).
  - Declarations never throw and never trap. Mistakes are reported by the first verb, as a
    `MigrationError`.
  - A typed overload, one that takes the fork's `Table`, `View`, column expressions or
    statements, lowers to its String twin and builds values `==` to the twin's. On
    `OperationChain` one that has the labels of a String verb is `@_disfavoredOverload`, and one
    that puts an existential, an array or a variadic where the String form takes a `String` gets
    a label of its own (`runSQL(statements:)`, `runSQL(bound:)`, `createView(_:as:)`).

## Porting from Django

  - Every ported function carries `// Django: <module>.<qualified name>`.
  - Messages are Django's text, verbatim, with `python manage.py <command>` shortened to the
    command name.
  - Where Django sorts, sort by the same key (`pythonLess`, `MigrationKey`, `ModelKey`). Where it
    relies on dict order, use an ordered collection. No result may depend on `Dictionary` or
    `Set` iteration order.
  - A deliberate difference from Django is listed under "Differences from Django" in
    `Documentation/Index.md`.

## Code

  - Swift 6 language mode, no warnings (`make test` builds with `-warnings-as-errors`).
  - SwiftLint 0.63.1 `--strict` with the configuration copied from the fork (`make lint`): line
    150, function body 60, type body 350, file 500. A documented function with more than five
    parameters carries one `// swiftlint:disable:this function_parameter_count` at the end of
    its declaration's first line; never a `disable` and `enable` pair.
  - A chain of String verbs with one wrong link must report that link's own error, not "unable
    to type-check this expression in reasonable time" (`make diagnostics`). A verb that gains a
    typed overload adds its line to `Scripts/chain-diagnostics.sh`.
  - No file header. One main type per file, extensions in `Type+Topic.swift`.
  - SQL is built with the fork's public builders. A client value never reaches SQL text by
    interpolation; identifiers go through `quoteName`.
  - No `fatalError`, `precondition`, `!`, `try!` or `as!` in `Sources/`. Invalid input throws.
  - No `print`, no global mutable state, no dependency other than ZTronSQLiteSwift.

## Tests

  - XCTest, `class <Subject>Tests`, methods `test_<subject>_<behaviour>`.
  - `MigrationTestCase` gives an in-memory database and the statements it ran.
  - What the compiler must report is checked by `make diagnostics`, outside XCTest.
  - `make coverage` enforces 97.5% line coverage for the package and for each library target, and
    90% for every file. There is no exclusion list.
