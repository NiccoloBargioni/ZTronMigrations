import XCTest
import SQLite
@testable import ZTronMigrations

// Test-only operations for the special operations, the trigger and view operations and for running
// a migration. The real model and field operations belong to other work packages, so the tests of
// this package set states up with these.

/// Collects what operations report, in order, across threads.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries = [String]()

    func record(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

/// An operation with every trait of the protocol configurable. It adds `model` to the state when it
/// has one, and reports each database call to `log` with the model names of the two states it got.
struct Probe: MigrationOperation, Equatable {
    var label: String
    var model: Model?
    var isReversible = true
    var writesSQL = true
    var atomicity: Bool? = false
    var isElidable = false
    var fragment: String?
    var referenced: Set<String>?
    var statement: String?
    var failure: MigrationError?
    var log: CallLog?

    static func == (lhs: Probe, rhs: Probe) -> Bool {
        lhs.label == rhs.label
    }

    var reversible: Bool { isReversible }
    var reducesToSQL: Bool { writesSQL }
    var atomic: Bool? { atomicity }
    var elidable: Bool { isElidable }
    var migrationNameFragment: String? { fragment }

    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws {
        if let model {
            state.setModel(model.with { $0.appLabel = appLabel })
        }
    }

    private func names(_ state: ProjectState) -> String {
        "[" + state.orderedModels.map(\.name).joined(separator: ",") + "]"
    }

    private func run(_ direction: String, _ editor: SchemaEditor, _ from: ProjectState, _ to: ProjectState) throws {
        log?.record("\(direction) \(label) \(names(from))->\(names(to))")
        if let statement {
            try editor.execute(statement)
        }
        if let failure {
            throw failure
        }
    }

    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {
        try run("forwards", editor, from, to)
    }

    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor, from: ProjectState, to: ProjectState) throws {
        try run("backwards", editor, from, to)
    }

    func describe() -> String { label }

    func referencesModel(_ name: String, _ appLabel: String) -> Bool {
        referenced?.contains(name.lowercased()) ?? true
    }
}

/// A model with one integer key, enough for a state.
func probeModel(_ name: String) -> Model {
    Model(name).field("id", .auto())
}

/// The names of the models a state holds, in insertion order.
func modelNames(_ state: ProjectState) -> [String] {
    state.orderedModels.map(\.name)
}

/// A router that only lets hinted operations run, like Django's `MigrateWhenFooRouter`.
struct MigrateWhenFooRouter: MigrationRouter {
    func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
        hints["foo"] == "True"
    }
}

/// A router that lets nothing run, like Django's `MigrateNothingRouter`.
struct MigrateNothingRouter: MigrationRouter {
    func allowMigrate(database: String, app: String, model: String?, hints: [String: String]) -> Bool? {
        false
    }
}
