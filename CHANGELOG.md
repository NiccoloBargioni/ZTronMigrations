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
