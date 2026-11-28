# Verification report: ZTronMigrations

- **Date:** 2026-11-27
- **Commit:** 624bbf2 (HEAD of `main`)
- **Scope:** the whole package at 624bbf2 (the three library targets ZTronMigrations, ZTronMigrationsAuthoring and ZTronMigrationsUI) against the design ZTRON_MIGRATIONS_DESIGN.md (kept in the ZTronDataModel repository), the README, CHANGELOG, CONTRIBUTING, Documentation/Index.md, the doc comments and Django 6.1.3
- **Environment:** Swift 6.4 (swiftlang-6.4.0.34.1), Xcode 27, macOS 27 arm64, 8 cores; system SQLite 3.54.0 (default trait SystemSQLite), the same SQLite as the `sqlite3` command line; ZTronSQLiteSwift (Swift module SQLite) at d5b4f3c, resolved from the local SwiftPM cache (Package.resolved: branch `main`, revision d5b4f3cd077be284ca7de18ba581285d8a09dfe3)

## Method

Two independent lenses. The contract lens asked whether the code keeps the promises of the design (ZTRON_MIGRATIONS_DESIGN.md), the README, CHANGELOG, CONTRIBUTING, Documentation/Index.md and the doc comments, and its claim to port Django 6.1.3 apart from the documented differences. The engine lens asked whether the behaviour is right, with SQLite and Django as oracles: adversarial but legal inputs on real in-memory databases, invariants (the schema equals the state, forwards then backwards restores schema and rows, the history agrees with what was applied, determinism), and the inputs of Django's own tests as a differential oracle. Each lens covered four areas (running migrations; state and operations with the optimizer; the schema editor and extensions; authoring), each finder alone in its own git worktree, with at most two agents at a time to keep usage low. Each finder proved its findings with an XCTest that fails now and checked the test against a minimal fix. One skeptic per area merged findings that share a root cause, tried to refute each one, re-ran every proof and corrected proofs that were wrong or too strict. There was no separate completeness pass.

**Reading this report.** Severity is the skeptic's; when a finder reported a different one, the finding's section says "(reported as …)". IDs follow severity, then area (running, operations, schema, authoring), then title. Each proof is an XCTest class `F<NN>Tests` in the Verification/ folder of its test target: [Tests/ZTronMigrationsTests/Verification/](Tests/ZTronMigrationsTests/Verification/), [Tests/ZTronMigrationsAuthoringTests/Verification/](Tests/ZTronMigrationsAuthoringTests/Verification/) or [Tests/ZTronMigrationsUITests/Verification/](Tests/ZTronMigrationsUITests/Verification/). The one crash proof, F07, runs the crashing code in a child `xctest` process ([ChildProcessProof.swift](Tests/ZTronMigrationsUITests/Verification/ChildProcessProof.swift)), so the rest of its target keeps running; its crash body runs only in the child and shows as skipped in the parent run. Each finding names the finders that reported it by tag: C or E for the contract or engine lens, R, O, S or A for the area, then a number (CR1 is the contract lens's first finding about running migrations). The finders wrote their proofs under these tags (class `ProofCR1Tests`, methods `test_CR1_…`), and the integration renamed them to the finding IDs. In quoted output, absolute paths into the repository or into a finder's git worktree are shortened to repository-relative paths, trailing spaces are dropped, and nothing else is changed; the temporary folders in the compiler output of F21 and F28 are kept as printed. A finder's record is quoted as it was handed to the integrating agent, so it uses the staging class names, and some records were already shortened by the finder ("...") or cut off ("[...truncated]"). The proof excerpts leave out the per-test "Test Case … failed" lines, and F28's is cut where it says so. The Swift snippets under "How to reproduce" are the finders', with their instructions for copying and running the staged proofs left out; they were not run again at integration, while every proof was, with `swift test --skip-build --filter F<NN>Tests` after the build. The integrating agent read no Django source: each "Django" line says how the finder and the skeptic got their reference, either read from the 6.1.3 source with WebFetch or recalled.

## Summary

The 8 area finders, four per lens, all finished. They reported 39 findings: 17 from the contract lens (running 4, operations 4, schema 4, authoring 5) and 22 from the engine lens (running 5, operations 5, schema 6, authoring 6). The skeptics merged them by root cause into 34 findings, 5 of which were found independently by both lenses (F03, F08, F09, F15 and F25). 32 were upheld and 2 rejected (EO5 and ES6, see [Considered and rejected](#considered-and-rejected)); every finding was reviewed. By reviewed severity the 32 upheld findings are 1 critical, 2 high, 18 medium and 11 low. The skeptics corrected 11 of the proofs. All 32 proofs fail at 624bbf2.

| ID | Severity | Title | Lens(es) | Area | Proof | Status |
|---|---|---|---|---|---|---|
| [F01](#f01) | critical | Unapplying `deleteModel` does not restore the table's triggers, so history and schema disagree and the rollback stops | engine | schema | [F01Tests.swift](Tests/ZTronMigrationsTests/Verification/F01Tests.swift) | upheld, proof corrected in review; fails |
| [F02](#f02) | high | A remake that drops the automatic `id` does not count it as removed, so a trigger or view that uses `id` is put back broken | engine | schema | [F02Tests.swift](Tests/ZTronMigrationsTests/Verification/F02Tests.swift) | upheld; fails |
| [F03](#f03) | high | `renameField`, `renameModel` and `alterModelTable` leave trigger and view SQL stale in the state, so undoing `deleteTrigger`/`deleteView` brings back a broken object | contract+engine | schema | [F03Tests.swift](Tests/ZTronMigrationsTests/Verification/F03Tests.swift) | upheld, merged (CS1+ES3), proof corrected in review; fails |
| [F04](#f04) | medium | A `runSQL`/`runSwift` `model_name` hint never reaches the router, so data operations run on databases the router excludes | contract | running | [F04Tests.swift](Tests/ZTronMigrationsTests/Verification/F04Tests.swift) | upheld; fails |
| [F05](#f05) | medium | `fakeInitial()` applies a migration it did not find soft-applied on top of that migration's own after-state, so `createView`/`createTrigger` throw | engine | running | [F05Tests.swift](Tests/ZTronMigrationsTests/Verification/F05Tests.swift) | upheld; fails |
| [F06](#f06) | medium | `migrate` and `plan` skip the state check that `validate()` runs: `migrate` half-applies a broken set, `plan` returns it | contract | running | [F06Tests.swift](Tests/ZTronMigrationsTests/Verification/F06Tests.swift) | upheld; fails |
| [F07](#f07) | medium | Two `MigrationRunnerTests` close an `NSWindow` without clearing `isReleasedWhenClosed`, so the UI test process dies with SIGSEGV | contract | running | [F07Tests.swift](Tests/ZTronMigrationsUITests/Verification/F07Tests.swift) | upheld; fails |
| [F08](#f08) | medium | `Model.validate()` skips Django's constructor checks on keys, indexes and foreign key constraints; `primaryKey()` creates a table with no key | contract+engine | operations | [F08Tests.swift](Tests/ZTronMigrationsTests/Verification/F08Tests.swift) | upheld, merged (CO2+EO3), proof corrected in review; fails |
| [F09](#f09) | medium | Renaming a field also rewrites keywords and type names spelled like it (`DESC`, `CAST … AS TEXT`), so the state stops matching the table | contract+engine | operations | [F09Tests.swift](Tests/ZTronMigrationsTests/Verification/F09Tests.swift) | upheld, merged (EO1+CO4), proof corrected in review; fails |
| [F10](#f10) | medium | The optimizer moves a field operation past the `AddField` of a generated column that reads the field's custom column | engine | operations | [F10Tests.swift](Tests/ZTronMigrationsTests/Verification/F10Tests.swift) | upheld; fails |
| [F11](#f11) | medium | When `CreateModel` absorbs a `RenameField`, the model's own foreign keys to the renamed field keep the old name | contract | operations | [F11Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift) | upheld; fails |
| [F12](#f12) | medium | `addField` writes a virtual generated column that names a missing column without the column check, and SQLite reads the name as a string | contract | schema | [F12Tests.swift](Tests/ZTronMigrationsTests/Verification/F12Tests.swift) | upheld, proof corrected in review; fails |
| [F13](#f13) | medium | sqlmigrate prints a remake that recreates a trigger under the table name from before a rename in the same migration | contract | schema | [F13Tests.swift](Tests/ZTronMigrationsTests/Verification/F13Tests.swift) | upheld; fails |
| [F14](#f14) | medium | The dependent-object check counts SQL keywords as column mentions, so a column named `end`, `begin`, `row`, ... cannot be removed or renamed next to a trigger | engine | schema | [F14Tests.swift](Tests/ZTronMigrationsTests/Verification/F14Tests.swift) | upheld; fails |
| [F15](#f15) | medium | The identifier scan splits an unquoted identifier at a non-ASCII character that is not a letter (`·`), so a remake misses dependents or keeps a trigger that names a removed column | contract+engine | schema | [F15Tests.swift](Tests/ZTronMigrationsTests/Verification/F15Tests.swift) | upheld, merged (CS4+ES5), proof corrected in review; fails |
| [F16](#f16) | medium | A field of a nested custom `Value` type is written as `Field(Rating.self)`, which does not name that type | engine | authoring | [F16Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F16Tests.swift) | upheld; fails |
| [F17](#f17) | medium | Deleting a model together with a foreign key to it is written as `DeleteModel` before `RemoveField`, and the migration cannot be unapplied | engine | authoring | [F17Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F17Tests.swift) | upheld, proof corrected in review; fails |
| [F18](#f18) | medium | makeMigrations cannot write a rename of a composite primary key member: it plans `RenameField` and `AlterField(pk)`, then throws | contract | authoring | [F18Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F18Tests.swift) | upheld; fails |
| [F19](#f19) | medium | makeMigrations writes `.after(swappable:)` for a setting the migrator was never given, so the migrator refuses what was written | engine | authoring | [F19Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F19Tests.swift) | upheld, proof corrected in review; fails |
| [F20](#f20) | medium | `squash` refuses a valid squash when a later squashed migration depends on another app | engine | authoring | [F20Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift) | upheld; fails |
| [F21](#f21) | medium | The command-line executable in Index.md (and the `commandLine` doc comment) and README's authoring example do not compile | contract | authoring | [F21Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F21Tests.swift) | upheld; fails |
| [F22](#f22) | low | `fakeInitial()` folds names with Unicode `lowercased()` while SQLite folds ASCII only, so a missing table counts as present | engine | running | [F22Tests.swift](Tests/ZTronMigrationsTests/Verification/F22Tests.swift) | upheld; fails |
| [F23](#f23) | low | `migrate(_:_:to:)` returns its steps in plan order, not in the order they ran, although it documents "The steps that ran, in order" | engine | running | [F23Tests.swift](Tests/ZTronMigrationsTests/Verification/F23Tests.swift) | upheld; fails |
| [F24](#f24) | low | A view with the history table's name counts as the history table: a non-atomic migration runs, then recording it fails | engine | running | [F24Tests.swift](Tests/ZTronMigrationsTests/Verification/F24Tests.swift) | upheld; fails |
| [F25](#f25) | low | `prune` throws where Django's `migrate --prune` writes two notices and returns, when a squash still replaces a migration to prune | contract+engine | running | [F25Tests.swift](Tests/ZTronMigrationsTests/Verification/F25Tests.swift) | upheld, merged (CR4+ER5); fails |
| [F26](#f26) | low | Foreign key modifiers written before `.references(...)` are silently dropped, so the table lacks the declared clause | contract | operations | [F26Tests.swift](Tests/ZTronMigrationsTests/Verification/F26Tests.swift) | upheld, proof corrected in review; fails |
| [F27](#f27) | low | sqlmigrate prints `runSQL` statements with numbered or repeated named parameters differently from how migrate binds them | engine | operations | [F27Tests.swift](Tests/ZTronMigrationsTests/Verification/F27Tests.swift) | upheld, proof corrected in review; fails |
| [F28](#f28) | low | An infinite or NaN `Double` default is written as `inf`, `-inf` or `nan`, so the written migration does not compile | engine | authoring | [F28Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F28Tests.swift) | upheld, proof corrected in review; fails |
| [F29](#f29) | low | Interactive `squashmigrations -v 0` asks "Do you wish to proceed?" without listing what it would squash | contract | authoring | [F29Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F29Tests.swift) | upheld; fails |
| [F30](#f30) | low | `optimize` of a migration that a squash replaces fails with the internal error "Node ('library', '0002_scratch') not a valid node" | engine | authoring | [F30Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F30Tests.swift) | upheld; fails |
| [F31](#f31) | low | The command line exits 2 for an unknown command, for no command and for help; manage.py exits 1 for an unknown command and 0 for the others | contract | authoring | [F31Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift) | upheld; fails |
| [F32](#f32) | low | The command line rejects an unambiguous abbreviation of a long option (`makemigrations --dry`), which argparse accepts | contract | authoring | [F32Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F32Tests.swift) | upheld; fails |

"fails" means that the proof fails at 624bbf2 for the stated reason, as measured at integration.

## Running the proofs

Every proof fails at 624bbf2 and should pass once its finding is fixed. All of them run under the default trait, and none needs a script or a setting.

All proofs:

```bash
swift test --filter 'F[0-9]+Tests'
```

At integration this was run after the build as `swift test --skip-build --filter 'F[0-9]+Tests'` (4 s). It selected exactly the 32 proof classes, 56 methods, and printed these Executed lines for the three test targets:

- ZTronMigrationsUITests: `Executed 2 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.447 (0.448) seconds`
- ZTronMigrationsTests: `Executed 38 tests, with 57 failures (0 unexpected) in 0.199 (0.204) seconds`
- ZTronMigrationsAuthoringTests: `Executed 16 tests, with 25 failures (0 unexpected) in 1.075 (1.078) seconds`

Of the 56 methods, 55 fail and 1 is F07's crash body, which runs only in the child process. No method passes. Run one at a time (`swift test --skip-build --filter F<NN>Tests`), each of the 32 proofs failed too, with 83 failures in all.

One proof, for example F01:

```bash
swift test --filter F01Tests
```

Notes:
- F07 is the crash proof; see "Reading this report". It starts `/usr/bin/xcrun xctest` and runs on macOS only.
- F21 and F28 start `xcrun swiftc -typecheck` against the modules of the test bundle, so they run on macOS only. F21 also reads README.md and Documentation/Index.md from the checkout. At integration F21 took 0.8 s and F28 0.4 s; the authoring skeptic saw the first F28 run take about 7 s while the compiler's module cache warmed.
- The proofs compile cleanly together: `swift build --build-tests -Xswiftc -warnings-as-errors` ended with "Build complete! (7,27 s)", 9 s in all on an existing .build folder. From clean, the measured build takes about 40 s; the running skeptic's first build with its proofs took about 111 s.

Full suite, run once at integration with `swift test -Xswiftc -warnings-as-errors` (33 s):

- **ZTronMigrationsUITests** ran first and crashed, so it printed no Executed line for the target. Before the crash, DatabaseFileTests ("Executed 6 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds"), F07Tests ("Executed 2 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.421 (0.422) seconds"), MigrationProgressTests ("Executed 4 tests, with 0 failures (0 unexpected) in 0.001 (0.001) seconds") and MigrationRunnerTests.test_gate_buildsWithDefaultAndCustomViews (passed in 0.077 s) ran. Then MigrationRunnerTests.test_gate_migratesWhenItAppears started, and SwiftPM reported `error: Process '/Applications/Xcode.app/Contents/Developer/usr/bin/xctest .build/out/Products/Debug/ZTronMigrationsUITests.xctest' exited with unexpected signal code 11`. So 11 of the 29 baseline UI tests passed, 1 crashed and 17 never ran. (SwiftPM printed the crash message into the middle of one "passed" line, so a count of "passed" lines gives 10; the measured baseline also speaks of 10.) This is the baseline crash, and F07 is the finding that covers it.
- **ZTronMigrationsTests:** "Executed 1192 tests, with 57 failures (0 unexpected) in 28.614 (28.721) seconds": the 1154 baseline tests and 38 proof methods.
- **ZTronMigrationsAuthoringTests:** "Executed 361 tests, with 25 failures (0 unexpected) in 1.160 (1.191) seconds": the 345 baseline tests and 16 proof methods.
- Swift Testing found no tests ("✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.").

All 83 lines containing "error: -[" belong to `F<NN>Tests` classes, and so do the 55 failed and the 1 skipped test case. No other test failed; apart from the UI crash there is no failure outside the proofs.

At integration the proofs were copied from the finders' staging folders, or from the skeptics' corrected copies where a skeptic corrected one, and renamed: class `Proof<TAG>Tests` to `F<NN>Tests`, methods `test_<TAG>_…` to `test_F<NN>_…`, the message prefix `<TAG>:` to `F<NN>:`, the class name passed to `ChildProcessProof.assertNoCrash`, and the temporary-folder prefixes of F21 and F28. F16's expected text names the proof's own nested type, so it changed with the class name, from `ProofEA4Tests.Rating.self` to `F16Tests.Rating.self`; what the test asserts is the same. Merged members' tags (ES3, EO3, CO4, ES5) survive only in comments. One line of ChildProcessProof.swift was split in two to stay within 150 characters, with the same message. No ChildProcessProof.swift was added to ZTronMigrationsAuthoringTests: F21 and F28 start the compiler themselves and do not use it. No proof had to be removed.

## Findings

<a id="f01"></a>

### F01: Unapplying deleteModel does not bring back the triggers SQLite dropped with the table, so the history says the createTrigger migration is applied while the trigger is gone, and unapplying further fails

**Severity:** critical · **Lens:** engine lens (ES1) · **Area:** schema · **Kind:** wrong schema

**Django:** `DeleteModel.database_forwards` and `database_backwards` in django/db/migrations/operations/models.py: forwards deletes the model, backwards creates it again (recalled by the finder and the skeptic, not read). Django has no trigger operations, so the oracle is the invariant that unapplying restores what applying removed.

**Locations:** [Sources/ZTronMigrations/Operations/ModelOperations.swift:154](Sources/ZTronMigrations/Operations/ModelOperations.swift#L154), [Sources/ZTronMigrations/Schema/SchemaEditor+Tables.swift:93](Sources/ZTronMigrations/Schema/SchemaEditor+Tables.swift#L93), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:22](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L22), [Sources/ZTronMigrations/Extensions/Triggers.swift:55](Sources/ZTronMigrations/Extensions/Triggers.swift#L55)

**Expected.** Unapplying a migration puts back what applying it removed, so schema, rows and history stay in step (Documentation/Index.md, "Running Migrations"). [Triggers.swift:86](Sources/ZTronMigrations/Extensions/Triggers.swift#L86) says a trigger operation "can be undone, because the state still has the statement", and design 4.11 puts triggers through the same state as the ported operations. Django's `DeleteModel.database_backwards` recreates what `database_forwards` dropped.

**Actual.** SQLite drops a table's triggers together with the table, but `ProjectState.removeModel` keeps them in the state and `DeleteModel.databaseBackwards` only replays `CreateModel`. After migrating back to 0002 the history is `[0001_initial, 0002_guard]` but the database has no trigger, so a row with an empty name is accepted. Migrating on to zero then fails in `CreateTrigger`'s backwards step with "no such trigger: author_guard", and the history stays at 0002. `validate()` accepts the migrations.

**Evidence.**

The engine finder's record (ES1), as handed over:

```
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: validate: OK
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: forward: OK
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: back to 0002: OK
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: history=["0001_initial", "0002_trigger"] objs=[] tables=["app_author", "ztron_migrations"]
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: insert empty name: OK
ESX: -[ScratchES1Tests test_j_deleteModelRollbackLosesTrigger] :: back to zero: ERROR no such trigger: author_guard (code: 1)
```

The proof at integration (`swift test --skip-build --filter F01Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F01Tests.swift:74: error: -[ZTronMigrationsTests.F01Tests test_F01_everythingCanBeUnappliedAfterADeleteModel] : failed - F01: unapplying every migration failed with "no such trigger: author_guard (code: 1)"; history is now ["0001_initial", "0002_guard"]
Tests/ZTronMigrationsTests/Verification/F01Tests.swift:77: error: -[ZTronMigrationsTests.F01Tests test_F01_everythingCanBeUnappliedAfterADeleteModel] : XCTAssertEqual failed: ("[]") is not equal to ("["0001_initial", "0002_guard"]") - F01: history left behind: ["0001_initial", "0002_guard"]
Tests/ZTronMigrationsTests/Verification/F01Tests.swift:61: error: -[ZTronMigrationsTests.F01Tests test_F01_unapplyingDeleteModelBringsBackTheTriggersOfTheTable] : XCTAssertEqual failed: ("["author_guard"]") is not equal to ("[]") - F01: the history says 0002_guard is applied, but the database has the triggers []
Tests/ZTronMigrationsTests/Verification/F01Tests.swift:64: error: -[ZTronMigrationsTests.F01Tests test_F01_unapplyingDeleteModelBringsBackTheTriggersOfTheTable] : failed - F01: a row with an empty name was inserted although 0002_guard is recorded as applied
Executed 2 tests, with 4 failures (0 unexpected) in 0.464 (0.464) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/ (`db` is an in-memory `Connection`, see [TestHelpers.swift](Tests/ZTronMigrationsTests/TestHelpers.swift)), run:

   ```swift
   let author = Model("Author").field("id", .auto()).field("name", .char(10))
   let sql = "CREATE TRIGGER author_guard BEFORE INSERT ON app_author WHEN NEW.name = '' BEGIN SELECT RAISE(ABORT, 'x'); END"
   let m = Migrator().app("app",
       Migration("0001_initial").initial().createModel(author),
       Migration("0002_guard").after("0001_initial").createTrigger("author_guard", on: "Author", sql),
       Migration("0003_delete").after("0002_guard").deleteModel("Author"))
   try m.migrate(db); try m.migrate(db, "app", to: "0002")   // no trigger in sqlite_master
   try m.migrate(db, "app", to: "zero")                       // throws: no such trigger: author_guard
   ```
2. Or run the proof: `swift test --filter F01Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F01Tests.swift](Tests/ZTronMigrationsTests/Verification/F01Tests.swift): two tests. After migrating back to 0002 the history must be `[0001_initial, 0002_guard]`, the trigger `author_guard` must exist and an insert with an empty name must be refused; migrating to zero must succeed and leave an empty history. A refusal of the migration set also passes, as long as history and schema agree.

**Suggested fix.** In `DeleteModel.databaseBackwards`, after `CreateModel`, execute the SQL of every trigger of the to-state that belongs to the deleted model. This is minimal; a complete fix also removes the model's triggers from the state in `stateForwards`, or refuses `deleteModel` while the model has triggers. The finder saw its proof pass with the fix, and the skeptic saw the corrected proof pass both with a restoring fix and with a refusing fix.

**Review.** Upheld with changes. `DeleteModel.stateForwards` only calls `removeModel` (ModelOperations.swift:136-138) and `databaseBackwards` replays `CreateModel` (lines 152-155); Index.md documents the lost `indexTogether` indexes of an undone `deleteModel` as a deliberate difference, but nothing documents lost triggers. The proof was corrected to accept a refusal when history and schema agree.

<a id="f02"></a>

### F02: A remake that drops the automatic primary key id does not count id as a removed column, so a trigger or view that uses id is put back broken instead of the migration being refused

**Severity:** high · **Lens:** engine lens (ES2) · **Area:** schema · **Kind:** wrong schema

**Django:** `DatabaseSchemaEditor._remake_table` in django/db/backends/sqlite3/schema.py (recalled by the finder; read by the skeptic at 6.1.3). It drops the auto-created key the same way, but it keeps no triggers or views, so a view on the table makes the rename fail and the migration roll back.

**Locations:** [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:47](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L47), [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:104](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L104), [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:53](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L53), [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:74](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L74), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:44](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L44)

**Expected.** Design 4.5 (V7) promises `MigrationError.dependentObjectNeedsRewrite` "instead of recreating a statement that would only fail later, when the trigger fires", and [SchemaEditor+Dependents.swift:42](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L42) promises the same. Django never keeps a broken object silently: a view makes its rename fail, and the table's triggers are dropped.

**Actual.** The remake builds its set of removed columns (`gone`) only from renamed fields and the deleted field. The automatic `id`, dropped when another field becomes the primary key, is not in it, so `requireNoRewrite` never sees it. The table ends as `(weight, name)`, the trigger is put back with `WHERE id = NEW.id`, and every insert fails with "no such column: id". A view that reads `id` fails the same way.

**Evidence.**

The engine finder's record (ES2), as handed over:

```
ESX: -[ScratchES1Tests test_g_implicitPKRemoval] :: cols before=["id", "name", "weight"]
ESX: -[ScratchES1Tests test_g_implicitPKRemoval] :: alter name to pk: OK
ESX: -[ScratchES1Tests test_g_implicitPKRemoval] :: cols=["weight", "name"] objs=["log_t", "names"]
ESX: -[ScratchES1Tests test_g_implicitPKRemoval] :: select view: ERROR no such column: id (code: 1)
ESX: -[ScratchES1Tests test_g_implicitPKRemoval] :: fire trigger: ERROR no such column: id (code: 1)
```

The proof at integration (`swift test --skip-build --filter F02Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F02Tests.swift:43: error: -[ZTronMigrationsTests.F02Tests test_F02_droppingTheAutomaticKeyIsRefusedWhileATriggerUsesIt] : failed - F02: 0003 removed column id although trigger writer_stamp uses it; columns are now ["weight", "name"] and insert fails with "no such column: id (code: 1)"
Tests/ZTronMigrationsTests/Verification/F02Tests.swift:49: error: -[ZTronMigrationsTests.F02Tests test_F02_droppingTheAutomaticKeyIsRefusedWhileATriggerUsesIt] : XCTAssertEqual failed: ("["table | app_writer | app_writer | CREATE TABLE \"app_writer\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, \"name\" varchar(50) NOT NULL, \"weight\" integer)", "table | sqlite_sequence | sqlite_sequence | CREATE TABLE sqlite_sequence(name,seq)", "table | ztron_migrations | ztron_migrations | CREATE TABLE \"ztron_migrations\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, \"app\" varchar(255) NOT NULL, \"name\" varchar(255) NOT NULL, \"applied\" datetime NOT NULL)", "trigger | writer_stamp | app_writer | CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN\n    UPDATE app_writer SET weight = 0 WHERE id = NEW.id;\nEND"]") is not equal to ("["index | sqlite_autoindex_app_writer_1 | app_writer | NULL", "table | app_writer | app_writer | CREATE TABLE \"app_writer\" (\"weight\" integer, \"name\" varchar(50) PRIMARY KEY NOT NULL)", "table | sqlite_sequence | sqlite_sequence | CREATE TABLE sqlite_sequence(name,seq)", "table | ztron_migrations | ztron_migrations | CREATE TABLE \"ztron_migrations\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, \"app\" varchar(255) NOT NULL, \"name\" varchar(255) NOT NULL, \"applied\" datetime NOT NULL)", "trigger | writer_stamp | app_writer | CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN\n    UPDATE app_writer SET weight = 0 WHERE id = NEW.id;\nEND"]") - F02: the schema changed although the migration should be refused
Executed 1 test, with 2 failures (0 unexpected) in 0.165 (0.165) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let writer = Model("Writer").field("name", .char(50)).field("weight", .integer().null())   // automatic id
   let stamp = "CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN UPDATE app_writer SET weight = 0 WHERE id = NEW.id; END"
   let m = Migrator().app("app",
       Migration("0001_initial").initial().createModel(writer),
       Migration("0002_stamp").after("0001_initial").createTrigger("writer_stamp", on: "Writer", stamp),
       Migration("0003_natural_key").after("0002_stamp").alterField("Writer", "name", .char(50).primaryKey()))
   try m.migrate(db)                                            // succeeds
   try db.run("INSERT INTO app_writer (name) VALUES ('Ann')")   // no such column: id
   ```
2. Or run the proof: `swift test --filter F02Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F02Tests.swift](Tests/ZTronMigrationsTests/Verification/F02Tests.swift): one test. Migrating to 0003 must throw `MigrationError.dependentObjectNeedsRewrite(object: "trigger writer_stamp", column: "id")` and leave the schema snapshot unchanged.

**Suggested fix.** Compute `gone` as the old concrete columns that the new field set no longer has. With it the proof passed, and so did the 76 tests of SchemaEditorRemakeTests, SQLColumnReferenceTests, SchemaEditorAlterFieldTests and SchemaEditorAddFieldTests.

**Review.** Upheld. It is reachable with ordinary input: an implicit key, an AFTER INSERT trigger with `WHERE id = NEW.id`, and an `alterField` that makes another field the key.

<a id="f03"></a>

### F03: renameField, renameModel and alterModelTable never rewrite the trigger and view statements the state keeps, so undoing deleteTrigger or deleteView recreates the stale statement: the object comes back broken and the rollback stops

**Severity:** high · **Lens:** found independently by both lenses (contract CS1, engine ES3) · **Area:** schema · **Kind:** wrong state

**Django:** Not applicable: Django 6.1.3 has no trigger or view operations; they are the package's extension (design 4.11). The oracle is SQLite's ALTER TABLE documentation (recalled), by which a rename rewrites the references inside triggers and views, together with the invariant that unapplying restores what applying removed.

**Locations:** [Sources/ZTronMigrations/Extensions/Triggers.swift:86](Sources/ZTronMigrations/Extensions/Triggers.swift#L86), [Sources/ZTronMigrations/Extensions/Triggers.swift:120](Sources/ZTronMigrations/Extensions/Triggers.swift#L120), [Sources/ZTronMigrations/Extensions/Views.swift:80](Sources/ZTronMigrations/Extensions/Views.swift#L80), [Sources/ZTronMigrations/Extensions/Views.swift:114](Sources/ZTronMigrations/Extensions/Views.swift#L114), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:203](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L203), [Sources/ZTronMigrations/Operations/ModelOptionOperations.swift:115](Sources/ZTronMigrations/Operations/ModelOptionOperations.swift#L115), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:37](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L37), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:193](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L193)

**Expected.** [Triggers.swift:86](Sources/ZTronMigrations/Extensions/Triggers.swift#L86) and [Views.swift:80](Sources/ZTronMigrations/Extensions/Views.swift#L80): "It can be undone, because the state still has the statement". With `legacy_alter_table` off, the editor's setting, SQLite rewrites stored triggers and views on RENAME COLUMN and RENAME TO, so the state must follow the rename, as it already does for checks, index conditions and generated columns (Index.md: "A renamed column is renamed everywhere the model mentions it").

**Actual.** `TriggerState.sql` and `ViewState.sql` are never updated. `ProjectState.renameField` (ProjectState+Mutations.swift:193-217) rewrites checks, indexes and generated columns only, and `renameModel` (lines 37-57) and `AlterModelTable.stateForwards` (ModelOptionOperations.swift:113-115) change only the table name. The backwards steps of `DeleteTrigger` and `DeleteView` execute the original text. The trigger comes back with `NEW."name"`, so inserts fail and unapplying 0002 fails with "error in trigger log_names"; the view comes back reading `"ztron_gallery"`, so reads fail and unapplying fails with "error in view names: no such table". The skeptic expects an `alterField` that moves a field to another column to behave the same way (not proven).

**Evidence.**

The contract finder's record (CS1), as handed over:

```
Probe against the real module (same migrations as the proof):
EXP E2a at 0002 trigger sql = Optional("CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"title\"); END")
EXP E2a unapplied 0003
EXP E2a trigger sql = Optional("CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END")
EXP E2a insert failed: no such column: NEW.name (code: 1)
EXP E2a unapply 0002 failed: error in trigger log_names: no such column: NEW.name (code: 1)
EXP E2b unapply 0003 failed: no such table: main.ztron_gallery (code: 1)
EXP E2c unapplied 0003; sql = Optional("CREATE VIEW \"names\" AS SELECT \"name\" FROM \"ztron_gallery\"")
EXP E2c select failed: no such table: main.ztron_gallery (code: 1)
EXP E2c unapply 0002 failed: error in view names: no such table: main.ztron_gallery (code: 1)
```

The engine finder's record (ES3), as handed over:

```
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: back to 0003: OK
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: objs=["author_names"] sql=CREATE VIEW author_names AS SELECT name FROM app_author
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: select view: ERROR no such table: main.app_author (code: 1)
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: back to zero: ERROR error in view author_names: no such table: main.app_author (code: 1)
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: tables=["app_writer", "ztron_migrations"] objs=["author_names"]
ESX: -[ScratchES1Tests test_h_viewAfterRenameModel] :: history=["0001_initial", "0002_view", "0003_rename"]
ESX: -[ScratchES1Tests test_i_triggerAfterRenameField] :: back to 0003: OK
ESX: -[ScratchES1Tests test_i_triggerAfterRenameField] :: objs=["author_w"] sql=CREATE TRIGGER author_w AFTER INSERT ON app_author BEGIN UPDATE app_author SET weight = 1 WHERE id = NEW.id; END
ESX: -[ScratchES1Tests test_i_triggerAfterRenameField] :: fire trigger: ERROR no such column: weight (code: 1)
```

The proof at integration (`swift test --skip-build --filter F03Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:40: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteTriggerAfterRenameFieldBringsBackAWorkingTrigger] : XCTAssertNoThrow failed: threw error "no such column: NEW.name (code: 1)" - F03: after undoing DeleteTrigger an insert into the table fails; the trigger came back as Optional("CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END")
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:43: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteTriggerAfterRenameFieldBringsBackAWorkingTrigger] : XCTAssertEqual failed: ("[Optional("first")]") is not equal to ("[]") - F03: the restored trigger does not log the new row
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:45: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteTriggerAfterRenameFieldBringsBackAWorkingTrigger] : XCTAssertNoThrow failed: threw error "error in trigger log_names: no such column: NEW.name (code: 1)" - F03: the rollback cannot continue past the restored trigger
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:61: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteViewAfterAlterModelTableBringsBackAWorkingView] : XCTAssertNoThrow failed: threw error "no such table: main.ztron_gallery (code: 1)" - F03: after undoing DeleteView the view cannot be read; it came back as Optional("CREATE VIEW \"names\" AS SELECT \"name\" FROM \"ztron_gallery\"")
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:64: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteViewAfterAlterModelTableBringsBackAWorkingView] : XCTAssertNoThrow failed: threw error "error in view names: no such table: main.ztron_gallery (code: 1)" - F03: the rollback cannot continue past the restored view
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:80: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteViewAfterRenameModelBringsBackAWorkingView] : XCTAssertNoThrow failed: threw error "no such table: main.ztron_gallery (code: 1)" - F03: after undoing DeleteView the view cannot be read; it came back as Optional("CREATE VIEW \"names\" AS SELECT \"name\" FROM \"ztron_gallery\"")
Tests/ZTronMigrationsTests/Verification/F03Tests.swift:83: error: -[ZTronMigrationsTests.F03Tests test_F03_undoingDeleteViewAfterRenameModelBringsBackAWorkingView] : XCTAssertNoThrow failed: threw error "error in view names: no such table: main.ztron_gallery (code: 1)" - F03: the rollback cannot continue past the restored view
Executed 3 tests, with 7 failures (0 unexpected) in 0.181 (0.182) seconds
```

**How to reproduce.**

1. Check out 624bbf2. CS1's snippet, in a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/:

   ```swift
   // in a MigrationTestCase (db is an in-memory Connection)
   let trigger = "CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN " +
       "INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END"
   let migrator = Migrator().app("ztron",
       Migration("0001_initial").initial().createModel(Model("Gallery").field("name", .char(40)))
           .createModel(Model("Log").field("message", .text().null()))
           .createTrigger("log_names", on: "Gallery", trigger),
       Migration("0002_rename").after("0001_initial").renameField("Gallery", "name", to: "title"),
       Migration("0003_drop").after("0002_rename").deleteTrigger("log_names"))
   try migrator.migrate(db)
   try migrator.migrate(db, "ztron", to: "0002")  // undo DeleteTrigger
   try db.run("INSERT INTO \"ztron_gallery\" (\"title\") VALUES ('first')")  // throws: no such column: NEW.name
   // View variant: createView("names", "CREATE VIEW \"names\" AS SELECT \"name\" FROM \"ztron_gallery\"", dependsOn: ["Gallery"]),
   // then alterModelTable("Gallery", to: "pictures"), then deleteView("names"); migrate, migrate to 0002, read the view.
   ```
2. ES3's variant, in the same kind of test method:

   ```swift
   let author = Model("Author").field("id", .auto()).field("name", .char(10)).field("weight", .integer().null())
   let sql = "CREATE TRIGGER author_weigh AFTER INSERT ON app_author BEGIN UPDATE app_author SET weight = 1 WHERE id = NEW.id; END"
   let m = Migrator().app("app",
       Migration("0001_initial").initial().createModel(author),
       Migration("0002_weigh").after("0001_initial").createTrigger("author_weigh", on: "Author", sql),
       Migration("0003_mass").after("0002_weigh").renameField("Author", "weight", to: "mass"),
       Migration("0004_no_weigh").after("0003_mass").deleteTrigger("author_weigh"))
   try m.migrate(db); try m.migrate(db, "app", to: "0003")
   try db.run("INSERT INTO app_author (name) VALUES ('Ann')")   // no such column: weight
   // view variant: createView(... FROM app_author), renameModel("Author", to: "Writer"), deleteView; migrate(db); migrate(db, "app", to: "zero") throws
   ```
3. Or run the proof: `swift test --filter F03Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F03Tests.swift](Tests/ZTronMigrationsTests/Verification/F03Tests.swift): three tests. They undo `DeleteTrigger` after `renameField`, `DeleteView` after `alterModelTable`, and `DeleteView` after `renameModel`; each time the restored trigger or view must work and the rollback to 0001 must succeed.

**Suggested fix.** Rewrite the trigger and view SQL kept in the state when a field, model or table is renamed. CS1's diff adds `ProjectState.renameInSchemaObjects` (through `SQLFragment.renaming`) for `alterModelTable` and `renameField`; ES3's covers `renameModel` and `renameField`. Neither covers all three operations, and CS1's renames more than SQLite does, so a complete fix follows SQLite's rename rules for `renameField`, `renameModel`, `alterModelTable` and probably an `alterField` that changes a column. The skeptic saw the merged proof pass with state-side renaming for the three operations.

**Review.** Upheld with changes and merged (CS1 primary, ES3 member): one root cause, the state never follows a rename into trigger and view SQL. The merged proof adds ES3's `renameModel` case.

<a id="f04"></a>

### F04: A runSQL/runSwift model_name hint never reaches the router's model argument, so data operations run on databases the router excludes

**Severity:** medium · **Lens:** contract lens (CR1) · **Area:** running · **Kind:** Django divergence

**Django:** Read with WebFetch at 6.1.3: `RunSQL` and `RunPython` in django/db/migrations/operations/special.py call `router.allow_migrate(alias, app_label, **self.hints)`, and `ConnectionRouter.allow_migrate` in django/db/utils.py passes the hints on to each router. The docs sentence that `model_name` is None "unless they provide it using hints" is recalled.

**Locations:** [Sources/ZTronMigrations/Core/MigrationRouter.swift:36](Sources/ZTronMigrations/Core/MigrationRouter.swift#L36), [Sources/ZTronMigrations/Core/MigrationRouter.swift:12](Sources/ZTronMigrations/Core/MigrationRouter.swift#L12), [Sources/ZTronMigrations/Operations/SpecialOperations.swift:230](Sources/ZTronMigrations/Operations/SpecialOperations.swift#L230), [Sources/ZTronMigrations/Operations/SpecialOperations.swift:241](Sources/ZTronMigrations/Operations/SpecialOperations.swift#L241), [Sources/ZTronMigrations/Operations/SpecialOperations.swift:349](Sources/ZTronMigrations/Operations/SpecialOperations.swift#L349), [Sources/ZTronMigrations/Operations/SpecialOperations.swift:360](Sources/ZTronMigrations/Operations/SpecialOperations.swift#L360)

**Expected.** Design 4.7 and its porting table mark `allow_migrate`, `allow_migrate_model` and hints as ported, and Index.md ("Several Databases") calls `router(_:)` "Django's allow_migrate". As in Django, migrate on 'default' should skip both operations of the example and record library.0001_initial.

**Actual.** `RunSQL` and `RunSwift` ask the routers through `allowMigrate(app:hints:)` without a model, and nothing takes `model_name` from the hints, so the router's `model` argument is `nil`: for the `CreateModel` and the `RunSQL` it is asked about `["pony", "nil"]`. The `RunSQL` runs on 'default', migrate throws "no such table: library_pony (code: 1)", and nothing is recorded.

**Evidence.**

The contract finder's record (CR1), as handed over:

```
ProofCR1Tests.swift:40: error: -[ZTronMigrationsTests.ProofCR1Tests test_CR1_routerReceivesTheModelNameHintOfRunSQL] : XCTAssertEqual failed: ("["pony", "pony"]") is not equal to ("["pony", "nil"]") - CR1: the router was asked about models ["pony", "nil"] for CreateModel and RunSQL(model_name=pony)
ProofCR1Tests.swift:53: error: -[ZTronMigrationsTests.ProofCR1Tests test_CR1_runSQLForAModelRoutedElsewhereIsSkipped] : XCTAssertEqual failed: ("nothing") is not equal to ("no such table: library_pony (code: 1)") - CR1: migrate on database 'default' threw: no such table: library_pony (code: 1)
ProofCR1Tests.swift:54: error: ... XCTAssertEqual failed: ("["library.0001_initial"]") is not equal to ("[]") - CR1: history rows on 'default' are []
```

The proof at integration (`swift test --skip-build --filter F04Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F04Tests.swift:40: error: -[ZTronMigrationsTests.F04Tests test_F04_routerReceivesTheModelNameHintOfRunSQL] : XCTAssertEqual failed: ("["pony", "pony"]") is not equal to ("["pony", "nil"]") - F04: the router was asked about models ["pony", "nil"] for CreateModel and RunSQL(model_name=pony)
Tests/ZTronMigrationsTests/Verification/F04Tests.swift:53: error: -[ZTronMigrationsTests.F04Tests test_F04_runSQLForAModelRoutedElsewhereIsSkipped] : XCTAssertEqual failed: ("nothing") is not equal to ("no such table: library_pony (code: 1)") - F04: migrate on database 'default' threw: no such table: library_pony (code: 1)
Tests/ZTronMigrationsTests/Verification/F04Tests.swift:54: error: -[ZTronMigrationsTests.F04Tests test_F04_runSQLForAModelRoutedElsewhereIsSkipped] : XCTAssertEqual failed: ("["library.0001_initial"]") is not equal to ("[]") - F04: history rows on 'default' are []
Executed 2 tests, with 3 failures (0 unexpected) in 0.127 (0.128) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   struct PonyRouter: MigrationRouter {
       func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
           model == "pony" ? database == "other" : nil
       }
   }
   let migrator = Migrator().app("library", Migration("0001_initial")
       .createModel(Model("Pony").field("weight", Field(Int.self)))
       .runSQL("INSERT INTO \"library_pony\" (\"weight\") VALUES (1)", reverse: "", hints: ["model_name": "pony"]))
       .router(PonyRouter())
   try migrator.migrate(db) // alias "default": throws no such table: library_pony (code: 1)
   ```
2. Or run the proof: `swift test --filter F04Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F04Tests.swift](Tests/ZTronMigrationsTests/Verification/F04Tests.swift): two tests. The router must be asked about `["pony", "pony"]`; migrate on 'default' must throw nothing, record library.0001_initial and create no table.

**Suggested fix.** Take the model from the hint when none is given: `let model = model ?? hints["model_name"]`. The proof passed with it, and the skeptic found no existing test failing with all the running-area fixes applied together.

**Review.** Upheld. Nothing documents the ignored hint as a difference from Django.

<a id="f05"></a>

### F05: fakeInitial() applies an initial migration it did not find soft-applied on top of that migration's own after-state, so createView/createTrigger throw 'already has a view/trigger named'

**Severity:** medium · **Lens:** engine lens (ER1) · **Area:** running · **Kind:** wrong state

**Django:** Read with WebFetch at 6.1.3: `MigrationExecutor.apply_migration` and `detect_soft_applied` in django/db/migrations/executor.py; `apply_migration` takes `applied, state = self.detect_soft_applied(state, migration)` and applies the migration on that state. `ProjectState.add_model` is recalled: it replaces the entry, so Django's `state_forwards` are idempotent and the same flow is harmless there.

**Locations:** [Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift:102](Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift#L102), [Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift:56](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift#L56), [Sources/ZTronMigrations/State/ProjectState+Extensions.swift:19](Sources/ZTronMigrations/State/ProjectState+Extensions.swift#L19), [Sources/ZTronMigrations/State/ProjectState+Extensions.swift:54](Sources/ZTronMigrations/State/ProjectState+Extensions.swift#L54)

**Expected.** `fakeInitial()` gives the same result as `migrate()` for a migration it does not find soft-applied. The doc comment of `detectSoftApplied` ([MigrationExecutor+SoftApplied.swift](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift), lines 12-13) says it returns the after-state only when the migration counts as applied; because the port's `addView` and `addTrigger` throw on a duplicate name, the before-state must be kept otherwise.

**Actual.** `state = after ?? state` runs before `applied` is checked. Applying the migration on its own after-state then throws "App 'reports' already has a view named 'summary'." or "App 'audit' already has a trigger named 'entry_guard'.". The migration is rolled back and never recorded, so `fakeInitial()` can never get past it, while plain `migrate()` succeeds on the same input.

**Evidence.**

The engine finder's record (ER1), as handed over:

```
Without fix:
Tests/ZTronMigrationsTests/Verification/ProofER1Tests.swift:34: error: -[ZTronMigrationsTests.ProofER1Tests test_ER1_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView] : failed - ER1: fakeInitial().migrate threw App 'reports' already has a view named 'summary'.; migrate() without the mode succeeds on the same input
Tests/ZTronMigrationsTests/Verification/ProofER1Tests.swift:51: error: -[ZTronMigrationsTests.ProofER1Tests test_ER1_fakeInitialRunsAnInitialMigrationWhoseModelIsRoutedElsewhere] : failed - ER1: fakeInitial().migrate threw App 'audit' already has a trigger named 'entry_guard'.; migrate() without the mode succeeds on the same input
	 Executed 2 tests, with 5 failures (0 unexpected) in 0.441 (0.442) seconds
With fix:
Test Case '-[ZTronMigrationsTests.ProofER1Tests test_ER1_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView]' passed (0.002 seconds).
Test Case '-[ZTronMigrationsTests.ProofER1Tests test_ER1_fakeInitialRunsAnInitialMigrationWhoseModelIsRoutedElsewhere]' passed (0.001 seconds).
```

The proof at integration (`swift test --skip-build --filter F05Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F05Tests.swift:34: error: -[ZTronMigrationsTests.F05Tests test_F05_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView] : failed - F05: fakeInitial().migrate threw App 'reports' already has a view named 'summary'.; migrate() without the mode succeeds on the same input
Tests/ZTronMigrationsTests/Verification/F05Tests.swift:36: error: -[ZTronMigrationsTests.F05Tests test_F05_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView] : XCTAssertEqual failed: ("["summary"]") is not equal to ("[]") - F05: the view of reports.0001_initial was not created
Tests/ZTronMigrationsTests/Verification/F05Tests.swift:37: error: -[ZTronMigrationsTests.F05Tests test_F05_fakeInitialRunsAFirstMigrationThatOnlyCreatesAView] : XCTAssertEqual failed: ("["notes.0001_initial", "reports.0001_initial"]") is not equal to ("["notes.0001_initial"]") - F05: the history does not record both migrations
Tests/ZTronMigrationsTests/Verification/F05Tests.swift:51: error: -[ZTronMigrationsTests.F05Tests test_F05_fakeInitialRunsAnInitialMigrationWhoseModelIsRoutedElsewhere] : failed - F05: fakeInitial().migrate threw App 'audit' already has a trigger named 'entry_guard'.; migrate() without the mode succeeds on the same input
Tests/ZTronMigrationsTests/Verification/F05Tests.swift:53: error: -[ZTronMigrationsTests.F05Tests test_F05_fakeInitialRunsAnInitialMigrationWhoseModelIsRoutedElsewhere] : XCTAssertEqual failed: ("["audit.0001_initial"]") is not equal to ("[]") - F05: audit.0001_initial was not recorded
Executed 2 tests, with 5 failures (0 unexpected) in 0.127 (0.128) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let note = Model("Note").field("id", .auto()).field("body", .text())
   let migrator = Migrator()
       .app("notes", Migration("0001_initial").initial().createModel(note))
       .app("reports", Migration("0001_initial").after("notes", "0001_initial")
           .createView("summary", "CREATE VIEW \"summary\" AS SELECT count(*) AS \"n\" FROM \"notes_note\""))
   try migrator.fakeInitial().migrate(db) // empty db: throws App 'reports' already has a view named 'summary'.
   ```
2. Or run the proof: `swift test --filter F05Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F05Tests.swift](Tests/ZTronMigrationsTests/Verification/F05Tests.swift): two tests. Under `fakeInitial()`, a first migration that only creates a view must apply, create the view and record both migrations; an initial migration whose model is routed away, with a trigger, must be recorded and create no `audit_` table.

**Suggested fix.** Move the assignment inside `if applied`. Both tests passed with it, and no existing test failed.

**Review.** Upheld. Medium, because `fakeInitial()` is how an existing database is adopted.

<a id="f06"></a>

### F06: migrate and plan skip the state check that validate() runs: migrate half-applies a broken migration set and plan returns it without error

**Severity:** medium · **Lens:** contract lens (CR2) · **Area:** running · **Kind:** contract rule

**Django:** Read with WebFetch at 6.1.3: `Command.handle` in django/core/management/commands/migrate.py and `MigrationExecutor.migrate` in executor.py. Django has no declaration phase and also applies 0001 before failing on 0002, so this is the package's own promise, not a Django divergence.

**Locations:** [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:17](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L17), [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:27](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L27), [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:51](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L51), [Sources/ZTronMigrations/Core/Migrator+Validation.swift:7](Sources/ZTronMigrations/Core/Migrator+Validation.swift#L7), [Sources/ZTronMigrations/Core/Migrator+Validation.swift:11](Sources/ZTronMigrations/Core/Migrator+Validation.swift#L11), [Sources/ZTronMigrations/Commands/Migrator+Verbs.swift:37](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L37), [CONTRIBUTING.md:15](CONTRIBUTING.md#L15), [Documentation/Index.md:105](Documentation/Index.md#L105)

**Expected.** The doc comment of `validate()` ([Migrator+Validation.swift:7](Sources/ZTronMigrations/Core/Migrator+Validation.swift#L7)) lists this mistake and promises "Every verb performs the same checks before it touches a database". [CONTRIBUTING.md:15](CONTRIBUTING.md#L15): "Declarations never throw and never trap. Mistakes are reported by the first verb, as a MigrationError." [Documentation/Index.md:105](Documentation/Index.md#L105) says the same, and `plan`'s doc says it throws "for inconsistent declarations".

**Actual.** `validate()` throws "No installed app with label 'library' has a model named 'ghost'.", but `migrate` creates library_author and records library.0001_initial before throwing that error, and `plan` returns `["Apply library.0001_initial", "Apply library.0002_ghost"]` without error. In an earlier probe `status` also returned normally.

**Evidence.**

The contract finder's record (CR2), as handed over:

```
ProofCR2Tests.swift:31: error: -[ZTronMigrationsTests.ProofCR2Tests test_CR2_migrateReportsTheMistakeBeforeTouchingTheDatabase] : XCTAssertEqual failed: ("[]") is not equal to ("["library.0001_initial"]") - CR2: migrate(db) recorded ["library.0001_initial"] before it reported the mistake
ProofCR2Tests.swift:32: error: ... ("[]") is not equal to ("["library_author"]") - CR2: migrate(db) created ["library_author"] before it reported the mistake
ProofCR2Tests.swift:39: error: -[ZTronMigrationsTests.ProofCR2Tests test_CR2_planReportsTheMistakeValidateFinds] : XCTAssertEqual failed: ("threw No installed app with label 'library' has a model named 'ghost'.") is not equal to ("returned ["Apply library.0001_initial", "Apply library.0002_ghost"]")
(The assertion that migrate(db) throws the same error as validate() passed.)
```

The proof at integration (`swift test --skip-build --filter F06Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F06Tests.swift:31: error: -[ZTronMigrationsTests.F06Tests test_F06_migrateReportsTheMistakeBeforeTouchingTheDatabase] : XCTAssertEqual failed: ("[]") is not equal to ("["library.0001_initial"]") - F06: migrate(db) recorded ["library.0001_initial"] before it reported the mistake
Tests/ZTronMigrationsTests/Verification/F06Tests.swift:32: error: -[ZTronMigrationsTests.F06Tests test_F06_migrateReportsTheMistakeBeforeTouchingTheDatabase] : XCTAssertEqual failed: ("[]") is not equal to ("["library_author"]") - F06: migrate(db) created ["library_author"] before it reported the mistake
Tests/ZTronMigrationsTests/Verification/F06Tests.swift:39: error: -[ZTronMigrationsTests.F06Tests test_F06_planReportsTheMistakeValidateFinds] : XCTAssertEqual failed: ("threw No installed app with label 'library' has a model named 'ghost'.") is not equal to ("returned ["Apply library.0001_initial", "Apply library.0002_ghost"]") - F06: plan(db) returned ["Apply library.0001_initial", "Apply library.0002_ghost"]
Executed 2 tests, with 3 failures (0 unexpected) in 0.132 (0.133) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let migrator = Migrator().app("library",
       Migration("0001_initial").createModel(Model("Author").field("name", .char(100))),
       Migration("0002_ghost").after("0001_initial").addField("Ghost", "name", .char(100)))
   try migrator.validate()   // throws No installed app with label 'library' has a model named 'ghost'.
   try migrator.plan(db)     // returns [Apply library.0001_initial, Apply library.0002_ghost]
   try migrator.migrate(db)  // creates library_author, records library.0001_initial, then throws
   ```
2. Or run the proof: `swift test --filter F06Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F06Tests.swift](Tests/ZTronMigrationsTests/Verification/F06Tests.swift): two tests. `migrate` must throw `validate()`'s error and leave no history row and no table (that it throws the error already passes); `plan` must throw the same error.

**Suggested fix.** Call `try validate()` at the top of `performMigrate`, which `migrate` and `plan` share. A complete fix also covers `status`, `show`, `showPlan` and `sql`. The skeptic ran the whole target with it: both proof tests passed and no existing test failed.

**Review.** Upheld.

<a id="f07"></a>

### F07: Two MigrationRunnerTests close an NSWindow created in code without clearing isReleasedWhenClosed, so the UI test process dies with SIGSEGV and make test cannot pass

**Severity:** medium · **Lens:** contract lens (CR3) · **Area:** running · **Kind:** build and tooling (the defect is in test code)

**Django:** Not applicable (tests of the package's SwiftUI target).

**Locations:** [Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift:256](Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift#L256), [Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift:260](Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift#L260), [Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift:302](Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift#L302), [Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift:306](Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift#L306)

**Expected.** `make test` and `make coverage` run every test (design 8.3), and CONTRIBUTING enforces 97.5% line coverage per target, ZTronMigrationsUI included. An `NSWindow` created in code has `isReleasedWhenClosed = true` by default, so a test that closes it under ARC must set it to `false` first.

**Actual.** `test_gate_migratesWhenItAppears` and `test_list_readsTheHistoryWhenItAppears` create an `NSWindow` and call `close()` in a `defer`. `close()` releases the window, ARC releases it again, and the process stops with EXC_BAD_ACCESS in `objc_release` under `objc_autoreleasePoolPop` (exit 139), even when each test runs alone. No UI test after the crash runs.

**Evidence.**

The contract finder's record (CR3), as handed over:

```
$ xcrun xctest -XCTest ZTronMigrationsUITests.MigrationRunnerTests/test_gate_migratesWhenItAppears .build/out/Products/Debug/ZTronMigrationsUITests.xctest
Test Case '-[ZTronMigrationsUITests.MigrationRunnerTests test_gate_migratesWhenItAppears]' started.
Exit code 139
$ xcrun xctest -XCTest ZTronMigrationsUITests.MigrationRunnerTests/test_list_readsTheHistoryWhenItAppears .build/out/Products/Debug/ZTronMigrationsUITests.xctest
Test Case '-[ZTronMigrationsUITests.MigrationRunnerTests test_list_readsTheHistoryWhenItAppears]' started.
Exit code 139
lldb: * thread #1, queue = 'com.apple.main-thread', stop reason = EXC_BAD_ACCESS (code=1, address=0x20)
  * frame #0: libobjc.A.dylib`objc_release + 16
    frame #1: libobjc.A.dylib`AutoreleasePoolPage::releaseUntil(objc_object**) + 204
    frame #2: libobjc.A.dylib`objc_autoreleasePoolPop + 244
    frame #3: libswift_Concurrency.dylib`swift::runJobInEstablishedExecutorContext(...) + 492
Proof: ProofCR3Tests.swift:19: error: -[ZTronMigrationsUITests.ProofCR3Tests test_CR3_runnerWindowTestsDoNotCrashTheTestProcess] : XCTAssertTrue failed - child ProofCR3Tests/test_CR3_windowTestsOfMigrationRunnerTests crashed (signal 11):
```

The proof at integration (`swift test --skip-build --filter F07Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsUITests/Verification/F07Tests.swift:19: error: -[ZTronMigrationsUITests.F07Tests test_F07_runnerWindowTestsDoNotCrashTheTestProcess] : XCTAssertTrue failed - child F07Tests/test_F07_windowTestsOfMigrationRunnerTests crashed (signal 11):
Test Suite 'Selected tests' started at 2026-11-27 18:33:20.582.
Test Suite 'ZTronMigrationsUITests.xctest' started at 2026-11-27 18:33:20.583.
Tests/ZTronMigrationsUITests/Verification/F07Tests.swift:12: -[ZTronMigrationsUITests.F07Tests test_F07_windowTestsOfMigrationRunnerTests] : Test skipped
Test Case '-[ZTronMigrationsUITests.F07Tests test_F07_windowTestsOfMigrationRunnerTests]' skipped (0.002 seconds).
Executed 2 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.762 (0.762) seconds
```

**How to reproduce.**

1. Check out 624bbf2. Build the tests with `swift build --build-tests`.
2. Run `xcrun xctest -XCTest ZTronMigrationsUITests.MigrationRunnerTests/test_gate_migratesWhenItAppears .build/out/Products/Debug/ZTronMigrationsUITests.xctest`: it prints that the test started and exits with 139. `test_list_readsTheHistoryWhenItAppears` does the same.
3. Or run the proof: `swift test --filter F07Tests`.

**Proof.** [Tests/ZTronMigrationsUITests/Verification/F07Tests.swift](Tests/ZTronMigrationsUITests/Verification/F07Tests.swift), with [ChildProcessProof.swift](Tests/ZTronMigrationsUITests/Verification/ChildProcessProof.swift). The child-only method `test_F07_windowTestsOfMigrationRunnerTests` starts with `try XCTSkipUnless(ChildProcessProof.isChild)` and runs the repository's own two window tests on a fresh `MigrationRunnerTests`; the parent method runs it in a child `xctest` and asserts that the child exits 0 without a signal.

**Suggested fix.** Add `window.isReleasedWhenClosed = false` to both tests. With it the proof passed, and the skeptic saw the whole UI target run to the end: 31 tests, 0 failures, 1 skipped (the child-only body).

**Review.** Upheld. The defect is in test code, so library users are not affected, but `make test` and `make coverage` cannot pass and every UI test after the crash never runs; the crash is deterministic. The engine finders for running and for authoring saw the same crash and did not report it.

<a id="f08"></a>

### F08: Model.validate() skips Django's constructor checks on a model's parts: a foreign key constraint whose column lists differ in length, an index with no field or expression, and a composite primary key of no field, one field or a repeated field all pass validate(); primaryKey() with no field creates a table with no key at all

**Severity:** medium · **Lens:** found independently by both lenses (contract CO2, engine EO3) · **Area:** operations · **Kind:** contract rule and wrong schema

**Django:** `CompositePrimaryKey.__init__` in django/db/models/fields/composite.py, read with WebFetch at 6.1.3 by both finders and the skeptic: no field gives "CompositePrimaryKey args must be unique strings.", one field "CompositePrimaryKey must include at least two fields.". `Index.__init__` in django/db/models/indexes.py is recalled; its message is already ported in the port's private `Index.validate`.

**Locations:** [Sources/ZTronMigrations/State/Model.swift:314](Sources/ZTronMigrations/State/Model.swift#L314), [Sources/ZTronMigrations/State/Model.swift:79](Sources/ZTronMigrations/State/Model.swift#L79), [Sources/ZTronMigrations/Operations/ModelOperations.swift:63](Sources/ZTronMigrations/Operations/ModelOperations.swift#L63), [Sources/ZTronMigrations/Operations/IndexOperations.swift:22](Sources/ZTronMigrations/Operations/IndexOperations.swift#L22), [Sources/ZTronMigrations/Operations/ConstraintOperations.swift:1](Sources/ZTronMigrations/Operations/ConstraintOperations.swift#L1), [Documentation/Index.md:688](Documentation/Index.md#L688), [Documentation/Index.md:103](Documentation/Index.md#L103), [Sources/ZTronMigrations/State/Model.swift:282](Sources/ZTronMigrations/State/Model.swift#L282), [Sources/ZTronMigrations/State/Field+Constructors.swift:207](Sources/ZTronMigrations/State/Field+Constructors.swift#L207), [Documentation/Index.md:686](Documentation/Index.md#L686)

**Expected.** [Documentation/Index.md:688](Documentation/Index.md#L688): `validate()` rejects "a foreign key constraint whose column lists differ in length"; Index.md:103-106 says every mistake is reported by the first verb or by `validate()`. Design 2.4 (lines 279-282) ports Django's constructor checks as `badMigration` with Django's message, and design 4.4 (line 662) lists `Model.validate() // Django's checks in __init__`.

**Actual.** The foreign key arity check and `Index.validate` are private and run only for `AddConstraint`, `AlterConstraint` and `AddIndex`, not for the parts of a model in `CreateModel`; there is no composite key check at all. A foreign key constraint of 2 columns referencing 1 passes `validate()` and fails only in migrate; an index with no field or expression reaches SQLite as a syntax error; `.primaryKey()` creates `CREATE TABLE "a_a" ("p" INTEGER NOT NULL)`, with no key and no `id`; `.primaryKey("p")` and `.primaryKey("p", "p")` are accepted.

**Evidence.**

The contract finder's record (CO2), as handed over:

```
Proof run without the fix:
.../ProofCO2Tests.swift:29: error: -[ZTronMigrationsTests.ProofCO2Tests test_CO2_validateRejectsAForeignKeyConstraintWhoseColumnListsDiffer] : XCTAssertNotNil failed - CO2: validate() accepts a foreign key constraint of 2 columns referencing 1
.../ProofCO2Tests.swift:42: error: -[ZTronMigrationsTests.ProofCO2Tests test_CO2_validateRejectsACompositePrimaryKeyWithoutFields] : XCTAssertThrowsError failed: did not throw an error - CO2: migrate created a table without a primary key: ["table | a_a | a_a | CREATE TABLE \"a_a\" (\"p\" INTEGER NOT NULL)", ...]
Earlier scratch runs: "[fkArity] validate: ok | migrate: THROWS The foreign key constraint 'fk' of a.A must name as many referenced fields as referencing fields, and at least one."; "[zeroFieldIndex] validate: ok | migrate: THROWS Result near \")\": syntax error (code: 1)"; "[zeroFieldPK] validate: ok | migrate: ok".
With the fix, the proof passes (Executed 4 tests, with 0 failures). Whole targets with the fix: ZTronMigrationsTests Executed 1158 tests, with 0 failures; ZTronMigrationsAuthoringTests Executed 345 tests, with 0 failures.
```

The engine finder's record (EO3), as handed over:

```
Proof run (unfixed):
Tests/ZTronMigrationsTests/Verification/ProofEO3Tests.swift:31: error: -[ZTronMigrationsTests.ProofEO3Tests test_EO3_aModelDeclaredWithAnEmptyKeyStillHasAKey] : XCTAssertGreaterThan failed: ("0") is not greater than ("0") - EO3: the model was accepted and its table has no primary key: CREATE TABLE "eo3_tag" ("a" integer NOT NULL)
Tests/ZTronMigrationsTests/Verification/ProofEO3Tests.swift:18: error: -[ZTronMigrationsTests.ProofEO3Tests test_EO3_compositePrimaryKeyNeedsTwoDistinctFields] : XCTAssertThrowsError failed: did not throw an error - EO3: a composite primary key of no field passes validate()
(... same line for 'one field' and 'a field twice')
Earlier probe (validate, create, insert the same row twice):
PROBE none validate: ok
PROBE none schema: ["table | ck_tag | ck_tag | CREATE TABLE \"ck_tag\" (\"a\" integer NOT NULL)"]
PROBE none rows: [["1"], ["1"]]
PROBE single validate: ok
PROBE single schema: ["table | ck_tag | ck_tag | CREATE TABLE \"ck_tag\" (\"a\" integer NOT NULL, PRIMARY KEY (\"a\"))"]
PROBE duplicate validate: ok
PROBE duplicate schema: ["index | sqlite_autoindex_ck_tag_1 | ck_tag | NULL", "table | ck_tag | ck_tag | CREATE TABLE \"ck_tag\" (\"a\" integer NOT NULL, \"b\" integer NOT NULL, PRIMARY KEY (\"a\", \"a\"))"]
```

The proof at integration (`swift test --skip-build --filter F08Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:56: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsACompositePrimaryKeyThatNamesAFieldTwice] : XCTAssertEqual failed: ("Optional(CompositePrimaryKey args must be unique strings.)") is not equal to ("nil") - F08: validate() accepts a composite primary key that names a field twice
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:49: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsACompositePrimaryKeyWithOneField] : XCTAssertEqual failed: ("Optional(CompositePrimaryKey must include at least two fields.)") is not equal to ("nil") - F08: validate() accepts a composite primary key of one field
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:41: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsACompositePrimaryKeyWithoutFields] : XCTAssertEqual failed: ("Optional(CompositePrimaryKey args must be unique strings.)") is not equal to ("nil") - F08: validate() accepts a primary key of no fields
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:43: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsACompositePrimaryKeyWithoutFields] : XCTAssertThrowsError failed: did not throw an error - F08: migrate created a table without a primary key: ["table | a_a | a_a | CREATE TABLE \"a_a\" (\"p\" INTEGER NOT NULL)", "table | sqlite_sequence | sqlite_sequence | CREATE TABLE sqlite_sequence(name,seq)", "table | ztron_migrations | ztron_migrations | CREATE TABLE \"ztron_migrations\" (\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, \"app\" varchar(255) NOT NULL, \"name\" varchar(255) NOT NULL, \"applied\" datetime NOT NULL)"]
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:30: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsAForeignKeyConstraintWhoseColumnListsDiffer] : XCTAssertNotNil failed - F08: validate() accepts a foreign key constraint of 2 columns referencing 1
Tests/ZTronMigrationsTests/Verification/F08Tests.swift:35: error: -[ZTronMigrationsTests.F08Tests test_F08_validateRejectsAnIndexWithoutFieldsOrExpressions] : XCTAssertEqual failed: ("Optional(At least one field or expression is required to define an index.)") is not equal to ("nil") - F08: validate() accepts an index with no field and no expression
Executed 5 tests, with 6 failures (0 unexpected) in 0.124 (0.125) seconds
```

**How to reproduce.**

1. Check out 624bbf2. CO2's snippet, in a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/:

   ```swift
   let a = Model("A").field("x", Field(Int.self)).field("y", Field(Int.self)).foreignKey("fk", ["x", "y"], references: "self", ["x"])
   let b = Model("A").field("x", Field(Int.self)).index(Index("a_ix", on: [String]()))
   let c = Model("A").field("p", Field(Int.self)).primaryKey()
   for model in [a, b, c] { try Migrator().app("a", Migration("0001_initial").initial().createModel(model)).validate() }   // none throws
   try Migrator().app("a", Migration("0001_initial").initial().createModel(c)).migrate(db)   // CREATE TABLE "a_a" ("p" INTEGER NOT NULL)
   ```
2. EO3's variant, in a `ModelOperationTestCase` subclass ([ModelOperationTestCase.swift](Tests/ZTronMigrationsTests/Operations/ModelOperationTestCase.swift), which provides `apply`):

   ```swift
   // public builder: Model.primaryKey(_ fields: String...)
   try CreateModel(model: Model("Tag").field("a", .integer()).primaryKey()).validate()          // no error
   try CreateModel(model: Model("Tag").field("a", .integer()).primaryKey("a")).validate()       // no error
   try CreateModel(model: Model("Tag").field("a", .integer()).field("b", .integer()).primaryKey("a", "a")).validate()  // no error
   try apply("eo3", [CreateModel(model: Model("Tag").field("a", .integer()).primaryKey())])
   // sqlite_master: CREATE TABLE "eo3_tag" ("a" integer NOT NULL), and PRAGMA table_info shows no pk column
   ```
3. Or run the proof: `swift test --filter F08Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F08Tests.swift](Tests/ZTronMigrationsTests/Verification/F08Tests.swift): five tests. A foreign key constraint of 2 columns referencing 1 must make `validate()` throw a `MigrationError`; an index with no field or expression must give `badMigration` with Django's index message; `primaryKey()` must give "CompositePrimaryKey args must be unique strings." and migrate must throw; `primaryKey("p")` must give "CompositePrimaryKey must include at least two fields."; `primaryKey("p", "p")` must give "CompositePrimaryKey args must be unique strings.".

**Suggested fix.** Make the constraint and index validators internal, call them from `Model.validate`, and add Django's composite key checks there. With it the proof passed, and ZTronMigrationsTests ran 1158 tests and ZTronMigrationsAuthoringTests 345, both with 0 failures.

**Review.** Upheld with changes and merged (CO2 primary, EO3 member). The corrected proof adds EO3's repeated-field case.

<a id="f09"></a>

### F09: Renaming a field also rewrites SQL keywords and type names spelled like it (DESC, CAST ... AS TEXT) in the state's indexes, constraints and generated columns, and in the optimizer's merged CreateModel, so the state stops matching the table

**Severity:** medium (reported as high by EO1 and low by CO4) · **Lens:** found independently by both lenses (engine EO1, contract CO4) · **Area:** operations · **Kind:** wrong state and wrong schema

**Django:** No counterpart: Django keeps index, constraint and `GeneratedField` expressions as expression objects (`OrderBy(F('title'), descending=True)`, `Cast(F('n'), TextField())`) and rewrites no SQL text (recalled). The oracle is SQLite: the skeptic confirmed with sqlite3 3.54.0 that RENAME COLUMN keeps `DESC`, `CAST ... AS TEXT` and `CASE ... END`, and that `CAST(x AS "body")` turns '007' into '7'.

**Locations:** [Sources/ZTronMigrations/State/SQLFragment.swift:57](Sources/ZTronMigrations/State/SQLFragment.swift#L57), [Sources/ZTronMigrations/State/SQLFragment.swift:61](Sources/ZTronMigrations/State/SQLFragment.swift#L61), [Sources/ZTronMigrations/State/SQLFragment.swift:65](Sources/ZTronMigrations/State/SQLFragment.swift#L65), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:306](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L306), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:317](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L317), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:323](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L323), [Sources/ZTronMigrations/Schema/DeferredStatement.swift:99](Sources/ZTronMigrations/Schema/DeferredStatement.swift#L99), [Documentation/Index.md:705](Documentation/Index.md#L705), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:295](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L295), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:26](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L26)

**Expected.** [Documentation/Index.md:705](Documentation/Index.md#L705): `renameField` renames the column in the model's indexes, unique constraints and SQL "as SQLite does in the table"; the doc comment of `SQLFragment.renaming` says the same. SQLite renames only references to the column.

**Actual.** `SQLFragment.renaming` replaces every word token equal to the old name unless the next token is `(`. Renaming the field `desc` to `summary` turns the state's index `"title" DESC` into `"title" "summary"`; renaming `text` to `body` turns the generated column's `CAST ("n" AS TEXT)` into `CAST ("n" AS "body")`. The same function serves `ProjectState.renameField`, the optimizer's merged `CreateModel` and deferred index SQL. `CreateModel` then `RenameField` in one session fails with `near ""summary"": syntax error`, and so does a later remake; a later remake of the cast writes `AS "body"` into the table, which silently gives the column NUMERIC affinity instead of TEXT. Fields named `desc`, `end`, `key`, `order` or `text` are exposed.

**Evidence.**

The engine finder's record (EO1), as handed over:

```
Proof run (unfixed):
Tests/ZTronMigrationsTests/Verification/ProofEO1Tests.swift:41: error: -[ZTronMigrationsTests.ProofEO1Tests test_EO1_renamingAFieldNamedDescInTheSessionThatCreatesTheModel] : XCTAssertNoThrow failed: threw error "near ""summary"": syntax error (code: 1)" - EO1: CreateModel then RenameField in one session fails
Tests/ZTronMigrationsTests/Verification/ProofEO1Tests.swift:24: error: -[ZTronMigrationsTests.ProofEO1Tests test_EO1_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex] : XCTAssertEqual failed: ("["\"title\" DESC"]") is not equal to ("["\"title\" \"summary\""]") - EO1: after renaming the field 'desc' the state's index expression is ["\"title\" \"summary\""]
Tests/ZTronMigrationsTests/Verification/ProofEO1Tests.swift:27: error: -[ZTronMigrationsTests.ProofEO1Tests test_EO1_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex] : XCTAssertNoThrow failed: threw error "near ""summary"": syntax error (code: 1)" - EO1: a table remake after the rename fails
Tests/ZTronMigrationsTests/Verification/ProofEO1Tests.swift:54: error: -[ZTronMigrationsTests.ProofEO1Tests test_EO1_renamingAFieldNamedTextKeepsTheTypeOfACast] : XCTAssertEqual failed: ("Optional("CAST (\"n\" AS TEXT)")") is not equal to ("Optional("CAST (\"n\" AS \"body\")")") - EO1: the state's generated column reads CAST ("n" AS "body"), the database's table reads CREATE TABLE "eo1_note" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "body" varchar(20) NOT NULL, "n" integer NOT NULL, "label" text GENERATED ALWAYS AS (CAST ("n" AS TEXT)) VIRTUAL)
Earlier probe (same model; schema2 is after a later AlterField that remakes the table):
PROBE p5 before: CAST ("n" AS TEXT)
PROBE p5 after: CA [...truncated]
```

The contract finder's record (CO4), as handed over:

```
Proof run without the fix:
.../ProofCO4Tests.swift:35: error: -[ZTronMigrationsTests.ProofCO4Tests test_CO4_renamingAColumnLeavesACastTypeNameAlone] : XCTAssertEqual failed: ("Optional("CAST (\"x\" AS TEXT)")") is not equal to ("Optional("CAST (\"x\" AS \"body\")")") - CO4: the rename rewrote the type name of the cast
Earlier scratch run: "SCRATCH after rename db: ... \"label\" text GENERATED ALWAYS AS (CAST (\"x\" AS TEXT)) VIRTUAL)" against "SCRATCH state label: Optional(\"CAST (\\\"x\\\" AS \\\"body\\\")\")", then "SCRATCH after remake db: ... GENERATED ALWAYS AS (CAST (\"x\" AS \"body\")) VIRTUAL ...".
With the fix, the proof passes (Executed 3 tests, with 0 failures). The Rename|Fragment|Tokenizer|ProjectState filter passes with the fix: 198 and 23 tests, 0 failures.
```

The proof at integration (`swift test --skip-build --filter F09Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:82: error: -[ZTronMigrationsTests.F09Tests test_F09_aLaterTableRemakeKeepsTheTypeOfACast] : XCTAssertTrue failed - F09: the remake after the rename rewrote the cast of a column it never touched: CREATE TABLE "eo1_note" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "label" text GENERATED ALWAYS AS (CAST ("n" AS "body")) VIRTUAL, "body" varchar(20) NOT NULL, "n" integer)
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:62: error: -[ZTronMigrationsTests.F09Tests test_F09_renamingAFieldNamedDescInTheSessionThatCreatesTheModel] : XCTAssertNoThrow failed: threw error "near ""summary"": syntax error (code: 1)" - F09: CreateModel then RenameField in one session fails
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:45: error: -[ZTronMigrationsTests.F09Tests test_F09_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex] : XCTAssertEqual failed: ("["\"title\" DESC"]") is not equal to ("["\"title\" \"summary\""]") - F09: after renaming the field 'desc' the state's index expression is ["\"title\" \"summary\""]
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:47: error: -[ZTronMigrationsTests.F09Tests test_F09_renamingAFieldNamedDescKeepsTheDescendingOrderOfAnIndex] : XCTAssertNoThrow failed: threw error "near ""summary"": syntax error (code: 1)" - F09: a table remake after the rename fails
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:72: error: -[ZTronMigrationsTests.F09Tests test_F09_renamingAFieldNamedTextKeepsTheTypeOfACast] : XCTAssertEqual failed: ("Optional("CAST (\"n\" AS TEXT)")") is not equal to ("Optional("CAST (\"n\" AS \"body\")")") - F09: the state's generated column reads CAST ("n" AS "body"), the database's table reads CREATE TABLE "eo1_note" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "body" varchar(20) NOT NULL, "n" integer NOT NULL, "label" text GENERATED ALWAYS AS (CAST ("n" AS TEXT)) VIRTUAL)
Tests/ZTronMigrationsTests/Verification/F09Tests.swift:92: error: -[ZTronMigrationsTests.F09Tests test_F09_theMergedCreateModelKeepsTheTypeOfACast] : XCTAssertTrue failed - F09: the merged CreateModel builds another table than CreateModel + RenameField: CREATE TABLE "eo1_note" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "body" varchar(20) NOT NULL, "n" integer NOT NULL, "label" text GENERATED ALWAYS AS (CAST ("n" AS "body")) VIRTUAL)
Executed 5 tests, with 6 failures (0 unexpected) in 0.133 (0.134) seconds
```

**How to reproduce.**

1. Check out 624bbf2. EO1's snippet, in a test method of a `ModelOperationTestCase` subclass under Tests/ZTronMigrationsTests/ (`@testable import ZTronMigrations`):

   ```swift
   // ZTronMigrationsTests, subclass of ModelOperationTestCase, @testable import ZTronMigrations
   let book = Model("Book").field("id", .auto())
       .field("title", .char(50).default(""))
       .field("desc", .text().default(""))
       .index(Index("book_title_desc", expressions: SQLite.Expression<String>("title").desc))
   let created = try apply("eo1", [CreateModel(model: book)])
   let renamed = try apply("eo1", [RenameField(modelName: "Book", oldName: "desc", newName: "summary")], to: created)
   renamed.models[ModelKey("eo1", "book")]!.indexes[0].expressions.map(\.sql)   // ["\"title\" \"summary\""]
   try apply("eo1", [AlterField(modelName: "Book", name: "title", field: .char(50).default("").null())], to: renamed)
   // throws: near ""summary"": syntax error (code: 1)
   // Public route: .createModel(book).renameField("Book", "desc", to: "summary") in a migration, then Migrator.migrate.
   ```
2. CO4's variant, in the same kind of test method:

   ```swift
   let x = SQLite.Expression<Int>("x"); let label: SQLite.Expression<String> = cast(x)
   let note = Model("Note").field("x", Field(Int.self)).field("text", Field(String.self).null()).field("label", Field.generated(label, as: .text(), stored: false))
   var s = ProjectState()
   try CreateModel(model: note).stateForwards("a", &s)
   try RenameField(modelName: "Note", oldName: "text", newName: "body").stateForwards("a", &s)
   s.models[ModelKey("a", "Note")]?.fields["label"]?.generated?.expression.sql   // CAST ("x" AS "body")
   // then migrate 0001 create, 0002 renameField, 0003 alterField("Note", "x", Field(Int.self).null()) -> table SQL has AS "body"
   ```
3. Or run the proof: `swift test --filter F09Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F09Tests.swift](Tests/ZTronMigrationsTests/Verification/F09Tests.swift): five tests. The `DESC` index must survive in the state, a later remake must work and `index_xinfo` must show the column descending; `CreateModel` and `RenameField` in one session must work; the state must keep `AS TEXT`; a later remake must keep `AS TEXT`; the merged `CreateModel` must build `AS TEXT`.

**Suggested fix.** Leave SQLite keywords (the lang_keywords list), the word after `AS` or `COLLATE` and a word before `(` alone in `renaming()`. CO4's narrower fix (skip the word after `AS`) does not cover `DESC`. The finder saw its proof and 168 related tests pass; the skeptic saw the corrected proof pass and 146 Rename, Fragment, Tokenizer, ColumnReference and Optimizer tests, OptimizerSoundness included, still pass.

**Review.** Upheld with changes and merged (EO1 primary, CO4 member). The corrected proof adds CO4's two cases: the next remake writes the wrong cast into the table, and the merged `CreateModel` builds the wrong table.

<a id="f10"></a>

### F10: The optimizer moves a field operation past the AddField of a generated column that uses the field's custom column, so the optimized list leaves another state and cannot be applied

**Severity:** medium · **Lens:** engine lens (EO2) · **Area:** operations · **Kind:** wrong plan or history

**Django:** `FieldOperation.references_field` in django/db/migrations/operations/fields.py, read with WebFetch at 6.1.3: for a generated field it compares the field names taken from the expression's `F()` references, so a `db_column` cannot hide them.

**Locations:** [Sources/ZTronMigrations/Operations/FieldOperations.swift:100](Sources/ZTronMigrations/Operations/FieldOperations.swift#L100), [Sources/ZTronMigrations/Operations/FieldOperations.swift:107](Sources/ZTronMigrations/Operations/FieldOperations.swift#L107), [Sources/ZTronMigrations/State/StateReferences.swift:129](Sources/ZTronMigrations/State/StateReferences.swift#L129), [Sources/ZTronMigrations/Core/MigrationOptimizer.swift:93](Sources/ZTronMigrations/Core/MigrationOptimizer.swift#L93), [Sources/ZTronMigrations/Core/MigrationOptimizer.swift:99](Sources/ZTronMigrations/Core/MigrationOptimizer.swift#L99)

**Expected.** The optimizer's contract as OptimizerSoundnessTests checks it: the optimized list leaves the same state and still applies. The doc comment of `generatedExpressionMentions` promises that it "never says no for one that is" a reference.

**Actual.** `referencesLocally` compares the field name `level` with SQL that names the column `lvl`, sees no reference, and merges the `AddField` and the `AlterField` of `level` across the generated column, so the merged `AddField` comes after it. The optimized list `[AddField double, AddField level]` fails with `Cannot resolve "lvl" ...`, and its state keeps `("lvl" * 2)` where the original list leaves `("level_value" * 2)`. squash, optimizemigration and makemigrations all reach this path.

**Evidence.**

The engine finder's record (EO2), as handed over:

```
Proof run (unfixed):
Tests/ZTronMigrationsTests/Verification/ProofEO2Tests.swift:30: error: -[ZTronMigrationsTests.ProofEO2Tests test_EO2_optimizedListLeavesTheSameState] : XCTAssertEqual failed: ("("level_value" * 2)") is not equal to ("("lvl" * 2)") - EO2: optimized to ["<AddField Add field double to Gauge>", "<AddField Add field level to Gauge>"]; the generated column reads ("lvl" * 2)
Tests/ZTronMigrationsTests/Verification/ProofEO2Tests.swift:40: error: -[ZTronMigrationsTests.ProofEO2Tests test_EO2_optimizedListStillApplies] : XCTAssertNoThrow failed: threw error "Cannot resolve "lvl" in the generated column 'double' of eo2.Gauge: the table has no such column. Choices are: id, double." - EO2: the optimized list ["<AddField Add field double to Gauge>", "<AddField Add field level to Gauge>"] does not apply
Earlier probe (same pattern, columns cx -> cy):
PROBE p4 unopt db: ["table | p4_a | p4_a | CREATE TABLE \"p4_a\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, \"cy\" integer NOT NULL, \"g\" integer GENERATED ALWAYS AS (\"cy\" * 2) VIRTUAL)"]
PROBE p4 opt db error: Cannot resolve "cx" in the generated column 'g' of p4.A: the table has no such column. Choices are: id, g.
```

The proof at integration (`swift test --skip-build --filter F10Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F10Tests.swift:30: error: -[ZTronMigrationsTests.F10Tests test_F10_optimizedListLeavesTheSameState] : XCTAssertEqual failed: ("("level_value" * 2)") is not equal to ("("lvl" * 2)") - F10: optimized to ["<AddField Add field double to Gauge>", "<AddField Add field level to Gauge>"]; the generated column reads ("lvl" * 2)
Tests/ZTronMigrationsTests/Verification/F10Tests.swift:40: error: -[ZTronMigrationsTests.F10Tests test_F10_optimizedListStillApplies] : XCTAssertNoThrow failed: threw error "Cannot resolve "lvl" in the generated column 'double' of eo2.Gauge: the table has no such column. Choices are: id, double." - F10: the optimized list ["<AddField Add field double to Gauge>", "<AddField Add field level to Gauge>"] does not apply
Executed 2 tests, with 2 failures (0 unexpected) in 0.129 (0.130) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `ModelOperationTestCase` subclass under Tests/ZTronMigrationsTests/ (`@testable import ZTronMigrations`), run:

   ```swift
   // ZTronMigrationsTests, ModelOperationTestCase
   let operations: [any MigrationOperation] = [
       AddField(modelName: "Gauge", name: "level", field: .integer().default(1).column("lvl")),
       AddField(modelName: "Gauge", name: "double", field: .generated(SQLite.Expression<Int>("lvl") * 2, as: .integer())),
       AlterField(modelName: "Gauge", name: "level", field: .integer().default(1).column("level_value"))
   ]
   let optimized = MigrationOptimizer.optimize(operations, "eo2")   // [AddField double, AddField level]
   let created = try apply("eo2", [CreateModel(model: Model("Gauge").field("id", .auto()))])
   try apply("eo2", optimized, to: created)   // throws Cannot resolve "lvl" ...; the original list applies
   ```
2. Or run the proof: `swift test --filter F10Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F10Tests.swift](Tests/ZTronMigrationsTests/Verification/F10Tests.swift): two tests. The optimized list must leave the same state as the original one, and it must apply on a fresh database.

**Suggested fix.** Block the move when a field operation of the same model carries a generated field. This is deliberately broad: matching only the right fields would need the model's state, which `reduce` does not have. With it the proof passed together with OperationsIntegrationTests, FieldOperationsOptimizerTests and FieldOperationsTests.

**Review.** Upheld. It contradicts the doc comment of `generatedExpressionMentions`, and the soundness generator never makes generated columns, so that gate cannot catch it.

<a id="f11"></a>

### F11: When CreateModel absorbs a RenameField, the model's own foreign keys to the renamed field (a field toField or a constraint's toFields pointing at "self") keep the old name, so the optimized state differs from the original and squash fails on a valid history

**Severity:** medium · **Lens:** contract lens (CO1) · **Area:** operations · **Kind:** wrong state

**Django:** The `RenameField` branch of `CreateModel.reduce` in django/db/migrations/operations/models.py, read with WebFetch at 6.1.3: it renames only the field's key and leaves its `to_field` unchanged, so Django has the same gap for a self `ForeignKey(to_field=...)`. `ProjectState.rename_field` (recalled) fixes `remote_field.field_name` and `to_fields` of the referencing fields. The port promises more than Django here.

**Locations:** [Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift:115](Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift#L115), [Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift:108](Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift#L108), [Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift:79](Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift#L79), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:207](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L207), [Sources/ZTronMigrations/State/ProjectState+Mutations.swift:223](Sources/ZTronMigrations/State/ProjectState+Mutations.swift#L223), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:70](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L70), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:155](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L155)

**Expected.** Design 8.3 (Q9): optimized operations leave an equal state and an equal schema snapshot. The doc comment of `renamingField` ([CreateModel+Reduce.swift:108](Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift#L108)) says it rewrites "as ProjectState.renameField does", and `renameTargets` (ProjectState+Mutations.swift:207-208 and 223-238) rewrites `toField` and `toFields` for every referrer, the model itself included. Index.md "Differences from Django" (Optimizing) says the merged state equals the unmerged one.

**Actual.** The merged `CreateModel` keeps `parent` pointing at `self.code`, or a constraint's `toFields` as `["code"]`, so the states differ. The merged migration cannot apply ("Node has no field named 'code'"), so `squash` throws on a history that migrates, and its error wrongly advises declaring dependencies.

**Evidence.**

The contract finder's record (CO1), as handed over:

```
Proof run without the fix:
.../ProofCO1Tests.swift:57: error: -[ZTronMigrationsAuthoringTests.ProofCO1Tests test_CO1_mergedRenameKeepsTheSelfForeignKeyConstraintTarget] : XCTAssertEqual failed: ("Optional(["key"])") is not equal to ("Optional(["code"])") - CO1: the merged constraint still references the renamed field 'code'
.../ProofCO1Tests.swift:45: error: -[ZTronMigrationsAuthoringTests.ProofCO1Tests test_CO1_mergedRenameKeepsTheSelfForeignKeyFieldTarget] : XCTAssertEqual failed: ("Optional("key")") is not equal to ("Optional("code")") - CO1: the merged CreateModel still points parent at the renamed field 'code'
.../ProofCO1Tests.swift:72: error: -[ZTronMigrationsAuthoringTests.ProofCO1Tests test_CO1_squashOfAHistoryThatMigratesSucceeds] : XCTAssertNoThrow failed: threw error "Migration a.0001_squashed_0002_rename does not apply: operation 1 (Create model Node) failed: Node has no field named 'code'. Declare what it depends on with depending(...), or use inferringDependencies()." - CO1: squashing a history that migrates must not fail
Earlier scratch run: "SCRATCH [selfFieldToField] optimized to ["<CreateModel Create model Node>"]", "states equal: false", "unmerged a.node.parent -> self key", "merged a.node.parent -> self code", "merged validate ok", "merged migrate THROWS Node has no field named 'code'".
With the fix, the proof passes (Executed 3 tests, with 0 failures), and the Optimizer|Squash filter passes: 52 tests and 11 tests, 0 failures.
```

The proof at integration (`swift test --skip-build --filter F11Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift:57: error: -[ZTronMigrationsAuthoringTests.F11Tests test_F11_mergedRenameKeepsTheSelfForeignKeyConstraintTarget] : XCTAssertEqual failed: ("Optional(["key"])") is not equal to ("Optional(["code"])") - F11: the merged constraint still references the renamed field 'code'
Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift:59: error: -[ZTronMigrationsAuthoringTests.F11Tests test_F11_mergedRenameKeepsTheSelfForeignKeyConstraintTarget] : XCTAssertTrue failed - F11: optimize changed the state the operations leave
Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift:45: error: -[ZTronMigrationsAuthoringTests.F11Tests test_F11_mergedRenameKeepsTheSelfForeignKeyFieldTarget] : XCTAssertEqual failed: ("Optional("key")") is not equal to ("Optional("code")") - F11: the merged CreateModel still points parent at the renamed field 'code'
Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift:47: error: -[ZTronMigrationsAuthoringTests.F11Tests test_F11_mergedRenameKeepsTheSelfForeignKeyFieldTarget] : XCTAssertTrue failed - F11: optimize changed the state the operations leave
Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift:72: error: -[ZTronMigrationsAuthoringTests.F11Tests test_F11_squashOfAHistoryThatMigratesSucceeds] : XCTAssertNoThrow failed: threw error "Migration a.0001_squashed_0002_rename does not apply: operation 1 (Create model Node) failed: Node has no field named 'code'. Declare what it depends on with depending(...), or use inferringDependencies()." - F11: squashing a history that migrates must not fail
Executed 3 tests, with 5 failures (0 unexpected) in 0.286 (0.287) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/ with `@testable import ZTronMigrations` and `import ZTronMigrationsAuthoring` (`MemoryFiles` and `BufferedOutput` are public), run:

   ```swift
   let node = Model("Node").field("code", Field(String.self).unique()).field("parent", Field.foreignKey("self", "code").null())
   let ops: [any MigrationOperation] = [CreateModel(model: node), RenameField(modelName: "Node", oldName: "code", newName: "key")]
   let optimized = MigrationOptimizer.optimize(ops, "a")   // 1 CreateModel
   var s = ProjectState(); for op in optimized { try op.stateForwards("a", &s) }
   s.models[ModelKey("a", "Node")]?.fields["parent"]?.relation?.toField   // "code", expected "key"
   // public API:
   let m = Migrator().app("a", Migration("0001_initial").initial().createModel(node), Migration("0002_rename").after("0001_initial").renameField("Node", "code", to: "key"))
   try m.migrate(Connection())   // ok
   try m.authoring().writing("a", to: URL(fileURLWithPath: "/unused"), extending: "Schema").files(MemoryFiles()).output(BufferedOutput()).withoutHeader().squash("a", through: "0002")   // throws
   ```
2. Or run the proof: `swift test --filter F11Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F11Tests.swift): three tests, in ZTronMigrationsAuthoringTests. After optimizing, the field's `toField` must be "key" and the state must equal the original's; a constraint's `toFields` must be `["key"]` with an equal state; the squash of the two migrations must succeed.

**Suggested fix.** Pass the app label into `renamingField` and rewrite the model's own references to "self". With it the proof passed (3 tests), and the Optimizer|Squash filter passed 52 and 11 tests with 0 failures.

**Review.** Upheld.

<a id="f12"></a>

### F12: addField writes a nullable virtual generated column whose expression names a missing column through ALTER TABLE ADD COLUMN without the column check, and SQLite reads the quoted name as a string

**Severity:** medium · **Lens:** contract lens (CS2) · **Area:** schema · **Kind:** wrong schema

**Django:** sqlite3 `DatabaseSchemaEditor.add_field` hands such a field to the base `add_field` (read by the skeptic at 6.1.3), where `column_sql` reaches `GeneratedField.generated_sql`, which raises `FieldError` "Cannot resolve keyword 'nme' into field" (recalled).

**Locations:** [Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift:30](Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift#L30), [Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift:35](Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift#L35), [Sources/ZTronMigrations/Schema/SchemaEditor+Tables.swift:35](Sources/ZTronMigrations/Schema/SchemaEditor+Tables.swift#L35), [Documentation/Index.md:709](Documentation/Index.md#L709)

**Expected.** [Documentation/Index.md:709](Documentation/Index.md#L709): SQL that names a column the table does not have "is refused when the table or index is written". `createTable` refuses the same field: `Cannot resolve "nme" in the generated column 'shout' ...`. Django raises `FieldError` on every add path.

**Actual.** A nullable virtual generated field is added with a plain ALTER TABLE ADD COLUMN, a path with no `requireColumns` call. SQLite then reads the double-quoted `"nme"` as the string 'nme', every row reads 'NME', and the migration is recorded.

**Evidence.**

The contract finder's record (CS2), as handed over:

```
Probe against the real module:
EXP E1 addField accepted
EXP E1 shout = Optional("NME")
EXP E1 sql = Optional("CREATE TABLE \"ztron_gallery\" (\"id\" integer PRIMARY KEY AUTOINCREMENT NOT NULL, \"name\" varchar(40) NOT NULL, \"shout\" text GENERATED ALWAYS AS (upper(\"nme\")) VIRTUAL)")
EXP E1 createModel refused: Cannot resolve "nme" in the generated column 'shout' of other.Gallery: the table has no such column. Choices are: id, name, shout.
With the fix applied, ProofCS2Tests passes, and the filter SchemaEditorAddFieldTests|SQLColumnReferenceTests gives: Executed 31 tests, with 0 failures (0 unexpected) in 0.112 (0.118) seconds
```

The proof at integration (`swift test --skip-build --filter F12Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F12Tests.swift:23: error: -[ZTronMigrationsTests.F12Tests test_F12_addFieldRefusesAGeneratedColumnThatNamesAMissingColumn] : failed - F12: the generated column was added; for name 'andrew' it reads Optional("NME"), because SQLite took "nme" for a string
Tests/ZTronMigrationsTests/Verification/F12Tests.swift:31: error: -[ZTronMigrationsTests.F12Tests test_F12_addFieldRefusesAGeneratedColumnThatNamesAMissingColumn] : XCTAssertFalse failed - F12: the column was written anyway
Executed 1 test, with 2 failures (0 unexpected) in 0.150 (0.150) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let typo = SQLite.Expression<String>("nme")
   let migrator = Migrator().app("ztron",
       Migration("0001_initial").initial().createModel(Model("Gallery").field("name", .char(40))),
       Migration("0002_shout").after("0001_initial")
           .addField("Gallery", "shout", .generated(typo.uppercaseString, as: .text(), stored: false).null()))
   try migrator.migrate(db)  // accepted
   try db.run("INSERT INTO \"ztron_gallery\" (\"name\") VALUES ('andrew')")
   try db.scalar("SELECT \"shout\" FROM \"ztron_gallery\"")  // "NME"
   ```
2. Or run the proof: `swift test --filter F12Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F12Tests.swift](Tests/ZTronMigrationsTests/Verification/F12Tests.swift): one test. migrate must throw a `MigrationError` that mentions "nme", and the column `shout` must not be written.

**Suggested fix.** Call `requireColumns` before ALTER TABLE ADD COLUMN. With it the proof passed, and SchemaEditorAddFieldTests and SQLColumnReferenceTests gave "Executed 31 tests, with 0 failures (0 unexpected) in 0.112 (0.118) seconds".

**Review.** Upheld with changes: the corrected proof accepts any `MigrationError` that names "nme" instead of one exact wording.

<a id="f13"></a>

### F13: sqlmigrate (Migrator.sql) prints a remake that recreates dependent triggers under the table name from before a rename collected earlier in the same migration, so the printed script fails where migrate succeeds

**Severity:** medium · **Lens:** contract lens (CS3) · **Area:** schema · **Kind:** wrong generated code

**Django:** Not applicable to the capture: Django's `_remake_table` neither keeps nor recreates triggers and views. The sqlmigrate contract (`BaseDatabaseSchemaEditor.execute` with `collect_sql` collecting what migrate would run) is recalled.

**Locations:** [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:52](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L52), [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:74](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L74), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:19](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L19), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:64](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L64), [Sources/ZTronMigrations/Commands/Migrator+Verbs.swift:99](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L99)

**Expected.** `Migrator.sql` is "The SQL a migration runs, without running it. Django: sqlmigrate." ([Migrator+Verbs.swift:99](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L99)). Under the editor's session settings the printed script must do what migrate does ([Documentation/Index.md:699](Documentation/Index.md#L699)); design 4.5's collect mode tracks table renames for this purpose.

**Actual.** While collecting, `dependents()` reads sqlite_master, which still says `ON "ztron_gallery"` because the earlier `ALTER TABLE ... RENAME` was only collected, not run. The script ends with `CREATE TRIGGER ... ON "ztron_gallery"`, which fails with "no such table: main.ztron_gallery"; migrate leaves the trigger on "pictures".

**Evidence.**

The contract finder's record (CS3), as handed over:

```
Probe against the real module, same migrations as the proof:
EXP E3 sqlmigrate:
--
-- Rename table for Gallery to pictures
--
ALTER TABLE "ztron_gallery" RENAME TO "pictures";
--
-- Alter field name on Gallery
--
CREATE TABLE "new__pictures" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "name" varchar(80) NOT NULL);
INSERT INTO "new__pictures" ("id", "name") SELECT "id", "name" FROM "pictures";
DROP TRIGGER "log_names";
DROP TABLE "pictures";
ALTER TABLE "new__pictures" RENAME TO "pictures";
CREATE TRIGGER "log_names" AFTER INSERT ON "ztron_gallery" BEGIN INSERT INTO "ztron_log" ("message") VALUES (NEW."name"); END;
EXP E3 real trigger = Optional("CREATE TRIGGER \"log_names\" AFTER INSERT ON \"pictures\" BEGIN INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END")
```

The proof at integration (`swift test --skip-build --filter F13Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F13Tests.swift:27: error: -[ZTronMigrationsTests.F13Tests test_F13_printedSQLOfARenameAndRemakeRunsWhereMigrateDoes] : XCTAssertNoThrow failed: threw error "no such table: main.ztron_gallery (code: 1)" - F13: the printed SQL fails on the database at 0001:
BEGIN;
--
-- Rename table for Gallery to pictures
--
ALTER TABLE "ztron_gallery" RENAME TO "pictures";
--
-- Alter field name on Gallery
--
CREATE TABLE "new__pictures" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "name" varchar(80) NOT NULL);
INSERT INTO "new__pictures" ("id", "name") SELECT "id", "name" FROM "pictures";
DROP TRIGGER "log_names";
DROP TABLE "pictures";
ALTER TABLE "new__pictures" RENAME TO "pictures";
CREATE TRIGGER "log_names" AFTER INSERT ON "ztron_gallery" BEGIN INSERT INTO "ztron_log" ("message") VALUES (NEW."name"); END;
COMMIT;
Tests/ZTronMigrationsTests/Verification/F13Tests.swift:29: error: -[ZTronMigrationsTests.F13Tests test_F13_printedSQLOfARenameAndRemakeRunsWhereMigrateDoes] : XCTAssertEqual failed: ("Optional("pictures")") is not equal to ("nil") - F13: the trigger is not on the renamed table after the printed SQL
Executed 1 test, with 2 failures (0 unexpected) in 0.129 (0.129) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let trigger = "CREATE TRIGGER \"log_names\" AFTER INSERT ON \"ztron_gallery\" BEGIN " +
       "INSERT INTO \"ztron_log\" (\"message\") VALUES (NEW.\"name\"); END"
   let migrator = Migrator().app("ztron",
       Migration("0001_initial").initial().createModel(Model("Gallery").field("name", .char(40)))
           .createModel(Model("Log").field("message", .text().null()))
           .createTrigger("log_names", on: "Gallery", trigger),
       Migration("0002_both").after("0001_initial").alterModelTable("Gallery", to: "pictures")
           .alterField("Gallery", "name", .char(80)))
   try migrator.migrate(db, "ztron", to: "0001")
   let script = try migrator.sql(db, "ztron", "0002")  // ends with CREATE TRIGGER ... ON "ztron_gallery"
   db.foreignKeys = false
   db.legacyAlterTable = false
   try db.execute(script)  // throws: no such table: main.ztron_gallery
   ```
2. Or run the proof: `swift test --filter F13Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F13Tests.swift](Tests/ZTronMigrationsTests/Verification/F13Tests.swift): one test. The printed script must run on the database at 0001 under the editor's settings (foreign keys off, `legacy_alter_table` off) and leave the trigger on "pictures".

**Suggested fix.** While collecting, map the old table name to the new one in the captured statements. The proof passed with it.

**Review.** Upheld.

<a id="f14"></a>

### F14: The dependent-object check counts SQL keywords as column mentions, so a remake cannot remove or rename a column named end, begin, row, each, ... from a table that has a trigger, although the trigger never uses it

**Severity:** medium · **Lens:** engine lens (ES4) · **Area:** schema · **Kind:** Django divergence

**Django:** sqlite3 `remove_field` and `_remake_table` (recalled by the finder; the skeptic read sqlite3/schema.py at 6.1.3): Django remakes the table with no dependent-object check, so the removal succeeds (and loses the table's triggers, which V7 deliberately avoids).

**Locations:** [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:44](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L44), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:46](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L46), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:166](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L166)

**Expected.** SQLite accepts `DROP COLUMN "end"` next to the same trigger, and Django removes the column. Design 4.5 refuses only for a mention "as an identifier token" and justifies the conservative scan with "a false positive costs one unnecessary drop and create"; design 3.5 calls any difference from Django that it does not list a bug.

**Actual.** `requireNoRewrite` compares the column with `sqlIdentifiers(in:)`, which includes every bare word, keywords too. Every trigger that the SQLite fork's builder renders contains `FOR EACH ROW` and `BEGIN ... END`, so removing an indexed column named `end` throws `dependentObjectNeedsRewrite` and the column stays. An unindexed column is dropped with DROP COLUMN, without a remake, and is not affected.

**Evidence.**

The engine finder's record (ES4), as handed over:

```
ESX: -[ScratchES1Tests test_b_keywordColumn] :: remove end: ERROR trigger event_guard refers to column 'end', which this migration renames or removes. Delete it before the change and create it again afterwards.
ESX: -[ScratchES1Tests test_b_keywordColumn] :: cols=["id", "start", "end"] objs=["event_guard"]
ESX: -[ScratchES1Tests test_t_forkTriggerSQL] :: trigger sql=CREATE TRIGGER "tr" BEFORE INSERT ON "T" FOR EACH ROW WHEN ("NEW"."c" < 0) BEGIN SELECT RAISE(ABORT, 'neg'); END
sqlite3 3.54.0, same table and trigger, ALTER TABLE app_booking DROP COLUMN "end":
dropped|CREATE TABLE "app_booking" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "start" integer NOT NULL)
booking_start_check
```

The proof at integration (`swift test --skip-build --filter F14Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F14Tests.swift:37: error: -[ZTronMigrationsTests.F14Tests test_F14_removingAnIndexedColumnNamedEndKeepsATriggerThatDoesNotUseIt] : failed - F14: removing column "end", which trigger booking_start_check (CREATE TRIGGER "booking_start_check" BEFORE INSERT ON "app_booking" FOR EACH ROW WHEN ("NEW"."start" < 0) BEGIN SELECT RAISE(ABORT, 'a booking cannot start before zero'); END) never uses, failed with "trigger booking_start_check refers to column 'end', which this migration renames or removes. Delete it before the change and create it again afterwards."
Tests/ZTronMigrationsTests/Verification/F14Tests.swift:42: error: -[ZTronMigrationsTests.F14Tests test_F14_removingAnIndexedColumnNamedEndKeepsATriggerThatDoesNotUseIt] : XCTAssertEqual failed: ("["id", "start"]") is not equal to ("["id", "start", "end"]") - F14: columns are ["id", "start", "end"]
Executed 1 test, with 2 failures (0 unexpected) in 0.144 (0.144) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let start = SQLite.Expression<Int>("start")
   let booking = Model("Booking").field("id", .auto()).field("start", .integer()).field("end", .integer().null().indexed())
   let check = Table("app_booking").createTrigger("booking_start_check", .before, .insert, when: NEW[start] < 0) { raise(.abort, "no") }
   let m = Migrator().app("app",
       Migration("0001_initial").initial().createModel(booking),
       Migration("0002_check").after("0001_initial").createTrigger("booking_start_check", on: "Booking", check),
       Migration("0003_no_end").after("0002_check").removeField("Booking", "end"))
   try m.migrate(db)   // throws dependentObjectNeedsRewrite(object: "trigger booking_start_check", column: "end")
   ```
2. Or run the proof: `swift test --filter F14Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F14Tests.swift](Tests/ZTronMigrationsTests/Verification/F14Tests.swift): one test. Removing `end` must succeed, leave the columns `[id, start]` and keep the trigger.

**Suggested fix.** Partial: skip unquoted, unqualified keyword tokens when looking for mentions; a sound fix would ask SQLite. SchemaEditorRemakeTests and SQLColumnReferenceTests still pass with it.

**Review.** Upheld: the refusal is a difference from Django that no document lists, and here a false positive costs a refused migration, not one drop and create.

<a id="f15"></a>

### F15: The identifier scan behind table remakes splits an unquoted identifier at a non-ASCII character that is not a letter (such as the Catalan middle dot). A remake then fails on a dependent trigger or view it did not take down, which strands the rows in new__<table> when the migration is non-atomic, or it keeps a trigger that names a removed column

**Severity:** medium (reported as low by CS4) · **Lens:** found independently by both lenses (contract CS4, engine ES5) · **Area:** schema · **Kind:** wrong schema

**Django:** Not applicable: Django's `_remake_table` has no dependent-object scan (the scan is the package's V7 extension, design 4.5); Django fails at the rename for any view and strands `new__` the same way when non-atomic (recalled). SQLite's rule that bytes above 0x7F are identifier characters (tokenize.c) is recalled and was confirmed with the sqlite3 CLI.

**Locations:** [Sources/ZTronMigrations/Core/SQLTokenizer.swift:129](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L129), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:133](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L133), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:165](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L165), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:20](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L20), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:46](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L46), [Documentation/Index.md:699](Documentation/Index.md#L699), [Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift:18](Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift#L18), [Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift:63](Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift#L63)

**Expected.** [SQLTokenizer.swift:165](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L165): the scan "cannot miss a correctly quoted or unquoted identifier". Design 4.5 (lines 965-967): "a false negative is impossible". Index.md:265 and [:699](Documentation/Index.md#L699): a remake keeps the triggers and views that depend on the table, and `requireNoRewrite` refuses a change that would break one.

**Actual.** `isWordStart` and `isWordPart` accept only letters, digits, `_` and `$`, so U+00B7 MIDDLE DOT, a euro sign or an emoji ends a word, and `col·leccions` is scanned as `col`, `·`, `leccions`. A trigger on another table that inserts into `col·leccions` is not captured, and the remake's rename fails. Removing a column that the table's own trigger names (`col·lecció`) is not refused, and the next insert fails with "no such column: NEW.col·lecció". In a `nonAtomic()` migration the old table is already dropped when the rename fails, so the rows are stranded in `new__col·leccions`.

**Evidence.**

The contract finder's record (CS4), as handed over:

```
Proof at HEAD: see proof_failure_output. With the tokenizer fix, swift test -Xswiftc -warnings-as-errors --filter 'ProofCS4Tests|SQLTokenizerTests|HelpersTests|OptimizerSoundnessTests|SchemaEditorRemakeTests|SQLColumnReferenceTests|IntrospectionTests' gives: Executed 62 tests, with 0 failures (0 unexpected) in 74.549 (74.594) seconds
```

The engine finder's record (ES5), as handed over:

```
ESX: -[ScratchES1Tests test_c_emojiTable] :: remake: ERROR error in view v: no such table: main.t😀 (code: 1)
ESX: -[ScratchES1Tests test_d_singleQuotedTable] :: remake: ERROR error in trigger log_t: no such table: main.schema_author (code: 1)
ESX: -[ScratchES1Tests test_k_nonAtomicRemakeFailure] :: remake non-atomic: ERROR error in trigger log_t: no such table: main.schema_author (code: 1)
ESX: -[ScratchES1Tests test_k_nonAtomicRemakeFailure] :: tables=["log", "new__schema_author"]
sqlite3 3.54.0: CREATE TABLE t😀(a); CREATE VIEW v AS SELECT a FROM t😀; SELECT * FROM v; -> 'emoji ok' printed, no error
```

The proof at integration (`swift test --skip-build --filter F15Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F15Tests.swift:81: error: -[ZTronMigrationsTests.F15Tests test_F15_aNonAtomicRemakeLeavesTheTableUnderItsName] : XCTAssertTrue failed - F15: after the migration (error in view collection_names: no such table: main.col·leccions (code: 1)) the table col·leccions is gone; the tables are ["new__col·leccions", "ztron_migrations"]
Tests/ZTronMigrationsTests/Verification/F15Tests.swift:36: error: -[ZTronMigrationsTests.F15Tests test_F15_remakeKeepsATriggerThatNamesTheTableUnquoted] : XCTAssertNoThrow failed: threw error "error in trigger log_items: no such table: main.col·leccions (code: 1)" - F15: the remake of col·leccions fails instead of keeping the trigger that inserts into it
Tests/ZTronMigrationsTests/Verification/F15Tests.swift:57: error: -[ZTronMigrationsTests.F15Tests test_F15_removingAColumnThatATriggerNamesUnquotedIsRefused] : failed - F15: removing the column was not refused; the trigger came back naming it, and the next insert into the table gives: no such column: NEW.col·lecció (code: 1)
Executed 3 tests, with 3 failures (0 unexpected) in 0.133 (0.134) seconds
```

**How to reproduce.**

1. Check out 624bbf2. CS4's snippet, in a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/:

   ```swift
   let trigger = "CREATE TRIGGER log_items AFTER INSERT ON ztron_log BEGIN " +
       "INSERT INTO col·leccions (nom) VALUES (NEW.message); END"
   let migrator = Migrator().app("ztron",
       Migration("0001_initial").initial()
           .createModel(Model("Collection").table("col·leccions").field("nom", .char(40)))
           .createModel(Model("Log").field("message", .text().null()))
           .createTrigger("log_items", on: "Log", trigger),
       Migration("0002_longer").after("0001_initial").alterField("Collection", "nom", .char(80)))
   try migrator.migrate(db, "ztron", to: "0001")
   try migrator.migrate(db)  // throws: error in trigger log_items: no such table: main.col·leccions
   // Second case: Gallery has field "col·lecció" (.char(40).null().unique()), and a trigger ON ztron_gallery
   // inserts NEW.col·lecció. removeField("Gallery", "col·lecció") applies; the next insert fails with no such column.
   ```
2. ES5's variant, in the same kind of test method:

   ```swift
   let piece = Model("Piece").field("id", .auto()).field("name", .char(20)).field("year", .integer().null()).table("col·lecció")
   let m = Migrator().app("app",
       Migration("0001_initial").initial().createModel(piece),
       Migration("0002_names").after("0001_initial").createView("piece_names", "CREATE VIEW piece_names AS SELECT name FROM col·lecció", dependsOn: ["Piece"]),
       Migration("0003_year").after("0002_names").alterField("Piece", "year", .bigInteger().null()))   // add .nonAtomic() to strand new__col·lecció
   try m.migrate(db)   // error in view piece_names: no such table: main.col·lecció
   ```
3. Or run the proof: `swift test --filter F15Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F15Tests.swift](Tests/ZTronMigrationsTests/Verification/F15Tests.swift): three tests. The remake must keep, working, a trigger that names the table unquoted; removing a column that a trigger names unquoted must be refused with `dependentObjectNeedsRewrite`; a non-atomic remake must leave the table under its own name.

**Suggested fix.** Let `isWordStart` (and so `isWordPart`) accept any non-ASCII character (`!character.isASCII`). With it the finder ran the proof with the tokenizer, remake, column-reference, introspection and soundness tests: "Executed 62 tests, with 0 failures (0 unexpected) in 74.549 (74.594) seconds". The skeptic saw the merged proof and ES5's staged proof pass with it.

**Review.** Upheld with changes and merged (CS4 primary, ES5 member). The merged proof adds ES5's non-atomic case.

<a id="f16"></a>

### F16: A field of a nested custom Value type is written as Field(Rating.self), the bare type name, which does not name that type in the written file

**Severity:** medium · **Lens:** engine lens (EA4) · **Area:** authoring · **Kind:** wrong generated code

**Django:** `DeconstructableSerializer._serialize_path` in django/db/migrations/serializer.py writes the full "module.QualName" path (recalled by the finder; read with WebFetch by the skeptic).

**Locations:** [Sources/ZTronMigrations/State/Field+Constructors.swift:10](Sources/ZTronMigrations/State/Field+Constructors.swift#L10), [Sources/ZTronMigrationsAuthoring/Writer/SwiftSource+Field.swift:40](Sources/ZTronMigrationsAuthoring/Writer/SwiftSource+Field.swift#L40)

**Expected.** The written migration names the field's type so that it compiles and means the same type, enclosing types included, as Django writes the full path. The doc of `Field(_:)` promises "any SQLite.swift value type, including the client's own".

**Actual.** `Field(_:)` records the type with `String(describing:)`, which gives the bare name, and the writer prints it. For `Types.Rating` the file says `Field(Rating.self)`, which does not compile or names another type. The state probably cannot tell two such types apart either (not tested).

**Evidence.**

The engine finder's record (EA4), as handed over:

```
EA4: the field of type ProofEA4Tests.Rating is written as:
extension Shop {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .createModel(Model("Review")
            .field("id", .auto())
            .field("rating", Field(Rating.self).null()))
}
```

The proof at integration (`swift test --skip-build --filter F16Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F16Tests.swift:30: error: -[ZTronMigrationsAuthoringTests.F16Tests test_F16_writtenFieldNamesTheNestedValueType] : XCTAssertTrue failed - F16: the field of type F16Tests.Rating is written as:
import SQLite
import ZTronMigrations

extension Shop {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .createModel(Model("Review")
            .field("id", .auto())
            .field("rating", Field(Rating.self).null()))
}
Executed 1 test, with 1 failure (0 unexpected) in 0.140 (0.140) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/ (`import SQLite`, `ZTronMigrations` and `ZTronMigrationsAuthoring`; `MemoryFiles` is public), run:

   ```swift
   enum Types { struct Rating: Value, Sendable { static let declaredDatatype = "INTEGER"; let stars: Int64
       static func fromDatatypeValue(_ v: Int64) -> Rating { Rating(stars: v) }; var datatypeValue: Int64 { stars } } }
   let files = MemoryFiles()
   try Migrator().models("shop", Model("Review").field("id", .auto()).field("rating", Field(Types.Rating.self).null()))
       .authoring().files(files).writing("shop", to: URL(fileURLWithPath: "/x"), extending: "Shop").makeMigrations()
   // files.read("0001_initial.swift", app: "shop") contains Field(Rating.self)
   ```
2. Or run the proof: `swift test --filter F16Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F16Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F16Tests.swift): one test. The file written for a model with a field of the nested type `F16Tests.Rating` must contain "F16Tests.Rating.self". The integration renamed the proof class, so the expected text changed from `ProofEA4Tests.Rating.self` to `F16Tests.Rating.self` with it.

**Suggested fix.** Record `String(reflecting:)` without the module prefix. The full suite had no new failures with it.

**Review.** Upheld.

<a id="f17"></a>

### F17: In the default mode, deleting a model together with a foreign key to it is written as DeleteModel before RemoveField; the migration applies but cannot be unapplied

**Severity:** medium · **Lens:** engine lens (EA2) · **Area:** authoring · **Kind:** wrong plan or history

**Django:** `MigrationAutodetector.generate_deleted_models` in django/db/migrations/autodetector.py, read at 6.1.3 by the finder and with WebFetch by the skeptic: `DeleteModel` depends on the REMOVE (and ALTER) of every referencing field, so `RemoveField` is written first.

**Locations:** [Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift:16](Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift#L16), [Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift:24](Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift#L24), [Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector.swift:134](Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector.swift#L134), [Tests/ZTronMigrationsAuthoringTests/Autodetector/AutodetectorGeneratorOrderTests.swift:63](Tests/ZTronMigrationsAuthoringTests/Autodetector/AutodetectorGeneratorOrderTests.swift#L63)

**Expected.** Django's order, which can be unapplied. Index.md:551-553 says the default order is enough for the common single-app change and that output is rehearsed and refused if it does not apply; design 4.9 row 4 (line 1162) accepts this order only because it "still applies".

**Actual.** In the default mode makeMigrations writes `.deleteModel("Author")` and then `.removeField("book", "author")`. The migration applies and the rehearsal passes, but unapplying it throws "Related model 'Author' cannot be resolved".

**Evidence.**

The engine finder's record (EA2), as handed over:

```
EA2: 0002_delete_author_remove_book_author.swift deletes Author before it removes the foreign key to Author:
extension Library {
    static let migration0002DeleteAuthorRemoveBookAuthor = Migration("0002_delete_author_remove_book_author")
        .after("0001_initial")
        .deleteModel("Author")
        .removeField("book", "author")
}
EA2: the generated migration ["Delete model Author", "Remove field author from book"] applies but cannot be unapplied: Related model 'Author' cannot be resolved
```

The proof at integration (`swift test --skip-build --filter F17Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F17Tests.swift:46: error: -[ZTronMigrationsAuthoringTests.F17Tests test_F17_makeMigrationsWritesAMigrationThatCanBeUnapplied] : failed - F17: makeMigrations wrote [library.0002_delete_author_remove_book_author], which applies but cannot be unapplied: Related model 'Author' cannot be resolved
import SQLite
import ZTronMigrations

extension Library {
    static let migration0002DeleteAuthorRemoveBookAuthor = Migration("0002_delete_author_remove_book_author")
        .after("0001_initial")
        .deleteModel("Author")
        .removeField("book", "author")
}

Tests/ZTronMigrationsAuthoringTests/Verification/F17Tests.swift:49: error: -[ZTronMigrationsAuthoringTests.F17Tests test_F17_makeMigrationsWritesAMigrationThatCanBeUnapplied] : XCTAssertEqual failed: ("Optional(1)") is not equal to ("Optional(0)") - F17: after unapplying [library.0002_delete_author_remove_book_author], table library_author count is Optional(0)
Executed 1 test, with 2 failures (0 unexpected) in 0.130 (0.131) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, run:

   ```swift
   let initial = Migration("0001_initial").initial()
       .createModel(Model("Author").field("id", .auto()).field("name", .text()))
       .createModel(Model("Book").field("id", .auto()).field("author", .foreignKey("Author")))
   let migrator = Migrator().app("library", initial).models("library", Model("Book").field("id", .auto()))
   try migrator.authoring().files(MemoryFiles()).writing("library", to: URL(fileURLWithPath: "/x"), extending: "Library").makeMigrations()
   // Register initial + the generated 0002, migrate(db), then migrate(db, "library", to: "0001_initial") throws.
   ```
2. Or run the proof: `swift test --filter F17Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F17Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F17Tests.swift): one test. makeMigrations must either throw and write nothing, or write migrations that, rebuilt from what was written and registered, apply and unapply, bringing library_author back.

**Suggested fix.** Give `DeleteModel` Django's dependencies on the removal of the referencing fields. This changes design 4.9 row 4 and breaks AutodetectorGeneratorOrderTests.test_deletedModel_precedesTheRemovalOfAForeignKeyToIt; the alternative keeps the order and makes the rehearsal unapply too, refusing such output. Both pass the corrected proof.

**Review.** Upheld with changes: the original proof required Django's order and was too strict; the corrected one accepts any outcome that does not write a migration that cannot be unapplied.

<a id="f18"></a>

### F18: makeMigrations cannot write a rename of a composite primary key member: it plans RenameField and AlterField(pk), then throws "Cannot serialize" and writes nothing

**Severity:** medium (reported as high) · **Lens:** contract lens (CA1) · **Area:** authoring · **Kind:** wrong generated code

**Django:** Recalled by the finder (no Django source offline); the skeptic read composite.py, autodetector.py, state.py and base/schema.py with WebFetch at 6.1.3. Django writes 0002_rename_name_tool_title_alter_tool_pk, and it applies.

**Locations:** [Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift:108](Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift#L108), [Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift:141](Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift#L141), [Sources/ZTronMigrationsAuthoring/Writer/SwiftSource+Field.swift:61](Sources/ZTronMigrationsAuthoring/Writer/SwiftSource+Field.swift#L61), [Sources/ZTronMigrations/State/Field+Constructors.swift:207](Sources/ZTronMigrations/State/Field+Constructors.swift#L207)

**Expected.** Django's result: 0002_rename_name_tool_title_alter_tool_pk, which applies. Design 4.5 says an `alterField` of a composite key is "always nothing", and no authoring limitation is listed.

**Actual.** The autodetector plans `RenameField` and `AlterField(pk)` and prints the plan; then the writer throws `MigrationError.invalid("Cannot serialize: a composite primary key is declared on its model")`, and nothing is written. Widening the key fails the same way. `Field.compositePrimaryKey` is package-level, so the writer has no public spelling for it.

**Evidence.**

The contract finder's record (CA1), as handed over:

```
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA1Tests.swift:37: error: -[ZTronMigrationsAuthoringTests.ProofCA1Tests test_CA1_renamingAMemberOfACompositePrimaryKeyWritesAMigration] : failed - CA1: makeMigrations threw Cannot serialize: a composite primary key is declared on its model after printing:
Migrations for 'app':
  app/0002_rename_name_tool_title_alter_tool_pk.swift
    ~ Rename field name on tool to title
    ~ Alter field pk on tool
	 Executed 1 test, with 1 failure (0 unexpected) in 1.198 (1.199) seconds
(with the fix: Executed 1 test, with 0 failures; whole ZTronMigrationsAuthoringTests: Executed 346 tests, with 0 failures)
```

The proof at integration (`swift test --skip-build --filter F18Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F18Tests.swift:37: error: -[ZTronMigrationsAuthoringTests.F18Tests test_F18_renamingAMemberOfACompositePrimaryKeyWritesAMigration] : failed - F18: makeMigrations threw Cannot serialize: a composite primary key is declared on its model after printing:
Migrations for 'app':
  app/0002_rename_name_tool_title_alter_tool_pk.swift
    ~ Rename field name on tool to title
    ~ Alter field pk on tool
Executed 1 test, with 1 failure (0 unexpected) in 0.133 (0.133) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/ (`ScriptedQuestioner` is in [AutodetectorTestCase.swift](Tests/ZTronMigrationsAuthoringTests/Autodetector/AutodetectorTestCase.swift)), run:

   ```swift
   let tool = Model("Tool").field("name", Field(String.self)).field("tab", Field(String.self)).primaryKey("name", "tab")
   let renamed = Model("Tool").field("title", Field(String.self)).field("tab", Field(String.self)).primaryKey("title", "tab")
   let author = Migrator().app("app", Migration("0001_initial").initial().createModel(tool)).models("app", renamed)
       .authoring().writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema")
       .files(MemoryFiles()).output(BufferedOutput(), verbosity: 1).withoutHeader()
       .questioner(ScriptedQuestioner(renames: true))   // any questioner that answers yes to askRename
   try author.makeMigrations()   // throws "Cannot serialize: a composite primary key is declared on its model"
   # then: copy the staged proof to Tests/ZTronMigrationsAuthoringTests/Verification/ and run
   ```
2. Or run the proof: `swift test --filter F18Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F18Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F18Tests.swift): one test. Exactly one migration must be written, and it must contain `.renameField("tool", "name", to: "title")`.

**Suggested fix.** The smallest fix maps the key's members through the renamed fields before comparing, which writes 0002_rename_name_tool_title only; full parity needs the writer to serialize an `AlterField` of a composite key, since Django also writes a no-op `AlterField(pk)`. With the smallest fix the proof passed and ZTronMigrationsAuthoringTests ran 346 tests with 0 failures.

**Review.** Upheld, severity lowered from high to medium: a hand-written migration works around it.

<a id="f19"></a>

### F19: makeMigrations writes .after(swappable:) for a swappable setting the migrator was never given, so the migrator refuses what was written: the autodetector and the migrator disagree about an unset setting

**Severity:** medium (reported as high) · **Lens:** engine lens (EA1) · **Area:** authoring · **Kind:** wrong generated code

**Django:** `MigrationAutodetector._resolve_dependency` in django/db/migrations/autodetector.py, read at 6.1.3 by the finder and with WebFetch by the skeptic: it reads the setting, so an undefined setting stops makemigrations before anything is written.

**Locations:** [Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Arrange.swift:230](Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Arrange.swift#L230), [Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Arrange.swift:237](Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Arrange.swift#L237), [Sources/ZTronMigrationsAuthoring/Commands/Rehearsal.swift:22](Sources/ZTronMigrationsAuthoring/Commands/Rehearsal.swift#L22), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+MakeMigrations.swift:133](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+MakeMigrations.swift#L133), [Sources/ZTronMigrations/Core/Migrator+Validation.swift:63](Sources/ZTronMigrations/Core/Migrator+Validation.swift#L63)

**Expected.** Index.md:551-553: what makeMigrations produces is rehearsed before anything is written, and refused if it does not apply. Django stops before writing.

**Actual.** The arrange step writes `.after(swappable: "AUTH_USER_MODEL")`, the rehearsal lets it through, and the files are written. Migrating them throws "Migration blog.0001_initial depends on the swappable setting 'AUTH_USER_MODEL', which was never given to swappable(_:_:).", and the next makeMigrations throws the same, so the history is stuck. The doc of `swappableModel` says an unset setting names the declaring model, but the migrator refuses it.

**Evidence.**

The engine finder's record (EA1), as handed over:

```
Proof failure: EA1: makeMigrations wrote [accounts.0001_initial, blog.0001_initial], but migrating what it wrote threw: Migration blog.0001_initial depends on the swappable setting 'AUTH_USER_MODEL', which was never given to swappable(_:_:).
The written blog/0001_initial:
extension Blog {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .after(swappable: "AUTH_USER_MODEL")
        .createModel(Model("Post")
            .field("id", .auto())
            .field("author", .foreignKey("accounts.User")))
}
Earlier probe, registering the generated migrations: "next makeMigrations threw: Migration b.0001_initial depends on the swappable setting 'AUTH_USER_MODEL', which was never given to swappable(_:_:)."
```

The proof at integration (`swift test --skip-build --filter F19Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F19Tests.swift:48: error: -[ZTronMigrationsAuthoringTests.F19Tests test_F19_makeMigrationsRefusesOrWritesMigrationsThatMigrate] : failed - F19: makeMigrations wrote [accounts.0001_initial, blog.0001_initial], but migrating what it wrote threw: Migration blog.0001_initial depends on the swappable setting 'AUTH_USER_MODEL', which was never given to swappable(_:_:).
blog/0001_initial:
import SQLite
import ZTronMigrations

extension Blog {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .after(swappable: "AUTH_USER_MODEL")
        .createModel(Model("Post")
            .field("id", .auto())
            .field("author", .foreignKey("accounts.User")))
}
Executed 1 test, with 1 failure (0 unexpected) in 0.132 (0.132) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, run:

   ```swift
   let user = Model("User").field("id", .auto()).swappable("AUTH_USER_MODEL")
   let post = Model("Post").field("id", .auto()).field("author", .foreignKey("accounts.User"))
   let declared = Migrator().models("accounts", user).models("blog", post)
   let files = MemoryFiles()
   try declared.authoring().files(files).inferringDependencies()
       .writing("accounts", to: URL(fileURLWithPath: "/a"), extending: "Accounts")
       .writing("blog", to: URL(fileURLWithPath: "/b"), extending: "Blog").makeMigrations()   // succeeds
   // Register the written migrations (Migrator().app("accounts", ...).app("blog", ...)); migrate(Connection()) throws.
   ```
2. Or run the proof: `swift test --filter F19Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F19Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F19Tests.swift): one test. makeMigrations must either refuse and write nothing, or write migrations that migrate when registered next to the declared models.

**Suggested fix.** The finder's fix makes the rehearsal refuse an unset swappable setting; the whole authoring suite passes with it. Its alternative, an ordinary dependency when the setting is missing, breaks MigrationAutodetectorArrangeTests.test_resolveDependency_takesTheModelThatDeclaresASettingThatWasNotGiven. A migrator-side fallback to the declaring app also passes the corrected proof.

**Review.** Upheld with changes, severity lowered from high to medium. The corrected proof registers the written migrations next to the declared models.

<a id="f20"></a>

### F20: squash refuses a valid squash when a later squashed migration depends on another app: the rehearsal starts from the state before the first squashed migration only

**Severity:** medium · **Lens:** engine lens (EA3) · **Area:** authoring · **Kind:** wrong state

**Django:** `Command.handle` in django/core/management/commands/squashmigrations.py, read at 6.1.3 by the finder and with WebFetch by the skeptic: it collects the operations and the dependencies (all of the first migration's, plus the other-app dependencies of the rest), builds no state and writes the file.

**Locations:** [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:75](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L75), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:76](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L76)

**Expected.** Django writes the squash. Index.md:733 says squashmigrations rehearses its output before writing it, so the rehearsal must start from the state before all the squashed migrations, the other apps they depend on included.

**Actual.** The rehearsal starts from the state before the first squashed migration only, where b.Category does not exist yet. `squash` throws (at operation 1 when optimized, at operation 2 when not), writes nothing, and its hint to declare dependencies does not help for a squash.

**Evidence.**

The engine finder's record (EA3), as handed over:

```
EA3: optimized squash("a", through: "0002") threw instead of writing the squash: Migration a.0001_squashed_0002_book_category does not apply: operation 1 (Create model Book) failed: Related model 'b.Category' cannot be resolved. Declare what it depends on with depending(...), or use inferringDependencies().
EA3: optimized files written: []; squash source: <nothing>
```

The proof at integration (`swift test --skip-build --filter F20Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift:34: error: -[ZTronMigrationsAuthoringTests.F20Tests test_F20_optimizedSquashOfARunThatDependsOnAnotherAppIsWritten] : failed - F20: optimized squash("a", through: "0002") threw instead of writing the squash: Migration a.0001_squashed_0002_book_category does not apply: operation 1 (Create model Book) failed: Related model 'b.Category' cannot be resolved. Declare what it depends on with depending(...), or use inferringDependencies().
Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift:37: error: -[ZTronMigrationsAuthoringTests.F20Tests test_F20_optimizedSquashOfARunThatDependsOnAnotherAppIsWritten] : XCTAssertTrue failed - F20: optimized files written: []; squash source: <nothing>
Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift:34: error: -[ZTronMigrationsAuthoringTests.F20Tests test_F20_unoptimizedSquashOfARunThatDependsOnAnotherAppIsWritten] : failed - F20: unoptimized squash("a", through: "0002") threw instead of writing the squash: Migration a.0001_squashed_0002_book_category does not apply: operation 2 (Add field category to Book) failed: Related model 'b.Category' cannot be resolved. Declare what it depends on with depending(...), or use inferringDependencies().
Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift:37: error: -[ZTronMigrationsAuthoringTests.F20Tests test_F20_unoptimizedSquashOfARunThatDependsOnAnotherAppIsWritten] : XCTAssertTrue failed - F20: unoptimized files written: []; squash source: <nothing>
Executed 2 tests, with 4 failures (0 unexpected) in 0.127 (0.128) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, run:

   ```swift
   let history = Migrator()
       .app("b", Migration("0001_initial").initial().createModel(Model("Category").field("id", .auto()).field("label", .text())))
       .app("a", Migration("0001_initial").initial().createModel(Model("Book").field("id", .auto()).field("title", .text())),
            Migration("0002_book_category").after("0001_initial").after("b", "0001_initial")
                .addField("Book", "category", .foreignKey("b.Category").null()))
   try history.authoring().files(MemoryFiles()).writing("a", to: URL(fileURLWithPath: "/x"), extending: "A").squash("a", through: "0002")   // throws
   ```
2. Or run the proof: `swift test --filter F20Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F20Tests.swift): two tests. The optimized and the unoptimized squash must return a.0001_squashed_0002_book_category and write `.after("b", "0001_initial")`.

**Suggested fix.** Rehearse from `projectState(nodes: toSquash.map(\.key), atEnd: false)`. Both tests and the 10 SquashAndOptimizeTests pass with it.

**Review.** Upheld.

<a id="f21"></a>

### F21: The command-line executable in Index.md (and in the MigrationAuthor.commandLine doc comment) and the authoring example in README.md do not compile as written

**Severity:** medium · **Lens:** contract lens (CA2) · **Area:** authoring · **Kind:** documentation mismatch

**Django:** Not applicable.

**Locations:** [Documentation/Index.md:623](Documentation/Index.md#L623), [Documentation/Index.md:630](Documentation/Index.md#L630), [README.md:12](README.md#L12), [README.md:43](README.md#L43), [Sources/ZTronMigrationsAuthoring/MigrationAuthor.swift:290](Sources/ZTronMigrationsAuthoring/MigrationAuthor.swift#L290)

**Expected.** Documentation examples compile as written, given only the context a reader is expected to supply (a path, an author, a connection, a directory).

**Actual.** Index.md's "five-line executable" calls `exit(...)` but imports only SQLite and ZTronMigrationsAuthoring, neither of which re-exports it: "cannot find 'exit' in scope". The same line is in the doc comment of `MigrationAuthor.commandLine`. README's third example passes `ZTronSchema.tool`, but README's own `enum ZTronSchema` declares only `initial`, `toolRating` and `migrator`. AuthoringDocumentationExamplesTests misses both: its file gets Foundation through XCTest, and it declares a private `ZTronSchema` that has `tool`.

**Evidence.**

The contract finder's record (CA2), as handed over:

```
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA2Tests.swift:38: error: -[ZTronMigrationsAuthoringTests.ProofCA2Tests test_CA2_authoringExampleOfReadmeCompiles] : XCTAssertEqual failed: ("") is not equal to ("/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/ProofCA2-ED9E22B0-E3BF-4077-AB9F-76C0CB6BA9EF/main.swift:24:34: error: type 'ZTronSchema' has no member 'tool'
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA2Tests.swift:23: error: -[ZTronMigrationsAuthoringTests.ProofCA2Tests test_CA2_commandLineExecutableOfIndexCompiles] : XCTAssertEqual failed: ("") is not equal to ("/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/ProofCA2-BD679491-0E42-448D-8D9C-1B8009FADE6F/main.swift:5:1: error: cannot find 'exit' in scope
	 Executed 2 tests, with 2 failures (0 unexpected) in 0.850 (0.851) seconds
(with the doc fix: Executed 2 tests, with 0 failures)
```

The proof at integration (`swift test --skip-build --filter F21Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F21Tests.swift:38: error: -[ZTronMigrationsAuthoringTests.F21Tests test_F21_authoringExampleOfReadmeCompiles] : XCTAssertEqual failed: ("") is not equal to ("/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F21-45F82CDD-E6F4-4C27-9039-A5E4E2978260/main.swift:24:34: error: type 'ZTronSchema' has no member 'tool'
22 | // At development time: write the migration that brings the history up to the declared models.
23 | try ZTronSchema.migrator
24 |     .models("ztron", ZTronSchema.tool)
   |                                  `- error: type 'ZTronSchema' has no member 'tool'
25 |     .authoring()
26 |     .writing("ztron", to: migrationsDirectory, extending: "ZTronSchema")
") - F21: the authoring example of README.md does not compile:
/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F21-45F82CDD-E6F4-4C27-9039-A5E4E2978260/main.swift:24:34: error: type 'ZTronSchema' has no member 'tool'
22 | // At development time: write the migration that brings the history up to the declared models.
23 | try ZTronSchema.migrator
24 |     .models("ztron", ZTronSchema.tool)
   |                                  `- error: type 'ZTronSchema' has no member 'tool'
25 |     .authoring()
26 |     .writing("ztron", to: migrationsDirectory, extending: "ZTronSchema")

Tests/ZTronMigrationsAuthoringTests/Verification/F21Tests.swift:23: error: -[ZTronMigrationsAuthoringTests.F21Tests test_F21_commandLineExecutableOfIndexCompiles] : XCTAssertEqual failed: ("") is not equal to ("/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F21-9E9FD8E9-3BC9-458E-A976-D58E637CA5DC/main.swift:5:1: error: cannot find 'exit' in scope
3 |
4 | let db = try Connection(path)
5 | exit(author.commandLine(CommandLine.arguments, databases: ["default": db]))
  | `- error: cannot find 'exit' in scope
") - F21: the command line executable of Index.md does not compile:
/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F21-9E9FD8E9-3BC9-458E-A976-D58E637CA5DC/main.swift:5:1: error: cannot find 'exit' in scope
3 |
4 | let db = try Connection(path)
5 | exit(author.commandLine(CommandLine.arguments, databases: ["default": db]))
  | `- error: cannot find 'exit' in scope
Executed 2 tests, with 2 failures (0 unexpected) in 0.802 (0.803) seconds
```

**How to reproduce.**

1. Check out 624bbf2. Put Index.md lines 626-630 in main.swift, and in Context.swift `import ZTronMigrations; import ZTronMigrationsAuthoring; @MainActor let path = ":memory:"; @MainActor let author = Migrator().authoring()`. Build the package and run `xcrun swiftc -typecheck -swift-version 6 -I .build/debug main.swift Context.swift`: `main.swift:5:1: error: cannot find 'exit' in scope`.
2. Put README lines 9-27 followed by README lines 39-46 in main.swift, with a Context.swift that declares a `@MainActor` `db` (`Connection`) and `migrationsDirectory` (`URL`), and type-check the same way: `error: type 'ZTronSchema' has no member 'tool'`.
3. Or run the proof: `swift test --filter F21Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F21Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F21Tests.swift): two tests. Each extracts its fenced block from Documentation/Index.md or README.md, adds only the reader-supplied context, and type-checks it with `xcrun swiftc -typecheck -swift-version 6` against the modules of the test bundle; the compiler output must be empty.

**Suggested fix.** Add `import Foundation` to the Index.md example and to the doc comment (and call it a six-line executable), and declare the `tool` model in README's `ZTronSchema`. With the documentation fix the proof gave 2 tests, 0 failures.

**Review.** Upheld: the missing import and the missing model are errors in the examples, not context left to the reader.

<a id="f22"></a>

### F22: fakeInitial() folds table and column names with Unicode lowercased(), but SQLite folds ASCII only: a migration is recorded as applied although its table does not exist

**Severity:** low · **Lens:** engine lens (ER4) · **Area:** running · **Kind:** wrong state

**Django:** `MigrationExecutor.detect_soft_applied` in django/db/migrations/executor.py, read with WebFetch at 6.1.3: it casefolds table and column names when `ignores_table_name_case` is set, which is true for sqlite3 (recalled). Django shares the defect, so it is judged against SQLite.

**Locations:** [Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift:29](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift#L29), [Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift:38](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift#L38), [Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift:47](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift#L47), [Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift:48](Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift#L48)

**Expected.** A migration counts as soft-applied only if its tables exist. SQLite ignores case in identifiers for ASCII letters only, so "ärger" and "ÄRGER" are two tables; the skeptic confirmed with sqlite3 that both can exist.

**Actual.** `detectSoftApplied` lower-cases with Unicode rules, so table "ÄRGER" makes the `createModel` of "ärger" look applied. The migration is recorded as applied, but its table does not exist.

**Evidence.**

The engine finder's record (ER4), as handed over:

```
Without fix:
Tests/ZTronMigrationsTests/Verification/ProofER4Tests.swift:20: error: -[ZTronMigrationsTests.ProofER4Tests test_ER4_fakeInitialDoesNotTakeAnotherTableForTheMigrationsOwn] : XCTAssertTrue failed - ER4: a.0001_initial is recorded as applied, but its table "ärger" does not exist; only "ÄRGER" does, which SQLite treats as another table
With fix (the migration runs and CREATE TABLE "ärger" succeeds beside "ÄRGER"):
Test Case '-[ZTronMigrationsTests.ProofER4Tests test_ER4_fakeInitialDoesNotTakeAnotherTableForTheMigrationsOwn]' passed (0.001 seconds).
```

The proof at integration (`swift test --skip-build --filter F22Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F22Tests.swift:20: error: -[ZTronMigrationsTests.F22Tests test_F22_fakeInitialDoesNotTakeAnotherTableForTheMigrationsOwn] : XCTAssertTrue failed - F22: a.0001_initial is recorded as applied, but its table "ärger" does not exist; only "ÄRGER" does, which SQLite treats as another table
Executed 1 test, with 1 failure (0 unexpected) in 0.173 (0.173) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   try db.run("CREATE TABLE \"ÄRGER\" (\"id\" integer PRIMARY KEY)")
   let grudge = Model("Grudge").field("id", .auto()).table("ärger")
   try Migrator().app("a", Migration("0001_initial").initial().createModel(grudge)).fakeInitial().migrate(db)
   // a.0001_initial is recorded; SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'ärger' -> 0
   ```
2. Or run the proof: `swift test --filter F22Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F22Tests.swift](Tests/ZTronMigrationsTests/Verification/F22Tests.swift): one test. The migration must be recorded and table "ärger" must exist afterwards.

**Suggested fix.** Fold ASCII letters only. With it the proof passed and no other test failed. Since Django casefolds too, the fix must also be listed under "Differences from Django".

**Review.** Upheld, low.

<a id="f23"></a>

### F23: migrate(_:_:to:) returns its steps in plan order, not in the order they ran, although it documents 'The steps that ran, in order'

**Severity:** low · **Lens:** engine lens (ER2) · **Area:** running · **Kind:** documentation mismatch

**Django:** `MigrationExecutor.migrate` and `_migrate_all_forwards` in django/db/migrations/executor.py, read with WebFetch at 6.1.3: what runs is the full plan over all leaves. Django's migrate returns nothing, so the return value is the port's own promise.

**Locations:** [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:25](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L25), [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:57](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L57), [Sources/ZTronMigrations/Commands/Migrator+Verbs.swift:24](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L24), [Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift:10](Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift#L10)

**Expected.** [Migrator+Verbs.swift:24](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L24) (and line 9) documents the return value as "The steps that ran, in order".

**Actual.** `performMigrate` returns the plan, but the executor applies a forwards plan in full-plan order, as Django does. For b.0001_initial the plan is `[c.0001, a.0001, a.0002_x, b.0001]`, while the steps ran as `[a.0001, a.0002_x, c.0001, b.0001]`, the order of the history rows and of the started events.

**Evidence.**

The engine finder's record (ER2), as handed over:

```
Without fix:
Tests/ZTronMigrationsTests/Verification/ProofER2Tests.swift:42: error: -[ZTronMigrationsTests.ProofER2Tests test_ER2_migrateReturnsTheStepsInTheOrderTheyRan] : XCTAssertEqual failed: ("["a.0001_initial", "a.0002_x", "c.0001_initial", "b.0001_initial"]") is not equal to ("["c.0001_initial", "a.0001_initial", "a.0002_x", "b.0001_initial"]") - ER2: migrate returned ["c.0001_initial", "a.0001_initial", "a.0002_x", "b.0001_initial"], but the steps ran as ["a.0001_initial", "a.0002_x", "c.0001_initial", "b.0001_initial"]
	 Executed 1 test, with 1 failure (0 unexpected) in 0.282 (0.282) seconds
(The first assertion passed: the .started events came in the order of the history rows.)
With fix, whole ZTronMigrationsTests module:
Test Case '-[ZTronMigrationsTests.ProofER2Tests test_ER2_migrateReturnsTheStepsInTheOrderTheyRan]' passed (0.003 seconds).
	 Executed 1155 tests, with 0 failures (0 unexpected) in 32.382 (32.491) seconds
```

The proof at integration (`swift test --skip-build --filter F23Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F23Tests.swift:42: error: -[ZTronMigrationsTests.F23Tests test_F23_migrateReturnsTheStepsInTheOrderTheyRan] : XCTAssertEqual failed: ("["a.0001_initial", "a.0002_x", "c.0001_initial", "b.0001_initial"]") is not equal to ("["c.0001_initial", "a.0001_initial", "a.0002_x", "b.0001_initial"]") - F23: migrate returned ["c.0001_initial", "a.0001_initial", "a.0002_x", "b.0001_initial"], but the steps ran as ["a.0001_initial", "a.0002_x", "c.0001_initial", "b.0001_initial"]
Executed 1 test, with 1 failure (0 unexpected) in 0.162 (0.162) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let migrator = Migrator()
       .app("a", Migration("0001_initial").createModel(Model("A").field("id", .auto())),
            Migration("0002_x").after("0001_initial").addField("A", "x", .integer().default(0)))
       .app("b", Migration("0001_initial").after("a", "0002_x").after("c", "0001_initial")
           .createModel(Model("B").field("id", .auto())))
       .app("c", Migration("0001_initial").createModel(Model("C").field("id", .auto())))
   let returned = try migrator.migrate(db, "b", to: "0001_initial") // c, a.0001, a.0002_x, b
   // SELECT app || '.' || name FROM ztron_migrations ORDER BY id  -> a.0001, a.0002_x, c, b
   ```
2. Or run the proof: `swift test --filter F23Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F23Tests.swift](Tests/ZTronMigrationsTests/Verification/F23Tests.swift): one test. The started events must match the history order (this assertion passes now), and so must the returned steps.

**Suggested fix.** Return the steps in execution order (an `executionOrder` helper over the full plan), keeping `plan()`, `willMigrate` and `didMigrate` in plan order as Django's `--plan` and signals are. With it the whole target ran "Executed 1155 tests, with 0 failures (0 unexpected) in 32.382 (32.491) seconds". Rewording the doc to promise plan order would resolve the finding as well.

**Review.** Upheld, low: only a targeted migrate whose dependency walk crosses apps is affected, and only the order of the returned array.

<a id="f24"></a>

### F24: MigrationRecorder.hasTable takes a view with the history table's name for the history table: a non-atomic migration runs, then recording it fails and the history is out of step

**Severity:** low · **Lens:** engine lens (ER3) · **Area:** running · **Kind:** wrong state

**Django:** `MigrationRecorder.has_table` and `ensure_schema` in django/db/migrations/recorder.py and `MigrationExecutor.migrate`, read with WebFetch at 6.1.3; introspection's `table_names(include_views=False)` is recalled. Django leaves views out, so `ensure_schema` tries to create the table and raises `MigrationSchemaMissing` before anything runs.

**Locations:** [Sources/ZTronMigrations/Core/MigrationRecorder.swift:61](Sources/ZTronMigrations/Core/MigrationRecorder.swift#L61), [Sources/ZTronMigrations/Core/MigrationRecorder.swift:71](Sources/ZTronMigrations/Core/MigrationRecorder.swift#L71), [Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift:54](Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift#L54)

**Expected.** Django's behaviour: `MigrationError.schemaMissing` before any migration runs (CREATE TABLE fails with "view ... already exists", which the skeptic confirmed with sqlite3).

**Actual.** `MigrationRecorder.hasTable` accepts any sqlite_master entry with the name, a view included. migrate goes ahead, the non-atomic migration creates its table, and recording it fails with "cannot modify ztron_migrations because it is a view": schema and history are out of step. The comment of the existing test at [MigrationRecorderTests.swift:54](Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift#L54) is wrong about Django.

**Evidence.**

The engine finder's record (ER3), as handed over:

```
Without fix:
Tests/ZTronMigrationsTests/Verification/ProofER3Tests.swift:22: error: -[ZTronMigrationsTests.ProofER3Tests test_ER3_aViewWithTheHistoryTablesNameIsNotTheHistoryTable] : failed - ER3: expected MigrationError.schemaMissing before anything ran, got cannot modify ztron_migrations because it is a view (code: 1)
Tests/ZTronMigrationsTests/Verification/ProofER3Tests.swift:26: error: -[ZTronMigrationsTests.ProofER3Tests test_ER3_aViewWithTheHistoryTablesNameIsNotTheHistoryTable] : XCTAssertFalse failed - ER3: a.0001_initial created its table but is not recorded: the history is out of step
With fix:
Test Case '-[ZTronMigrationsTests.ProofER3Tests test_ER3_aViewWithTheHistoryTablesNameIsNotTheHistoryTable]' passed (0.001 seconds).
The existing test that encodes the current behaviour then fails, as expected:
Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift:54: error: -[ZTronMigrationsTests.MigrationRecorderTests test_hasTable_asksAgainAfterANegativeAnswer] : XCTAssertTrue failed
```

The proof at integration (`swift test --skip-build --filter F24Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F24Tests.swift:22: error: -[ZTronMigrationsTests.F24Tests test_F24_aViewWithTheHistoryTablesNameIsNotTheHistoryTable] : failed - F24: expected MigrationError.schemaMissing before anything ran, got cannot modify ztron_migrations because it is a view (code: 1)
Tests/ZTronMigrationsTests/Verification/F24Tests.swift:26: error: -[ZTronMigrationsTests.F24Tests test_F24_aViewWithTheHistoryTablesNameIsNotTheHistoryTable] : XCTAssertFalse failed - F24: a.0001_initial created its table but is not recorded: the history is out of step
Executed 1 test, with 2 failures (0 unexpected) in 0.128 (0.128) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   try db.run("CREATE TABLE shared_history (id integer PRIMARY KEY, app text, name text, applied text)")
   try db.run("CREATE VIEW ztron_migrations AS SELECT id, app, name, applied FROM shared_history")
   let migrator = Migrator().app("a", Migration("0001_initial").nonAtomic().runSQL("CREATE TABLE t (x)", reverse: "DROP TABLE t"))
   try migrator.migrate(db) // throws 'cannot modify ztron_migrations because it is a view' AFTER table t was created
   ```
2. Or run the proof: `swift test --filter F24Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F24Tests.swift](Tests/ZTronMigrationsTests/Verification/F24Tests.swift): one test. migrate must throw `MigrationError.schemaMissing`, and table `t` must not be created.

**Suggested fix.** Count only entries of type 'table'. MigrationRecorderTests.test_hasTable_asksAgainAfterANegativeAnswer (line 54) then fails, as predicted, and must change with the fix.

**Review.** Upheld.

<a id="f25"></a>

### F25: prune throws MigrationError.command where Django's migrate --prune writes two notices, prunes nothing and returns normally when a registered squash still replaces a migration to prune

**Severity:** low · **Lens:** found independently by both lenses (contract CR4, engine ER5) · **Area:** running · **Kind:** Django divergence

**Django:** The prune branch of `Command.handle` in django/core/management/commands/migrate.py, read with WebFetch at 6.1.3 by both finders and the skeptic: it writes the notices, prunes nothing and returns. Design 3.4 promises Django's output text; V15 shortens "manage.py migrate" to "migrate".

**Locations:** [Sources/ZTronMigrations/Commands/Migrator+Migrate.swift:235](Sources/ZTronMigrations/Commands/Migrator+Migrate.swift#L235), [Sources/ZTronMigrations/Commands/Migrator+Verbs.swift:61](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L61), [Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift:305](Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift#L305), [Documentation/Index.md:373](Documentation/Index.md#L373), [Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift:310](Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift#L310)

**Expected.** Django's behaviour and text: "Pruning migrations:", then the notice "Cannot use --prune because the following squashed migrations ..." and "Re-run 'migrate' if they are not marked as applied, ...", nothing pruned, and a normal return.

**Actual.** `prune` throws `MigrationError.command` with the notice text and writes only "Pruning migrations:\n". The prune doc comment and [Documentation/Index.md:373](Documentation/Index.md#L373) describe the refusal, and MigrateVerbTests pins it, but "Differences from Django" does not list it.

**Evidence.**

The contract finder's record (CR4), as handed over:

```
ProofCR4Tests.swift:22: error: -[ZTronMigrationsTests.ProofCR4Tests test_CR4_pruneBlockedByASquashWritesDjangosNoticeAndReturns] : XCTAssertEqual failed: ("returned []") is not equal to ("threw Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may not be recorded as applied:
    migrations.0001_squashed_0002_second
Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their Migration classes.")
ProofCR4Tests.swift:25: error: ... - CR4: prune wrote "Pruning migrations:\n"
```

The engine finder's record (ER5), as handed over:

```
Without fix:
Tests/ZTronMigrationsTests/Verification/ProofER5Tests.swift:23: error: -[ZTronMigrationsTests.ProofER5Tests test_ER5_pruneLeavesTheHistoryAloneWithANoticeInsteadOfThrowing] : failed - ER5: prune threw Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may not be recorded as applied:
    a.0001_squashed_0002
Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their Migration classes.; Django prints a notice and returns normally
Tests/ZTronMigrationsTests/Verification/ProofER5Tests.swift:27: error: -[ZTronMigrationsTests.ProofER5Tests test_ER5_pruneLeavesTheHistoryAloneWithANoticeInsteadOfThrowing] : XCTAssertTrue failed - ER5: Django's notice is missing from the output: Pruning migrations:
With fix:
Test Case '-[ZTronMigrationsTests.ProofER5Tests test_ER5_pruneLeavesTheHistoryAloneWithANoticeInsteadOfThrowing]' passed (0.001 seconds).
The existing test that encodes the throw then fails, as expected:
Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift:310: error: -[ZTronMigrationsTests.MigrateVerbTests test_prune_refusesWhileASquashStillListsThePrunedMigrations] : XCTAssertThrowsError failed: did not throw an error
```

The proof at integration (`swift test --skip-build --filter F25Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F25Tests.swift:22: error: -[ZTronMigrationsTests.F25Tests test_F25_pruneBlockedByASquashWritesDjangosNoticeAndReturns] : XCTAssertEqual failed: ("returned []") is not equal to ("threw Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may not be recorded as applied:
    migrations.0001_squashed_0002_second
Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their Migration classes.") - F25: prune(db, "migrations") threw Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may not be recorded as applied:
    migrations.0001_squashed_0002_second
Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their Migration classes.
Tests/ZTronMigrationsTests/Verification/F25Tests.swift:25: error: -[ZTronMigrationsTests.F25Tests test_F25_pruneBlockedByASquashWritesDjangosNoticeAndReturns] : XCTAssertEqual failed: ("Pruning migrations:
  Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may not be recorded as applied:
    migrations.0001_squashed_0002_second
  Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in their Migration classes.
") is not equal to ("Pruning migrations:
") - F25: prune wrote "Pruning migrations:\n"
Executed 1 test, with 2 failures (0 unexpected) in 0.132 (0.133) seconds
```

**How to reproduce.**

1. Check out 624bbf2. CR4's snippet, in a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/ (`Library` is the fixture in [LibraryFixture.swift](Tests/ZTronMigrationsTests/Commands/LibraryFixture.swift)):

   ```swift
   try Library.migrator.migrate(db) // records migrations.0001_initial and 0002_second
   let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
       .replacing("0001_initial", "0002_second").createModel(Library.author))
   try squashed.output(BufferedOutput()).prune(db, "migrations") // throws MigrationError.command
   ```
2. ER5's variant, in the same kind of test method:

   ```swift
   let initial = Migration("0001_initial").createModel(Model("A").field("id", .auto()))
   try Migrator().app("a", initial, Migration("0002_gone").after("0001_initial")).migrate(db)
   let squash = Migration("0001_squashed_0002").replacing("0001_initial", "0002_gone").createModel(Model("A").field("id", .auto()))
   let output = BufferedOutput()
   try Migrator().app("a", initial, squash).output(output).prune(db, "a") // throws MigrationError.command
   ```
3. Or run the proof: `swift test --filter F25Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F25Tests.swift](Tests/ZTronMigrationsTests/Verification/F25Tests.swift): one test. `prune` must return `[]`, leave the history unchanged and write exactly Django's text.

**Suggested fix.** Write the two notices and return `[]`. MigrateVerbTests.test_prune_refusesWhileASquashStillListsThePrunedMigrations (MigrateVerbTests.swift:310) and the prune documentation must change with it; with the fix that test fails with "did not throw an error", as ER5's finder showed.

**Review.** Upheld and merged (CR4 primary, ER5 member): same root cause and the same fix in `performPrune`. Only CR4's proof is integrated.

<a id="f26"></a>

### F26: Foreign key modifiers written before .references(...) (onDelete, onUpdate, deferrable, unconstrained) are silently dropped, so the table is built without the declared clause

**Severity:** low · **Lens:** contract lens (CO3) · **Area:** operations · **Kind:** wrong schema

**Django:** No counterpart: `on_delete` and `db_constraint` are `ForeignKey` constructor arguments, so their order cannot matter (`ForeignKey.__init__`, recalled). Design line 773 had these clauses as constructor arguments too.

**Locations:** [Sources/ZTronMigrations/State/Field.swift:203](Sources/ZTronMigrations/State/Field.swift#L203), [Sources/ZTronMigrations/State/Field.swift:211](Sources/ZTronMigrations/State/Field.swift#L211), [Sources/ZTronMigrations/State/Field.swift:219](Sources/ZTronMigrations/State/Field.swift#L219), [Sources/ZTronMigrations/State/Field.swift:226](Sources/ZTronMigrations/State/Field.swift#L226), [Sources/ZTronMigrations/State/Field.swift:190](Sources/ZTronMigrations/State/Field.swift#L190), [Documentation/Index.md:157](Documentation/Index.md#L157), [Documentation/Index.md:103](Documentation/Index.md#L103), [Tests/ZTronMigrationsTests/State/FieldTests.swift:156](Tests/ZTronMigrationsTests/State/FieldTests.swift#L156)

**Expected.** [Documentation/Index.md:157](Documentation/Index.md#L157) lists `.onDelete(_:)`, `.onUpdate(_:)`, `.deferrable(_:)` and `.unconstrained()` as "the foreign key's clauses", with no order required; [Index.md:103](Documentation/Index.md#L103) says every mistake is reported as a `MigrationError` by the first verb or by `validate()`.

**Actual.** Each modifier assigns through `$0.relation?`, which does nothing while the field has no relation yet, and `references(_:_:)` then starts a fresh relation. `validate()` and migrate accept the model, and the table is built with NO ACTION and `DEFERRABLE INITIALLY DEFERRED`; `unconstrained()` written first still emits REFERENCES. FieldTests.test_relationModifiers_doNothingWithoutARelation pins the no-op.

**Evidence.**

The contract finder's record (CO3), as handed over:

```
Proof run without the fix:
.../ProofCO3Tests.swift:25: error: -[ZTronMigrationsTests.ProofCO3Tests test_CO3_onDeleteWrittenBeforeReferencesIsKept] : XCTAssertTrue failed - CO3: the ON DELETE action written before references(...) was dropped: CREATE TABLE "a_gallery" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "tool" TEXT NOT NULL REFERENCES "a_tool" ("name") DEFERRABLE INITIALLY DEFERRED)
With the fix, the proof passes (Executed 2 tests, with 0 failures). The full ZTronMigrationsTests run with the fix fails only in the test that pins the old behaviour:
.../Tests/ZTronMigrationsTests/State/FieldTests.swift:157: error: -[ZTronMigrationsTests.FieldTests test_relationModifiers_doNothingWithoutARelation] : XCTAssertEqual failed: ("Field(... relation: nil ...)") is not equal to ("Field(... relation: Optional(ZTronMigrations.FieldRelation(to: "", toField: nil, onDelete: Optional(SQLite.TableBuilder.Dependency.cascade), onUpdate: Optional(SQLite.TableBuilder.Dependency.cascade), dbConstraint: false, deferrable: nil, oneToOne: false)) ...)")
ZTronMigrationsAuthoringTests passed in full with the fix.
```

The proof at integration (`swift test --skip-build --filter F26Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F26Tests.swift:39: error: -[ZTronMigrationsTests.F26Tests test_F26_onDeleteWrittenBeforeReferencesIsKept] : XCTAssertEqual failed: ("[Optional("CASCADE")]") is not equal to ("[Optional("NO ACTION")]") - F26: the ON DELETE action written before references(...) was dropped: CREATE TABLE "a_gallery" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "tool" TEXT NOT NULL REFERENCES "a_tool" ("name") DEFERRABLE INITIALLY DEFERRED)
Tests/ZTronMigrationsTests/Verification/F26Tests.swift:47: error: -[ZTronMigrationsTests.F26Tests test_F26_unconstrainedWrittenBeforeReferencesIsKept] : XCTAssertTrue failed - F26: unconstrained() written before references(...) was dropped: CREATE TABLE "a_gallery" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "tool" TEXT NOT NULL REFERENCES "a_tool" ("name") DEFERRABLE INITIALLY DEFERRED)
Executed 2 tests, with 2 failures (0 unexpected) in 0.141 (0.141) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/, run:

   ```swift
   let tool = Model("Tool").field("name", Field(String.self).unique())
   let gallery = Model("Gallery").field("tool", Field(String.self).onDelete(.cascade).references("Tool", "name"))
   let m = Migrator().app("a", Migration("0001_initial").initial().createModel(tool).createModel(gallery))
   try m.validate(); try m.migrate(db)   // no error
   try db.scalar("SELECT sql FROM sqlite_master WHERE name = 'a_gallery'")   // no ON DELETE CASCADE
   ```
2. Or run the proof: `swift test --filter F26Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F26Tests.swift](Tests/ZTronMigrationsTests/Verification/F26Tests.swift): two tests. With `onDelete(.cascade)` written before `references`, the foreign key's `on_delete` must be CASCADE; with `unconstrained()` written first, the table must have no foreign key. Either test also passes if `validate()` reports the declaration instead.

**Suggested fix.** Let the modifiers create the relation when there is none (a `withRelation` helper), so that `references` keeps them. With it the proof passed (2 tests), the full ZTronMigrationsTests run failed only at FieldTests.swift:157, the test that pins the old behaviour, and ZTronMigrationsAuthoringTests passed in full.

**Review.** Upheld with changes: the corrected proof also accepts `validate()` reporting the declaration.

<a id="f27"></a>

### F27: sqlmigrate prints runSQL statements with numbered or repeated named parameters differently from how migrate binds them: swapped values, or a refusal of a statement that migrate runs

**Severity:** low · **Lens:** engine lens (EO4) · **Area:** operations · **Kind:** wrong generated code

**Django:** No counterpart: Django's placeholders are positional `%s`, rendered in collect mode in execution order (`BaseDatabaseSchemaEditor.execute`, recalled). The oracle is SQLite's parameter numbering (sqlite.org/c3ref/bind_blob.html, recalled) and migrate's own behaviour.

**Locations:** [Sources/ZTronMigrations/Core/SQLTokenizer.swift:224](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L224), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:232](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L232), [Sources/ZTronMigrations/Core/SQLTokenizer.swift:240](Sources/ZTronMigrations/Core/SQLTokenizer.swift#L240), [Sources/ZTronMigrations/Schema/SchemaEditor.swift:234](Sources/ZTronMigrations/Schema/SchemaEditor.swift#L234), [Sources/ZTronMigrations/Commands/Migrator+Verbs.swift:108](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L108)

**Expected.** The SQL that sqlmigrate prints does what migrate does ([Migrator+Verbs.swift:108](Sources/ZTronMigrations/Commands/Migrator+Verbs.swift#L108)). SQLite binds `?NNN` by number and gives every occurrence of `:v` the same number.

**Actual.** migrate lets SQLite bind, so `VALUES (?2, ?1)` with `[10, 20]` inserts (20, 10). The printer inlines the values in order of appearance, so it prints `VALUES (10, 20)`; and it counts each `:v` separately, so it refuses `UPDATE t SET a = :v WHERE b = :v`, which migrate runs, with "2 values expected, 1 passed".

**Evidence.**

The engine finder's record (EO4), as handed over:

```
Proof run (unfixed):
Tests/ZTronMigrationsTests/Verification/ProofEO4Tests.swift:32: error: -[ZTronMigrationsTests.ProofEO4Tests test_EO4_printedSQLInsertsWhatTheMigrationInserts] : XCTAssertEqual failed: ("[["20", "10"]]") is not equal to ("[["10", "20"]]") - EO4: migrate inserted [["20", "10"]], sqlmigrate prints ["INSERT INTO t (a, b) VALUES (10, 20);"]
Tests/ZTronMigrationsTests/Verification/ProofEO4Tests.swift:39: error: -[ZTronMigrationsTests.ProofEO4Tests test_EO4_repeatedNamedParameterIsPrinted] : XCTAssertNoThrow failed: threw error "2 values expected, 1 passed to: UPDATE t SET a = :v WHERE b = :v" - EO4: sqlmigrate refuses a statement that migrate runs
Earlier probe:
PROBE p11 collect error: 2 values expected, 1 passed to: INSERT INTO t (a, b) VALUES (:v, :v)
```

The proof at integration (`swift test --skip-build --filter F27Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsTests/Verification/F27Tests.swift:45: error: -[ZTronMigrationsTests.F27Tests test_F27_printedSQLInsertsWhatTheMigrationInserts] : XCTAssertEqual failed: ("[["0", "7"], ["20", "10"]]") is not equal to ("[["0", "7"], ["10", "20"]]") - F27: migrate left [["0", "7"], ["20", "10"]], the SQL sqlmigrate prints leaves [["0", "7"], ["10", "20"]]
Tests/ZTronMigrationsTests/Verification/F27Tests.swift:34: error: -[ZTronMigrationsTests.F27Tests test_F27_repeatedNamedParameterIsPrinted] : failed - F27: sqlmigrate refuses a statement that migrate runs: 2 values expected, 1 passed to: UPDATE t SET a = :v WHERE b = :v
Executed 2 tests, with 2 failures (0 unexpected) in 0.143 (0.144) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method of a `MigrationTestCase` subclass under Tests/ZTronMigrationsTests/ (`@testable import ZTronMigrations`; `state` is a `ProjectState`), run:

   ```swift
   // public: .runSQL("INSERT INTO t (a, b) VALUES (?2, ?1)", [10, 20]); migrate inserts (20, 10), Migrator.sql prints VALUES (10, 20)
   let insert = RunSQL(sql: .statements([SQLStatement("INSERT INTO t (a, b) VALUES (?2, ?1)", [10, 20])]))
   let printed = try db.schemaEditor(collectSQL: true) { editor -> [String] in
       try insert.databaseForwards("eo4", editor, from: state, to: state); return editor.collectedSQL }
   // ["INSERT INTO t (a, b) VALUES (10, 20);"]
   ```
2. Or run the proof: `swift test --filter F27Tests`.

**Proof.** [Tests/ZTronMigrationsTests/Verification/F27Tests.swift](Tests/ZTronMigrationsTests/Verification/F27Tests.swift): two tests. The rows after migrate must equal the rows after running the printed SQL, and sqlmigrate must print a statement with a repeated named parameter. A refusal by `validate()` or migrate also passes; a refusal by sqlmigrate alone fails.

**Suggested fix.** Number the parameters the way SQLite does when inlining them. The proof passed with it.

**Review.** Upheld with changes, low, because the public `runSQL` documents "one ? per value". The corrected proof also accepts a refusal by `validate()` or migrate.

<a id="f28"></a>

### F28: An infinite or NaN Double default is written as inf, -inf or nan, so the written migration does not compile

**Severity:** low · **Lens:** engine lens (EA6) · **Area:** authoring · **Kind:** wrong generated code

**Django:** `FloatSerializer.serialize` in django/db/migrations/serializer.py, read at 6.1.3 by the finder and with WebFetch by the skeptic: NaN and the infinities are written as `float("nan")` and `float("inf")`.

**Locations:** [Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift:54](Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift#L54), [Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift:95](Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift#L95)

**Expected.** The written migration compiles and declares the same default, as Django's serializer guarantees for floats.

**Actual.** The writer prints a `Double` with `String(describing:)`, which gives `inf`, `-inf` or `nan` for values that are not finite. The file contains `.default(inf)`, `.default(-inf)` and `.default(nan)`, which do not compile.

**Evidence.**

The engine finder's record (EA6), as handed over:

```
EA6: .default(Double.infinity) is missing; the defaults are written as:
extension Lab {
    static let migration0001Initial = Migration("0001_initial")
        .initial()
        .createModel(Model("Reading")
            .field("id", .auto())
            .field("high", .float().default(inf))
            .field("low", .float().default(-inf))
            .field("unknown", .float().default(nan)))
}
```

The proof at integration (`swift test --skip-build --filter F28Tests`), its error lines and the Executed line (first 24 of the 61 lines before the Executed line, then the Executed line):

```
Tests/ZTronMigrationsAuthoringTests/Verification/F28Tests.swift:23: error: -[ZTronMigrationsAuthoringTests.F28Tests test_F28_nonFiniteDefaultsAreWrittenAsSwift] : XCTAssertEqual failed: ("") is not equal to ("/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F28-BE485EA6-D2DD-4580-A9F7-CD8BA33626DA/0001_initial.swift:9:45: error: cannot find 'inf' in scope
 7 |         .createModel(Model("Reading")
 8 |             .field("id", .auto())
 9 |             .field("high", .float().default(inf))
   |                                             `- error: cannot find 'inf' in scope
10 |             .field("low", .float().default(-inf))
11 |             .field("unknown", .float().default(nan)))

/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F28-BE485EA6-D2DD-4580-A9F7-CD8BA33626DA/0001_initial.swift:10:45: error: cannot find 'inf' in scope
 8 |             .field("id", .auto())
 9 |             .field("high", .float().default(inf))
10 |             .field("low", .float().default(-inf))
   |                                             `- error: cannot find 'inf' in scope
11 |             .field("unknown", .float().default(nan)))
12 | }

/var/folders/7y/s6b_jp997bl6j5yw9d17lvfm0000gn/T/F28-BE485EA6-D2DD-4580-A9F7-CD8BA33626DA/0001_initial.swift:11:48: error: cannot find 'nan' in scope
 9 |             .field("high", .float().default(inf))
10 |             .field("low", .float().default(-inf))
11 |             .field("unknown", .float().default(nan)))
   |                                                `- error: cannot find 'nan' in scope
12 | }
13 |
") - F28: the written migration does not compile:
Executed 1 test, with 1 failure (0 unexpected) in 0.423 (0.424) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, run:

   ```swift
   let files = MemoryFiles()
   try Migrator().models("lab", Model("Reading").field("id", .auto())
           .field("high", .float().default(Double.infinity)).field("low", .float().default(-Double.infinity))
           .field("unknown", .float().default(Double.nan)))
       .authoring().files(files).writing("lab", to: URL(fileURLWithPath: "/x"), extending: "Lab").makeMigrations()
   // files.read("0001_initial.swift", app: "lab") contains .default(inf), .default(-inf), .default(nan)
   ```
2. Or run the proof: `swift test --filter F28Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F28Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F28Tests.swift): one test. The written file must contain three `.default(` calls and type-check with `xcrun swiftc -typecheck` next to `enum Lab {}`.

**Suggested fix.** Write values that are not finite through a dedicated `SwiftSource.double` helper. No new failures with it. The skeptic saw the corrected proof pass with a `Double("inf")!` spelling as well.

**Review.** Upheld with changes: the corrected proof type-checks the file with swiftc instead of requiring one spelling.

<a id="f29"></a>

### F29: Interactive squashmigrations -v 0 asks 'Do you wish to proceed?' without listing the migrations it would squash

**Severity:** low · **Lens:** contract lens (CA3) · **Area:** authoring · **Kind:** Django divergence

**Django:** `Command.handle` in django/core/management/commands/squashmigrations.py (recalled by the finder; read with WebFetch by the skeptic): the list is printed when `self.verbosity > 0 or self.interactive`, before the "Do you wish to proceed? [y/N] " loop.

**Locations:** [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:52](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L52), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift:187](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift#L187), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift:191](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift#L191)

**Expected.** Django prints "Will squash the following migrations:" with the names whenever it asks.

**Actual.** The migrations are listed only at verbosity 1 or more, so at `-v 0` the question appears with nothing above it.

**Evidence.**

The contract finder's record (CA3), as handed over:

```
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA3Tests.swift:31: error: -[ZTronMigrationsAuthoringTests.ProofCA3Tests test_CA3_interactiveSquashAtVerbosityZeroListsWhatItWouldSquash] : XCTAssertEqual failed: ("Will squash the following migrations:
 - 0001_initial
 - 0002_tags
") is not equal to ("") - CA3: asked whether to squash without listing the migrations
	 Executed 1 test, with 1 failure (0 unexpected) in 3.699 (3.700) seconds
(with the fix: ProofCA3Tests and the 18 CommandLineTests pass, Executed 19 tests, with 0 failures)
```

The proof at integration (`swift test --skip-build --filter F29Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F29Tests.swift:31: error: -[ZTronMigrationsAuthoringTests.F29Tests test_F29_interactiveSquashAtVerbosityZeroListsWhatItWouldSquash] : XCTAssertEqual failed: ("Will squash the following migrations:
 - 0001_initial
 - 0002_tags
") is not equal to ("") - F29: asked whether to squash without listing the migrations
Executed 1 test, with 1 failure (0 unexpected) in 0.146 (0.146) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, with `migrator` declared as in the proof (an app `notes` with two `runSQL` migrations, 0001_initial and 0002_tags; `ScriptedPrompt` is in [QuestionerTests.swift](Tests/ZTronMigrationsAuthoringTests/Questioner/QuestionerTests.swift)), run:

   ```swift
   let author = migrator.authoring().writing("notes", to: URL(fileURLWithPath: "/unused"), extending: "Notes").files(MemoryFiles()).withoutHeader()
   let console = BufferedOutput(); let prompt = ScriptedPrompt("n")
   author.runCommandLine(["tool", "squashmigrations", "notes", "0002", "-v", "0"], databases: ["default": try Connection()], console: console, prompt: prompt)
   // console.text == ""   prompt.output == "Do you wish to proceed? [y/N] "
   ```
2. Or run the proof: `swift test --filter F29Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F29Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F29Tests.swift): one test. The command must exit 0, ask the question, write no file, and the console must show the list.

**Suggested fix.** List the migrations whenever the command is interactive, whatever the verbosity. With it the proof and the 18 CommandLineTests passed: 19 tests, 0 failures.

**Review.** Upheld.

<a id="f30"></a>

### F30: optimize of a migration that a squash replaces fails with the internal graph error "Node ('library', '0002_scratch') not a valid node"

**Severity:** low · **Lens:** engine lens (EA5) · **Area:** authoring · **Kind:** Django divergence

**Django:** `Command.handle` in django/core/management/commands/optimizemigration.py and `MigrationLoader.get_migration_by_prefix`, read at 6.1.3 by the finder and with WebFetch by the skeptic: the lookup goes through all migrations on disk and `handle()` builds no state, so a replaced migration can be optimized.

**Locations:** [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift:166](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift#L166)

**Expected.** Django optimizes the migration and rewrites its file.

**Actual.** `optimize` builds its rehearsal state from the graph with the squash's replacements applied, where 0002_scratch is no longer a node, and fails with the graph's internal error; nothing is written.

**Evidence.**

The engine finder's record (EA5), as handed over:

```
EA5: optimize("library", "0002") threw: Node ('library', '0002_scratch') not a valid node
EA5: files written: []
```

The proof at integration (`swift test --skip-build --filter F30Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F30Tests.swift:26: error: -[ZTronMigrationsAuthoringTests.F30Tests test_F30_optimizeRewritesAMigrationThatASquashReplaces] : failed - F30: optimize("library", "0002") threw: Node ('library', '0002_scratch') not a valid node
Tests/ZTronMigrationsAuthoringTests/Verification/F30Tests.swift:28: error: -[ZTronMigrationsAuthoringTests.F30Tests test_F30_optimizeRewritesAMigrationThatASquashReplaces] : XCTAssertNotNil failed - F30: files written: []
Executed 1 test, with 2 failures (0 unexpected) in 0.149 (0.149) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, run:

   ```swift
   let book = Model("Book").field("id", .auto())
   let migrator = Migrator().app("library",
       Migration("0001_initial").initial().createModel(book),
       Migration("0002_scratch").after("0001_initial").addField("Book", "scratch", .integer().null()).removeField("Book", "scratch"),
       Migration("0001_squashed_0002_scratch").initial().replacing("0001_initial", "0002_scratch").createModel(book))
   try migrator.authoring().files(MemoryFiles()).writing("library", to: URL(fileURLWithPath: "/x"), extending: "Library").optimize("library", "0002")   // throws
   ```
2. Or run the proof: `swift test --filter F30Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F30Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F30Tests.swift): one test. `optimize` must return `true` and write 0002_scratch.swift.

**Suggested fix.** Take the rehearsal state from `MigrationLoader(replaceMigrations: false)` when the node is missing. No new failures with it.

**Review.** Upheld.

<a id="f31"></a>

### F31: The command line exits with 2 for an unknown command, for no command, and for 'help'/'--help'/'-h'; manage.py exits with 1 for an unknown command and prints help with 0 for the others

**Severity:** low · **Lens:** contract lens (CA5) · **Area:** authoring · **Kind:** Django divergence

**Django:** `ManagementUtility.execute` and `fetch_command` in django/core/management/__init__.py (recalled by the finder; read with WebFetch by the skeptic): an unknown command prints "Unknown command: 'frobnicate'" and a usage hint and exits 1; no command defaults to help, which exits 0.

**Locations:** [Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift:98](Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift#L98), [Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift:101](Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift#L101), [Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift:15](Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift#L15), [Documentation/Index.md:652](Documentation/Index.md#L652)

**Expected.** [Documentation/Index.md:652](Documentation/Index.md#L652): "The exit code is Django's", 2 being for a command line that does not parse. manage.py exits 1 for an unknown command and prints the help with 0 when no command or help is given.

**Actual.** The parser treats an unknown command, a missing command and `help`/`--help`/`-h` as a command line that does not parse: it prints "error: Unknown command: 'frobnicate'" or "error: a command is required: migrate, showmigrations, ..." and the command line exits 2. CommandLineTests (lines 136-137) and CommandLineParserTests (lines 102-104) pin this.

**Evidence.**

The contract finder's record (CA5), as handed over:

```
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA5Tests.swift:18: error: -[ZTronMigrationsAuthoringTests.ProofCA5Tests test_CA5_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertEqual failed: ("1") is not equal to ("2") - CA5: an unknown command exited with 2: error: Unknown command: 'frobnicate'
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA5Tests.swift:19: error: -[ZTronMigrationsAuthoringTests.ProofCA5Tests test_CA5_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertTrue failed - CA5: an unknown command was reported as: error: Unknown command: 'frobnicate'
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA5Tests.swift:23: error: -[ZTronMigrationsAuthoringTests.ProofCA5Tests test_CA5_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertEqual failed: ("0") is not equal to ("2") - CA5: no command exited with 2: error: a command is required: migrate, showmigrations, sqlmigrate, makemigrations, squashmigrations, optimizemigration
	 Executed 1 test, with 3 failures (0 unexpected) in 1.782 (1.783) seconds
```

The proof at integration (`swift test --skip-build --filter F31Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift:18: error: -[ZTronMigrationsAuthoringTests.F31Tests test_F31_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertEqual failed: ("1") is not equal to ("2") - F31: an unknown command exited with 2: error: Unknown command: 'frobnicate'

Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift:19: error: -[ZTronMigrationsAuthoringTests.F31Tests test_F31_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertTrue failed - F31: an unknown command was reported as: error: Unknown command: 'frobnicate'

Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift:23: error: -[ZTronMigrationsAuthoringTests.F31Tests test_F31_unknownAndMissingCommandsExitLikeManagePy] : XCTAssertEqual failed: ("0") is not equal to ("2") - F31: no command exited with 2: error: a command is required: migrate, showmigrations, sqlmigrate, makemigrations, squashmigrations, optimizemigration
Executed 1 test, with 3 failures (0 unexpected) in 0.120 (0.120) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/ (`ScriptedPrompt` is in [QuestionerTests.swift](Tests/ZTronMigrationsAuthoringTests/Questioner/QuestionerTests.swift)), run:

   ```swift
   let author = Migrator().authoring(); let out = BufferedOutput()
   author.runCommandLine(["tool", "frobnicate"], databases: [:], console: out, prompt: ScriptedPrompt())   // 2, "error: Unknown command: 'frobnicate'"
   author.runCommandLine(["tool"], databases: [:], console: BufferedOutput(), prompt: ScriptedPrompt())     // 2, "error: a command is required: ..."
   ```
2. Or run the proof: `swift test --filter F31Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F31Tests.swift): one test. An unknown command must exit 1 with standard error starting "Unknown command: 'frobnicate'"; no command must exit 0.

**Suggested fix.** Dispatch help and unknown commands before parsing. CommandLineTests.swift:136-137 must change; CommandLineParserTests.swift:102-104 test `parse()` directly and may stay if dispatch happens first.

**Review.** Upheld.

<a id="f32"></a>

### F32: The command line rejects an unambiguous abbreviation of a long option ('makemigrations --dry', '--no-in'), which Django's argparse-based command parser accepts

**Severity:** low · **Lens:** contract lens (CA4) · **Area:** authoring · **Kind:** Django divergence

**Django:** `BaseCommand.create_parser` and `CommandParser` in django/core/management/base.py, with CPython argparse (`allow_abbrev=True`) (recalled by the finder; the skeptic read base.py and __init__.py with WebFetch).

**Locations:** [Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift:126](Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift#L126), [Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift:138](Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift#L138), [Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift:151](Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift#L151)

**Expected.** `makemigrations --dry` means `--dry-run`, because argparse expands an unambiguous prefix of a long option; Index.md promises "Django's commands with Django's flags".

**Actual.** The parser matches long options exactly, so `--dry` and `--no-in` fail with "makemigrations: error: unrecognized arguments: --dry" and exit 2.

**Evidence.**

The contract finder's record (CA4), as handed over:

```
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA4Tests.swift:25: error: -[ZTronMigrationsAuthoringTests.ProofCA4Tests test_CA4_anUnambiguousPrefixOfALongOptionSelectsThatOption] : XCTAssertEqual failed: ("0") is not equal to ("2") - CA4: 'makemigrations --dry' exited with 2: makemigrations: error: unrecognized arguments: --dry
Tests/ZTronMigrationsAuthoringTests/Verification/ProofCA4Tests.swift:27: error: -[ZTronMigrationsAuthoringTests.ProofCA4Tests test_CA4_anUnambiguousPrefixOfALongOptionSelectsThatOption] : XCTAssertEqual failed: ("Migrations for 'app':
	 Executed 1 test, with 2 failures (0 unexpected) in 5.276 (5.276) seconds
(with the fix: ProofCA4Tests, CommandLineTests and CommandLineParserTests pass, Executed 31 tests, with 0 failures)
```

The proof at integration (`swift test --skip-build --filter F32Tests`), its error lines and the Executed line:

```
Tests/ZTronMigrationsAuthoringTests/Verification/F32Tests.swift:25: error: -[ZTronMigrationsAuthoringTests.F32Tests test_F32_anUnambiguousPrefixOfALongOptionSelectsThatOption] : XCTAssertEqual failed: ("0") is not equal to ("2") - F32: 'makemigrations --dry' exited with 2: makemigrations: error: unrecognized arguments: --dry

Tests/ZTronMigrationsAuthoringTests/Verification/F32Tests.swift:27: error: -[ZTronMigrationsAuthoringTests.F32Tests test_F32_anUnambiguousPrefixOfALongOptionSelectsThatOption] : XCTAssertEqual failed: ("Migrations for 'app':
  app/0002_tool_stars.swift
    + Add field stars to tool
") is not equal to ("") - F32: unexpected output
Executed 1 test, with 2 failures (0 unexpected) in 0.139 (0.139) seconds
```

**How to reproduce.**

1. Check out 624bbf2. In a test method under Tests/ZTronMigrationsAuthoringTests/, with `migrator` declared as in the proof (an app `app` whose history creates `Tool` and whose declared `Tool` adds a field `stars`), run:

   ```swift
   let author = migrator.authoring().writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema").files(MemoryFiles()).withoutHeader()
   let console = BufferedOutput()
   author.runCommandLine(["tool", "makemigrations", "--dry"], databases: ["default": try Connection()], console: console, prompt: ScriptedPrompt())
   // returns 2; console.errorText == "makemigrations: error: unrecognized arguments: --dry\n"
   ```
2. Or run the proof: `swift test --filter F32Tests`.

**Proof.** [Tests/ZTronMigrationsAuthoringTests/Verification/F32Tests.swift](Tests/ZTronMigrationsAuthoringTests/Verification/F32Tests.swift): one test. `makemigrations --dry` must exit 0, write no file and print the planned migration.

**Suggested fix.** Expand an unambiguous prefix to its option. This is minimal; argparse's message for an ambiguous prefix is not reproduced. With it the proof, CommandLineTests and CommandLineParserTests passed: 31 tests, 0 failures.

**Review.** Upheld.

## Considered and rejected

- **EO5** (engine lens, operations; reported low): "The optimizer drops a RenameModel together with a rename back to a differently cased name, so the model keeps its old spelling". Refuted: `RenameModel.reduce` (ModelOperations.swift:259-264) does drop the pair, but the drop is documented in Index.md "Differences from Django" ("A `renameModel` followed by the rename back is dropped."), model names compare without case throughout the port (`ModelKey`, Model.swift:346-353), the doc comment of the soundness generator accepts it, and the table name is lower-cased (Model.swift:265-266), so only the spelling of the name differs. Django's `RenameModel.reduce` merges the pair instead (models.py read with WebFetch), so Django is no oracle here.
- **ES6** (engine lens, schema; reported medium): "A table remake resets the AUTOINCREMENT sequence to the largest remaining id, so ids of deleted rows are handed out again". Refuted: the proof fails as stated, but Django 6.1.3's `_remake_table` (sqlite3/schema.py, read with WebFetch) runs the same statements and never touches sqlite_sequence, and with sqlite3 3.54.0 Django's statements also move the sequence from 3 to 2. Keeping the sequence would be a deviation that design 3.5 does not list, and it would add statements that the parity oracle of design 8.4 compares; the remake doc (SchemaEditor+Remake.swift:15-22) and design 4.5 spell out this procedure, and no document promises to keep the sequence.

No finding went unreviewed.

## Coverage

What the finders and skeptics checked and found correct, condensed from their notes. Unless a line says otherwise, experiments ran on real in-memory databases with the system SQLite 3.54.0, under the default trait.

### Running migrations

- **Contract** (about 50 promises and entry points; 4 findings: F04, F06, F07, F25). Checked against design 2.4, 3.1, 3.4, 4.1, 4.2, 4.6-4.8, 7 and 8, Index.md (Interface in One Page, Dependencies, Running Migrations, SwiftUI, Boundary Protocols), CONTRIBUTING, the doc comments, and Django 6.1.3's executor.py, loader.py, migrate.py, utils.py and special.py, read with WebFetch. Found correct: the graph algorithms and their messages; the loader (replace_migration, all_replaced_applied, check_consistent_history, the NodeNotFoundError squash hint); the executor (migration_plan, migrate with the mixed-plan error and the empty-plan table rule, check_replacements, recursive record_migration, apply and unapply, detect_soft_applied for fake-initial); the history row written inside the atomic transaction; the texts, list and plan formats and the unknown-app and ambiguous-prefix errors of migrate, showmigrations and sqlmigrate; TopologicalSorter against CPython's graphlib; the order of observer events; MigrationRunner's phases, MigrationGate and MigrationList (their tests pass once F07 is fixed); migrating backwards to a replaced migration (as Django's test_migrate_backward_to_squashed_migration); no dependence on Set or Dictionary order and no trapping constructs.
- **Engine** (14 public entry points; 5 findings: F05, F22, F23, F24, F25). The 9 verbs (migrate all, migrate app/to/zero, plan, plan app, prune, status, show, showPlan, sql), the 3 modes (fake, fakeInitial, syncingUnmigrated), the router and the observers, with the executor, loader, graph and recorder invariants behind them, against Django 6.1.3's executor.py, loader.py, graph.py, recorder.py and migrate.py, read with WebFetch. They behaved like Django for forwards, backwards and mixed plans; squashes with none, some or all of the replaced migrations applied, a squash of a squash, going back to a replaced migration, cross-app dependencies and check_replacements recording; consistent-history and conflict checks, prefix ambiguity, cycle reports and deterministic order; atomic, non-atomic and Swift-code failures and V4 (the history row inside the transaction); fake runs, router skips, recorder formats, observer event order and output text. The recorder's case-sensitive lookup of the history table matches Django. With all five engine fixes, ZTronMigrationsTests ran 1160 tests with 2 failures, both in existing tests that encode the reported behaviour (MigrationRecorderTests.swift:54 for F24, MigrateVerbTests.swift:310 for F25).
- **Review.** Merged CR4 and ER5 (F25) and corrected no proof. With every fix of the area applied together, ZTronMigrationsTests ran 1165 tests (1154 and 11 proof tests) with the same 2 failures; with F07's fix the UI target ran to the end, 31 tests with 0 failures. Read migrate.py (the prune branch) with WebFetch.

### State, operations and the optimizer

- **Contract** (about 45 promises; 4 findings: F08, F09, F11, F26). Checked against design 3.2, 4.3, 4.4, 7 and 8 and Index.md "Declaring a Schema" and "Writing Migrations", with Django 6.1.3's models.py, fields.py and optimizer.py read with WebFetch. Found correct: describe, migrationNameFragment, stateForwards, databaseForwards/Backwards and reduce of every operation, including preserve_default in the AddField and AlterField reductions, ALTER_OPTION_KEYS, no references_model on index or constraint operations, and a case-sensitive references_field that covers generated expressions; the optimizer loop (right and left reduction) and the documented rename wrapper; renameModel and the rest of renameField (composite key members, together options, foreign key from-fields, index and unique fields, orderWithRespectTo, SQL column references); the relations cache (order-only differences); index naming; the Index.md examples, compiled in DocumentationExamplesTests; renaming to a name with `?` ends in a MigrationError, not a trap. Judged not defects: validate() accepts a rename to a name containing `?` (migrate then reports it cleanly); RunSwift.describe says "Raw Swift operation" (the deliberate rename); the default table name lower-cases the app label, as designed.
- **Engine** (5 findings: F08, F09, F10, F27, and EO5, rejected). Django read with WebFetch for FieldOperation.references_field, AddField.reduce, the optimizer loop, CreateModel.reduce and CompositePrimaryKey, the rest recalled. The incremental relations cache matched a full recompute on 3000 random operation sequences. Identifiers with quotes, spaces, dots, Unicode and keyword names worked forwards and backwards on populated databases, with integrity_check ok and the rows restored. Round trips held for RenameModel with a self foreign key; a composite key member renamed, moved to another column and retyped; unique; dbDefault expressions; a chain of renames with foreign keys; orderWithRespectTo; check, partial index, rename and unique_together together (only the column order changed, as in Django). AlterModelTable on a referenced table updates the foreign keys; splitSQLStatements handles comments, strings, triggers and blobs; empty collections cause no traps; the optimizer loop matches Django's. Not reported because Django does the same: AddField(preserveDefault: false) followed by AlterField loses the default; infinity and NaN defaults raise an error; an elidable RunSQL drops its state operations; a `?` in a name is refused.
- **Review.** Merged EO1 and CO4 (F09) and CO2 and EO3 (F08), and corrected the proofs of F08, F09, F26 and F27. Read models.py and composite.py verbatim with WebFetch, fields.py and state.py as summaries. Confirmed with sqlite3 3.54.0 that RENAME COLUMN keeps DESC, CAST AS TEXT and CASE ... END, that CAST(x AS "body") turns '007' into '7', and that PRIMARY KEY (a, a) makes only `a` unique.

### Schema editor and extensions

- **Contract** (about 45 promises; 4 findings: F03, F12, F13, F15). Checked against design 3.5, 4.5 and 4.11, Index.md "Indexes and Constraints", "Triggers and Views" and "Differences from Django" (Applying), the doc comments and the CONTRIBUTING rules, by experiment against the real module and the sqlite3 CLI; Django read only in part, through WebFetch summaries. Found correct: the editor session (pragmas restored on exit, a throwing body rolled back as V5 and V6 require, the foreign key check in the right order with the right message); binding checks in execute and the quoting of statements in collect mode; remakes (copy mapping, primary key handover, deferred SQL, the loss of index_together, all as in Django); the capture of dependent objects (case, brackets, transitive views, INSTEAD OF triggers, drop and recreate order) and requireNoRewrite for ASCII names; the statements chosen for addField, removeField, alterField, alterDbTable, the index and constraint operations and the together options, and _delete_composed_index; introspection and index-name digests; transitive remakes of related tables, as Django's recursive _related_non_m2m_objects; error messages; no dependence on Dictionary or Set order; identifiers always quoted, with `?` guards; extension validation, requireObject and routing; deferrable composite foreign keys; the STRICT version gate; the Index.md examples.
- **Engine** (6 findings: F01, F02, F03, F14, F15, and ES6, rejected). Django recalled, not fetched. Five remakes of populated tables (a self foreign key, unique, NOCASE collation, dbDefault, stored and virtual generated columns, a partial index, an expression index, a conditional unique, unique_together and a check) were compared with a fresh createModel of the final state: rows intact, foreign_key_check and integrity_check clean, and the SQL identical except that the altered column moves to the end, as in Django. A unique constraint over duplicates and a NOT NULL field without a default raised SQLite errors and left schema and rows unchanged. Table, column, trigger and view names with quotes, brackets, spaces and dots worked through remake, drop and recreate. Ordering is deterministic: dependents follow rowid and deferred SQL keeps its order.
- **Review.** Merged CS1 and ES3 (F03) and CS4 and ES5 (F15), and corrected the proofs of F01, F03, F12 and F15. Read Django's sqlite3/schema.py with WebFetch. Confirmed with sqlite3 3.54.0 that Django's remake sequence moves the AUTOINCREMENT sequence from 3 to 2, that an unquoted col·leccions in a trigger body is accepted, that DROP COLUMN "end" works next to a trigger, and that a single-quoted table name in a trigger body is accepted.

### Authoring

- **Contract** (about 45 promises, about 40 of which hold; 5 findings: F18, F21, F29, F31, F32). No Django source was available to this finder, so its Django references are recalled. Holds: the writer's round trip of chained source, the Migrations.swift index, --no-header and initial(); the naming and messages of makemigrations (plain, --empty, --merge, --update, --dry-run -v 3 with the full file), squashmigrations (--squashed-name, --no-optimize, replaces, the question loop) and optimizemigration (--check exit 1, "No optimizations possible."); the command line's exit codes and texts for --check, an unknown app (exit 2), an invalid --name, --empty without an app label, a not-null addition with --noinput (exit 3), an interactive quit (3), one-off defaults, "ignore for now", the NOT PROVIDED log at -v 0, --scriptable, -v 0 silence, an invalid -v and unrecognized arguments; the rehearsal (V11) with runSQL and separate operations; CONTRIBUTING's code rules (no fatalError, try!, as! or force unwraps in ZTronMigrationsAuthoring) and ordered iteration.
- **Engine** (6 findings: F16, F17, F19, F20, F28, F30). About 70 autodetector scenarios (renames, foreign key and constraint changes, generated columns, composite keys, triggers and views, cross-app cycles), each checked for convergence (a second run detects nothing), for equal PRAGMA output and sqlite_schema dumps between the history database and a fresh one, and with integrity_check and foreign_key_check; output independent of registration order; a squash of a migration that uses a wide range of features (runSQL with bindings, runSwift by name, separate operations, every constraint and index kind, comments, collation, generated and database defaults, triggers, views) written to disk, compiled with swiftc and reproducing the same state and database; optimizer soundness inside squash; replaces and dependency lists against Django 6.1.3; the questioner's decision logic.
- **Review.** No merges: each finding needs its own fix. Corrected the proofs of F17, F19 and F28, and lowered F18 and F19 from high to medium. The area's 11 proofs, with the corrected ones, gave "Executed 13 tests, with 20 failures". Read the Django modules named under F16-F20 and F28-F32 with WebFetch. The clashes with existing tests are noted under F17, F18, F19 and F31.

### Not run

- SwiftLint: not installed, and `make lint` would download it, so it was not run. The new test code was kept within the configured rules by hand (lines up to 150 characters, function bodies up to 60 lines, files up to 500 lines, no trailing whitespace); SwiftLint's own verdict is unknown.
- Design 8.2 performance (there is no `make perf` target and no performance test) and the design 8.4 parity oracle (there is no Documentation/Parity.md, Tests/Oracle or `make parity-check`).
- The SQLiteSwiftCSQLite trait, iOS and the simulator, and Linux.
- The interactive questioner on a real terminal, ANSI colours, `--traceback`, and the writer's file-system error paths.
- Concurrent use of one connection; client-defined custom operations.
- Triggers and views in the temp schema, renaming a composite primary key member through a remake, collect-mode output of remakes with dependents, introspection parity on unusual DDL (only read against Django's parser), and RunSQL statement splitting beyond the rename path.

### Observations, not reported as findings

- README says ZTronSQLiteSwift is expected at ../ZTronSQLiteSwift, but Package.swift uses the remote repository on branch `main`, and Package.resolved is gitignored, so builds are not pinned.
- The doc of `output(_:verbosity:)` says verbosity 0 prints nothing, but `plan()` prints at 0, as Django does.
- Design 4.7's pre- and post-migrate receivers get no alias, verbosity or StateSchema; no failing test can show an API shape.
- Wording in the authoring area that design 3.5 does not list: the interactive questioner says "on the field" for "models.py", "runSwift" for "RunPython" and "Please enter a value" for "Please enter some code"; parse errors name "argument -v" where argparse prints "-v/--verbosity"; "Created new squashed migration" prints a path relative to the file store where Django prints an absolute one.
- In the schema editor, low or the same as Django: a TEMP trigger on a main table is dropped by a remake; `dbDefault(Double.infinity)` fails CREATE TABLE with "not constant", because the SQLite fork's transcoder writes `(inf)` (Django writes DEFAULT inf, which stores the text 'inf'); adding a nullable stored generated column fails with "cannot add a STORED column"; hand-written indexes are lost by a remake; a case-only column rename together with another change is refused although it is safe.
- An unquoted trigger or view name with a middle dot is probably refused by createTrigger's mention check, for the same tokenizer reason as F15 (not proven).
- AlterField on a composite primary key appears to leave the old PRIMARY KEY in the database (seen by the engine finder for authoring, not proven).
- The baseline UI crash that F07 proves was also seen by the engine finders for running and for authoring, who did not report it.
