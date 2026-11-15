import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// A questioner with fixed answers that records what it was asked. Django's tests construct
/// `MigrationQuestioner({"ask_rename": True})` or patch its methods for the same purpose; the defaults
/// here are the answers of Django's base class.
final class ScriptedQuestioner: MigrationQuestioner, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = [String]()
    private let renames: Bool
    private let renamesModels: Bool
    private let addition: Binding?
    private let alteration: QuestionerDefault

    init(renames: Bool = false, renamesModels: Bool = false, addition: Binding? = nil,
         alteration: QuestionerDefault = .value(nil)) {
        self.renames = renames
        self.renamesModels = renamesModels
        self.addition = addition
        self.alteration = alteration
    }

    /// Every question so far, as `method(arguments)`.
    var questions: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    /// How often a method was called.
    func count(_ method: String) -> Int {
        questions.filter { $0.hasPrefix(method + "(") }.count
    }

    private func record(_ question: String) {
        lock.lock()
        asked.append(question)
        lock.unlock()
    }

    func askNotNullAddition(_ field: String, model: String) -> Binding? {
        record("askNotNullAddition(\(field), \(model))")
        return addition
    }

    func askNotNullAlteration(_ field: String, model: String) -> QuestionerDefault {
        record("askNotNullAlteration(\(field), \(model))")
        return alteration
    }

    func askRename(_ model: String, from old: String, to new: String, kind: String) -> Bool {
        record("askRename(\(model), \(old), \(new), \(kind))")
        return renames
    }

    func askRenameModel(_ app: String, from old: String, to new: String) -> Bool {
        record("askRenameModel(\(app), \(old), \(new))")
        return renamesModels
    }

    func askMerge(_ app: String) -> Bool {
        record("askMerge(\(app))")
        return false
    }

    func askUniqueCallableDefaultAddition(_ field: String, model: String) {
        record("askUniqueCallableDefaultAddition(\(field), \(model))")
    }
}

/// A model of `app`, the counterpart of `ModelState(app_label, name, fields, options, bases)`.
func autodetectorModel(_ app: String, _ name: String, _ fields: KeyValuePairs<String, Field> = [:],
                       _ options: (Model) -> Model = { $0 }) -> Model {
    var model = Model(name)
    for (fieldName, field) in fields {
        model = model.field(fieldName, field)
    }
    return options(model).with { $0.appLabel = app }
}

/// A fragment of SQL, for the expressions and conditions Django's tests build from `F`, `Q` and
/// database functions.
func sql(_ template: String) -> SQLFragment {
    SQLFragment(sql: template)
}

/// The helpers of Django's `BaseAutodetectorTests`.
class AutodetectorTestCase: XCTestCase {
    typealias Changes = OrderedDictionary<String, [Migration]>

    /// `false` while the operations are the stubs that reduce nothing and describe themselves by
    /// their type name. The optimizer then leaves generated operations as they are.
    static let operationsReduce: Bool = {
        if case .blocked = CreateModel(model: Model("Probe")).reduce(DeleteModel(name: "Probe"), "app") {
            return false
        }
        return true
    }()

    /// Skips a test whose expectation needs the optimizer to fold operations or a migration to
    /// suggest its name, until the operations work package provides both.
    func skipUnlessOperationsReduce() throws {
        try XCTSkipUnless(Self.operationsReduce, "Needs the behaviour of the operations work package.")
    }

    // make_project_state
    /// Shortcut to make project states from lists of predefined models.
    func makeProjectState(_ models: [Model]) -> ProjectState {
        var state = ProjectState()
        for model in models {
            state.addModel(model)
        }
        return state
    }

    // get_changes
    /// The changes between two lists of models, with Django's derivation of dependencies on.
    func getChanges(_ before: [Model], _ after: [Model], _ questioner: any MigrationQuestioner = ScriptedQuestioner(),
                    swappables: [String: String] = [:]) throws -> Changes {
        try MigrationAutodetector(from: makeProjectState(before), to: makeProjectState(after), questioner: questioner,
                                  infersDependencies: true, swappables: swappables).detectChanges()
    }

    /// Django's `repr_changes`: what the migrations hold, for failure messages.
    func repr(_ changes: Changes) -> String {
        changes.pairs.map { app, migrations in
            "  \(app):\n" + migrations.map { migration in
                "    \(migration.name)\n" + migration.operationList.list.map { "      \($0)\n" }.joined()
                    + "      dependencies: \(dependencies(migration))\n"
            }.joined()
        }.joined()
    }

    /// The dependencies of a migration as Django's tuples.
    func dependencies(_ migration: Migration) -> [String] {
        migration.dependencies.map { dependency in
            switch dependency {
            case .migration(let key): "(\(key.app), \(key.name))"
            case .swappable(let setting): "(__setting__, \(setting))"
            }
        }
    }

    private func migration(_ changes: Changes, _ app: String, _ position: Int, file: StaticString,
                           line: UInt) -> Migration? {
        let migrations = changes[app] ?? []
        guard migrations.indices.contains(position) else {
            XCTFail("No migration at index \(position) for \(app)\n\(repr(changes))", file: file, line: line)
            return nil
        }
        return migrations[position]
    }

    // assertNumberMigrations
    func assertNumberMigrations(_ changes: Changes, _ app: String, _ number: Int, file: StaticString = #filePath,
                                line: UInt = #line) {
        XCTAssertEqual((changes[app] ?? []).count, number, "Incorrect number of migrations for \(app)\n\(repr(changes))",
                       file: file, line: line)
    }

    // assertMigrationDependencies
    func assertMigrationDependencies(_ changes: Changes, _ app: String, _ position: Int, _ expected: [(String, String)],
                                     file: StaticString = #filePath, line: UInt = #line) {
        guard let migration = migration(changes, app, position, file: file, line: line) else {
            return
        }
        XCTAssertEqual(Set(dependencies(migration)), Set(expected.map { "(\($0.0), \($0.1))" }),
                       "Migration dependencies mismatch for \(app).\(migration.name)\n\(repr(changes))", file: file, line: line)
    }

    // assertOperationTypes
    func assertOperationTypes(_ changes: Changes, _ app: String, _ position: Int, _ types: [String],
                              file: StaticString = #filePath, line: UInt = #line) {
        guard let migration = migration(changes, app, position, file: file, line: line) else {
            return
        }
        XCTAssertEqual(migration.operationList.list.map { String(describing: type(of: $0)) }, types,
                       "Operation type mismatch for \(app).\(migration.name)\n\(repr(changes))", file: file, line: line)
    }

    // assertOperationAttributes, assertOperationFieldAttributes
    /// The operation at an index of a migration, as the type the test expects; its attributes are
    /// then asserted on the value.
    func operation<Operation: MigrationOperation>(_ changes: Changes, _ app: String, _ position: Int, _ index: Int,
                                                  file: StaticString = #filePath, line: UInt = #line) throws -> Operation {
        let migration = try XCTUnwrap(migration(changes, app, position, file: file, line: line), file: file, line: line)
        let operations = migration.operationList.list
        guard operations.indices.contains(index) else {
            XCTFail("No operation at index \(index) for \(app).\(migration.name)\n\(repr(changes))", file: file, line: line)
            throw MigrationError.invalid("No operation at index \(index)")
        }
        return try XCTUnwrap(operations[index] as? Operation,
                             "Operation \(index) of \(app).\(migration.name) is \(operations[index])\n\(repr(changes))",
                             file: file, line: line)
    }
}
