import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

class GeneratedColumnDependenciesTests: XCTestCase {
    private let provider = GeneratedColumnDependencies()
    private let base = SQLite.Expression<Int>("base")

    private func state(_ fields: KeyValuePairs<String, Field>) -> ProjectState {
        var model = Model("Tool")
        for (name, field) in fields {
            model = model.field(name, field)
        }
        return ProjectState(models: [model.with { $0.appLabel = "ztron" }])
    }

    private var generated: Field {
        .generated(base * 2, as: .integer())
    }

    func test_addField_waitsForTheNewColumnsItsExpressionUses() {
        let from = state(["name": .char(40)])
        let to = state(["name": .char(40), "base": .integer(), "other": .integer(), "double": generated])
        XCTAssertEqual([OperationDependency("ztron", "tool", "base", .create)],
                       provider.dependencies(of: AddField(modelName: "Tool", name: "double", field: generated),
                                             appLabel: "ztron", from: from, to: to))
        // A column that is not generated uses nothing, and a column that was already there is not waited for.
        XCTAssertEqual([], provider.dependencies(of: AddField(modelName: "Tool", name: "other", field: .integer()),
                                                 appLabel: "ztron", from: from, to: to))
        XCTAssertEqual([], provider.dependencies(of: AddField(modelName: "Tool", name: "double", field: generated),
                                                 appLabel: "ztron", from: state(["base": .integer()]), to: to))
        // The fields of a model that is being created are part of its `CreateModel`.
        XCTAssertEqual([], provider.dependencies(of: AddField(modelName: "Tool", name: "double", field: generated),
                                                 appLabel: "ztron", from: ProjectState(), to: to))
    }

    func test_removeField_waitsForTheGeneratedColumnsThatUseIt() {
        let from = state(["name": .char(40), "base": .integer(), "double": generated])
        let to = state(["name": .char(40)])
        XCTAssertEqual([OperationDependency("ztron", "tool", "double", .remove)],
                       provider.dependencies(of: RemoveField(modelName: "Tool", name: "base"), appLabel: "ztron", from: from,
                                             to: to))
        XCTAssertEqual([], provider.dependencies(of: RemoveField(modelName: "Tool", name: "name"), appLabel: "ztron",
                                                 from: from, to: to))
        // A field the old model does not have, and a model that is being deleted, have nothing to wait for.
        XCTAssertEqual([], provider.dependencies(of: RemoveField(modelName: "Tool", name: "missing"), appLabel: "ztron",
                                                 from: from, to: to))
        XCTAssertEqual([], provider.dependencies(of: RemoveField(modelName: "Tool", name: "base"), appLabel: "ztron",
                                                 from: from, to: ProjectState()))
        XCTAssertEqual([], provider.dependencies(of: DeleteModel(name: "Tool"), appLabel: "ztron", from: from, to: to))
    }
}
