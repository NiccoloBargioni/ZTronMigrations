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
