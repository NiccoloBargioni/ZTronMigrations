# Fix design for the 32 upheld findings of VERIFICATION_REPORT.md

Status: design, not yet implemented. Written 2026-11-27.

- **Reader:** an agent that implements the fixes. This file is meant to be enough on its own. Open a finding's section of the report only when a step here fails.
- **Scope:** design only. Nothing under `Sources/`, `Tests/`, `Documentation/` or the tooling was changed in this repository; the only new file is this one.
- **Input:** [VERIFICATION_REPORT.md](VERIFICATION_REPORT.md) (F01–F32, all upheld) and the 32 proofs in the three `Verification/` test folders.

| Source | Revision |
|---|---|
| ZTronMigrations | `624bbf2` (HEAD of `main`), with the uncommitted proofs `F01Tests`–`F32Tests` |
| ZTronSQLiteSwift (Swift module `SQLite`) | `d5b4f3c`, as Package.resolved pins it |
| SQLite | 3.54.0 (system, trait `SystemSQLite`) |
| Swift, platform | 6.4, macOS 27 arm64 |
| ZTRON_MIGRATIONS_DESIGN.md (ZTronDataModel) | not re-read; quoted through the report |

## 0. Summary

- Every one of the 32 findings has a fix here, a statement of exactly which inputs change, the test that fails before and passes after (its proof `F<NN>Tests`, unedited), and extra regression tests where the fix goes further than the proof.
- The fixes were **prototyped together** in a scratch copy of `624bbf2` (outside the repository) and measured. Every diff and test file in this document is copied by a script from that prototype, not retyped. Section 1 has the numbers.
- The work is cut into **55 work packages** of five minutes or less: one edit and one filtered test run each. They run in five stages with a full-suite checkpoint after each of the first four.
- Four fixes differ in kind from what the report suggested, because the suggested fix would have added a defect of its own. Each is explained in its section:
  - **F03, F14, F13:** which words of a trigger or view refer to a renamed or removed column is decided by SQLite itself, not by comparing spellings.
  - **F15:** the tokenizer reads Unicode scalars with SQLite's character classes, instead of adding one more case to the `Character` tests.
  - **F10:** the optimizer needs the block in both directions, and one existing test changes with it.
  - **F01:** `deleteModel` also takes the model's triggers out of the state.
- Seven existing tests change, because they pin the behaviour a finding reports (F07, F10, F17, F24, F25, F26, F31). No proof is edited.
- Seventeen design choices that the report left open are listed in section 3 with a default each, so nothing blocks the work. The owner can overrule any of them before its section is implemented.

## 1. Evidence

Every fix below carries the same label, so it is stated once here.

**[V] verified in a prototype.** All changes of section 5 and the four regression test files of section 9 were applied to a copy of `624bbf2` and run together:

| Check | Result |
|---|---|
| `swift build --build-tests -Xswiftc -warnings-as-errors` | `Build complete!`, no warning |
| ZTronMigrationsTests | 1222 tests, 0 failures: the 1154 baseline tests, 38 proof methods, 1 test more in `FieldTests` and 29 regression tests |
| ZTronMigrationsAuthoringTests | 370 tests, 0 failures: the 345 baseline tests, 16 proof methods and 9 regression tests |
| ZTronMigrationsUITests | 31 tests, 1 skipped, 0 failures: the 29 baseline tests and 2 proof methods; the skipped one is the child-only body of F07's proof |
| The 32 proofs `F<NN>Tests` | all pass, none edited |
| `make coverage` (gate: 97.5% per target, 90% per file) | exit 0. ZTronMigrations 99.74%, ZTronMigrationsUI 99.16%, no file under 90% |
| Authoring target, read separately with `llvm-cov` | 99.44% of 3933 lines; the lowest file is GeneratedColumnDependencies.swift with 94.83% |

For comparison, the report measured at `624bbf2`: ZTronMigrationsTests 1192 tests with 57 failures, ZTronMigrationsAuthoringTests 361 tests with 25 failures, and ZTronMigrationsUITests crashing with signal 11 after 11 tests.

What was **not** verified:

- **Lint.** `make lint` downloads SwiftLint, which was not done. The new code was checked by hand against `.swiftlint.yml`: no code line over 150 characters, no file over 500 lines, and the two functions that would have passed a cyclomatic complexity of 10 were split (`Model.validateParts`, `CommandLineParser.unabbreviated`). Gate G2 runs the real linter.
- **The second trait.** Everything ran under the default trait `SystemSQLite`. `SQLiteSwiftCSQLite` and `SQLCipher` were not built.
- **The prose of stage 5.** The documentation and doc-comment edits of section 6 are text and were not applied in the prototype, except F21's, which its proof compiles.

Facts about SQLite marked "checked" were run on 2026-11-27 against SQLite 3.54.0, with the `sqlite3` command line or through the fork's `Connection`.

## 2. Rules for the implementing agent

**Usage safeguards.** The audit that produced the report cost about 3.0M subagent tokens. This work should cost a small fraction of that.

- Work in **one session, in this checkout, in the order of section 4**. Do not start subagents, workflows or worktrees. Several fixes share a file, so parallel lanes would mostly produce conflicts.
- Run **only the filtered command** a work package names. Run the full suite only at the four checkpoints C1–C4. Run lint and coverage once each, at the end.
- Build once at the start, then use `--skip-build` only where a package says so. A plain `swift test --filter ...` rebuilds what changed, which is what you want after an edit.
- **Do not re-read** VERIFICATION_REPORT.md or the proofs in full. Line numbers in the diffs are for `624bbf2`; after earlier edits, find the place by the quoted text.
- If a package's "done when" fails **twice**, stop and report what you saw. Do not weaken a proof or a regression test to make it pass, and do not edit any `F<NN>Tests.swift`.
- **Do not commit** unless the user asks. The proofs are untracked files that fail until their fix lands, so a commit in the middle would break `make test` on `main`. If asked to commit, commit a whole stage after its checkpoint.

**Reading the diffs.** A diff shows the change of one finding against `624bbf2`. Lines marked `+` are added and lines marked `-` removed; apply them with the Edit tool. Four diffs carry a few lines that belong to a neighbouring finding in the same function (F23, F02, F14 and F08); each of them says which lines to leave out or are already there, and which package adds them.

**Filtered test command.** Every package uses this form and reads the last lines only:

```bash
swift test --filter '<regex>' 2>&1 | grep -E "error:|Executed" | cut -c1-300 | tail -n 8
```

"Red" means the named test fails for the stated reason. "Green" means the last `Executed` line says `0 failures`.

**Baseline (package S0.1, 3 minutes).** Before the first edit run:

```bash
swift build --build-tests 2>&1 | tail -n 1
```

```bash
swift test --skip-build --filter 'F[0-9]+Tests' 2>&1 | grep -E "Executed [0-9]+ tests" | sort -u
```

Done when the build ends with `Build complete!` and the three lines read `Executed 2 tests, with 1 test skipped and 1 failure`, `Executed 38 tests, with 57 failures` and `Executed 16 tests, with 25 failures`. If the numbers differ, stop: the checkout is not the one this design was written against.

## 3. Decisions taken in this design

Each row is a choice the report left open or that goes beyond its suggested fix. The default is what section 5 implements.

| # | Finding | Decision | Consequence |
|---|---|---|---|
| D1 | F01 | Undoing `deleteModel` creates the model's triggers again, and `deleteModel` takes them out of the state. The alternative, refusing `deleteModel` while a trigger exists, was not taken. | A history that writes `deleteTrigger` after the `deleteModel` of the trigger's table is now refused by `validate()`. Today it fails later, at `DROP TRIGGER` ("no such trigger"), so no history that migrates today stops migrating. |
| D2 | F03, F14, F13 | SQLite decides what refers to a renamed or removed column. The state asks an in-memory database that has the state's tables as stand-ins; the editor renames the column inside a savepoint and rolls it back. | The state layer opens a short-lived in-memory connection when a rename meets a state that has triggers or views. Without triggers and views nothing is opened. |
| D3 | F06 | All seven verbs validate first: `migrate`, `plan`, `prune`, `status`, `show`, `showPlan`, `sql`. | A broken migration set is now refused by `status` and the other reading verbs too. Every verb builds the state once more. |
| D4 | F08 | Django's constructor checks and messages are used as they are. | `Model.primaryKey("p")` with one member is refused ("CompositePrimaryKey must include at least two fields."). Today it creates a table with `PRIMARY KEY ("p")`. Use `Field.primaryKey()` for a single column. |
| D5 | F09 | A bare word that is an SQLite keyword is never renamed. | A column named like a keyword is renamed only where it is quoted. The DSL quotes every column, so only hand-written fragments such as `"desc <> ''"` are affected; see section 8. |
| D6 | F10 | A generated column counts as referring to every field of its model, and no field operation of that model changes places with it. | The optimizer merges a little less around generated columns. One existing assertion changes. |
| D7 | F17 | Django's order is derived in the default mode: `DeleteModel` waits for the removal of the foreign keys that point at the model. The alternative, rehearsing the unapply and refusing, was not taken. | Design 4.9 row 4 no longer holds and one existing test changes. The common single-app change keeps working without declarations. |
| D8 | F18 | The smallest fix: a rename of a key member is written as `RenameField` alone. | Django also writes an `AlterField(pk)` that does nothing in the database. Changing the members of a composite key still cannot be written; see section 8. |
| D9 | F19 | `makeMigrations` refuses, as Django stops, when a generated migration would depend on a swappable setting the migrator was not given. | No file is written. The migrator's own rule is unchanged. |
| D10 | F22 | Names are folded as SQLite folds them: ASCII letters only. | Django casefolds, so this becomes a listed difference from Django. |
| D11 | F23 | `migrate` returns what ran in the order it ran. The alternative, rewording the doc comment, was not taken. | `plan`, `willMigrate` and `didMigrate` keep plan order. |
| D12 | F24 | A view with the history table's name is not the history table. | `status` then reports nothing applied, and `migrate` throws `schemaMissing` before it runs anything. One existing test changes. |
| D13 | F25 | Django's behaviour: `prune` writes the two notices and returns `[]`. | The command line exits 0 instead of 1 in that case. One existing test and two doc passages change. |
| D14 | F26 | A foreign key clause written before `references(_:_:)` is kept. A field that has clauses and never gets `references` is reported by `validate()`. | Such a stray clause is silently ignored today; it becomes a `badMigration`. One existing test changes. |
| D15 | F31, F32 | Help and unknown commands are answered before parsing, as `ManagementUtility.execute` does. An ambiguous abbreviation lists its candidates sorted. | argparse lists candidates in declaration order, and Django adds "Did you mean ...?" to an unknown command; neither is reproduced. |
| D16 | F16 | A value type is recorded by its name with enclosing types and without its module. | The recorded name of nested and generic types changes (`Box<Int>` becomes `Box<Swift.Int>`). Nothing persists that name, and both sides of every comparison are computed the same way. |
| D17 | F04 | The `model_name` hint becomes the router's `model` argument and also stays in `hints`. | A router that reads `hints["model_name"]` itself keeps working. In Django the hint is taken out of the hints. |

**For the owner, outside this repository.** ZTRON_MIGRATIONS_DESIGN.md in ZTronDataModel describes behaviour that these fixes change: section 4.9 row 4 (D7), the "identifier token" wording of 4.5 V7 (D2), and the refusal of `prune` in 3.4 (D13). The implementing agent does not edit that file.

## 4. Order of work

Sequential. "Files" are the source files a stage edits, besides tests.

| Stage | Findings, in order | Files | Packages |
|---|---|---|---|
| 0 | baseline | none | S0.1 |
| 1 Running | F07, F04, F05, F06, F22, F23, F24, F25 | MigrationRouter, MigrationExecutor+Applying, MigrationExecutor+SoftApplied, MigrationRecorder, Migrator+Migrate, Migrator+Show, Migrator+SQL, Helpers | 9, then S1.T and **C1** |
| 2 Schema | F15, F02, F14, F13, F12, F03, F01 | SQLTokenizer, SchemaEditor+Remake, SchemaEditor+Dependents, SchemaEditor+Fields, ProjectState+Mutations, ProjectState+SchemaObjectRenames (new), ModelOptionOperations, ModelOperations, Triggers | 11, then S2.T and **C2** |
| 3 Operations | F27, F09, F10, F11, F08, F26 | SQLTokenizer, SQLFragment, FieldOperations, CreateModel+Reduce, Model, IndexOperations, ConstraintOperations, Field | 8, then S3.T and **C3** |
| 4 Authoring | F16, F28, F18, F17, F19, F20, F30, F29, F31, F32, F21 | Field+Constructors, SwiftSource, the autodetector, the four command files, README, Index.md | 12, then S4.T and **C4** |
| 5 Documentation | prose for F01, F03, F04, F06, F10, F11, F14, F17, F22, F25, F26, F31, F32 | Index.md, CHANGELOG.md, doc comments | D.1, D.2, D.3 |
| | final gates | none | G1, G2, G3 |

The order inside a stage matters in four places: F14 before F13 (F13 uses F14's helper), F03 before F01 (F01 restores the statements F03 keeps current), F08 before F26 (they share a function), and F07 first (it lets the UI target run at all).

**Checkpoint command** (C1–C4):

```bash
swift test 2>&1 | grep -E "error: -\[|Executed [0-9]{2,} tests|signal" | sed -E 's/.*-\[[A-Za-z]+\.([A-Za-z0-9]+) .*/\1/' | sort | uniq -c
```

Each checkpoint lists the classes that may still fail. Any other class in the output is a regression: stop and report.

| Checkpoint | Classes that may still fail |
|---|---|
| C1 | F01–F03, F08–F21, F26–F32 |
| C2 | F08–F11, F16–F21, F26–F32 |
| C3 | F16–F21, F28–F32 |
| C4 | none |

---

## 5. The fixes

Every section has the same parts. **Why it adds no defect** names exactly which inputs behave differently after the change. **Tests** names what fails before and passes after. The regression classes named there are in the files of section 9, which are added at the end of each stage, because several of them use functions the stage adds.

### Stage 1: running migrations

#### F07. Two UI tests close a window that releases itself

**Root cause.** `test_gate_migratesWhenItAppears` and `test_list_readsTheHistoryWhenItAppears` create an `NSWindow` in code and call `close()`. Such a window has `isReleasedWhenClosed == true`, so `close()` releases it and ARC releases it again.

**Fix.** Test code only.

```diff
--- a/Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift
+++ b/Tests/ZTronMigrationsUITests/MigrationRunnerTests.swift
@@ -255,6 +255,8 @@ class MigrationRunnerTests: XCTestCase {
         let database = DatabaseFile(opening: { try Connection() })
         let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.borderless],
                               backing: .buffered, defer: false)
+        // A window made in code releases itself on close() unless told otherwise; ARC releases it too.
+        window.isReleasedWhenClosed = false
         window.contentView = NSHostingView(rootView: MigrationGate(migrator, on: database) { Marker(text: "content") })
         window.orderFrontRegardless()
         defer { window.close() }
@@ -301,6 +303,7 @@ class MigrationRunnerTests: XCTestCase {
         let database = FlakyDatabase(failures: 0)
         let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480), styleMask: [.borderless],
                               backing: .buffered, defer: false)
+        window.isReleasedWhenClosed = false
         window.contentView = NSHostingView(rootView: MigrationList(migrator, on: database))
         window.orderFrontRegardless()
         defer { window.close() }
```

**Why it adds no defect.** No library file changes. The window is now released once, by ARC, when the test returns.

**Tests.** Fails before, passes after: `F07Tests`. With the fix the UI target runs to its end for the first time: 31 tests, 1 skipped (the child-only body of the proof), 0 failures.

**Work package.**
- **F07.1** Add the three lines. Run filter `'F07Tests|MigrationRunnerTests'`. Done when green.

#### F04. A `model_name` hint never reaches the router's `model` argument

**Root cause.** `RunSQL` and `RunSwift` call `MigrationRouting.allowMigrate(app:hints:)`, which hands `model: nil` to the routers. Django passes the hints as keyword arguments, so a `model_name` hint is the router's `model_name` parameter.

**Fix.**

```diff
--- a/Sources/ZTronMigrations/Core/MigrationRouter.swift
+++ b/Sources/ZTronMigrations/Core/MigrationRouter.swift
@@ -34,6 +34,8 @@ package struct MigrationRouting: Sendable {
 
     /// The first opinion among the routers, or `true` when none has one.
     package func allowMigrate(app: String, model: String? = nil, hints: [String: String] = [:]) -> Bool {
+        // Django passes the hints as keyword arguments, so a `model_name` hint is the model argument.
+        let model = model ?? hints["model_name"]
         for router in routers {
             if let allowed = router.allowMigrate(database: alias, app: app, model: model, hints: hints) {
                 return allowed
```

**Why it adds no defect.**
- The only calls that change are those with `model == nil` and a `model_name` hint. Those are the `runSQL` and `runSwift` operations that carry the hint.
- `allowMigrateModel` and `detectSoftApplied` always pass a model, and an explicit model wins, so they are unchanged.
- `hints` is passed on untouched (D17). A router that ignores `model`, or reads the hint itself, decides as before.

**Tests.** Fails before, passes after: `F04Tests` (2 tests). Regression: `RunningRegressionTests.test_anExplicitModel_winsOverTheHint_andTheHintStaysAHint`.

**Work package.**
- **F04.1** Add the two lines. Run filter `'F04Tests|MigrationRouter|SpecialOperations'`. Done when green.

#### F05. `fakeInitial()` applies a migration on top of its own after-state

**Root cause.** `applyMigration` takes the state `detectSoftApplied` returns before it looks at `applied`. When the migration is an initial one but nothing it creates was found, that state is the after-state, and the migration is then run on it. `addView` and `addTrigger` throw on the duplicate.

**Fix.**

```diff
--- a/Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift
+++ b/Sources/ZTronMigrations/Core/MigrationExecutor+Applying.swift
@@ -99,8 +99,10 @@ extension MigrationExecutor {
             if fakeInitial {
                 // Test to see if this is an already-applied initial migration.
                 let (applied, after) = try detectSoftApplied(state, migration)
-                state = after ?? state
                 if applied {
+                    // Only a migration that counts as applied continues from its own after-state:
+                    // one that still has to run must start from the state before it.
+                    state = after ?? state
                     fake = true
                 }
             }
```

**Why it adds no defect.** `detectSoftApplied` has three outcomes:
- `applied == true`: the after-state is taken and the migration is faked, as before.
- `applied == false` from one of the early returns: the returned state is the state that was passed in, so `after ?? state` was already a no-op.
- `applied == false` from the last return: this is the only path that changes. The migration now runs from the state before it, which is what `migrate()` without the mode does.

**Tests.** Fails before, passes after: `F05Tests` (2 tests). The existing `MigrationExecutorTests` (which call `detectSoftApplied` directly) and `MigrateGuaranteeTests` cover the unchanged paths.

**Work package.**
- **F05.1** Move the assignment. Run filter `'F05Tests|MigrationExecutorTests|MigrateGuarantee'`. Done when green.

#### F06. `migrate` and `plan` skip the check `validate()` runs

**Root cause.** `validate()` builds the whole project state, and no verb calls it. `migrate` meets the mistake only when it reaches the broken migration, after it applied the ones before.

**Fix.** `try validate()` becomes the first statement of the five functions behind the seven verbs (D3). Two of them are in Migrator+Migrate.swift:

- In `performMigrate(_:app:name:planOnly:)`, insert `try validate()` before `let stopwatch = Stopwatch(now)`. (The diff of F23 shows this line as part of its hunk.)
- In `performPrune(_:_:)`:

```diff
--- a/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
+++ b/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
@@ -223,6 +235,7 @@ extension Migrator {
 
     /// Deletes the history rows of an app's migrations that are no longer registered.
     func performPrune(_ db: Connection, _ app: String) throws -> [MigrationKey] {
+        try validate()
         let executor = try MigrationExecutor(self, connection: db)
         try checkHistory(executor, db)
         _ = try resolveTargets(executor, app: app, name: nil)
```

The other three:

```diff
--- a/Sources/ZTronMigrations/Commands/Migrator+Show.swift
+++ b/Sources/ZTronMigrations/Commands/Migrator+Show.swift
@@ -17,6 +17,7 @@ extension Migrator {
     /// Every migration of the named apps (or of every app with migrations, in alphabetical order)
     /// from oldest to newest, with its applied state.
     func listStatuses(_ db: Connection, _ apps: [String]) throws -> [(app: String, statuses: [MigrationStatus])] {
+        try validate()
         // Load migrations from disk/DB.
         let recorder = MigrationRecorder(db, table: historyTableName, now: now)
         let loader = try MigrationLoader(self, connection: db, recorder: recorder, ignoreNoMigrations: true)
@@ -79,6 +80,7 @@ extension Migrator {
     /// The text of `showmigrations --plan`: all known migrations, or those the named apps need, in
     /// the order they will be applied.
     package func planText(_ db: Connection, _ apps: [String]) throws -> String {
+        try validate()
         // Load migrations from disk/DB.
         let loader = try MigrationLoader(self, connection: db)
         let graph = loader.graph
```

```diff
--- a/Sources/ZTronMigrations/Commands/Migrator+SQL.swift
+++ b/Sources/ZTronMigrations/Commands/Migrator+SQL.swift
@@ -4,6 +4,7 @@ extension Migrator {
     // Django: django.core.management.commands.sqlmigrate.Command.handle
     /// The SQL a migration runs, without running it.
     func sqlText(_ db: Connection, _ app: String, _ name: String, backwards: Bool) throws -> String {
+        try validate()
         // Load up a loader to get all the migration data, but don't replace migrations.
         let loader = try MigrationLoader(self, connection: db, replaceMigrations: false)
         // Resolve the arguments into a migration.
```

**Why it adds no defect.**
- For a migrator whose `validate()` passes, the only change is one more state build per verb. The core target ran in 28.6 s at `624bbf2` (the report) and in 28.0 and 28.2 s with every fix applied, on an idle machine.
- For a migrator whose `validate()` throws, every verb now throws that error before it touches the database. `migrate` threw the same error before, but later. `plan`, `status`, `show`, `showPlan`, `sql` and `prune` returned; refusing is what the doc comment of `validate()` promises ("Every verb performs the same checks before it touches a database").
- `validate()` loads the graph without a connection, so a squash counts as replacing its migrations. A set whose squash migration is broken while the migrations it replaces are fine is now refused even on a database that still uses the replaced ones. That set is a declaration mistake.

**Tests.** Fails before, passes after: `F06Tests` (2 tests). Regression: `RunningRegressionTests.test_everyVerb_reportsWhatValidateReports` covers `status`, `show`, `showPlan`, `sql`, `prune` and the targeted `migrate`.

**Work packages.**
- **F06.1** Add the line to `performMigrate` and `performPrune`. Run filter `'F06Tests|MigrateVerbTests'`. Done when green.
- **F06.2** Add the line to `listStatuses`, `planText` and `sqlText`. Run filter `'ShowAndSQLVerbTests|DocumentationExamples|MigrationGate|MigrationList'`. Done when green.

#### F22. `fakeInitial()` folds names with Unicode rules

**Root cause.** `detectSoftApplied` compares table and column names after `lowercased()`. SQLite ignores case for the letters A to Z only, so `ÄRGER` and `ärger` are two tables.

**Fix.** A helper that folds as SQLite does, used in the four comparisons.

```diff
--- a/Sources/ZTronMigrations/Helpers.swift
+++ b/Sources/ZTronMigrations/Helpers.swift
@@ -58,6 +58,14 @@ package func quoteValue(_ value: Binding?) -> String? {
 // MARK: - Python semantics
 
 /// `str < str` in Python: by code point, not by Unicode collation.
+extension String {
+    /// The string as SQLite folds a name to compare it: the letters `A` to `Z` in lower case and every
+    /// other character unchanged. SQLite ignores case in the ASCII range only, so `Ä` and `ä` differ.
+    package var sqliteFolded: String {
+        String(decoding: utf8.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }, as: UTF8.self)
+    }
+}
+
 package func pythonLess(_ lhs: String, _ rhs: String) -> Bool {
     lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars)
 }
```

```diff
--- a/Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift
+++ b/Sources/ZTronMigrations/Core/MigrationExecutor+SoftApplied.swift
@@ -25,8 +25,8 @@ extension MigrationExecutor {
         let afterState = try projectState.map { try migration.mutateState($0) }
             ?? loader.projectState(nodes: [migration.key], atEnd: true)
         let introspection = Introspection(connection)
-        // SQLite ignores the case of table names.
-        let existingTables = Set(try introspection.tableNames().map { $0.lowercased() })
+        // SQLite ignores the case of table names, for the letters A to Z only.
+        let existingTables = Set(try introspection.tableNames().map(\.sqliteFolded))
         var foundCreateModel = false
         var foundAddField = false
         // Make sure all create model and add field operations are done.
@@ -35,7 +35,7 @@ extension MigrationExecutor {
                 guard let model = try detectable(operation.model.name, of: migration, in: afterState) else {
                     continue
                 }
-                if !existingTables.contains(model.tableName.lowercased()) {
+                if !existingTables.contains(model.tableName.sqliteFolded) {
                     return (false, projectState)
                 }
                 foundCreateModel = true
@@ -44,8 +44,8 @@ extension MigrationExecutor {
                     continue
                 }
                 let column = model.effectiveFields[operation.name]?.column(named: operation.name) ?? operation.name
-                let columns = try introspection.columnNames(table: model.tableName).map { $0.lowercased() }
-                if !columns.contains(column.lowercased()) {
+                let columns = try introspection.columnNames(table: model.tableName).map(\.sqliteFolded)
+                if !columns.contains(column.sqliteFolded) {
                     return (false, projectState)
                 }
                 foundAddField = true
```

**Why it adds no defect.**
- For a name made of ASCII characters, `sqliteFolded` and `lowercased()` give the same string.
- For other names the new comparison is stricter, never looser: two names that are equal after ASCII folding are also equal after Unicode lowercasing. So no migration that ran before is now taken for applied; the reverse happens only for names SQLite itself keeps apart, which is the finding.
- Only `detectSoftApplied` changes. The other uses of `lowercased()` on names are listed in section 8.

**Tests.** Fails before, passes after: `F22Tests`. Regression: `RunningRegressionTests.test_sqliteFolded_foldsTheLettersAToZOnly`.

**Work package.**
- **F22.1** Add the helper and use it in the four places. Run filter `'F22Tests|MigrationExecutorTests|MigrateGuarantee'`. Done when green.

#### F23. `migrate` returns the plan, not what ran

**Root cause.** `performMigrate` returns the plan's steps. The executor applies a forwards plan in the order of the full plan, as Django does, which differs when a target's dependencies cross apps.

**Fix.** The steps are collected from the executor's own success events (D11). The line `try validate()` in this hunk is F06's and is already there.

```diff
--- a/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
+++ b/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
@@ -13,10 +13,22 @@ extension Migrator {
     ///   - app: The app to migrate, or `nil` for every app.
     ///   - name: The migration to end at, a prefix of it, or `zero`; `nil` for the latest.
     ///   - planOnly: `true` to stop after planning, as `migrate --plan`.
-    /// - Returns: The steps of the plan.
+    /// - Returns: With `planOnly` the steps of the plan, in plan order; otherwise the steps that ran, in
+    ///   the order they ran. The executor applies a forwards plan in the order of the full plan, as
+    ///   Django does, which can differ from plan order when a target's dependencies cross apps.
     func performMigrate(_ db: Connection, app: String?, name: String?, planOnly: Bool) throws -> [MigrationStep] {
+        try validate()
         let stopwatch = Stopwatch(now)
+        var ran = [MigrationStep]()
         let executor = try MigrationExecutor(self, connection: db) { [self] event in
+            switch event {
+            case .applySuccess(let migration, _):
+                ran.append(MigrationStep(migration.key, backwards: false))
+            case .unapplySuccess(let migration, _):
+                ran.append(MigrationStep(migration.key, backwards: true))
+            default:
+                break
+            }
             report(event, stopwatch)
         }
         try checkHistory(executor, db)
@@ -54,7 +66,7 @@ extension Migrator {
             write("Running post-migrate handlers for application \(registered.label)", at: 2)
             notify(.didMigrate(app: registered.label, plan: steps))
         }
-        return steps
+        return ran
     }
 
     /// Fails if a migration is applied before its dependencies, or if an app has several leaves.
```

**Why it adds no defect.**
- The returned steps are the same set as before. Every key of a plan is a node of the graph, the full plan covers every node, and `migrateAllForwards` and `migrateAllBackwards` apply or unapply exactly the plan's members.
- The order changes only for a forwards plan whose order differs from the full plan's. A backwards plan runs in plan order, so its result is unchanged.
- A faked step fires the same success event, so it is returned as before. When a step throws, `migrate` throws and returns nothing, as before.
- `plan(...)` returns before anything runs and still returns plan order; `willMigrate` and `didMigrate` still carry the plan.
- The closure is the executor's progress callback, which is not `@Sendable` and is called on the calling thread, so capturing the local array is legal in Swift 6 mode. It compiled with warnings as errors.

**Tests.** Fails before, passes after: `F23Tests`. The existing `MigrateVerbTests`, `MigrationObserver` tests and `MigrateGuaranteeTests` pin the unchanged cases.

**Work package.**
- **F23.1** Apply the two hunks. Run filter `'F23Tests|MigrateVerbTests|MigrateGuarantee|Observer'`. Done when green.

#### F24. A view with the history table's name counts as the history table

**Root cause.** `MigrationRecorder.hasTable` accepts a `sqlite_master` entry of type `view`. Django's `table_names()` leaves views out.

**Fix.**

```diff
--- a/Sources/ZTronMigrations/Core/MigrationRecorder.swift
+++ b/Sources/ZTronMigrations/Core/MigrationRecorder.swift
@@ -58,7 +58,7 @@ package final class MigrationRecorder {
         }
         let query = Table("sqlite_master")
             .select(Self.name)
-            .filter(["table", "view"].contains(Self.type) && Self.name == tableName)
+            .filter(Self.type == "table" && Self.name == tableName)
         tableConfirmed = try connection.pluck(query) != nil
         return tableConfirmed
     }
```

The existing test that pins the old answer changes with it:

```diff
--- a/Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift
+++ b/Tests/ZTronMigrationsTests/Core/MigrationRecorderTests.swift
@@ -49,9 +49,9 @@ class MigrationRecorderTests: MigrationTestCase {
         XCTAssertEqual(2, readStatements.count)
         try db.run(recorder.createTableSQL)
         XCTAssertTrue(try recorder.hasTable())
-        // A view of that name counts, as it does for Django's table_names().
+        // A view of that name does not count: Django's table_names() leaves views out.
         try db.run("CREATE VIEW history AS SELECT 1 AS app, 2 AS name, 3 AS applied")
-        XCTAssertTrue(try makeRecorder(table: "history").hasTable())
+        XCTAssertFalse(try makeRecorder(table: "history").hasTable())
         XCTAssertFalse(try makeRecorder(table: "ZTRON_MIGRATIONS").hasTable())
     }
 
```

**Why it adds no defect.**
- Only a database that has a *view* named like the history table behaves differently (D12).
- There `migrate` now reaches `ensureSchema`, whose `CREATE TABLE` fails because the name is taken, and throws `schemaMissing` before any migration runs. Before, a non-atomic migration ran and then could not be recorded.
- `appliedMigrations()` already returns nothing when there is no table, so `status` reports every migration pending instead of reading rows out of the view.

**Tests.** Fails before, passes after: `F24Tests`. Regression: `RunningRegressionTests.test_aViewWithTheHistoryTablesName_readsAsNoHistory_andCannotBecomeOne`.

**Work package.**
- **F24.1** Change the filter and the existing test. Run filter `'F24Tests|MigrationRecorderTests'`. Done when green.

#### F25. `prune` throws where Django writes two notices and returns

**Root cause.** `performPrune` throws `MigrationError.command` when a registered squash still replaces a migration to prune.

**Fix.**

```diff
--- a/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
+++ b/Sources/ZTronMigrations/Commands/Migrator+Migrate.swift
@@ -233,13 +246,15 @@ extension Migrator {
             loader.replacements[key]?.replaces.contains { toPrune.contains($0) } ?? false
         }
         guard blocked.isEmpty else {
-            throw MigrationError.command(
-                "Cannot use --prune because the following squashed migrations have their 'replaces' attributes " +
-                    "and may not be recorded as applied:\n" +
-                    blocked.map { "    \($0)" }.joined(separator: "\n") +
-                    "\nRe-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in " +
-                    "their Migration classes."
-            )
+            // Django writes the two notices at every verbosity, prunes nothing and returns.
+            write("  Cannot use --prune because the following squashed migrations have their 'replaces' attributes " +
+                  "and may not be recorded as applied:", .notice, at: 0)
+            for key in blocked {
+                write("    \(key)", at: 0)
+            }
+            write("  Re-run 'migrate' if they are not marked as applied, and remove 'replaces' attributes in " +
+                  "their Migration classes.", .notice, at: 0)
+            return []
         }
         for key in toPrune {
             write("  Pruning \(key)", .label, terminator: "")
```

The existing test that pins the refusal changes with it. Also rename it to `test_prune_prunesNothingWhileASquashStillListsThePrunedMigrations`.

```diff
--- a/Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift
+++ b/Tests/ZTronMigrationsTests/Commands/MigrateVerbTests.swift
@@ -307,11 +307,7 @@ class MigrateVerbTests: MigrationTestCase {
         let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
             .replacing("0001_initial", "0002_second")
             .createModel(Library.author))
-        assertThrows(
-            "Cannot use --prune because the following squashed migrations have their 'replaces' attributes and may " +
-                "not be recorded as applied:\n    migrations.0001_squashed_0002_second\nRe-run 'migrate' if they are " +
-                "not marked as applied, and remove 'replaces' attributes in their Migration classes.",
-            try squashed.prune(db, "migrations")
-        )
+        XCTAssertEqual([], try squashed.prune(db, "migrations"))
+        XCTAssertEqual(["migrations.0001_initial", "migrations.0002_second"], try history())
     }
 }
```

**Why it adds no defect.**
- Only the blocked case changes: it returns `[]` and deletes nothing, where it threw and deleted nothing (D13).
- The notices are written at verbosity 0 and above, as Django writes them outside its `verbosity > 0` tests. The heading "Pruning migrations:" keeps its level.
- The command line calls `migrator.prune` and then returns 0, so it exits 0 here instead of printing `CommandError:` and exiting 1. That is `manage.py`'s behaviour.

**Tests.** Fails before, passes after: `F25Tests` (exact text). Regression: `RunningRegressionTests.test_pruneBlockedByASquash_writesItsNoticesAtVerbosityZero`.

**Work package.**
- **F25.1** Apply the hunk and change the existing test. Run filter `'F25Tests|MigrateVerbTests'`. Done when green.

#### End of stage 1

- **S1.T** Add `Tests/ZTronMigrationsTests/Verification/RunningRegressionTests.swift` from section 9.1. Run filter `RunningRegressionTests`. Done when green (5 tests).
- **C1** Run the checkpoint command of section 4.

### Stage 2: the schema editor, triggers and views

#### F15. The identifier scan splits a name at a non-ASCII character that is not a letter

**Root cause.** `SQLTokenizer` walks `Character`s and asks Unicode what they are (`isLetter`, `isNumber`, `isWhitespace`). SQLite walks bytes: only the ASCII space characters separate tokens, only `0` to `9` start a number, and every byte above 0x7F is part of an identifier (tokenize.c, checked with `col·leccions`). So `·`, `€`, an emoji, a no-break space or an Arabic digit end a word here and not there.

**Fix.** The tokenizer reads Unicode scalars with SQLite's classes. The report's one-line fix (`!character.isASCII` in `isWordStart`) leaves two gaps open, because `isWhitespace` and `isNumber` are tested first: a no-break space would still split a name, and a name that starts with a non-ASCII digit would still be a number. Reading scalars also sees a quote that is followed by a combining mark, which is one `Character` that is not equal to the quote.

```diff
--- a/Sources/ZTronMigrations/Core/SQLTokenizer.swift
+++ b/Sources/ZTronMigrations/Core/SQLTokenizer.swift
@@ -29,10 +29,18 @@ package struct SQLToken: Equatable, Sendable {
         case .word:
             return text.lowercased()
         case .identifier:
-            guard let open = text.first else { return nil }
-            let close: Character = open == "[" ? "]" : open
-            let inner = text.dropFirst().dropLast()
-            return inner.replacingOccurrences(of: "\(close)\(close)", with: "\(close)").lowercased()
+            // By scalar: a quote followed by a combining mark is still a quote for SQLite.
+            let scalars = Array(text.unicodeScalars)
+            guard let open = scalars.first else { return nil }
+            let close: Unicode.Scalar = open == "[" ? "]" : open
+            var inner = String.UnicodeScalarView()
+            var index = 1
+            while index < scalars.count - 1 {
+                inner.append(scalars[index])
+                // A doubled closing quote stands for one.
+                index += scalars[index] == close && index + 1 < scalars.count - 1 && scalars[index + 1] == close ? 2 : 1
+            }
+            return String(inner).lowercased()
         default:
             return nil
         }
@@ -44,34 +52,40 @@ package struct SQLToken: Equatable, Sendable {
 /// It has four users: the scan for identifiers that decides which triggers and views depend on a
 /// table, comment stripping and statement splitting for `runSQL`, and placeholder substitution when
 /// SQL is collected instead of executed.
+///
+/// It reads Unicode scalars with SQLite's character classes (tokenize.c): only the ASCII space
+/// characters separate tokens, only `0` to `9` start a number, and every character outside ASCII is
+/// part of an identifier, whatever Unicode calls it. `col·leccions` is one name, as it is for SQLite.
 package enum SQLTokenizer {
     package static func tokens(_ sql: String) -> [SQLToken] {
-        let characters = Array(sql)
+        let scalars = Array(sql.unicodeScalars)
         var tokens = [SQLToken]()
         var index = 0
-        while index < characters.count {
+        while index < scalars.count {
             let start = index
-            let kind = scan(characters, &index)
-            tokens.append(SQLToken(kind: kind, text: String(characters[start..<index])))
+            let kind = scan(scalars, &index)
+            var text = String.UnicodeScalarView()
+            text.append(contentsOf: scalars[start..<index])
+            tokens.append(SQLToken(kind: kind, text: String(text)))
         }
         return tokens
     }
 
-    private static func scan(_ characters: [Character], _ index: inout Int) -> SQLToken.Kind {
-        let character = characters[index]
-        let next = index + 1 < characters.count ? characters[index + 1] : nil
-        if character.isWhitespace {
-            advance(characters, &index) { $0.isWhitespace }
+    private static func scan(_ scalars: [Unicode.Scalar], _ index: inout Int) -> SQLToken.Kind {
+        let scalar = scalars[index]
+        let next = index + 1 < scalars.count ? scalars[index + 1] : nil
+        if isSpace(scalar) {
+            advance(scalars, &index) { isSpace($0) }
             return .whitespace
         }
-        if character == "-", next == "-" {
-            advance(characters, &index) { !$0.isNewline }
+        if scalar == "-", next == "-" {
+            advance(scalars, &index) { !isNewline($0) }
             return .comment
         }
-        if character == "/", next == "*" {
+        if scalar == "/", next == "*" {
             index += 2
-            while index < characters.count {
-                if characters[index] == "*", index + 1 < characters.count, characters[index + 1] == "/" {
+            while index < scalars.count {
+                if scalars[index] == "*", index + 1 < scalars.count, scalars[index + 1] == "/" {
                     index += 2
                     break
                 }
@@ -79,73 +93,93 @@ package enum SQLTokenizer {
             }
             return .comment
         }
-        if character == "'" || ((character == "x" || character == "X") && next == "'") {
-            index += character == "'" ? 0 : 1
-            quoted(characters, &index, closing: "'")
+        if scalar == "'" || ((scalar == "x" || scalar == "X") && next == "'") {
+            index += scalar == "'" ? 0 : 1
+            quoted(scalars, &index, closing: "'")
             return .string
         }
-        if character == "\"" || character == "`" {
-            quoted(characters, &index, closing: character)
+        if scalar == "\"" || scalar == "`" {
+            quoted(scalars, &index, closing: scalar)
             return .identifier
         }
-        if character == "[" {
-            advance(characters, &index) { $0 != "]" }
-            index = min(index + 1, characters.count)
+        if scalar == "[" {
+            advance(scalars, &index) { $0 != "]" }
+            index = min(index + 1, scalars.count)
             return .identifier
         }
-        return scanUnquoted(characters, &index, character, next)
+        return scanUnquoted(scalars, &index, scalar, next)
     }
 
-    private static func scanUnquoted(_ characters: [Character], _ index: inout Int, _ character: Character,
-                                     _ next: Character?) -> SQLToken.Kind {
-        if character.isNumber || (character == "." && next?.isNumber == true) {
+    private static func scanUnquoted(_ scalars: [Unicode.Scalar], _ index: inout Int, _ scalar: Unicode.Scalar,
+                                     _ next: Unicode.Scalar?) -> SQLToken.Kind {
+        if isDigit(scalar) || (scalar == "." && next.map(isDigit) == true) {
             index += 1
-            while index < characters.count {
-                let current = characters[index]
-                let exponentSign = (current == "+" || current == "-") && "eE".contains(characters[index - 1])
-                guard current.isLetter || current.isNumber || current == "." || exponentSign else { break }
+            while index < scalars.count {
+                let current = scalars[index]
+                let previous = scalars[index - 1]
+                let exponentSign = (current == "+" || current == "-") && (previous == "e" || previous == "E")
+                guard isWordStart(current) && current != "_" || isDigit(current) || current == "." || exponentSign else {
+                    break
+                }
                 index += 1
             }
             return .number
         }
-        if isWordStart(character) {
-            advance(characters, &index) { isWordPart($0) }
+        if isWordStart(scalar) {
+            advance(scalars, &index) { isWordPart($0) }
             return .word
         }
-        if character == "?" {
+        if scalar == "?" {
             index += 1
-            advance(characters, &index) { $0.isNumber }
+            advance(scalars, &index) { isDigit($0) }
             return .parameter
         }
-        if ":@$".contains(character), let next, isWordStart(next) {
+        if scalar == ":" || scalar == "@" || scalar == "$", let next, isWordStart(next) {
             index += 1
-            advance(characters, &index) { isWordPart($0) }
+            advance(scalars, &index) { isWordPart($0) }
             return .parameter
         }
         index += 1
         return .punctuation
     }
 
-    private static func isWordStart(_ character: Character) -> Bool {
-        character.isLetter || character == "_"
+    /// SQLite's `sqlite3Isspace`: the space and the five ASCII control characters from tab to return.
+    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
+        scalar == " " || (0x09...0x0D).contains(scalar.value)
+    }
+
+    /// What ends a `--` comment: the line breaks `Character.isNewline` knows, as before.
+    private static func isNewline(_ scalar: Unicode.Scalar) -> Bool {
+        (0x0A...0x0D).contains(scalar.value) || scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029
+    }
+
+    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
+        (0x30...0x39).contains(scalar.value)
+    }
+
+    /// A letter of the ASCII alphabet, `_`, or any character outside ASCII: SQLite's `IdChar` without
+    /// the digits and `$`.
+    private static func isWordStart(_ scalar: Unicode.Scalar) -> Bool {
+        let value = scalar.value | 0x20
+        return (0x61...0x7A).contains(value) && scalar.value < 0x80 || scalar == "_" || scalar.value >= 0x80
     }
 
-    private static func isWordPart(_ character: Character) -> Bool {
-        character.isLetter || character.isNumber || character == "_" || character == "$"
+    private static func isWordPart(_ scalar: Unicode.Scalar) -> Bool {
+        isWordStart(scalar) || isDigit(scalar) || scalar == "$"
     }
 
-    private static func advance(_ characters: [Character], _ index: inout Int, while condition: (Character) -> Bool) {
-        while index < characters.count, condition(characters[index]) {
+    private static func advance(_ scalars: [Unicode.Scalar], _ index: inout Int, while condition: (Unicode.Scalar) -> Bool) {
+        while index < scalars.count, condition(scalars[index]) {
             index += 1
         }
     }
 
     /// Consumes a quoted run that starts at `index`, where a doubled closing quote is an escape.
-    private static func quoted(_ characters: [Character], _ index: inout Int, closing: Character) {
+    private static func quoted(_ scalars: [Unicode.Scalar], _ index: inout Int, closing: Unicode.Scalar) {
         index += 1
-        while index < characters.count {
-            if characters[index] == closing {
-                if index + 1 < characters.count, characters[index + 1] == closing {
+        while index < scalars.count {
+            if scalars[index] == closing {
+                if index + 1 < scalars.count, scalars[index + 1] == closing {
                     index += 2
                     continue
                 }
```

**Why it adds no defect.**
- **A statement of ASCII characters gives the same tokens as before.** For ASCII, `isSpace` is `Character.isWhitespace` (space and U+0009 to U+000D), `isDigit` is `isNumber`, the letters are the same, and a `\r\n` pair, which was one whitespace `Character`, is now two whitespace scalars inside the same token. All tests of `SQLTokenizerTests`, `DeferredStatementTests`, `SpecialOperations*Tests` and the soundness tests pass unchanged.
- **What ends a `--` comment is unchanged** on purpose (`isNewline` lists the same line breaks `Character.isNewline` knows), so scripts are split as before.
- **Outside ASCII the tokens now match SQLite's.** A word can only grow (it absorbs neighbours SQLite also reads as part of the name), and a quoted run can only end where SQLite ends it. A name that was found before and is not found now was never a reference for SQLite: in `x·name`, SQLite reads one identifier.
- **`SQLToken.name` is unchanged** for every token the old tokenizer produced. It drops the first and the last scalar and reads a doubled closing quote as one, as before.

**Tests.** Fails before, passes after: `F15Tests` (3 tests). Regression: `F15RegressionTests` (3 tests), which pins a mixed ASCII statement token by token.

**Work packages.**
- **F15.1** Replace the body of `SQLToken.name` (hunk 1). Run filter `'SQLTokenizerTests|IntrospectionTests'`. Done when green: the old tokenizer still feeds it.
- **F15.2** Replace `SQLTokenizer` from its doc comment to its closing brace (hunks 2 and 3). Run filter `'F15Tests|SQLTokenizerTests|DeferredStatement|SpecialOperations|SchemaEditorRemake|SQLColumnReference'`. Done when green.

#### F02. A remake that drops the automatic `id` does not count it as removed

**Root cause.** `remakeTable` builds the list of columns that stop existing from the renamed fields and the deleted field. The automatic key, which `remakeBody` drops when another field becomes the primary key, is not in it.

**Fix.** The list is computed: the columns of the old table that the new table does not have. Write the call as `requireNoRewrite(of: captured, for: gone)` for now; F14.1 adds `, in: table`.

```diff
--- a/Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift
+++ b/Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift
@@ -43,17 +43,19 @@ extension SchemaEditor {
         let resolution = Self.replacing(remade, in: state)
         var renamed = remade
         renamed.dbTable = "new__" + Self.stripQuotes(table)
+        // A table left without a primary key gets the automatic one, as a Django model would, unless
+        // that very column is the one being removed.
+        let newFields = deleting == "id" ? fields : remade.effectiveFields
         // The columns that stop existing: a trigger or view that mentions one cannot be put back.
-        var gone = altering.filter { $0.old.column(named: $0.oldName) != $0.new.column(named: $0.newName) }
-            .map { $0.old.column(named: $0.oldName) }
-        if let deleting, let field = model.effectiveFields[deleting], field.isConcrete {
-            gone.append(field.column(named: deleting))
-        }
+        // They are the columns of the old table the new one does not have, whatever removed them:
+        // a rename, a removal, or the automatic key making way for another primary key.
+        let kept = Set(newFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) })
+        let gone = model.effectiveFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) }
+            .filter { !kept.contains($0) }
         let captured = try dependents(of: table)
-        try requireNoRewrite(of: captured, for: gone)
-        // Create a new table with the updated schema. A table left without a primary key gets the
-        // automatic one, as a Django model would, unless that very column is the one being removed.
-        try createTable(renamed, fields: deleting == "id" ? fields : remade.effectiveFields, in: resolution)
+        try requireNoRewrite(of: captured, for: gone, in: table)
+        // Create a new table with the updated schema.
+        try createTable(renamed, fields: newFields, in: resolution)
         // Copy data from the old table into the new table.
         let copy = Table(renamed.tableName).insert(columns: mapping.map { column($0.column) },
                                                    Table(table).select(mapping.map { $0.source }))
```

**Why it adds no defect.**
- The new list contains the old one: a renamed column and a deleted column are columns of the old table that the new table lacks. `remakeTable` is called with at most one altered field, so a renamed column's old name cannot be taken by another field of the same remake.
- The only addition is the automatic key when it is dropped. So the only remakes that behave differently are those that drop it, and they are refused only when a trigger or view refers to `id`, which is the finding.
- `newFields` is the expression `createTable` was already given; it is only named.

**Tests.** Fails before, passes after: `F02Tests`. Regression: `F02RegressionTests` (the same remake with a trigger that does not use `id` still succeeds).

**Work package.**
- **F02.1** Apply the hunk, without `, in: table`. Run filter `'F02Tests|SchemaEditorRemakeTests|SchemaEditorAlterFieldTests|SchemaEditorAddFieldTests|SQLColumnReferenceTests'`. Done when green.

#### F14. The dependent-object check takes SQL keywords for column mentions

**Root cause.** `requireNoRewrite` refuses a remake when the removed column's name appears as any word of a dependent trigger or view. Every trigger the fork's builder renders contains `FOR EACH ROW` and `BEGIN ... END`, so a column called `end`, `row`, `each` or `begin` can never be removed next to a trigger.

**Fix.** SQLite is asked (D2). `ALTER TABLE ... RENAME COLUMN` rewrites the stored statement of every trigger and view that refers to the column, and fails if that would leave one broken. So the editor renames the column to a name no table has, inside a savepoint, compares the stored statements before and after, and rolls back. A statement SQLite rewrote refers to the column. When the rename cannot run, the old scan decides.

The report's partial fix, skipping keyword tokens, was not taken: `END`, `ROW`, `KEY`, `DESC` and many more are keywords SQLite also accepts as bare column names (checked: SQLite reads `WHEN NEW.end < 0` as the column `end`, and a rename rewrites it while leaving `FOR EACH ROW ... END` alone). Skipping them would put such a trigger back broken, which is the defect F02 is about.

This diff also carries F13's function `afterCollectedRename`. Leave it out here; F13.1 adds it.

```diff
--- a/Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift
+++ b/Sources/ZTronMigrations/Schema/SchemaEditor+Dependents.swift
@@ -39,17 +39,77 @@ extension SchemaEditor {
         return objects.indices.filter(captured.contains).map { objects[$0] }
     }
 
-    /// Refuses a remake that renames or removes a column which a dependent object mentions:
+    /// The objects as a remake puts them back. While SQL is collected, a rename of the table has not
+    /// run, so the database still has their statements under the table's old name; SQLite rewrites
+    /// them the way the rename will, and the rename is taken back.
+    func afterCollectedRename(_ dependents: [Introspection.SchemaObject], of table: String) -> [Introspection.SchemaObject] {
+        let existing = existingTableName(table)
+        guard existing != table, !dependents.isEmpty, !existing.contains("?"), !table.contains("?"),
+              let renamed = schemaObjects(after: Table(existing).rename(Table(table))) else {
+            return dependents
+        }
+        return dependents.map { object in
+            renamed.first { $0.type == object.type && $0.name == object.name } ?? object
+        }
+    }
+
+    /// Refuses a remake that renames or removes a column which a dependent object refers to:
     /// putting the object back would only fail later, when the trigger fires or the view is read.
-    func requireNoRewrite(of dependents: [Introspection.SchemaObject], for columns: [String]) throws {
-        for object in dependents {
-            let identifiers = sqlIdentifiers(in: object.sql)
-            for column in columns where identifiers.contains(column.lowercased()) {
-                throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: column)
+    ///
+    /// SQLite says what refers to a column: it rewrites the statement of every trigger and view that
+    /// does when the column is renamed, so the column is renamed, the statements are compared, and
+    /// the rename is taken back. A word that only looks like the column, such as the `END` of a
+    /// trigger next to a column called `end`, is no reference. When SQLite cannot be asked, any
+    /// mention of the name as an identifier token counts, which can refuse too much but never too little.
+    func requireNoRewrite(of dependents: [Introspection.SchemaObject], for columns: [String],
+                          in table: String) throws {
+        guard !dependents.isEmpty else {
+            return
+        }
+        let existing = existingTableName(table)
+        for name in columns {
+            // The fork's statement compiler takes every `?` for a placeholder.
+            let renderable = !name.contains("?") && !existing.contains("?")
+            let probe = renderable ? Table(existing).renameColumn(column(name), to: column(Self.probeColumn)) : nil
+            if let renamed = probe.flatMap(schemaObjects(after:)) {
+                for object in dependents {
+                    let after = renamed.first { $0.type == object.type && $0.name == object.name }
+                    if after?.sql != object.sql {
+                        throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: name)
+                    }
+                }
+            } else {
+                for object in dependents where sqlIdentifiers(in: object.sql).contains(name.lowercased()) {
+                    throw MigrationError.dependentObjectNeedsRewrite(object: object.label, column: name)
+                }
             }
         }
     }
 
+    /// A column name no table has, for the rename that asks SQLite what refers to a column.
+    private static let probeColumn = "ztron_migrations_probe_column"
+
+    /// The name of the savepoint around a statement that is run only to see what SQLite makes of it.
+    private static let probeSavepoint = "ztron_schema_probe"
+
+    /// The triggers and views as they would be after `alter`, an `ALTER TABLE ... RENAME` that is
+    /// run and taken back, or `nil` when it cannot run here.
+    ///
+    /// The statement goes to the connection directly, also while SQL is collected: nothing of it stays.
+    func schemaObjects(after alter: String) -> [Introspection.SchemaObject]? {
+        guard (try? connection.execute("SAVEPOINT \(Self.probeSavepoint)")) != nil else {
+            return nil
+        }
+        defer {
+            try? connection.execute("ROLLBACK TO SAVEPOINT \(Self.probeSavepoint)")
+            try? connection.execute("RELEASE SAVEPOINT \(Self.probeSavepoint)")
+        }
+        guard (try? connection.execute(alter)) != nil else {
+            return nil
+        }
+        return try? introspection.triggersAndViews()
+    }
+
     /// Drops the objects: triggers first, because dropping a view takes its triggers with it.
     func drop(_ dependents: [Introspection.SchemaObject]) throws {
         for object in dependents.filter({ $0.type == "trigger" }) + dependents.filter({ $0.type == "view" }) {
```

In SchemaEditor+Remake.swift the call gets the table: `try requireNoRewrite(of: captured, for: gone, in: table)`.

**Why it adds no defect.**
- **No reference is missed.** If a trigger or view refers to the column, a rename must rewrite it; a rename that left a reference behind would fail SQLite's own test of the schema after the rename, the probe would return `nil`, and the scan would decide as today.
- **Fewer false refusals, never more.** When the probe runs, a statement counts only if SQLite changed it. When it cannot run, the old rule applies unchanged. The cases where it cannot run: the column or table does not exist in the database yet (a change that was only collected), the database is read-only, an unrelated trigger or view of the database is already broken, a name contains `?`, or the table has a column called `ztron_migrations_probe_column`.
- **Nothing of the probe stays.** DDL is transactional in SQLite; the savepoint is rolled back and released on every path. Inside an atomic migration it nests in the migration's transaction. Outside one it opens and ends a transaction of its own. `F14RegressionTests` compares the schema snapshot before and after and checks that no transaction is left open.
- **`sqlmigrate` agrees with `migrate`.** The probe goes to the connection directly, so it also runs while SQL is collected, where "nothing is changed" still holds.
- The probe runs only when the table has dependents and a column stops existing: one savepoint and one `ALTER` per such column.

**Tests.** Fails before, passes after: `F14Tests`. Regression: `F14RegressionTests` (4 tests): an unquoted reference to a column named like a keyword is still refused; `sqlmigrate` prints the same remake and leaves the database alone; the fallback counts any mention; and F13 and F14 work together.

**Work package.**
- **F14.1** Replace `requireNoRewrite` and add `probeColumn`, `probeSavepoint` and `schemaObjects(after:)`; add `, in: table` at the call. Run filter `'F14Tests|F02Tests|F15Tests|SchemaEditorRemakeTests|SQLColumnReferenceTests|SchemaObjectDatabaseTests'`. Done when green.

#### F13. `sqlmigrate` recreates a trigger under the table name from before a rename

**Root cause.** While SQL is collected nothing runs, so after a collected `ALTER TABLE ... RENAME TO` the database still stores the table's triggers under the old name. A remake later in the same migration reads those statements and prints them as they are.

**Fix.** What the remake puts back is taken from SQLite after the rename, with the helper of F14: the rename runs in a savepoint, the statements are read, and the rename is rolled back. Add `afterCollectedRename` (shown in F14's diff) and use it:

```diff
--- a/Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift
+++ b/Sources/ZTronMigrations/Schema/SchemaEditor+Remake.swift
@@ -71,7 +73,7 @@ extension SchemaEditor {
         }
         // Run deferred SQL on correct table.
         try executeDeferredSQL()
-        try recreate(captured)
+        try recreate(afterCollectedRename(captured, of: table))
     }
 
     // Django: the first half of DatabaseSchemaEditor._remake_table
```

**Why it adds no defect.**
- `existingTableName(table)` differs from `table` only while SQL is collected and a rename of that table was collected. So `migrate` never takes the new path: the function returns its argument.
- The rewrite is applied after `requireNoRewrite`, which therefore compares the statements the database has with the statements the database has after the probe. (Doing it before made `sqlmigrate` refuse a remake that `migrate` accepts; the fourth test of `F14RegressionTests` pins this.)
- When the rename cannot run on the database, the statements are printed as before.

**Tests.** Fails before, passes after: `F13Tests`. Regression: `F14RegressionTests.test_sqlmigrate_afterACollectedRename_stillAsksAboutTheColumn_andPutsTheTriggerOnTheNewName`.

**Work package.**
- **F13.1** Add `afterCollectedRename` and change the last line of `remakeTable`. Run filter `'F13Tests|F14Tests|ShowAndSQLVerbTests|SchemaEditorRemakeTests'`. Done when green.

#### F12. `addField` adds a generated column that names a missing column

**Root cause.** A nullable virtual generated column is added with `ALTER TABLE ... ADD COLUMN`, a path that never calls `requireColumns`. SQLite reads the quoted name of a missing column as a string.

**Fix.** The same check `createTable` runs, with the same wording.

```diff
--- a/Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift
+++ b/Sources/ZTronMigrations/Schema/SchemaEditor+Fields.swift
@@ -30,6 +30,12 @@ extension SchemaEditor {
         guard !needsRemake, let spec = try columnSpec(name, field, of: model, in: state) else {
             return try remakeTable(model, in: state, creating: (name, field))
         }
+        if let expression = field.generated?.expression {
+            // As for a table that is created: SQLite would read a name no column has as a string.
+            var fields = model.effectiveFields
+            fields[name] = field
+            try requireColumns(of: expression, in: fields, of: model, "the generated column \(pythonRepr(name))")
+        }
         let table = model.tableName
         try Self.requireRenderable(table)
         try execute(Table(table).addColumn(spec))
```

**Why it adds no defect.**
- The check runs only on the `ADD COLUMN` path and only for a generated field.
- The field list it checks against is the table's fields plus the new one, which is what `createTable` checks against when a remake adds the same field. So `ADD COLUMN` now refuses exactly what the remake path already refuses.
- `requireColumns` goes by quoted identifiers and skips table qualifiers and collations, so an expression that only uses existing columns passes. `SchemaEditorAddFieldTests` (generated columns included) pass unchanged.

**Tests.** Fails before, passes after: `F12Tests`.

**Work package.**
- **F12.1** Add the six lines. Run filter `'F12Tests|SchemaEditorAddFieldTests|SQLColumnReferenceTests|FieldOperationsDatabaseTests'`. Done when green.

#### F03. Renames never reach the trigger and view statements the state keeps

**Root cause.** With `legacy_alter_table` off, SQLite rewrites the stored statements of triggers and views when a table or column is renamed. `TriggerState.sql` and `ViewState.sql` are never updated, so undoing `deleteTrigger` or `deleteView` executes a statement that names a column or table that is gone. The model a trigger is on (`TriggerState.model`) goes stale the same way when the model is renamed.

**Fix.** The state follows the rename, and SQLite does the rewriting (D2). Before a rename changes a model, the state builds an in-memory database with one stand-in table per model (name and column names only), creates its views and triggers there, runs the same `ALTER TABLE ... RENAME`, and takes back the statements SQLite changed.

A rename by tokens, which the report's two partial diffs used, was not taken. It renames more than SQLite does: in `INSERT INTO log (name) VALUES (NEW.name)` on a table whose `name` is renamed, both words would be rewritten, although the first is a column of `log`. That would break a statement that is correct today. `F03RegressionTests.test_onlyWhatSQLiteResolvesToTheColumnIsRenamed` pins exactly this statement.

The new file:

```swift
import Foundation
import SQLite

// MARK: - Triggers and views follow a rename

// SQLite rewrites the statements it stores for triggers and views when a table or a column they
// refer to is renamed (with `legacy_alter_table` off, the editor's setting). The state keeps those
// statements too, to create the objects again when a `deleteTrigger`, a `deleteView` or a
// `deleteModel` is unapplied, so it has to follow the same renames. Which tokens of a statement
// refer to the renamed table or column is a question of name resolution, and the state lets SQLite
// answer it, on an in-memory database that has the state's tables as stand-ins without rows.

extension ProjectState {
    /// Rewrites the statements of the triggers and views as SQLite rewrites the stored ones when a
    /// column is renamed. Call it before the model changes: the stand-in tables come from the state.
    mutating func renameColumnInSchemaObjects(_ table: String, _ old: String, to new: String) {
        guard old != new else {
            return
        }
        renameInSchemaObjects("ALTER TABLE \(quoteName(table)) RENAME COLUMN \(quoteName(old)) TO \(quoteName(new))")
    }

    /// Rewrites the statements of the triggers and views as SQLite rewrites the stored ones when a
    /// table is renamed. Like the editor, it does nothing for names that differ only in case.
    mutating func renameTableInSchemaObjects(_ old: String, to new: String) {
        guard old.lowercased() != new.lowercased() else {
            return
        }
        renameInSchemaObjects("ALTER TABLE \(quoteName(old)) RENAME TO \(quoteName(new))")
    }

    /// A statement SQLite cannot resolve against the models of the state, such as one that reads a
    /// table made by `runSQL`, is left as it is.
    private mutating func renameInSchemaObjects(_ alter: String) {
        guard !triggers.isEmpty || !views.isEmpty else {
            return
        }
        let tables = orderedModels.map { model in
            SchemaObjectRenamer.Table(
                name: model.tableName,
                columns: model.effectiveFields.pairs.filter { $0.field.isConcrete }.map { $0.field.column(named: $0.name) }
            )
        }
        let objects = views.map { SchemaObjectRenamer.Object(type: "view", name: $0.name, sql: $0.sql) }
            + triggers.map { SchemaObjectRenamer.Object(type: "trigger", name: $0.name, sql: $0.sql) }
        let rewritten = SchemaObjectRenamer.rewrite(objects, tables: tables, alter: alter)
        for index in views.indices {
            views[index].sql = rewritten[index] ?? views[index].sql
        }
        for index in triggers.indices {
            triggers[index].sql = rewritten[views.count + index] ?? triggers[index].sql
        }
    }

    /// Points the triggers and views that name a renamed model at its new name.
    mutating func renameModelInSchemaObjects(_ oldKey: ModelKey, to newName: String) {
        func renamed(_ reference: String, _ app: String) -> String {
            guard resolveRelation(reference, app: app, model: reference) == oldKey else {
                return reference
            }
            return reference.contains(".") ? "\(oldKey.app).\(newName)" : newName
        }
        for index in triggers.indices {
            let app = triggers[index].app
            triggers[index].model = renamed(triggers[index].model, app)
            triggers[index].dependsOn = triggers[index].dependsOn.map { renamed($0, app) }
        }
        for index in views.indices {
            let app = views[index].app
            views[index].dependsOn = views[index].dependsOn.map { renamed($0, app) }
        }
    }

    /// The triggers on a model, in creation order. SQLite drops them together with the table.
    package func triggers(on key: ModelKey) -> [TriggerState] {
        triggers.filter { resolveRelation($0.model, app: $0.app, model: $0.model) == key }
    }
}

/// Lets SQLite rewrite `CREATE TRIGGER` and `CREATE VIEW` statements for a rename.
enum SchemaObjectRenamer {
    struct Table {
        var name: String
        var columns: [String]
    }

    struct Object {
        /// `trigger` or `view`, as `sqlite_master` spells it.
        var type: String
        var name: String
        var sql: String
    }

    /// The statements after `alter`, or `nil` for each one SQLite left alone or could not read.
    ///
    /// - Parameters:
    ///   - objects: The triggers and views, views first.
    ///   - tables: Every table the statements may refer to, by name and columns.
    ///   - alter: The `ALTER TABLE ... RENAME` statement.
    static func rewrite(_ objects: [Object], tables: [Table], alter: String) -> [String?] {
        let untouched = [String?](repeating: nil, count: objects.count)
        guard let database = try? Connection() else {
            return untouched
        }
        func stored(_ object: Object) -> String? {
            let sql = try? database.scalar("SELECT sql FROM sqlite_master WHERE type = ? AND name = ? COLLATE NOCASE",
                                           object.type, object.name)
            return sql as? String
        }
        do {
            // With the flag on, renaming a table does not rewrite the references to it.
            try database.execute("PRAGMA legacy_alter_table = OFF")
            for table in tables where !table.columns.isEmpty {
                let columns = table.columns.map { quoteName($0) }.joined(separator: ", ")
                try? database.execute("CREATE TABLE IF NOT EXISTS \(quoteName(table.name)) (\(columns))")
            }
            for object in objects {
                try? database.execute(object.sql)
            }
            let before = objects.map(stored)
            try rename(alter, in: database, around: objects)
            return objects.indices.map { index in
                guard let old = before[index], let new = stored(objects[index]), new != old else {
                    return nil
                }
                return splice(objects[index], old, new)
            }
        } catch {
            return untouched
        }
    }

    /// Runs `alter`. A trigger or view SQLite cannot resolve fails the whole rename ("error in view
    /// v: no such table"), so it is dropped from the stand-in database and the rename is tried again:
    /// that statement stays as it is, and the others are still rewritten.
    private static func rename(_ alter: String, in database: Connection, around objects: [Object]) throws {
        for _ in objects {
            do {
                return try database.execute(alter)
            } catch {
                let message = "\(error)".lowercased()
                guard let broken = objects.first(where: { object in
                    let label = "error in \(object.type) \(object.name.lowercased())"
                    return message.contains(label + ":") || message.contains(label + " after rename:")
                }) else {
                    throw error
                }
                try database.execute("DROP \(broken.type.uppercased()) \(quoteName(broken.name))")
            }
        }
        try database.execute(alter)
    }

    /// SQLite stores `CREATE VIEW ` or `CREATE TRIGGER ` followed by the statement from its name on.
    /// The rewritten part goes back into the statement as it was declared, which keeps what stands
    /// before the name (`IF NOT EXISTS`) and after the end (`;`).
    private static func splice(_ object: Object, _ old: String, _ new: String) -> String {
        let head = "CREATE \(object.type.uppercased()) "
        guard old.hasPrefix(head), new.hasPrefix(head),
              let range = object.sql.range(of: String(old.dropFirst(head.count)), options: [.literal, .backwards]) else {
            return new
        }
        return object.sql.replacingCharacters(in: range, with: new.dropFirst(head.count))
    }
}
```

The four places that call it. Each call comes before the state changes, because the stand-in tables are built from the state as it is:

```diff
--- a/Sources/ZTronMigrations/State/ProjectState+Mutations.swift
+++ b/Sources/ZTronMigrations/State/ProjectState+Mutations.swift
@@ -42,6 +42,11 @@ extension ProjectState {
             throw Self.missingModel(appLabel, oldName)
         }
         renamed.name = newName
+        // The triggers and views follow the table before the state loses its old name.
+        if let old = models[oldKey] {
+            renameTableInSchemaObjects(old.tableName, to: renamed.tableName)
+        }
+        renameModelInSchemaObjects(oldKey, to: newName)
         insert(renamed)
         // Repoint all fields pointing to the old model to the new one.
         let repointed = repoint(references(to: oldKey), to: "\(appLabel).\(newName)")
@@ -164,6 +169,10 @@ extension ProjectState {
                                      preserveDefault: Bool) throws {
         let field = preserveDefault ? field : field.with { $0.defaultValue = .notProvided }
         let key = ModelKey(appLabel, modelName)
+        // A field that moves to another column takes the triggers and views that mention it along.
+        if let model = models[key], let old = model.fields[name], old.isConcrete, field.isConcrete {
+            renameColumnInSchemaObjects(model.tableName, old.column(named: name), to: field.column(named: name))
+        }
         let oldField = try modify(appLabel, modelName) { model -> Field in
             guard let oldField = model.fields[name] else {
                 throw Self.missingField(appLabel, modelName, name)
@@ -193,6 +202,10 @@ extension ProjectState {
     package mutating func renameField(_ appLabel: String, _ modelName: String, _ oldName: String,
                                       _ newName: String) throws {
         let key = ModelKey(appLabel, modelName)
+        // The triggers and views follow the column before the state loses its old name.
+        if let model = models[key], let field = model.fields[oldName], field.isConcrete {
+            renameColumnInSchemaObjects(model.tableName, field.column(named: oldName), to: field.column(named: newName))
+        }
         // Rename the field.
         let (found, replaced) = try modify(appLabel, modelName) { model -> (Field, Field?) in
             guard let found = model.fields.remove(oldName) else {
```

```diff
--- a/Sources/ZTronMigrations/Operations/ModelOptionOperations.swift
+++ b/Sources/ZTronMigrations/Operations/ModelOptionOperations.swift
@@ -112,6 +112,10 @@ package struct AlterModelTable: ModelOptionOperation, Equatable {
 
     // Django: django.db.migrations.operations.models.AlterModelTable.state_forwards
     package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
+        if let model = state.models[ModelKey(appLabel, nameLower)] {
+            // The triggers and views follow the table, as SQLite makes the stored ones do.
+            state.renameTableInSchemaObjects(model.tableName, to: model.with { $0.dbTable = table }.tableName)
+        }
         try state.alterModel(appLabel, nameLower) { $0.dbTable = table }
     }
 
```

**Why it adds no defect.**
- **A state without triggers and views is untouched**: `renameInSchemaObjects` returns at its first line, and no connection is opened.
- **A statement changes only if SQLite changed it.** `rewrite` compares what SQLite stored before and after the rename and returns `nil` for everything else, so every other statement keeps its exact text. This matters because the autodetector compares these texts.
- **The declared text is kept around the change.** SQLite stores `CREATE VIEW ` or `CREATE TRIGGER ` plus the statement from its name on, so `splice` puts the rewritten tail back into the declared statement; `IF NOT EXISTS` and a trailing `;` survive. If the stored tail cannot be found in the declared text, SQLite's text is used whole.
- **What cannot be resolved stays as it is today.** A statement that reads a table the state does not know (one made by `runSQL`) makes the rename fail with "error in view v: ...". That object is dropped from the stand-in database and the rename is tried again, so the others are still rewritten. `PRAGMA writable_schema` would have done this in one step, but the system SQLite ignores it on this connection (checked: it stays 0), so it is not used.
- **Every failure leaves the state as it is**: no connection, a rename that cannot run, a statement that is not SQL. These are today's behaviour.
- **The rename runs under the editor's setting.** The `sqlite3` command line of this macOS starts with `legacy_alter_table` on (checked), under which a renamed table is not rewritten inside views; the stand-in database switches it off, as the editor's session does.
- **An `alterField` that moves a field to another column** is the fourth caller. The editor renames the column in that case, or remakes the table, which F14 refuses when a trigger or view refers to the column; in both cases following the rename is right.
- Cost: a few statements on an in-memory database per rename, and only for a state that has triggers or views.

**Tests.** Fails before, passes after: `F03Tests` (3 tests). Regression: `F03RegressionTests` (7 tests).

**Work packages.**
- **F03.1** Add the new file. Run `swift build 2>&1 | tail -n 1`. Done when it says `Build complete!`.
- **F03.2** Add the calls in `alterField` and `renameField` (hunks 2 and 3 of ProjectState+Mutations.swift). Run filter `'F03Tests|ProjectStateMutationTests|RenameFieldDatabaseTests|AlterFieldDatabaseTests'`. Done when `test_F03_undoingDeleteTriggerAfterRenameFieldBringsBackAWorkingTrigger` passes and no class outside `F03Tests` fails.
- **F03.3** Add the calls in `renameModel` (hunk 1) and in `AlterModelTable.stateForwards`. Run filter `'F03Tests|ProjectStateMutationTests|ModelOperationsDatabaseTests|ModelOptionOperations|TriggerOperationsTests|SchemaObjectDatabaseTests'`. Done when green.

#### F01. Unapplying `deleteModel` does not bring back the table's triggers

**Root cause.** SQLite drops a table's triggers with the table. `DeleteModel.databaseBackwards` creates the table again and nothing else, and `DeleteModel.stateForwards` leaves the triggers in the state, so the state says a trigger exists that the database does not have.

**Fix.** Both halves (D1): undoing the deletion creates the triggers again from the statements the state before the deletion has (which F03 keeps current), and the deletion takes them out of the state.

```diff
--- a/Sources/ZTronMigrations/Operations/ModelOperations.swift
+++ b/Sources/ZTronMigrations/Operations/ModelOperations.swift
@@ -133,7 +133,10 @@ package struct DeleteModel: ModelOperation, Equatable {
     }
 
     // Django: django.db.migrations.operations.models.DeleteModel.state_forwards
+    /// The triggers on the model leave the state with it, as SQLite drops them with the table.
     package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
+        let key = ModelKey(appLabel, nameLower)
+        state.triggers.removeAll { resolveRelation($0.model, app: $0.app, model: $0.model) == key }
         try state.removeModel(appLabel, nameLower)
     }
 
@@ -152,6 +155,10 @@ package struct DeleteModel: ModelOperation, Equatable {
     package func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState,
                                    to: ProjectState) throws {
         try CreateModel(model: to.model(appLabel, name)).databaseForwards(appLabel, editor, from: from, to: to)
+        // SQLite dropped the table's triggers with it; they come back from the statements the state has.
+        for trigger in to.triggers(on: ModelKey(appLabel, name)) {
+            try trigger.create(editor, in: to)
+        }
     }
 
     // Django: django.db.migrations.operations.models.DeleteModel.references_model
```

`TriggerState.create` loses `fileprivate` so that `DeleteModel` can call it:

```diff
--- a/Sources/ZTronMigrations/Extensions/Triggers.swift
+++ b/Sources/ZTronMigrations/Extensions/Triggers.swift
@@ -144,7 +144,7 @@ extension TriggerState {
     }
 
     /// Executes the trigger's statement and checks what it created.
-    fileprivate func create(_ editor: SchemaEditor, in state: ProjectState) throws {
+    func create(_ editor: SchemaEditor, in state: ProjectState) throws {
         guard isMigrated(by: editor, in: state) else {
             return
         }
```

`triggers(on:)` is in the file F03.1 added.

**Why it adds no defect.**
- **Forwards, the database does what it did.** `deleteModel` runs the same `DROP TABLE`.
- **Backwards, only models that had triggers change**: for any other model the loop is empty. A trigger is created through the same function `createTrigger` uses, which asks the same router question as the table's `CreateModel`, so a trigger is created exactly where its table is.
- **The state change removes only triggers on the deleted model.** A trigger on another table whose body reads the deleted table stays, and so do views, which SQLite keeps.
- **Histories.** After this, `deleteTrigger` behind the `deleteModel` of its table is refused by `validate()` ("App 'app' has no trigger named ..."). That history fails today too, at `DROP TRIGGER`, because the fork renders it without `IF EXISTS`. The autodetector writes `DeleteTrigger` in front of everything else, so what it writes is unaffected.
- The optimizer does not move a `CreateTrigger` across a `DeleteModel` (`DeleteModel.referencesModel` is always true), so both sides of an optimization see the same state.

**Tests.** Fails before, passes after: `F01Tests` (2 tests). Regression: `F01RegressionTests` (3 tests), including a trigger that comes back after a `renameField` and still fires.

**Work packages.**
- **F01.1** Change `DeleteModel.stateForwards`. Run filter `'ModelOperationsTests|TriggerOperationsTests|OptimizerSoundnessTests'`. Done when green.
- **F01.2** Change `DeleteModel.databaseBackwards` and drop `fileprivate`. Run filter `'F01Tests|ModelOperationsDatabaseTests|SchemaObjectDatabaseTests'`. Done when green.

#### End of stage 2

- **S2.T** Add `Tests/ZTronMigrationsTests/Verification/SchemaRegressionTests.swift` from section 9.2. Run filter `'F(01|02|03|14|15)RegressionTests'`. Done when green (18 tests).
- **C2** Run the checkpoint command.

### Stage 3: state, operations and the optimizer

#### F27. `sqlmigrate` numbers parameters differently from SQLite

**Root cause.** `inliningSQLParameters` gives the n-th parameter token the n-th value. SQLite numbers parameters: a bare `?` takes one more than the highest number so far, `?NNN` takes NNN, and a name takes the number of its first occurrence.

**Fix.** One numbering, used for inlining and for the count in the error message.

```diff
--- a/Sources/ZTronMigrations/Core/SQLTokenizer.swift
+++ b/Sources/ZTronMigrations/Core/SQLTokenizer.swift
@@ -220,28 +254,59 @@ package func splitSQLStatements(_ script: String,
     return statements
 }
 
-/// The number of `?` placeholders `sql` contains outside quotes and comments.
+/// The number SQLite gives each parameter of a statement, in the order the tokens are met
+/// (https://www.sqlite.org/lang_expr.html#varparam): a bare `?` takes one more than the highest
+/// number so far, `?NNN` takes NNN, and a name takes the number of its first occurrence.
+private struct SQLParameterNumbers {
+    private var named = [String: Int]()
+
+    /// The highest number so far, which is how many values the statement expects.
+    private(set) var highest = 0
+
+    /// The number of the parameter `token`, or `nil` for `?0` and other numbers SQLite refuses.
+    mutating func number(of token: SQLToken) -> Int? {
+        let number: Int?
+        if token.text == "?" {
+            number = highest + 1
+        } else if token.text.hasPrefix("?") {
+            number = Int(token.text.dropFirst()).flatMap { $0 > 0 ? $0 : nil }
+        } else if let known = named[token.text] {
+            number = known
+        } else {
+            number = highest + 1
+            named[token.text] = number
+        }
+        highest = max(highest, number ?? 0)
+        return number
+    }
+}
+
+/// The number of values `sql` expects: its highest parameter number, outside quotes and comments.
 package func sqlPlaceholderCount(_ sql: String) -> Int {
-    SQLTokenizer.tokens(sql).filter { $0.kind == .parameter }.count
+    var numbers = SQLParameterNumbers()
+    for token in SQLTokenizer.tokens(sql) where token.kind == .parameter {
+        _ = numbers.number(of: token)
+    }
+    return numbers.highest
 }
 
-/// `sql` with each placeholder replaced by the literal of its binding, for collected SQL.
+/// `sql` with each parameter replaced by the literal of the value SQLite binds to it, for collected SQL.
 ///
-/// - Returns: `nil` when the number of placeholders differs from the number of bindings or a binding
-///   cannot be rendered.
+/// - Returns: `nil` when the statement expects another number of values than `bindings` has, or a
+///   binding cannot be rendered.
 package func inliningSQLParameters(_ sql: String, _ bindings: [Binding?]) -> String? {
-    var remaining = bindings[...]
+    var numbers = SQLParameterNumbers()
     var result = ""
     for token in SQLTokenizer.tokens(sql) {
         guard token.kind == .parameter else {
             result += token.text
             continue
         }
-        guard let binding = remaining.first, let literal = quoteValue(binding) else {
+        guard let number = numbers.number(of: token), number <= bindings.count,
+              let literal = quoteValue(bindings[number - 1]) else {
             return nil
         }
-        remaining = remaining.dropFirst()
         result += literal
     }
-    return remaining.isEmpty ? result : nil
+    return numbers.highest == bindings.count ? result : nil
 }
```

**Why it adds no defect.**
- For a statement whose parameters are all bare `?` (the documented form, "one ? per value"), the n-th token gets number n and the result is the old one, including the `nil` for a wrong count.
- Statements with `?NNN` or names now inline the value SQLite binds, and are refused exactly when the highest number differs from the number of values, which is the comparison `execute` makes against `parameterCount` when it runs the statement.
- `sqlPlaceholderCount` is used only in that error message.

**Tests.** Fails before, passes after: `F27Tests` (2 tests). Regression: `F27RegressionTests` (2 tests). The existing `SQLTokenizerTests` pin the bare-`?` case.

**Work package.**
- **F27.1** Replace the two functions and add `SQLParameterNumbers`. Run filter `'F27Tests|SQLTokenizerTests|SchemaEditorSessionTests|SpecialOperations'`. Done when green.

#### F09. Renaming a field rewrites keywords and type names spelled like it

**Root cause.** `SQLFragment.renaming` replaces every word equal to the old name unless `(` follows. `"title" DESC` loses its `DESC` when the field `desc` is renamed, and `CAST ("n" AS TEXT)` its type when the field `text` is.

**Fix.** A word is left alone where it cannot be the column (D5): a bare word in front of `(`, a bare SQLite keyword, what follows `AS` (the type of a `CAST`, which may be several words), what follows `COLLATE`, and what stands in front of a `.`. The keyword list is the one `sqlite3_keyword_name` gives for 3.54.0 (147 words, read from the library on 2026-11-27).

```diff
--- a/Sources/ZTronMigrations/State/SQLFragment.swift
+++ b/Sources/ZTronMigrations/State/SQLFragment.swift
@@ -52,19 +52,34 @@ package struct SQLFragment: Hashable, Sendable, Expressible, CustomStringConvert
     }
 
     /// The fragment with the identifier tokens that name the column `old` naming `new` instead, which
-    /// is what SQLite does to the SQL of a table when one of its columns is renamed. A bare word in
-    /// front of `(` is a function, and is left alone.
+    /// is what SQLite does to the SQL of a table when one of its columns is renamed.
+    ///
+    /// A token spelled like the column is left alone where it cannot be the column: a bare word in
+    /// front of `(` is a function, a bare SQLite keyword is the keyword (`DESC`, `END`), what follows
+    /// `AS` is the type of a `CAST`, what follows `COLLATE` is a collation, and what stands in front of
+    /// a `.` is a table. A column that has the name of a keyword is found when it is quoted, as the
+    /// fragments the DSL builds quote every column.
     package func renaming(_ old: String, to new: String) -> SQLFragment {
         let folded = old.lowercased()
         let tokens = SQLTokenizer.tokens(template)
-        let renamed = tokens.enumerated().map { index, token -> String in
-            guard token.name == folded else {
-                return token.text
+        let significant = tokens.indices.filter { tokens[$0].kind != .whitespace && tokens[$0].kind != .comment }
+        var texts = tokens.map(\.text)
+        for (position, index) in significant.enumerated() where tokens[index].name == folded {
+            let isBare = tokens[index].kind == .word
+            let next = position + 1 < significant.count ? tokens[significant[position + 1]] : nil
+            // The words in front of the token, nearest first, up to the first token that is not a bare word.
+            let wordsBefore = significant[..<position].reversed().prefix { tokens[$0].kind == .word }
+                .map { tokens[$0].text.lowercased() }
+            let isFunction = isBare && next?.text == "("
+            let isKeyword = isBare && sqliteKeywords.contains(folded)
+            let isTypeName = wordsBefore.contains("as")
+            let isCollation = wordsBefore.first == "collate"
+            let isQualifier = next?.text == "."
+            if !isFunction, !isKeyword, !isTypeName, !isCollation, !isQualifier {
+                texts[index] = quoteName(new)
             }
-            let next = tokens[(index + 1)...].first { $0.kind != .whitespace && $0.kind != .comment }
-            return token.kind == .word && next?.text == "(" ? token.text : quoteName(new)
         }
-        return SQLFragment(sql: renamed.joined(), bindings)
+        return SQLFragment(sql: texts.joined(), bindings)
     }
 
     package var description: String {
@@ -84,3 +99,23 @@ package struct SQLFragment: Hashable, Sendable, Expressible, CustomStringConvert
 package func sameLiteral(_ lhs: Binding?, _ rhs: Binding?) -> Bool {
     quoteValue(lhs) == quoteValue(rhs)
 }
+
+/// The keywords of SQLite 3.54, in lower case (https://www.sqlite.org/lang_keywords.html, the list
+/// `sqlite3_keyword_name` gives). A bare word spelled like one is read as the keyword wherever the
+/// grammar allows it.
+let sqliteKeywords: Set<String> = [
+    "abort", "action", "add", "after", "all", "alter", "always", "analyze", "and", "as", "asc", "attach",
+    "autoincrement", "before", "begin", "between", "by", "cascade", "case", "cast", "check", "collate", "column",
+    "commit", "conflict", "constraint", "create", "cross", "current", "current_date", "current_time",
+    "current_timestamp", "database", "default", "deferrable", "deferred", "delete", "desc", "detach", "distinct",
+    "do", "drop", "each", "else", "end", "escape", "except", "exclude", "exclusive", "exists", "explain", "fail",
+    "filter", "first", "following", "for", "foreign", "from", "full", "generated", "glob", "group", "groups",
+    "having", "if", "ignore", "immediate", "in", "index", "indexed", "initially", "inner", "insert", "instead",
+    "intersect", "into", "is", "isnull", "join", "key", "last", "left", "like", "limit", "match", "materialized",
+    "natural", "no", "not", "nothing", "notnull", "null", "nulls", "of", "offset", "on", "or", "order", "others",
+    "outer", "over", "partition", "plan", "pragma", "preceding", "primary", "query", "raise", "range", "recursive",
+    "references", "regexp", "reindex", "release", "rename", "replace", "restrict", "returning", "right", "rollback",
+    "row", "rows", "savepoint", "select", "set", "table", "temp", "temporary", "then", "ties", "to", "transaction",
+    "trigger", "unbounded", "union", "unique", "update", "using", "vacuum", "values", "view", "virtual", "when",
+    "where", "window", "with", "without"
+]
```

**Why it adds no defect.**
- A token that is not spelled like the old name is copied as before, and so are whitespace, comments, strings and placeholders.
- A token spelled like the old name is still renamed unless one of the five rules applies. Four of them name positions where SQLite's grammar has no column: a function name, a type name, a collation name, a table qualifier. Skipping those is right for every input. `requireColumns` in the editor already makes the same exceptions for qualifiers and collations.
- The fifth rule, a bare keyword, is right whenever the word is used as the keyword, which is the finding. It is wrong for one input class: a hand-written fragment that uses a keyword-named column without quotes (`desc <> ''`). That reference is renamed today and no longer. It cannot go wrong silently: the state then names a column the table does not have, and the next statement that writes the fragment fails in SQLite with "no such column". Section 8 lists this.
- The fragments the DSL builds quote every column, so for them the fifth rule never skips a column.

**Tests.** Fails before, passes after: `F09Tests` (5 tests). Regression: `F09RegressionTests` (3 tests).

**Work packages.**
- **F09.1** Add `sqliteKeywords` at the end of SQLFragment.swift (hunk 2). Run `swift build 2>&1 | tail -n 1`. Done when it says `Build complete!`.
- **F09.2** Replace `renaming` (hunk 1). Run filter `'F09Tests|Rename|Fragment|SQLColumnReference|Optimizer|DeferredStatement|CreateModelReduce'`. Done when green.

#### F10. The optimizer moves a field operation past a generated column that reads the field's column

**Root cause.** `Field.referencesLocally` looks for a field's *name* in a generated column's SQL, which names *columns*. A field with `column(_:)` is not found, so the optimizer moves operations on it across the generated column. The check is also asked in one direction only: whether the generated column's operation can move behind another one is decided by asking that other operation about the generated field's name.

**Fix.** A generated column counts as referring to every field of its model, and no field operation of that model changes places with it (D6). The report's fix covers one direction; the proof needs both, because the optimizer first tries a right reduction and then a left one.

```diff
--- a/Sources/ZTronMigrations/Operations/FieldOperations.swift
+++ b/Sources/ZTronMigrations/Operations/FieldOperations.swift
@@ -74,6 +74,11 @@ extension FieldOperation {
         guard case .blocked = reduction else {
             return reduction
         }
+        // A generated column reads columns of its model, and which fields those are cannot be told
+        // here, so no operation on a field of that model changes places with it.
+        if carriedField?.generated != nil, let other = operation as? any FieldOperation, isSameModelOperation(other) {
+            return .blocked
+        }
         return operation.referencesField(modelName, name, appLabel) ? .blocked : .optimizeThrough
     }
 }
@@ -104,7 +109,10 @@ extension Field {
         if compositeFields?.contains(name) == true {
             return true
         }
-        return generatedExpressionMentions(name)
+        // The expression names columns, and `name` is a field: one that lives in a column of another
+        // name (`column(_:)`) would not be found. Without the model there is no telling, so a
+        // generated column counts as referring to every field of its model: "if in doubt, return True".
+        return generated != nil
     }
 
     /// The SQL fragments the field carries: the expression of a generated column and its `DEFAULT`.
```

One assertion of an existing test pins the old answer and changes:

```diff
--- a/Tests/ZTronMigrationsTests/Operations/FieldOperationsTests.swift
+++ b/Tests/ZTronMigrationsTests/Operations/FieldOperationsTests.swift
@@ -71,7 +71,9 @@ class FieldOperationTests: FieldOperationTestCase {
                                  field: .generated(foo + bar, as: .integer(), stored: true))
         XCTAssertTrue(operation.referencesField("Model", "foo", "migrations"))
         XCTAssertTrue(operation.referencesField("Model", "bar", "migrations"))
-        XCTAssertFalse(operation.referencesField("Model", "alien", "migrations"))
+        // The expression names columns, and a field may live in a column of another name, so a
+        // generated column counts as referring to every field of its own model.
+        XCTAssertTrue(operation.referencesField("Model", "alien", "migrations"))
         XCTAssertFalse(operation.referencesField("Other", "foo", "migrations"))
     }
 
```

**Why it adds no defect.**
- Both changes make the optimizer answer "blocked" more often and never less. A blocked reduction leaves the operations where they are, so the result is closer to the list as written, which is always a correct list.
- The answers change only for an operation that carries a generated field, and only about operations on fields of the same model.
- An operation on the generated field itself still merges: `AddField.reduce` and `AlterField.reduce` handle the same field before they reach `fieldReduce`.
- `OptimizerSoundnessTests`, `FieldOperationsOptimizerTests`, `OperationsIntegrationTests` and `CreateModelReduceTests` pass unchanged.

**Tests.** Fails before, passes after: `F10Tests` (2 tests).

**Work package.**
- **F10.1** Apply the two hunks and the test change. Run filter `'F10Tests|FieldOperation|Optimizer|OperationsIntegration|CreateModelReduce'`. Done when green.

#### F11. `CreateModel` absorbs a `RenameField` and leaves the model's own foreign keys behind

**Root cause.** `renamingField` renames the field and what names it, but not a foreign key of the same model that points at it (`toField`, or `toFields` of a constraint to `"self"`). `ProjectState.renameField` does both, so the merged state differs.

**Fix.**

```diff
--- a/Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift
+++ b/Sources/ZTronMigrations/Operations/CreateModel+Reduce.swift
@@ -7,7 +7,7 @@ extension CreateModel {
     /// `CreateModel` of the model as it is after both, or nothing at all when the model is deleted.
     package func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction {
         let absorbed = absorbingModelOperation(operation) ?? absorbingOptionOperation(operation) ??
-            absorbingFieldOperation(operation) ?? absorbingIndexOperation(operation)
+            absorbingFieldOperation(operation, appLabel) ?? absorbingIndexOperation(operation)
         if let absorbed {
             return .replace(absorbed.map { CreateModel(model: $0) })
         }
@@ -60,7 +60,7 @@ extension CreateModel {
     }
 
     // Django: the FieldOperation branch of CreateModel.reduce
-    private func absorbingFieldOperation(_ operation: any MigrationOperation) -> [Model]? {
+    private func absorbingFieldOperation(_ operation: any MigrationOperation, _ appLabel: String) -> [Model]? {
         switch operation {
         case let add as AddField where isOwn(add.modelName):
             return [model.field(add.name, add.field)]
@@ -76,7 +76,7 @@ extension CreateModel {
         case let remove as RemoveField where isOwn(remove.modelName):
             return [removingField(remove.name)]
         case let rename as RenameField where isOwn(rename.modelName):
-            return [renamingField(rename.oldName, to: rename.newName)]
+            return [renamingField(rename.oldName, to: rename.newName, appLabel)]
         default:
             return nil
         }
@@ -112,13 +112,30 @@ extension CreateModel {
     /// a composite primary key and the columns of the model's foreign key constraints are rewritten as
     /// well, as `ProjectState.renameField` does, so that the state after the merged operation is the
     /// state after the two it replaces.
-    private func renamingField(_ oldName: String, to newName: String) -> Model {
+    ///
+    /// The model's foreign keys to the renamed field of the model itself follow too, which Django's
+    /// `CreateModel.reduce` leaves out and `ProjectState.renameField` does for every referrer.
+    private func renamingField(_ oldName: String, to newName: String, _ appLabel: String) -> Model {
         model.with { copy in
             let renamed = copy.fields.pairs.map { ($0.name == oldName ? newName : $0.name, $0.field) }
             copy.fields = FieldList(renamed)
             if copy.fields.count != renamed.count {
                 copy.issues.append("Found duplicate value \(newName) in CreateModel fields argument.")
             }
+            let own = ModelKey(appLabel, copy.name)
+            for (name, field) in copy.fields.pairs {
+                if let relation = field.relation, relation.toField == oldName,
+                   resolveRelation(relation.to, app: appLabel, model: copy.name) == own {
+                    copy.fields[name] = field.with { $0.relation?.toField = newName }
+                }
+            }
+            copy.constraints = copy.constraints.map { constraint in
+                guard let foreignKey = constraint.foreignKey,
+                      resolveRelation(foreignKey.to, app: appLabel, model: copy.name) == own else {
+                    return constraint
+                }
+                return constraint.withForeignKey { $0.toFields = $0.toFields.map { $0 == oldName ? newName : $0 } }
+            }
             copy.renameFieldReferences(oldName, to: newName)
             if copy.orderWithRespectTo == oldName {
                 copy.orderWithRespectTo = newName
```

**Why it adds no defect.**
- Only a `CreateModel` that absorbs a `RenameField` changes, and in it only relations that resolve to the model itself and name the old field.
- The two rewrites are the ones `ProjectState.renameTargets` applies to every referrer, restricted to the model itself; other models are not in a `CreateModel`.
- A foreign key to the primary key has `toField == nil` and is not touched.

**Tests.** Fails before, passes after: `F11Tests` (3 tests, in the authoring target).

**Work package.**
- **F11.1** Apply the four hunks. Run filter `'F11Tests|CreateModelReduce|Optimizer|SquashAndOptimize'`. Done when green.

#### F08. `Model.validate()` skips Django's constructor checks

**Root cause.** The checks of an index and of a foreign key constraint are `private` and run only for `AddIndex`, `AddConstraint` and `AlterConstraint`. A model's own indexes and constraints are not checked, and there is no check of a composite primary key at all.

**Fix.** The two validators become internal and `Model.validate()` calls them, with Django's composite key checks (D4).

```diff
--- a/Sources/ZTronMigrations/Operations/IndexOperations.swift
+++ b/Sources/ZTronMigrations/Operations/IndexOperations.swift
@@ -19,7 +19,7 @@ extension IndexOperation {
     }
 }
 
-private extension Index {
+extension Index {
     // Django: django.db.models.indexes.Index.__init__, the checks that apply to SQLite
     /// The checks Django performs when an index is constructed.
     func validate() throws {
```

```diff
--- a/Sources/ZTronMigrations/Operations/ConstraintOperations.swift
+++ b/Sources/ZTronMigrations/Operations/ConstraintOperations.swift
@@ -1,4 +1,4 @@
-private extension Constraint {
+extension Constraint {
     /// What registration checks about a constraint an operation carries: its SQL fragments, and for
     /// a foreign key that both sides name the same number of columns, because the fork's builder
     /// traps on a mismatch.
```

In the next diff, leave out the three lines of the loop that calls `requireReferences`; F26.2 adds them.

```diff
--- a/Sources/ZTronMigrations/State/Model.swift
+++ b/Sources/ZTronMigrations/State/Model.swift
@@ -327,6 +327,7 @@ extension Model {
         for index in indexes where !index.fields.isEmpty && !index.expressions.isEmpty {
             throw MigrationError.badMigration("Index.fields and expressions are mutually exclusive.")
         }
+        try validateParts()
         let fragments = indexes.flatMap { $0.expressions + ($0.condition.map { [$0] } ?? []) } +
             constraints.flatMap(\.fragments) +
             fields.pairs.compactMap { $0.field.generated?.expression } +
@@ -338,6 +339,31 @@ extension Model {
             )
         }
     }
+
+    /// The checks Django performs when the parts of a model are constructed: its indexes, its
+    /// composite primary key, its foreign keys and its constraints.
+    private func validateParts() throws {
+        // Django: django.db.models.indexes.Index.__init__, which AddIndex runs for the index it carries.
+        for index in indexes {
+            try index.validate()
+        }
+        // Django: django.db.models.fields.composite.CompositePrimaryKey.__init__
+        for members in fields.pairs.compactMap(\.field.compositeFields) {
+            if members.isEmpty || Set(members).count != members.count {
+                throw MigrationError.badMigration("CompositePrimaryKey args must be unique strings.")
+            }
+            if members.count == 1 {
+                throw MigrationError.badMigration("CompositePrimaryKey must include at least two fields.")
+            }
+        }
+        for (fieldName, field) in fields.pairs {
+            try field.requireReferences(fieldName, model: name)
+        }
+        // What AddConstraint checks about the constraint it carries: the two sides of a foreign key.
+        for constraint in constraints {
+            try constraint.validate(model: name)
+        }
+    }
 }
 
 // MARK: - Keys, references and option values
```

**Why it adds no defect.**
- The existing checks run first and unchanged, so every message a model produced before is still the one it produces.
- Each new check refuses a declaration Django refuses when it is constructed. Three of them could not work here either: an index without a field or an expression is a syntax error in SQLite, a foreign key constraint with unequal sides fails when the table is written, and `primaryKey()` creates a table without a key.
- Two refusals are new for declarations that produced a table: `primaryKey("p")` with a single member and a key with a repeated member (D4). No documentation example or source file uses either.
- The fragment check inside `Constraint.validate(model:)` has the same message as the one `Model.validate()` already runs first, so it can never be the one that fires.

**Tests.** Fails before, passes after: `F08Tests` (5 tests).

**Work package.**
- **F08.1** Drop `private` twice and add `validateParts` without the `requireReferences` loop. Run filter `'F08Tests|ModelTests|CreateModelTests|IndexOperationsTests|ConstraintOperationsTests|MigrationDeclarationTests'`. Done when green.

#### F26. Foreign key clauses written before `references` are dropped

**Root cause.** `onDelete`, `onUpdate`, `deferrable` and `unconstrained` assign through `$0.relation?`, which does nothing while the field has no relation.

**Fix.** A clause written first is kept on a relation without a target, which `references(_:_:)` then completes (it already keeps an existing relation's clauses). A field that is left with such a relation is reported (D14).

```diff
--- a/Sources/ZTronMigrations/State/Field.swift
+++ b/Sources/ZTronMigrations/State/Field.swift
@@ -201,7 +201,7 @@ extension Field {
     /// - Parameter action: The action, or `nil` for none.
     /// - Returns: A copy of the field.
     public func onDelete(_ action: TableBuilder.Dependency?) -> Field {
-        with { $0.relation?.onDelete = action }
+        withRelation { $0.onDelete = action }
     }
 
     /// The `ON UPDATE` action of a foreign key.
@@ -209,7 +209,7 @@ extension Field {
     /// - Parameter action: The action, or `nil` for none.
     /// - Returns: A copy of the field.
     public func onUpdate(_ action: TableBuilder.Dependency?) -> Field {
-        with { $0.relation?.onUpdate = action }
+        withRelation { $0.onUpdate = action }
     }
 
     /// When a foreign key is checked. The default is `DEFERRABLE INITIALLY DEFERRED`, as Django emits.
@@ -217,14 +217,35 @@ extension Field {
     /// - Parameter mode: The mode, or `nil` for a constraint that is checked immediately.
     /// - Returns: A copy of the field.
     public func deferrable(_ mode: Deferrable?) -> Field {
-        with { $0.relation?.deferrable = mode }
+        withRelation { $0.deferrable = mode }
     }
 
     /// Keeps the relation in state but emits no `REFERENCES` clause. Django: `db_constraint=False`.
     ///
     /// - Returns: A copy of the field.
     public func unconstrained() -> Field {
-        with { $0.relation?.dbConstraint = false }
+        withRelation { $0.dbConstraint = false }
+    }
+
+    /// Changes a clause of the foreign key. A clause may be written before `references(_:_:)`: it is
+    /// kept on a relation without a target, which `references` then completes. A field that is left
+    /// with such a relation is a mistake `requireReferences` reports.
+    private func withRelation(_ change: (inout FieldRelation) -> Void) -> Field {
+        with {
+            var relation = $0.relation ?? FieldRelation(to: "")
+            change(&relation)
+            $0.relation = relation
+        }
+    }
+
+    /// Refuses a field with foreign key clauses that never got `references(_:_:)`.
+    func requireReferences(_ name: String, model: String) throws {
+        if relation?.to.isEmpty == true {
+            throw MigrationError.badMigration(
+                "The field \(pythonRepr(name)) of model \(model) has foreign key clauses (onDelete, onUpdate, " +
+                    "deferrable or unconstrained) but no references(_:_:)."
+            )
+        }
     }
 
     package func with(_ change: (inout Field) -> Void) -> Field {
```

`requireReferences` is called where a field is validated: in `Model.validateParts` (the three lines left out in F08.1) and in the two operations that carry a field.

```diff
--- a/Sources/ZTronMigrations/Operations/FieldOperations.swift
+++ b/Sources/ZTronMigrations/Operations/FieldOperations.swift
@@ -155,6 +163,7 @@ package struct AddField: FieldOperation, Equatable {
 
     package func validate() throws {
         try OperationFragments.validate(field.fragments, model: modelName)
+        try field.requireReferences(name, model: modelName)
     }
 
     package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
@@ -306,6 +315,7 @@ package struct AlterField: FieldOperation, Equatable {
 
     package func validate() throws {
         try OperationFragments.validate(field.fragments, model: modelName)
+        try field.requireReferences(name, model: modelName)
     }
 
     package func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
```

The existing test that pins the no-op is replaced by two:

```diff
--- a/Tests/ZTronMigrationsTests/State/FieldTests.swift
+++ b/Tests/ZTronMigrationsTests/State/FieldTests.swift
@@ -153,11 +153,27 @@ class FieldTests: XCTestCase {
         XCTAssertNil(field.references("ztron.Map").relation?.toField)
     }
 
-    func test_relationModifiers_doNothingWithoutARelation() {
-        XCTAssertEqual(Field(Int.self), Field(Int.self).onDelete(.cascade).onUpdate(.cascade).deferrable(nil).unconstrained())
+    func test_relationModifiers_areKeptForReferencesWhateverTheOrder() {
+        let after = Field(Int.self).references("Tool").onDelete(.cascade).onUpdate(.cascade).deferrable(nil).unconstrained()
+        let before = Field(Int.self).onDelete(.cascade).onUpdate(.cascade).deferrable(nil).unconstrained().references("Tool")
+        XCTAssertEqual(after, before)
         XCTAssertFalse(Field(Int.self).isRelation)
     }
 
+    func test_relationModifiers_withoutReferencesAreReported() {
+        XCTAssertNoThrow(try Field(Int.self).requireReferences("tool", model: "Gallery"))
+        XCTAssertNoThrow(try Field(Int.self).references("Tool").onDelete(.cascade).requireReferences("tool", model: "Gallery"))
+        XCTAssertThrowsError(try Field(Int.self).onDelete(.cascade).requireReferences("tool", model: "Gallery")) { error in
+            XCTAssertEqual(
+                MigrationError.badMigration(
+                    "The field 'tool' of model Gallery has foreign key clauses (onDelete, onUpdate, deferrable or " +
+                        "unconstrained) but no references(_:_:)."
+                ),
+                error as? MigrationError
+            )
+        }
+    }
+
     func test_generated_takesTheTypeOfItsOutputField() {
         let name = SQLite.Expression<String>("name")
         let field = Field.generated(name.uppercaseString, as: .char(30), stored: true)
```

**Why it adds no defect.**
- A field that calls `references` first behaves as before: `withRelation` finds the relation and changes it, which is what the optional chain did.
- A field that calls a clause first and `references` later now has the clause; that is the finding. Both orders give equal fields (`FieldTests` asserts it), so states compare equal whichever order a declaration uses.
- A field with a clause and no `references` is the one new refusal. Every verb validates before it builds a state (F06), so the relation without a target is reported before anything could try to resolve it.
- A field without any clause has no relation, as before.

**Tests.** Fails before, passes after: `F26Tests` (2 tests). Regression: the two `FieldTests` above and `F26RegressionTests`.

**Work packages.**
- **F26.1** Change the four modifiers and add `withRelation` and `requireReferences` in Field.swift; replace the test in FieldTests.swift. Run filter `'FieldTests|F26Tests'`. Done when `FieldTests` is green (`F26Tests` is already green here).
- **F26.2** Add the loop in `Model.validateParts` and the line in `AddField.validate` and `AlterField.validate`. Run filter `'F26Tests|F08Tests|ModelTests|FieldOperation|MigrationDeclarationTests'`. Done when green.

#### End of stage 3

- **S3.T** Add `Tests/ZTronMigrationsTests/Verification/OperationsRegressionTests.swift` from section 9.3. Run filter `'F(09|26|27)RegressionTests'`. Done when green (6 tests).
- **C3** Run the checkpoint command.

### Stage 4: authoring

#### F16. A nested value type is written by its bare name

**Root cause.** `Field(_:)` records the type with `String(describing:)`, which gives `Rating` for `Catalog.Rating`. The writer prints that, and the written file does not compile or names another type.

**Fix.** The reflected name without its module (D16).

```diff
--- a/Sources/ZTronMigrations/State/Field+Constructors.swift
+++ b/Sources/ZTronMigrations/State/Field+Constructors.swift
@@ -7,10 +7,24 @@ extension Field {
     ///
     /// - Parameter type: The value type. The column is declared as `V.declaredDatatype`.
     public init<V: Value>(_ type: V.Type) {
-        self.init(kind: .value(String(describing: type)), datatype: V.declaredDatatype)
+        self.init(kind: .value(Self.sourceName(of: type)), datatype: V.declaredDatatype)
         emptyStringsAllowed = ["TEXT", "BLOB"].contains(V.declaredDatatype.uppercased())
     }
 
+    /// The name that names a type in a written migration: with the types it is nested in, without
+    /// its module. `String(describing:)` gives `Rating` for `Catalog.Rating`, which names another
+    /// type or none.
+    ///
+    /// A type the reflected name cannot name from another file, one declared in a function or
+    /// `private`, keeps its bare name.
+    static func sourceName<V>(of type: V.Type) -> String {
+        let qualified = String(reflecting: type)
+        guard !qualified.contains("("), let dot = qualified.firstIndex(of: ".") else {
+            return String(describing: type)
+        }
+        return String(qualified[qualified.index(after: dot)...])
+    }
+
     /// A column with a declared type given as SQL, for example `"varchar(30)"`.
     ///
     /// - Parameter datatype: The declared type. It is fixed text of the declaration, never a client value.
```

**Why it adds no defect.**
- For a top-level type the result is the old one: `Swift.String` gives `String`, `MyApp.Rating` gives `Rating`.
- A type the reflected name cannot name from another file (declared in a function, or `private`) has `(` in that name and keeps its bare name, as before.
- The name is computed again on every run, for the declared model and for the migration alike, so two states never disagree because of it.

**Tests.** Fails before, passes after: `F16Tests`. Regression: `F16RegressionTests`.

**Work package.**
- **F16.1** Apply the hunk. Run filter `'F16Tests|FieldTests|SwiftSourceTests|MigrationWriterTests|DocumentationExamples'`. Done when green.

#### F28. An infinite or NaN `Double` is written as `inf`, `-inf` or `nan`

**Root cause.** The writer prints a `Double` with `String(describing:)`.

**Fix.**

```diff
--- a/Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift
+++ b/Sources/ZTronMigrationsAuthoring/Writer/SwiftSource.swift
@@ -51,7 +51,7 @@ package enum SwiftSource {
         case let integer as Int:
             return String(integer)
         case let double as Double:
-            return String(describing: double)
+            return self.double(double)
         case let text as String:
             return string(text)
         case let blob as Blob:
@@ -61,6 +61,18 @@ package enum SwiftSource {
         }
     }
 
+    /// A `Double` as Swift source. `String(describing:)` gives `inf`, `-inf` and `nan` for the values
+    /// that are not finite, which are not Swift.
+    package static func double(_ value: Double) -> String {
+        if value.isNaN {
+            return "Double.nan"
+        }
+        if value.isInfinite {
+            return value < 0 ? "-Double.infinity" : "Double.infinity"
+        }
+        return String(describing: value)
+    }
+
     /// A fragment as an expression of the fork: `SQLite.Expression<Bool>("(\"position\" >= ?)", [0])`.
     package static func expression(_ fragment: SQLFragment, as type: String = "Bool") throws -> String {
         let bindings = try fragment.bindings.map(binding).joined(separator: ", ")
@@ -92,7 +104,7 @@ package enum SwiftSource {
         switch value {
         case .string(let text): string(text)
         case .integer(let integer): String(integer)
-        case .double(let double): String(describing: double)
+        case .double(let double): double.isFinite ? String(describing: double) : ".double(\(self.double(double)))"
         case .bool(let bool): bool ? "true" : "false"
         case .list(let values): "[" + values.map(option).joined(separator: ", ") + "]"
         }
```

**Why it adds no defect.** A finite value takes the same branch and gives the same text as before, in both places. Only the three values that are not finite change, and what they change from did not compile. An option value is written as `.double(...)` in that case because it stands where a float literal stood.

**Tests.** Fails before, passes after: `F28Tests` (the written file is type-checked). Regression: `F28RegressionTests`.

**Work package.**
- **F28.1** Apply the three hunks. Run filter `'F28Tests|SwiftSourceTests|MigrationWriterTests'`. Done when green.

#### F18. A rename of a composite primary key member cannot be written

**Root cause.** `generateAlteredFields` compares the old key (`name`, `tab`) with the new one (`title`, `tab`) and plans an `AlterField` of the key, which the writer cannot serialize. The comparison already maps foreign key targets back through the renames of the run, but not the members of a composite key.

**Fix.** The members are mapped back too (D8).

```diff
--- a/Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift
+++ b/Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector+Fields.swift
@@ -139,6 +139,11 @@ extension MigrationAutodetector {
     /// a foreign key that was repointed to a model renamed in the same run. Here the target is mapped
     /// back through the rename, and the operation, if one is needed, carries the field as declared.
     private func beforeRenames(_ definition: Field, in model: ModelKey) -> Field {
+        if let members = definition.compositeFields {
+            // A composite primary key names its members, and the old state names them as they were
+            // before the renames of this run: `RenameField` rewrites them in the state.
+            return definition.with { $0.compositeFields = members.map { renamedFields[FieldKey(model, $0)] ?? $0 } }
+        }
         guard let relation = definition.relation else {
             return definition
         }
```

**Why it adds no defect.**
- Only the comparison of a composite key changes, and only for members renamed in the same run. The key then compares equal and no `AlterField` is planned.
- The `RenameField` that is planned rewrites the key's members in the state (`renameFieldReferences`) and renames the column in the database, where SQLite renames it inside `PRIMARY KEY (...)`. `F18RegressionTests` applies the written migration and finds nothing left to detect.
- A key whose members really changed still compares unequal.

**Tests.** Fails before, passes after: `F18Tests`. Regression: `F18RegressionTests`.

**Work package.**
- **F18.1** Add the five lines. Run filter `'F18Tests|MigrationAutodetectorFieldTests|MigrationAutodetectorModelTests|AutodetectorConvergence'`. Done when green.

#### F17. `DeleteModel` is written before the `RemoveField` of a foreign key to it

**Root cause.** In the default mode nothing orders the two. The migration applies, so the rehearsal passes, but it cannot be unapplied: undoing the `RemoveField` first adds a foreign key to a model that is not back yet.

**Fix.** Django's first dependencies of `DeleteModel` are derived in the default mode too (D7), next to the generated-column order that is already always derived. With `inferringDependencies()` the same rule is already part of `RelationalDependencies`.

```diff
--- a/Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift
+++ b/Sources/ZTronMigrationsAuthoring/Autodetector/GeneratedColumnDependencies.swift
@@ -48,3 +48,34 @@ package struct GeneratedColumnDependencies: OperationDependencyProvider {
             .map { OperationDependency(key.app, key.name, $0.name, .remove) }
     }
 }
+
+// Django: the first dependencies of DeleteModel in
+// django.db.migrations.autodetector.MigrationAutodetector.generate_deleted_models
+/// The order a deleted model forces on the foreign keys that point at it: they are removed, or
+/// altered to point elsewhere, before the model is deleted.
+///
+/// The other order applies as well, which is why the rehearsal lets it through, but it cannot be
+/// unapplied: undoing the `RemoveField` first adds a foreign key to a model that is not back yet.
+/// Like the order of a generated column this is always derived, from the relations of the old state.
+package struct DeletedModelDependencies: OperationDependencyProvider {
+    package init() {}
+
+    package func dependencies(of operation: any MigrationOperation, appLabel: String, from: ProjectState,
+                              to: ProjectState) -> [OperationDependency] {
+        guard let operation = operation as? DeleteModel else {
+            return []
+        }
+        var dependencies = [OperationDependency]()
+        // We're referenced in another field's FK
+        for (related, references) in from.relations[ModelKey(appLabel, operation.name)].pairs {
+            for name in references.fields.keys {
+                dependencies.append(OperationDependency(related.app, related.name, name, .remove))
+                dependencies.append(OperationDependency(related.app, related.name, name, .alter))
+            }
+            for name in references.constraints.keys {
+                dependencies.append(OperationDependency(related.app, related.name, name, .removeIndexOrConstraint))
+            }
+        }
+        return dependencies
+    }
+}
```

```diff
--- a/Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector.swift
+++ b/Sources/ZTronMigrationsAuthoring/Autodetector/MigrationAutodetector.swift
@@ -131,7 +131,8 @@ package final class MigrationAutodetector {
         // What a generated column needs of its own table is derived either way; Django's lists have
         // it in a place of their own, which `RelationalDependencies` keeps.
         let derived: [any OperationDependencyProvider] = infersDependencies
-            ? [RelationalDependencies(swappables: swappables)] : [GeneratedColumnDependencies()]
+            ? [RelationalDependencies(swappables: swappables)]
+            : [GeneratedColumnDependencies(), DeletedModelDependencies()]
         self.providers = [DeclaredDependencies(declarations)] + derived + providers
         existingApps = Set(fromState.modelKeys.map(\.app))
         renamedFromState = fromState
```

The existing test that pins the old order changes. Also rename it to `test_deletedModel_followsTheRemovalOfAForeignKeyToIt` and reword its comment: "Row 4: `RemoveField` of a foreign key precedes the `DeleteModel` of its target, as in Django (test_foreign_key_removed_before_target_model)."

```diff
--- a/Tests/ZTronMigrationsAuthoringTests/Autodetector/AutodetectorGeneratorOrderTests.swift
+++ b/Tests/ZTronMigrationsAuthoringTests/Autodetector/AutodetectorGeneratorOrderTests.swift
@@ -63,9 +63,9 @@ class AutodetectorGeneratorOrderTests: AutodetectorTestCase {
     func test_deletedModel_precedesTheRemovalOfAForeignKeyToIt() throws {
         let changes = try autodetector([Fixture.authorWithPublisher, Fixture.publisher], [Fixture.authorName]).detectChanges()
         assertNumberMigrations(changes, "testapp", 1)
-        assertOperationTypes(changes, "testapp", 0, ["DeleteModel", "RemoveField"])
-        XCTAssertEqual((try operation(changes, "testapp", 0, 0) as DeleteModel).name, "Publisher")
-        XCTAssertEqual(try operation(changes, "testapp", 0, 1), RemoveField(modelName: "author", name: "publisher"))
+        assertOperationTypes(changes, "testapp", 0, ["RemoveField", "DeleteModel"])
+        XCTAssertEqual(try operation(changes, "testapp", 0, 0), RemoveField(modelName: "author", name: "publisher"))
+        XCTAssertEqual((try operation(changes, "testapp", 0, 1) as DeleteModel).name, "Publisher")
     }
 
     /// What the order of the generators guarantees on its own: every `CreateModel` ahead of the
```

**Why it adds no defect.**
- The rule adds edges from a `DeleteModel` to the removal or alteration of fields and constraints that point at the model. A dependency that matches no generated operation is ignored, as for every other rule.
- It cannot close a cycle: nothing in the default mode makes a `RemoveField` wait for a `DeleteModel` (declared dependencies add the same direction, and the generated-column rule orders fields of one table).
- With `inferringDependencies()` the provider list is unchanged.
- Across apps the rule becomes a dependency between the two generated migrations, as in Django.

**Tests.** Fails before, passes after: `F17Tests` (the written migration is applied and unapplied). The changed order test pins the order.

**Work package.**
- **F17.1** Add the provider, put it in the list, change the test. Run filter `'F17Tests|AutodetectorGeneratorOrder|MigrationAutodetector|RelationalDependencies|DeclaredDependencies|MakeMigrations'`. Done when green.

#### F19. `makeMigrations` writes `.after(swappable:)` for a setting the migrator was never given

**Root cause.** The autodetector resolves an unset swappable setting to the model that declares it and writes the dependency. The migrator refuses such a dependency when the file is registered, so neither `migrate` nor the next `makeMigrations` gets past it.

**Fix.** `makeMigrations` applies the migrator's rule to what it is about to write and refuses (D9).

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+MakeMigrations.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+MakeMigrations.swift
@@ -127,6 +127,7 @@ extension MigrationAuthor {
             }
             return MakeMigrationsResult()
         }
+        try requireKnownSwappables(changes.flatMap(\.value))
         if updates {
             return MakeMigrationsResult(written: try writeToLastMigrationFiles(changes, db), hasChanges: true)
         }
@@ -135,6 +136,23 @@ extension MigrationAuthor {
         return MakeMigrationsResult(written: try writeMigrationFiles(changes), hasChanges: true)
     }
 
+    // Django: `getattr(settings, dependency.model_name)` in MigrationAutodetector._resolve_dependency,
+    // which stops makemigrations for a setting that is not defined
+    /// Refuses a generated migration that depends on a swappable setting the migrator was never
+    /// given. The migrator refuses such a migration when it is registered, so writing it would leave
+    /// files that neither `migrate` nor the next `makeMigrations` accepts.
+    private func requireKnownSwappables(_ migrations: [Migration]) throws {
+        for migration in migrations {
+            for case .swappable(let setting) in migration.dependencies where migrator.swappableDependency(setting) == nil {
+                throw MigrationError.command(
+                    "Migration \(migration) would depend on the swappable setting \(pythonRepr(setting)), which was " +
+                        "never given to swappable(_:_:). Give it to the migrator and run makemigrations again. " +
+                        "Nothing was written."
+                )
+            }
+        }
+    }
+
     // Django: str.isidentifier, for ASCII and letters
     /// Whether a name starts with a letter or an underscore and goes on with letters, digits and underscores.
     static func isIdentifier(_ name: String) -> Bool {
```

**Why it adds no defect.**
- The check refuses exactly the migrations `Migrator.validateDeclarations` would refuse once written, and nothing else: it uses the same function, `swappableDependency`.
- It runs before the rehearsal, before `--update` and before any file is written, so a refusal leaves no file.
- A run whose migrations have no swappable dependency, or whose settings were given, does not enter the loop body.

**Tests.** Fails before, passes after: `F19Tests`. Regression: `F19RegressionTests` (the message, and no file). `MigrationAutodetectorSwappableTests` pass unchanged.

**Work package.**
- **F19.1** Apply the two hunks. Run filter `'F19Tests|Swappable|MakeMigrations'`. Done when green.

#### F20. `squash` rehearses from the state before the first squashed migration only

**Root cause.** A later squashed migration may depend on another app. The rehearsal starts from the state before the first one, where that app's models do not exist yet.

**Fix.** The rehearsal starts from the state before all of them: `projectState(nodes:atEnd: false)` with every squashed key leaves the squashed migrations out and keeps what they depend on.

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
@@ -72,10 +76,10 @@ extension MigrationAuthor {
         guard !candidates.loader.diskMigrations.contains(squash.key), store.read(squash.name + ".swift", app: app) == nil else {
             throw MigrationError.command("Migration \(squash.name) already exists. Use a different name.")
         }
-        if let first = toSquash.first {
-            try Rehearsal.run([squash], from: candidates.loader.projectState(nodes: [first.key], atEnd: false),
-                              routing: migrator.routing)
-        }
+        // The state before all of them: what the first one starts from, and what the other apps the
+        // later ones depend on have added by then.
+        try Rehearsal.run([squash], from: candidates.loader.projectState(nodes: toSquash.map(\.key), atEnd: false),
+                          routing: migrator.routing)
         // Write out the new migration file.
         let location = try store(squash)
         write("Created new squashed migration \(location)", .heading)
```

**Why it adds no defect.**
- For a squash whose migrations depend on nothing outside the first one's dependencies, the two states are the same.
- `toSquash` is never empty (it ends with the migration that was asked for), so dropping the `if let` changes nothing.
- Only the starting state of the rehearsal changes. What is written is unchanged.

**Tests.** Fails before, passes after: `F20Tests` (2 tests). `SquashAndOptimizeTests` pass unchanged.

**Work package.**
- **F20.1** Apply the hunk. Run filter `'F20Tests|SquashAndOptimize'`. Done when green.

#### F30. `optimize` of a migration that a squash replaces fails with an internal error

**Root cause.** The rehearsal state is read from the graph with replacements applied, where the replaced migration is not a node.

**Fix.** When the node is missing, the state comes from a loader that does not replace.

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
@@ -163,7 +167,11 @@ extension MigrationAuthor {
         }
         // Set the new migration optimizations, and write out the optimized migration file.
         let optimizedMigration = migration.with(Operations(newOperations))
-        try Rehearsal.run([optimizedMigration], from: loader.projectState(nodes: [migration.key], atEnd: false),
+        // A migration that a squash replaces is not a node of the graph the loader builds; the
+        // graph without replacements has it, as Django finds it among the migrations on disk.
+        let states = loader.graph[migration.key] != nil
+            ? loader : try MigrationLoader(migrator, connection: nil, replaceMigrations: false)
+        try Rehearsal.run([optimizedMigration], from: states.projectState(nodes: [migration.key], atEnd: false),
                           routing: migrator.routing)
         let location = try store(optimizedMigration)
         write("Optimized migration \(location)", .heading)
```

**Why it adds no defect.** When the migration is a node of the graph, `states` is the loader that was used before. The second loader is built only in the case that threw.

**Tests.** Fails before, passes after: `F30Tests`.

**Work package.**
- **F30.1** Apply the hunk. Run filter `'F30Tests|SquashAndOptimize'`. Done when green.

#### F29. Interactive `squashmigrations -v 0` asks without listing

**Root cause.** The candidates are listed at verbosity 1 and above. Django lists them when `verbosity > 0 or interactive`.

**Fix.**

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+Squash.swift
@@ -24,7 +24,9 @@ extension MigrationAuthor {
     ///   - app: The label of the app.
     ///   - startName: The first migration to squash, or `nil` for the app's first.
     ///   - endName: The last migration to squash.
-    func squashCandidates(_ app: String, from startName: String?, through endName: String) throws -> SquashCandidates {
+    ///   - asks: `true` when a question follows; the candidates are then listed at every verbosity.
+    func squashCandidates(_ app: String, from startName: String?, through endName: String,
+                          asks: Bool = false) throws -> SquashCandidates {
         // Validate app_label.
         try requireApp(app)
         // Load the current graph state, check the app and migration they asked for exists.
@@ -49,9 +51,11 @@ extension MigrationAuthor {
             toSquash = Array(toSquash[index...])
         }
         // Tell them what we're doing and optionally ask if we should proceed.
-        write("Will squash the following migrations:", .heading)
+        // Django: `if self.verbosity > 0 or self.interactive`
+        let level = asks ? 0 : 1
+        write("Will squash the following migrations:", .heading, at: level)
         for squashed in toSquash {
-            write(" - \(squashed.name)")
+            write(" - \(squashed.name)", at: level)
         }
         return SquashCandidates(app: app, loader: loader, start: start, end: migration, migrations: toSquash)
     }
```

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift
@@ -184,7 +199,8 @@ extension MigrationAuthor {
         }
         let positionals = command.positionals
         let start = positionals.count == 3 ? positionals[1] : nil
-        let candidates = try author.squashCandidates(positionals[0], from: start, through: positionals[positionals.count - 1])
+        let candidates = try author.squashCandidates(positionals[0], from: start, through: positionals[positionals.count - 1],
+                                                     asks: !command.has("no-input"))
         if !command.has("no-input") {
             var answer: String?
             repeat {
```

**Why it adds no defect.** `asks` defaults to `false`, so `squash(...)` called from code lists as before. The command line passes `true` only when it is going to ask, and then only the level of the three lines changes. With `--no-input -v 0` nothing is printed, as before.

**Tests.** Fails before, passes after: `F29Tests`. Regression: `CommandLineRegressionTests.test_squashWithoutAQuestion_atVerbosityZero_printsNothing`.

**Work package.**
- **F29.1** Apply the three hunks. Run filter `'F29Tests|CommandLineTests|SquashAndOptimize'`. Done when green.

#### F31. The command line exits 2 for an unknown command, for no command and for help

**Root cause.** `runCommandLine` hands everything to the parser, which treats all three as a command line that does not parse. `manage.py` answers them before any command parses: no command is `help` and exits 0, and an unknown command exits 1.

**Fix.** The same order (D15). `CommandLineParser.parse` is unchanged.

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/MigrationAuthor+CommandLine.swift
@@ -15,8 +15,23 @@ extension MigrationAuthor {
     func runCommandLine(_ arguments: [String], databases: [String: Connection], console: (any MigrationOutput)? = nil,
                         prompt: any PromptIO = TerminalPrompt()) -> Int32 {
         let fallback = console ?? ConsoleOutput()
+        // Django: django.core.management.ManagementUtility.execute and fetch_command, which answer
+        // before any command parses its arguments: no command is `help`, and an unknown one exits with 1.
+        let rest = Array(arguments.dropFirst())
+        let asksForHelp = rest.isEmpty || rest.first == "help" || rest == ["--help"] || rest == ["-h"]
+        let named = rest.first == "help" ? rest.dropFirst().first : (asksForHelp ? nil : rest.first)
+        if let named, !CommandLineParser.commands.contains(named) {
+            let program = arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "manage.py"
+            fallback.write("Unknown command: \(pythonRepr(named))\nType '\(program) help' for usage.", style: .error,
+                           terminator: "\n")
+            return 1
+        }
+        if asksForHelp {
+            fallback.write(CommandLineParser.help(named ?? ""), style: .plain, terminator: "")
+            return 0
+        }
         do {
-            let command = try CommandLineParser.parse(Array(arguments.dropFirst()))
+            let command = try CommandLineParser.parse(rest)
             let colours: Bool? = command.has("force-color") ? true : (command.has("no-color") ? false : nil)
             // With `--scriptable` the log goes to the error stream, and Django removes that stream's style.
             let output = console ?? ConsoleOutput(coloured: command.has("scriptable") ? false : colours)
```

The existing assertions that pin exit code 2 change:

```diff
--- a/Tests/ZTronMigrationsAuthoringTests/Commands/CommandLineTests.swift
+++ b/Tests/ZTronMigrationsAuthoringTests/Commands/CommandLineTests.swift
@@ -133,8 +133,13 @@ class CommandLineTests: XCTestCase {
         XCTAssertEqual(2, run("migrate --frobnicate"))
         XCTAssertEqual("migrate: error: unrecognized arguments: --frobnicate\n", console.errorText)
         console = BufferedOutput()
-        XCTAssertEqual(2, run(""))
-        XCTAssertTrue(console.errorText.hasPrefix("error: a command is required"))
+        // manage.py: no command is `help` and exits with 0; an unknown command exits with 1.
+        XCTAssertEqual(0, run(""))
+        XCTAssertEqual("", console.errorText)
+        XCTAssertTrue(console.text.hasPrefix("Commands: migrate, "))
+        console = BufferedOutput()
+        XCTAssertEqual(1, run("frobnicate"))
+        XCTAssertTrue(console.errorText.hasPrefix("Unknown command: 'frobnicate'\nType '"))
         console = BufferedOutput()
         let broken = Migrator().app("notes", Migration("0001_initial").runSQL("CREATE TABLE")).authoring()
         XCTAssertEqual(1, run("migrate -v 0", broken))
```

**Why it adds no defect.**
- A command line whose first argument is one of the six commands reaches `parse` exactly as before, including `migrate --help`.
- The three inputs that change are the finding: no arguments, `help` (with or without a command), a lone `--help` or `-h`, and a first argument that is no command.
- `CommandLineParserTests` call `parse` directly and stay as they are.

**Tests.** Fails before, passes after: `F31Tests`. Regression: `CommandLineRegressionTests.test_helpInEveryForm_exitsWithZero` and `test_anUnknownCommand_exitsWithOne_alsoBehindHelp`.

**Work package.**
- **F31.1** Apply the hunk and change the existing test. Run filter `'F31Tests|CommandLineTests|CommandLineParserTests'`. Done when green.

#### F32. An unambiguous abbreviation of a long option is rejected

**Root cause.** The parser matches long options exactly. argparse, which Django's commands use, accepts a prefix that only one option starts with.

**Fix.**

```diff
--- a/Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift
+++ b/Sources/ZTronMigrationsAuthoring/Commands/CommandLineParser.swift
@@ -135,7 +135,7 @@ package enum CommandLineParser {
             spelling = String(argument.prefix(2))
             attached = String(argument.dropFirst(2))
         }
-        let long = aliases[spelling] ?? spelling
+        let long = try unabbreviated(aliases[spelling] ?? spelling, grammar, command.name)
         let key = String(long.dropFirst(2))
         if grammar.switches.contains(key) || commonSwitches.contains(key), long.hasPrefix("--") {
             guard attached == nil else {
@@ -152,6 +152,26 @@ package enum CommandLineParser {
         }
     }
 
+    // Python: argparse.ArgumentParser._get_option_tuples, with `allow_abbrev`
+    /// A long option given by a prefix that only one option of the command starts with, written out.
+    /// Anything else is returned as it is.
+    ///
+    /// - Throws: A usage error when several options start with the prefix. argparse lists them in
+    ///   the order they were added; here they are sorted.
+    private static func unabbreviated(_ long: String, _ grammar: Grammar, _ command: String) throws -> String {
+        let known = grammar.switches.union(grammar.options).union(commonSwitches).union(commonOptions)
+        guard long.hasPrefix("--"), !known.contains(String(long.dropFirst(2))) else {
+            return long
+        }
+        let spellings = known.map { "--\($0)" } + aliases.keys.filter { $0.hasPrefix("--") }
+        let matches = spellings.filter { $0.hasPrefix(long) }.sorted()
+        let options = Set(matches.map { aliases[$0] ?? $0 })
+        if options.count > 1 {
+            throw usage("ambiguous option: \(long) could match \(matches.joined(separator: ", "))", command)
+        }
+        return options.first ?? long
+    }
+
     private static func checkPositionals(_ command: ParsedCommand, _ grammar: Grammar) throws {
         let unlimited = grammar.positionals.last?.hasSuffix("...") == true
         if command.positionals.count < grammar.required.count {
```

**Why it adds no defect.**
- An argument that is an option of the command, or an alias of one, returns from the `guard` and is handled as before.
- An argument that is a prefix of nothing is returned as it is and gets the old "unrecognized arguments" error.
- Only a proper prefix of at least one option changes: it is expanded when one option fits, and reported as ambiguous when several do. Both were "unrecognized arguments" before.
- Short options (`-v`, `-n`) do not start with `--` and are not looked at.

**Tests.** Fails before, passes after: `F32Tests`. Regression: `CommandLineRegressionTests.test_abbreviatedOptions_areTakenWhenOnlyOneFits` and `test_anAmbiguousOrUnknownOption_isAUsageError`.

**Work package.**
- **F32.1** Apply the two hunks. Run filter `'F32Tests|CommandLineTests|CommandLineParserTests'`. Done when green.

#### F21. Two documentation examples do not compile

**Root cause.** The command-line executable of Index.md calls `exit` without `import Foundation`, and the same line is in the doc comment of `commandLine`. README's authoring example uses `ZTronSchema.tool`, which README's `ZTronSchema` does not declare.

**Fix.**

```diff
--- a/Documentation/Index.md
+++ b/Documentation/Index.md
@@ -620,9 +620,10 @@ was anything to optimize. Only the command line asks "Do you wish to proceed?".
 
 ### The Command Line
 
-A five-line executable gives the project Django's commands with Django's flags:
+A six-line executable gives the project Django's commands with Django's flags:
 
 ```swift
+import Foundation
 import SQLite
 import ZTronMigrationsAuthoring
 
```

```diff
--- a/Sources/ZTronMigrationsAuthoring/MigrationAuthor.swift
+++ b/Sources/ZTronMigrationsAuthoring/MigrationAuthor.swift
@@ -287,6 +287,8 @@ extension MigrationAuthor {
     /// Runs one of Django's commands with Django's arguments: `migrate`, `showmigrations`,
     /// `sqlmigrate`, `makemigrations`, `squashmigrations`, `optimizemigration`.
     ///
+    ///     import Foundation   // for exit(_:)
+    ///
     ///     exit(author.commandLine(CommandLine.arguments, databases: ["default": db]))
     ///
     /// - Parameters:
```

```diff
--- a/README.md
+++ b/README.md
@@ -22,6 +22,13 @@ enum ZTronSchema {
 
     static let migrator = Migrator()
         .app("ztron", initial, toolRating)
+
+    /// The model as it is declared now, which `makeMigrations` compares with the history.
+    static let tool = Model("Tool")
+        .field("name", Field(String.self).primaryKey())
+        .field("rating", Field(Double.self).null())
+        .field("notes", Field(String.self).null())
+        .table("TOOL")
 }
 
 try ZTronSchema.migrator.migrate(db)
```

**Why it adds no defect.** Documentation only. README's `tool` has one field more than the two migrations create, so the example does what its comment says: it writes the migration that brings the history up to the declared model.

**Tests.** Fails before, passes after: `F21Tests` (2 tests, both blocks are type-checked). `DocumentationExamplesTests` and `AuthoringDocumentationExamplesTests` pass unchanged.

**Work packages.**
- **F21.1** Change Index.md and the doc comment. Run filter `'F21Tests|DocumentationExamples'`. Done when `test_F21_commandLineExecutableOfIndexCompiles` passes.
- **F21.2** Change README.md. Run the same filter. Done when green.

#### End of stage 4

- **S4.T** Add `Tests/ZTronMigrationsAuthoringTests/Verification/AuthoringRegressionTests.swift` from section 9.4. Run filter `'F(16|18|19|28)RegressionTests|CommandLineRegressionTests'`. Done when green (9 tests).
- **C4** Run the checkpoint command. Done when no `error:` line is printed and the three targets report 0 failures.

---

## 6. Stage 5: documentation, doc comments and the changelog

These edits are prose. They were not applied in the prototype. After each package run filter `'DocumentationExamples|F21Tests'`, because the suite compiles the examples of Index.md.

**D.1 Documentation/Index.md.**

- In the table of field modifiers, the row of `.onDelete(_:)`, `.onUpdate(_:)`, `.deferrable(_:)`, `.unconstrained()`: change "the foreign key's clauses" to "the foreign key's clauses, before or after `.references(_:_:)`".
- In "Running Migrations", in the paragraph about `status`, replace "`prune` returns the keys whose history rows it deleted, and refuses while a registered squash still lists them." with "`prune` returns the keys whose history rows it deleted. While a registered squash still lists them it deletes nothing, writes Django's two notices and returns an empty list."
- In "The Command Line", replace the sentence that starts "The exit code is Django's:" with: "The exit code is Django's: 0 for success and for help (`help`, `help <command>`, `--help`, `-h`, or no command at all), 1 for a `CommandError` (printed on standard error as `CommandError: ...`), for an unknown command and for `--check` when there is something to do, 2 for a command line that does not parse and for an unknown app given to `showmigrations` or `makemigrations`, and 3 when a questioner gave up. A long option may be shortened to any prefix that only one option of the command starts with (`--dry` for `--dry-run`)."
- In "Differences from Django", add these bullets under the heading named:
  - *Applying:* "`fakeInitial()` compares table and column names as SQLite does, ignoring case for the letters A to Z only. Django casefolds, and takes `ÄRGER` for `ärger`."
  - *Applying:* "The statements the state keeps for triggers and views follow `renameField`, `renameModel`, `alterModelTable` and an `alterField` that moves a field to another column. SQLite itself rewrites them, on an in-memory database with the state's tables, so that undoing `deleteTrigger` or `deleteView` creates a statement that fits the schema."
  - *Applying:* "A remake refuses to remove or rename a column that a trigger or view refers to. What refers to a column is decided by SQLite, through a rename that is rolled back, not by the spelling of words."
  - *Applying:* "A `model_name` hint of `runSQL` or `runSwift` reaches the router as its `model` argument and stays among the hints."
  - *Optimizing:* "An operation that carries a generated column counts as referring to every field of its model, and no field operation of that model changes places with it: its SQL names columns, which need not be named after their fields."
  - *Authoring:* "A `deleteModel` waits for the removal of the foreign keys that point at the model, with or without `inferringDependencies()`: the other order applies but cannot be unapplied."
  - *Authoring:* "The command line lists the candidates of an ambiguous abbreviation in alphabetical order, and does not suggest a command for an unknown one."
- In the same section, extend two existing bullets:
  - "Undoing `deleteModel` brings the indexes of `indexTogether` back with the table." Add: "It also brings back the triggers on the table, which SQLite drops with it; `deleteModel` takes them out of the state."
  - "A `createModel` that absorbs a `renameField` also renames the field inside a composite primary key and inside foreign key constraints". Add after "foreign key constraints": ", and in the model's own foreign keys to that field".

**D.2 Doc comments.**

- Sources/ZTronMigrations/Commands/Migrator+Verbs.swift, `prune`: replace the `Returns` and `Throws` lines with "- Returns: The keys whose rows were deleted. Empty when a squash still has to be recorded first, which is written to the output as Django writes it." and "- Throws: `MigrationError` for inconsistent declarations or history."
- Same file, `show` and `showPlan`: extend `Throws` to "`MigrationError.command` for an unknown app label, and `MigrationError` for inconsistent declarations."
- Sources/ZTronMigrations/Core/MigrationRouter.swift, parameter `model`: "The model's name in lower case; for a `runSQL` or `runSwift` operation its `model_name` hint; `nil` otherwise."
- Sources/ZTronMigrations/Core/MigrationRecorder.swift, `hasTable`: add "A view of that name is not the table."
- Sources/ZTronMigrations/Operations/FieldOperations.swift, `referencesLocally`: replace "The expression of a generated column is stored as SQL, so it is scanned for the name as an identifier." with "The expression of a generated column is stored as SQL that names columns, so a generated column counts as referring to every field."
- Sources/ZTronMigrations/Extensions/Triggers.swift (`DeleteTrigger`) and Views.swift (`DeleteView`): after "because the state still has the statement that created the trigger" (or "view") add ", rewritten for the renames since".

**D.3 CHANGELOG.md.** Under "0.1.0 (unreleased)" add:

```
* Triggers and views kept in the state follow renames, and the triggers of a table come back when
  `deleteModel` is undone
* A remake asks SQLite which triggers and views refer to a column it removes
* Every verb validates the declarations before it touches the database
* The command line answers help and unknown commands as `manage.py` does, and takes abbreviated
  long options
```

## 7. Final gates

Run each once, after C4 and stage 5.

- **G1 Build and suite, warnings as errors.**

  ```bash
  swift test -Xswiftc -warnings-as-errors 2>&1 | grep -E "error|warning:|Executed [0-9]{2,} tests" | sort -u | tail -n 12
  ```

  Done when no `error` or `warning:` line is printed and the three totals read `Executed 1222 tests`, `Executed 370 tests` and `Executed 31 tests, with 1 test skipped`, each with `0 failures`.
- **G2 Lint.** `make lint`. Done when it prints no violation. If it reports one in code this design introduced, fix the shape (split a function, wrap a line) without changing behaviour, and run the filter of that finding again.
- **G3 Coverage.** `make coverage`. Done when it exits 0. The report it prints covers one test bundle; see section 8.

Report at the end: the three `Executed` lines of G1, the result of G2 and G3, the decisions of section 3 that were overruled, and any package that needed a second attempt.

## 8. What this design does not cover

Each item is something noticed while designing that is outside the 32 findings, or a limit of a fix that is stated instead of hidden.

- **F09, a keyword-named column without quotes.** A hand-written fragment such as `Expression<Bool>(literal: "desc <> ''")` on a field named `desc` is no longer renamed with the field. It fails loudly at the next statement that writes the fragment. Quote the column, or build the fragment with the DSL.
- **F14 and F02, statements that depend on the shape of a table.** `INSERT INTO t VALUES (...)` without a column list and `SELECT *` do not name a column, so neither SQLite's rename nor the old scan sees that removing a column changes them. This is as before.
- **F13, collected column renames.** The editor tracks table renames that were only collected, not column renames. A remake printed after a collected `RENAME COLUMN` in the same migration still prints a dependent trigger with the old column name.
- **F03, statements outside the state.** A trigger or view that reads a table the state does not know keeps its text through a rename. That is today's behaviour for every statement.
- **F01, triggers on views.** Dropping a view drops its `INSTEAD OF` triggers the same way. `deleteView` does not restore them when it is undone.
- **F18, changing the members of a composite key.** It still ends in "Cannot serialize". Django writes an `AlterField` that changes nothing in the database, and documents that it cannot migrate such a change.
- **F22, other name comparisons.** `Introspection.tableExists`, `SchemaEditor.noteAffected` and `SQLToken.name` still fold with `lowercased()`. In the identifier scan that can only find too much. They were not part of the finding.
- **F25, which squashes block a prune.** Django looks at the unregistered applied migrations of every app; the port looks at those of the pruned app. Unchanged.
- **F31 and F32.** "Did you mean ...?" and argparse's order of ambiguous candidates are not reproduced (D15).
- **F06, cost.** Every verb builds the project state once more. If that ever matters for a large history, the loader's state could be shared between `validate()` and the verb.
- **The coverage gate reads one test bundle.** `make coverage` takes the first `*.xctest` it finds. On this machine its report listed ZTronMigrations and ZTronMigrationsUI and left ZTronMigrationsAuthoring out. This is a defect of the Makefile that the audit did not report; it is not fixed here.
- **The other traits.** Nothing was built with `SQLiteSwiftCSQLite` or `SQLCipher`. The stand-in database of F03 uses a plain in-memory `Connection()`.
- **ZTRON_MIGRATIONS_DESIGN.md** in ZTronDataModel is not updated (see the end of section 3).

## 9. Regression test files

Each file is added whole, at the end of its stage, by the package named.

### 9.1 Tests/ZTronMigrationsTests/Verification/RunningRegressionTests.swift (S1.T)

```swift
import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F04, F06, F22, F24 and F25: what the proofs do not pin.
final class RunningRegressionTests: MigrationTestCase {
    private struct Recorder: MigrationRouter {
        let asked: @Sendable (String?, [String: String]) -> Void

        func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
            asked(model, hints)
            return nil
        }
    }

    // F04
    func test_anExplicitModel_winsOverTheHint_andTheHintStaysAHint() {
        nonisolated(unsafe) var asked = [String]()
        let routing = MigrationRouting(routers: [Recorder { model, hints in
            asked.append("\(model ?? "nil") \(hints["model_name"] ?? "nil")")
        }])
        _ = routing.allowMigrate(app: "a", model: "pony", hints: ["model_name": "rider"])
        _ = routing.allowMigrate(app: "a", hints: ["model_name": "rider"])
        _ = routing.allowMigrate(app: "a", hints: ["other": "x"])
        XCTAssertEqual(["pony rider", "rider rider", "nil nil"], asked)
    }

    // F06
    func test_everyVerb_reportsWhatValidateReports() {
        let broken = Migrator().app(
            "library",
            Migration("0001_initial").createModel(Model("Author").field("name", .char(100))),
            Migration("0002_ghost").after("0001_initial").addField("Ghost", "name", .char(100))
        )
        let expected = MigrationError.invalid("No installed app with label 'library' has a model named 'ghost'.")
        let verbs: [(String, () throws -> Void)] = [
            ("status", { _ = try broken.status(self.db) }), ("show", { _ = try broken.show(self.db) }),
            ("showPlan", { _ = try broken.showPlan(self.db) }), ("sql", { _ = try broken.sql(self.db, "library", "0001") }),
            ("prune", { _ = try broken.prune(self.db, "library") }), ("migrate to", { _ = try broken.migrate(self.db, "library") })
        ]
        for (name, verb) in verbs {
            XCTAssertThrowsError(try verb(), name) { XCTAssertEqual(expected, $0 as? MigrationError, name) }
        }
        XCTAssertEqual([], try tableNames())
    }

    // F22
    func test_sqliteFolded_foldsTheLettersAToZOnly() {
        XCTAssertEqual("abc_z09", "ABC_z09".sqliteFolded)
        XCTAssertEqual("Ärger straße İ", "ÄRGER STRAßE İ".sqliteFolded)
        XCTAssertEqual("", "".sqliteFolded)
    }

    // F24
    func test_aViewWithTheHistoryTablesName_readsAsNoHistory_andCannotBecomeOne() throws {
        try db.run("CREATE VIEW ztron_migrations AS SELECT 1 AS id, 'a' AS app, 'b' AS name, 'c' AS applied")
        let migrator = Library.migrator
        XCTAssertEqual([.pending, .pending], try migrator.status(db).map(\.mark))
        XCTAssertThrowsError(try migrator.migrate(db)) { error in
            guard case .schemaMissing(let message)? = error as? MigrationError else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(message.hasPrefix("Unable to create the ztron_migrations table ("), message)
        }
        XCTAssertEqual([], try tableNames())
    }

    // F25
    func test_pruneBlockedByASquash_writesItsNoticesAtVerbosityZero() throws {
        try Library.migrator.migrate(db)
        let output = BufferedOutput()
        let squashed = Migrator().app("migrations", Migration("0001_squashed_0002_second")
            .replacing("0001_initial", "0002_second").createModel(Library.author)).output(output, verbosity: 0)
        XCTAssertEqual([], try squashed.prune(db, "migrations"))
        XCTAssertTrue(output.text.hasPrefix("  Cannot use --prune because"), output.text)
        XCTAssertTrue(output.text.hasSuffix("their Migration classes.\n"), output.text)
    }
}
```

### 9.2 Tests/ZTronMigrationsTests/Verification/SchemaRegressionTests.swift (S2.T)

```swift
import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F01, F02, F03, F13, F14 and F15: what the proofs do not pin.
final class F01RegressionTests: MigrationTestCase {
    private let guardSQL = "CREATE TRIGGER author_guard BEFORE INSERT ON app_author WHEN NEW.name = '' " +
        "BEGIN SELECT RAISE(ABORT, 'x'); END"
    private let author = Model("Author").field("id", .auto()).field("name", .char(10))

    func test_deleteModel_takesOnlyItsOwnTriggersOutOfTheState() throws {
        var state = ProjectState()
        let other = "CREATE TRIGGER book_guard BEFORE INSERT ON app_book BEGIN SELECT 1; END"
        for operation: any MigrationOperation in [
            CreateModel(model: author), CreateModel(model: Model("Book").field("id", .auto())),
            CreateTrigger(name: "author_guard", model: "Author", sql: guardSQL),
            CreateTrigger(name: "book_guard", model: "app.Book", sql: other, dependsOn: ["Author"]),
            DeleteModel(name: "Author")
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual(["book_guard"], state.triggers.map(\.name))
    }

    func test_deleteTrigger_afterTheDeleteModelThatTookIt_isReportedByValidate() {
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(author)
                                          .createTrigger("author_guard", on: "Author", guardSQL),
                                      Migration("0002_delete").after("0001_initial").deleteModel("Author")
                                          .deleteTrigger("author_guard"))
        XCTAssertThrowsError(try migrator.validate()) { error in
            XCTAssertEqual(MigrationError.invalid("App 'app' has no trigger named 'author_guard'."), error as? MigrationError)
        }
    }

    func test_unapplyingDeleteModel_bringsTheTriggerBackAsARenameLeftIt() throws {
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(author)
                                          .createTrigger("author_guard", on: "Author", guardSQL),
                                      Migration("0002_title").after("0001_initial").renameField("Author", "name", to: "title"),
                                      Migration("0003_delete").after("0002_title").deleteModel("Author"))
        try migrator.migrate(db)
        try migrator.migrate(db, "app", to: "0002")
        XCTAssertThrowsError(try db.run("INSERT INTO app_author (title) VALUES ('')"))
        XCTAssertNoThrow(try db.run("INSERT INTO app_author (title) VALUES ('Ann')"))
        try db.run("DELETE FROM app_author")
        XCTAssertNoThrow(try migrator.migrate(db, "app", to: "zero"))
        XCTAssertEqual([], try tableNames().filter { $0 != "ztron_migrations" })
    }
}

final class F02RegressionTests: MigrationTestCase {
    func test_droppingTheAutomaticKey_keepsATriggerThatDoesNotUseIt() throws {
        let writer = Model("Writer").field("name", .char(50)).field("weight", .integer().null())
        let stamp = "CREATE TRIGGER writer_stamp AFTER INSERT ON app_writer BEGIN " +
            "UPDATE app_writer SET weight = 0 WHERE name = NEW.name; END"
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(writer),
                                      Migration("0002_stamp").after("0001_initial").createTrigger("writer_stamp", on: "Writer", stamp),
                                      Migration("0003_key").after("0002_stamp").alterField("Writer", "name", .char(50).primaryKey()))
        try migrator.migrate(db)
        XCTAssertEqual(["weight", "name"], try columnNames("app_writer"))
        try db.run("INSERT INTO app_writer (name) VALUES ('Ann')")
        XCTAssertEqual([["0", "'Ann'"]], try rows("app_writer"))
    }
}

final class F03RegressionTests: XCTestCase {
    private typealias Renamer = SchemaObjectRenamer

    private let tables = [
        Renamer.Table(name: "gallery", columns: ["id", "name"]),
        Renamer.Table(name: "log", columns: ["id", "name"])
    ]

    private func rewrite(_ sql: String, type: String = "trigger", name: String, _ alter: String) -> String? {
        Renamer.rewrite([Renamer.Object(type: type, name: name, sql: sql)], tables: tables, alter: alter)[0]
    }

    func test_onlyWhatSQLiteResolvesToTheColumnIsRenamed() {
        // `log` has a column called `name` too; a rename by tokens would rewrite both.
        let sql = "CREATE TRIGGER t AFTER INSERT ON gallery BEGIN INSERT INTO log (name) VALUES (NEW.name); END"
        XCTAssertEqual("CREATE TRIGGER t AFTER INSERT ON gallery BEGIN INSERT INTO log (name) VALUES (NEW.\"title\"); END",
                       rewrite(sql, name: "t", "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\""))
    }

    func test_aStatementThatDoesNotMentionTheColumnIsLeftAlone() {
        let sql = "CREATE TRIGGER t AFTER INSERT ON gallery FOR EACH ROW BEGIN INSERT INTO log (name) VALUES ('x'); END"
        XCTAssertNil(rewrite(sql, name: "t", "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\""))
    }

    func test_whatStandsBeforeTheNameAndAfterTheEndIsKept() {
        let sql = "CREATE  VIEW IF NOT EXISTS names AS SELECT name FROM gallery ;"
        XCTAssertEqual("CREATE  VIEW IF NOT EXISTS names AS SELECT name FROM \"pictures\" ;",
                       rewrite(sql, type: "view", name: "names", "ALTER TABLE \"gallery\" RENAME TO \"pictures\""))
    }

    func test_aStatementSQLiteCannotResolveIsLeftAloneAndTheOthersAreRewritten() {
        let objects = [
            Renamer.Object(type: "view", name: "lost", sql: "CREATE VIEW lost AS SELECT name FROM elsewhere"),
            Renamer.Object(type: "view", name: "names", sql: "CREATE VIEW names AS SELECT name FROM gallery")
        ]
        let rewritten = Renamer.rewrite(objects, tables: tables, alter: "ALTER TABLE \"gallery\" RENAME COLUMN \"name\" TO \"title\"")
        XCTAssertEqual([nil, "CREATE VIEW names AS SELECT \"title\" FROM gallery"], rewritten)
    }

    func test_aRenameThatCannotRun_changesNothing() {
        let sql = "CREATE VIEW names AS SELECT name FROM gallery"
        XCTAssertNil(rewrite(sql, type: "view", name: "names", "ALTER TABLE \"missing\" RENAME TO \"pictures\""))
        XCTAssertNil(rewrite("not a statement", type: "view", name: "names", "ALTER TABLE \"gallery\" RENAME TO \"pictures\""))
    }

    func test_renameModel_pointsTriggersAndViewsAtTheNewName() throws {
        var state = ProjectState()
        let trigger = "CREATE TRIGGER t AFTER INSERT ON app_author BEGIN SELECT 1; END"
        for operation: any MigrationOperation in [
            CreateModel(model: Model("Author").field("id", .auto())),
            CreateModel(model: Model("Book").field("id", .auto())),
            CreateTrigger(name: "t", model: "Author", sql: trigger, dependsOn: ["app.Author", "Book"]),
            CreateView(name: "v", sql: "CREATE VIEW v AS SELECT id FROM app_author", dependsOn: ["Author"]),
            RenameModel(oldName: "Author", newName: "Writer")
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual("Writer", state.triggers[0].model)
        XCTAssertEqual(["app.Writer", "Book"], state.triggers[0].dependsOn)
        XCTAssertEqual("CREATE TRIGGER t AFTER INSERT ON \"app_writer\" BEGIN SELECT 1; END", state.triggers[0].sql)
        XCTAssertEqual(["Writer"], state.views[0].dependsOn)
        XCTAssertEqual("CREATE VIEW v AS SELECT id FROM \"app_writer\"", state.views[0].sql)
    }

    func test_alterField_thatMovesTheColumn_takesTheViewAlong() throws {
        var state = ProjectState()
        for operation: any MigrationOperation in [
            CreateModel(model: Model("Author").field("id", .auto()).field("name", .char(10))),
            CreateView(name: "v", sql: "CREATE VIEW v AS SELECT name FROM app_author"),
            AlterField(modelName: "Author", name: "name", field: .char(10).column("full_name"))
        ] {
            try operation.stateForwards("app", &state)
        }
        XCTAssertEqual("CREATE VIEW v AS SELECT \"full_name\" FROM app_author", state.views[0].sql)
    }
}

final class F14RegressionTests: MigrationTestCase {
    private func booking(trigger: String) -> Migrator {
        let booking = Model("Booking").field("id", .auto()).field("start", .integer())
            .field("end", .integer().null().indexed())
        return Migrator().app("app",
                              Migration("0001_initial").initial().createModel(booking),
                              Migration("0002_check").after("0001_initial").createTrigger("booking_check", on: "Booking", trigger),
                              Migration("0003_no_end").after("0002_check").removeField("Booking", "end"))
    }

    func test_anUnquotedReferenceToAColumnNamedLikeAKeyword_isStillRefused() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking WHEN NEW.end < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let migrator = booking(trigger: trigger)
        try migrator.migrate(db, "app", to: "0002")
        let before = try schemaSnapshot()
        XCTAssertThrowsError(try migrator.migrate(db)) { error in
            XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "trigger booking_check", column: "end"),
                           error as? MigrationError)
        }
        XCTAssertEqual(before, try schemaSnapshot())
    }

    func test_sqlmigrate_agreesWithMigrate_andLeavesTheDatabaseAlone() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking FOR EACH ROW WHEN NEW.start < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let migrator = booking(trigger: trigger)
        try migrator.migrate(db, "app", to: "0002")
        let before = try schemaSnapshot()
        let script = try migrator.sql(db, "app", "0003")
        XCTAssertTrue(script.contains("DROP TRIGGER \"booking_check\""), script)
        XCTAssertEqual(before, try schemaSnapshot())
        XCTAssertFalse(db.isInTransaction)
    }

    // F13 and F14 together
    func test_sqlmigrate_afterACollectedRename_stillAsksAboutTheColumn_andPutsTheTriggerOnTheNewName() throws {
        let trigger = "CREATE TRIGGER booking_check BEFORE INSERT ON app_booking WHEN NEW.start < 0 " +
            "BEGIN SELECT RAISE(ABORT, 'x'); END"
        let booking = Model("Booking").field("id", .auto()).field("start", .integer())
            .field("end", .integer().null().indexed())
        let migrator = Migrator().app("app",
                                      Migration("0001_initial").initial().createModel(booking)
                                          .createTrigger("booking_check", on: "Booking", trigger),
                                      Migration("0002_move").after("0001_initial").alterModelTable("Booking", to: "bookings")
                                          .removeField("Booking", "end"))
        try migrator.migrate(db, "app", to: "0001")
        let script = try migrator.sql(db, "app", "0002")
        XCTAssertTrue(script.contains("CREATE TRIGGER booking_check BEFORE INSERT ON \"bookings\" WHEN NEW.start < 0"), script)
        XCTAssertNoThrow(try migrator.migrate(db))
        XCTAssertEqual(["bookings"], try db.prepare("SELECT tbl_name FROM sqlite_master WHERE type = 'trigger'")
            .compactMap { $0[0] as? String })
    }

    func test_whenSQLiteCannotBeAsked_anyMentionOfTheNameCounts() throws {
        let object = Introspection.SchemaObject(type: "trigger", name: "t", table: "missing",
                                                sql: "CREATE TRIGGER t AFTER INSERT ON missing FOR EACH ROW BEGIN SELECT 1; END")
        try db.schemaEditor { editor in
            XCTAssertThrowsError(try editor.requireNoRewrite(of: [object], for: ["row"], in: "missing")) { error in
                XCTAssertEqual(MigrationError.dependentObjectNeedsRewrite(object: "trigger t", column: "row"),
                               error as? MigrationError)
            }
            XCTAssertNoThrow(try editor.requireNoRewrite(of: [object], for: ["weight", "has?mark"], in: "missing"))
            XCTAssertNoThrow(try editor.requireNoRewrite(of: [], for: ["row"], in: "missing"))
        }
    }
}

final class F15RegressionTests: XCTestCase {
    private func words(_ sql: String) -> [String] {
        SQLTokenizer.tokens(sql).filter { $0.kind == .word || $0.kind == .identifier }.map(\.text)
    }

    func test_everyCharacterOutsideASCII_isPartOfAName() {
        XCTAssertEqual(["SELECT", "col·leccions", "FROM", "t"], words("SELECT col·leccions FROM t"))
        // A no-break space and an Arabic digit are not a space and not a digit for SQLite.
        XCTAssertEqual(["a\u{A0}b"], words("a\u{A0}b"))
        XCTAssertEqual(["\u{663}abc"], words("\u{663}abc"))
        XCTAssertEqual(["€", "x"], words("€ + x"))
    }

    func test_aQuoteFollowedByACombiningMark_stillClosesTheName() {
        XCTAssertEqual(["\"a\"", "\u{301}", "b"], words("\"a\"\u{301}, b"))
        XCTAssertEqual("a\"b", SQLTokenizer.tokens("\"a\"\"b\"")[0].name)
        XCTAssertEqual("a b", SQLTokenizer.tokens("[A b]")[0].name)
    }

    func test_plainSQL_isReadAsBefore() {
        let sql = "SELECT a1, \"b c\", [d], `e`, 'f''g', x'00', 1.5e-3, ?2, :n -- c\r\n/* d */ FROM t WHERE a$b <> .5;"
        let kinds = SQLTokenizer.tokens(sql).filter { $0.kind != .whitespace }.map { "\($0.kind):\($0.text)" }
        XCTAssertEqual([
            "word:SELECT", "word:a1", "punctuation:,", "identifier:\"b c\"", "punctuation:,", "identifier:[d]", "punctuation:,",
            "identifier:`e`", "punctuation:,", "string:'f''g'", "punctuation:,", "string:x'00'", "punctuation:,",
            "number:1.5e-3", "punctuation:,", "parameter:?2", "punctuation:,", "parameter::n", "comment:-- c",
            "comment:/* d */", "word:FROM", "word:t", "word:WHERE", "word:a$b", "punctuation:<", "punctuation:>",
            "number:.5", "punctuation:;"
        ], kinds)
        XCTAssertEqual(sql, SQLTokenizer.tokens(sql).map(\.text).joined())
    }
}
```

### 9.3 Tests/ZTronMigrationsTests/Verification/OperationsRegressionTests.swift (S3.T)

```swift
import XCTest
import SQLite
@testable import ZTronMigrations

/// Regression tests for the fixes of F09, F26 and F27: what the proofs do not pin.
final class F09RegressionTests: XCTestCase {
    private func renamed(_ sql: String, _ old: String, _ new: String) -> String {
        SQLFragment(sql: sql).renaming(old, to: new).template
    }

    func test_aColumnIsRenamed_quotedOrBare() {
        XCTAssertEqual("(\"summary\" <> '') AND \"summary\" > lower(\"summary\")",
                       renamed("(\"desc\" <> '') AND [Desc] > lower(`desc`)", "desc", "summary"))
        XCTAssertEqual("\"body\" > 0 OR length(\"body\") = 1", renamed("text > 0 OR length(text) = 1", "text", "body"))
        XCTAssertEqual("\"t\".\"body\" IS NULL", renamed("\"t\".\"text\" IS NULL", "text", "body"))
    }

    func test_whatOnlyLooksLikeTheColumn_isLeftAlone() {
        XCTAssertEqual("\"title\" DESC", renamed("\"title\" DESC", "desc", "summary"))
        XCTAssertEqual("CASE WHEN \"n\" THEN 1 END", renamed("CASE WHEN \"n\" THEN 1 END", "end", "finish"))
        XCTAssertEqual("CAST (\"n\" AS TEXT)", renamed("CAST (\"n\" AS TEXT)", "text", "body"))
        XCTAssertEqual("CAST(\"n\" AS UNSIGNED BIG INT)", renamed("CAST(\"n\" AS UNSIGNED BIG INT)", "int", "whole"))
        XCTAssertEqual("\"n\" COLLATE \"nocase\" = 'x'", renamed("\"n\" COLLATE \"nocase\" = 'x'", "nocase", "plain"))
        XCTAssertEqual("\"tag\".\"label\" = 'x'", renamed("\"tag\".\"tag\" = 'x'", "tag", "label"))
        XCTAssertEqual("replace(\"n\", 'a', 'b')", renamed("replace(\"n\", 'a', 'b')", "replace", "swap"))
        XCTAssertEqual("'desc' <> \"n\" -- desc", renamed("'desc' <> \"n\" -- desc", "desc", "summary"))
    }

    func test_theKeywordList_isSQLitesOwn() {
        XCTAssertEqual(147, sqliteKeywords.count)
        XCTAssertTrue(sqliteKeywords.isSuperset(of: ["desc", "end", "key", "order", "row", "without"]))
        XCTAssertTrue(sqliteKeywords.isDisjoint(with: ["text", "integer", "true", "rowid", "nocase"]))
    }
}

final class F27RegressionTests: XCTestCase {
    func test_parametersAreNumberedAsSQLiteNumbersThem() {
        XCTAssertEqual("VALUES (20, 10)", inliningSQLParameters("VALUES (?2, ?1)", [10, 20]))
        XCTAssertEqual("a = 1 AND b = 1", inliningSQLParameters("a = :v AND b = :v", [1]))
        XCTAssertEqual("30, 40, 50, 60, 50", inliningSQLParameters("?3, ?, :a, $b, :a", [10, 20, 30, 40, 50, 60]))
        XCTAssertEqual("1, 2, 1, 3", inliningSQLParameters("@a, ?, @a, ?", [1, 2, 3]))
        XCTAssertEqual("1, 'x?'", inliningSQLParameters("?, ?", [1, "x?"]))
    }

    func test_aStatementThatExpectsAnotherNumberOfValues_isRefused() {
        XCTAssertNil(inliningSQLParameters("?3", [1, 2]))
        XCTAssertNil(inliningSQLParameters("?1", [1, 2]))
        XCTAssertNil(inliningSQLParameters("?0", [1]))
        XCTAssertNil(inliningSQLParameters(":a, :b", [1]))
        XCTAssertEqual(3, sqlPlaceholderCount("?3, ?1"))
        XCTAssertEqual(1, sqlPlaceholderCount(":v = :v"))
        XCTAssertEqual(0, sqlPlaceholderCount("'?' -- ?"))
    }
}

final class F26RegressionTests: XCTestCase {
    func test_clausesWithoutReferences_areReportedForAModelAndForAnOperation() {
        let stray = Field(Int.self).onDelete(.cascade)
        let message = "The field 'tool' of model Gallery has foreign key clauses (onDelete, onUpdate, deferrable or " +
            "unconstrained) but no references(_:_:)."
        let declared = Migrator().app("a", Migration("0001_initial").createModel(Model("Gallery").field("tool", stray)))
        XCTAssertThrowsError(try declared.validate()) { XCTAssertEqual(.badMigration(message), $0 as? MigrationError) }
        for operation: any MigrationOperation in [
            AddField(modelName: "Gallery", name: "tool", field: stray),
            AlterField(modelName: "Gallery", name: "tool", field: stray)
        ] {
            XCTAssertThrowsError(try operation.validate()) { XCTAssertEqual(.badMigration(message), $0 as? MigrationError) }
        }
        XCTAssertNoThrow(try AddField(modelName: "Gallery", name: "tool", field: stray.references("Tool")).validate())
    }
}
```

### 9.4 Tests/ZTronMigrationsAuthoringTests/Verification/AuthoringRegressionTests.swift (S4.T)

```swift
import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// Regression tests for the fixes of F16, F18, F19, F28, F29, F31 and F32: what the proofs do not pin.
private struct HiddenRating: Value {
    static let declaredDatatype = "INTEGER"

    static func fromDatatypeValue(_ datatypeValue: Int64) -> HiddenRating {
        HiddenRating()
    }

    var datatypeValue: Int64 {
        0
    }
}

final class F16RegressionTests: XCTestCase {
    struct Box<Wrapped>: Value {
        static var declaredDatatype: String {
            "TEXT"
        }

        static func fromDatatypeValue(_ datatypeValue: String) -> Box<Wrapped> {
            Box()
        }

        var datatypeValue: String {
            ""
        }
    }

    func test_sourceName_namesATypeAsAnotherFileOfTheModuleWould() {
        XCTAssertEqual("String", Field.sourceName(of: String.self))
        XCTAssertEqual("Int64", Field.sourceName(of: Int64.self))
        XCTAssertEqual("Blob", Field.sourceName(of: Blob.self))
        XCTAssertEqual("F16RegressionTests.Box<Swift.Int>", Field.sourceName(of: Box<Int>.self))
        // A private type cannot be named from another file; it keeps the name it had before.
        XCTAssertEqual("HiddenRating", Field.sourceName(of: HiddenRating.self))
        XCTAssertEqual(Field(String.self), Field(Swift.String.self))
    }
}

final class F18RegressionTests: XCTestCase {
    func test_theRenameOfAKeyMember_leavesNothingElseToDetect() throws {
        let tool = Model("Tool").field("name", Field(String.self)).field("tab", Field(String.self)).primaryKey("name", "tab")
        let renamed = Model("Tool").field("title", Field(String.self)).field("tab", Field(String.self)).primaryKey("title", "tab")
        let history = Migrator().app("app", Migration("0001_initial").initial().createModel(tool))
        func changes(_ migrator: Migrator) throws -> [Migration] {
            let loader = try MigrationLoader(migrator, connection: nil)
            return try MigrationAutodetector(from: try loader.projectState(), to: ProjectState(migrator: migrator),
                                             questioner: ScriptedQuestioner(renames: true))
                .changes(graph: loader.graph).pairs.flatMap(\.value)
        }
        let first = try changes(history.models("app", renamed))
        XCTAssertEqual(["RenameField"], first.flatMap(\.operations.list).map { "\(type(of: $0))" })
        let next = Migrator().app("app", [Migration("0001_initial").initial().createModel(tool)] + first).models("app", renamed)
        XCTAssertEqual([], try changes(next).map(\.name))
        let db = try Connection()
        try next.migrate(db)
        XCTAssertEqual(["title", "tab"], try db.prepare("PRAGMA table_info(\"app_tool\")").compactMap { $0[1] as? String })
    }
}

final class F19RegressionTests: XCTestCase {
    func test_anUnsetSwappableSetting_isNamedInTheRefusal() {
        let user = Model("User").field("id", .auto()).swappable("AUTH_USER_MODEL")
        let post = Model("Post").field("id", .auto()).field("author", .foreignKey("accounts.User"))
        let files = MemoryFiles()
        let author = Migrator().models("accounts", user).models("blog", post).authoring().files(files)
            .output(BufferedOutput(), verbosity: 0).withoutHeader().inferringDependencies()
            .writing("accounts", to: URL(fileURLWithPath: "/accounts"), extending: "Accounts")
            .writing("blog", to: URL(fileURLWithPath: "/blog"), extending: "Blog")
        XCTAssertThrowsError(try author.makeMigrations()) { error in
            XCTAssertEqual(
                MigrationError.command(
                    "Migration blog.0001_initial would depend on the swappable setting 'AUTH_USER_MODEL', which was " +
                        "never given to swappable(_:_:). Give it to the migrator and run makemigrations again. " +
                        "Nothing was written."
                ),
                error as? MigrationError
            )
        }
        XCTAssertEqual([], files.names)
    }
}

final class F28RegressionTests: XCTestCase {
    func test_double_writesEveryValueAsSwift() throws {
        XCTAssertEqual("1.5", SwiftSource.double(1.5))
        XCTAssertEqual("-0.0", SwiftSource.double(-0.0))
        XCTAssertEqual("1e-05", SwiftSource.double(0.00001))
        XCTAssertEqual("Double.infinity", try SwiftSource.binding(Double.infinity))
        XCTAssertEqual("-Double.infinity", try SwiftSource.binding(-Double.infinity))
        XCTAssertEqual("Double.nan", try SwiftSource.binding(Double.nan))
        XCTAssertEqual("2.5", SwiftSource.option(.double(2.5)))
        XCTAssertEqual("[.double(Double.infinity), .double(-Double.infinity), .double(Double.nan)]",
                       SwiftSource.option(.list([.double(.infinity), .double(-.infinity), .double(.nan)])))
    }
}

final class CommandLineRegressionTests: XCTestCase {
    private let tool = Model("Tool").field("name", .char(40))
    private var files = MemoryFiles()
    private var console = BufferedOutput()

    private func run(_ arguments: String, prompt: ScriptedPrompt = ScriptedPrompt()) throws -> Int32 {
        console = BufferedOutput()
        let migrator = Migrator()
            .app("app", Migration("0001_initial").initial().createModel(tool),
                 Migration("0002_stars").after("0001_initial").addField("Tool", "stars", .integer().default(0)))
            .models("app", tool.field("stars", .integer().default(0)).field("notes", .text().null()))
        let author = migrator.authoring().writing("app", to: URL(fileURLWithPath: "/unused"), extending: "AppSchema")
            .files(files).withoutHeader()
        return author.runCommandLine(["tool"] + arguments.split(separator: " ").map(String.init),
                                     databases: ["default": try Connection()], console: console, prompt: prompt)
    }

    // F29
    func test_squashWithoutAQuestion_atVerbosityZero_printsNothing() throws {
        XCTAssertEqual(0, try run("squashmigrations app 0002 --no-input -v 0"))
        XCTAssertEqual("", console.text)
        XCTAssertEqual(["app/0001_squashed_0002_stars.swift", "app/Migrations.swift"], files.names)
    }

    // F31
    func test_helpInEveryForm_exitsWithZero() throws {
        for arguments in ["", "help", "--help", "-h"] {
            XCTAssertEqual(0, try run(arguments), arguments)
            XCTAssertEqual("Commands: migrate, showmigrations, sqlmigrate, makemigrations, squashmigrations, " +
                "optimizemigration\n", console.text, arguments)
            XCTAssertEqual("", console.errorText, arguments)
        }
        XCTAssertEqual(0, try run("help sqlmigrate"))
        XCTAssertTrue(console.text.hasPrefix("usage: sqlmigrate [options] app_label migration_name\n"), console.text)
        XCTAssertEqual(0, try run("sqlmigrate --help"))
        XCTAssertTrue(console.text.hasPrefix("usage: sqlmigrate [options] app_label migration_name\n"), console.text)
    }

    func test_anUnknownCommand_exitsWithOne_alsoBehindHelp() throws {
        for arguments in ["frobnicate", "frobnicate --help", "help frobnicate"] {
            XCTAssertEqual(1, try run(arguments), arguments)
            XCTAssertEqual("Unknown command: 'frobnicate'\nType 'tool help' for usage.\n", console.errorText, arguments)
        }
    }

    // F32
    func test_abbreviatedOptions_areTakenWhenOnlyOneFits() throws {
        XCTAssertEqual(0, try run("makemigrations --dry --verb=0"))
        XCTAssertEqual("", console.text)
        XCTAssertEqual(0, try run("makemigrations --dry --verb 0 --noin"))
        XCTAssertEqual([], files.names)
        XCTAssertEqual(0, try run("makemigrations --na extra --no-in --no-h"))
        XCTAssertEqual(["app/0003_extra.swift", "app/Migrations.swift"], files.names)
    }

    func test_anAmbiguousOrUnknownOption_isAUsageError() throws {
        XCTAssertEqual(2, try run("makemigrations --no"))
        XCTAssertEqual("makemigrations: error: ambiguous option: --no could match --no-color, --no-header, --no-input, " +
            "--noinput\n", console.errorText)
        XCTAssertEqual(2, try run("makemigrations --zzz"))
        XCTAssertEqual("makemigrations: error: unrecognized arguments: --zzz\n", console.errorText)
        XCTAssertEqual(2, try run("migrate --dry"))
        XCTAssertEqual("migrate: error: unrecognized arguments: --dry\n", console.errorText)
    }
}
```
