0.1.0 (unreleased)
========================================

* Declarations by chaining: `Field`, `Model`, `Index`, `Constraint`, `Migration`, `Migrator`
* Migration graph, loader, recorder and executor, ported from Django 6.1.3
* Project and model state, Django's migration operations, the optimizer
* Schema editor for SQLite, with table remakes that keep dependent triggers and views
* `migrate`, `showmigrations` and `sqlmigrate` as verbs of `Migrator`
* Extensions: composite foreign keys, triggers, views, `WITHOUT ROWID`, `STRICT`
* `ZTronMigrationsAuthoring`: autodetector, questioner, writer, `makemigrations`,
  `squashmigrations`, `optimizemigration` and a command line
* `ZTronMigrationsUI`: `MigrationGate`, `MigrationRunner`, `MigrationList`
* Generated migrations are rehearsed on an in-memory database before they are written
* A renamed column is renamed in the indexes, constraints and SQL of its model, and SQL that
  names a column the table does not have is refused
* The examples of `Documentation/Index.md` are compiled and run by the test suite
* Triggers and views kept in the state follow renames, and the triggers of a table come back when
  `deleteModel` is undone
* A remake asks SQLite which triggers and views refer to a column it removes
* Every verb validates the declarations before it touches the database
* The command line answers help and unknown commands as `manage.py` does, and takes abbreviated
  long options
* Typed declarations: `Field`, `Model`, `Index`, `Constraint`, the operation verbs, `runSQL`,
  triggers and views, `MigrationContext`, `Migrator` and `MigrationAuthor` also take the fork's
  `Table`, `View`, column expressions and statements, and lower to exactly the values the String
  calls build; what a typed call cannot read is reported by the first verb
* `validate()`, and so every verb of the migrator, resolves the lazy references of the whole
  history, and refuses a trigger, declared or migrated, typed or String, whose model is no model
  or view of its app
* Every verb checks the declared triggers and views as `createTrigger` and `createView` check
  theirs
* A check, condition or expression that is one bound value, a Swift value passed where SQL is
  expected, is refused
* `squashmigrations`, `optimizemigration` and `makemigrations --update` write several statements
  with values, and a reverse with values, as `runSQL(bound:)`, where they refused to
* A squash that folds a `renameModel` into the `createModel` of a model that refers to itself by
  its name points the reference at the new name
* Generated migrations import Foundation when they declare a field of `Data`, `Date`, `UUID` or
  `URL`
* An empty table name, in `table(_:)` or `alterModelTable(_:to:)`, leaves the default table
  `<app>_<model>`, as an empty `db_table` does in Django
* `swappable(_:_:)` with an empty model swaps no model out, as an empty setting does in Django
* `deleteView` takes the triggers on the view out of the state, as SQLite drops them with it, and
  unapplying it creates them again
* A rehearsal creates the views of the old schema before its triggers, so a trigger on a view no
  longer stops `makemigrations`, `hasChanges()` or `squashmigrations` with "no such table"
* A view that `makemigrations` drops and creates again takes along the triggers on it, which
  SQLite drops with it, and the views and triggers of its app that name it, which would break a
  table rename or remake while it is gone
* The optimizer no longer folds a view into its deletion across a trigger on the view
