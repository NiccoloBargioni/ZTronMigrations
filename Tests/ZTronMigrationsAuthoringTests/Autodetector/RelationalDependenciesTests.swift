import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// What `RelationalDependencies` answers for each kind of operation. The order and the migrations
/// that result are the subject of the ports of Django's `AutodetectorTests`, which all run with it.
class RelationalDependenciesTests: AutodetectorTestCase {
    private func dependency(_ model: String, _ kind: OperationDependency.Kind, _ field: String? = nil,
                            app: String = "shop") -> OperationDependency {
        OperationDependency(app, model, field, kind)
    }

    private func dependencies(_ operation: any MigrationOperation, from: [Model] = [], to: [Model] = [],
                              swappables: [String: String] = [:]) -> [OperationDependency] {
        RelationalDependencies(swappables: swappables)
            .dependencies(of: operation, appLabel: "shop", from: makeProjectState(from), to: makeProjectState(to))
    }

    private let customer = autodetectorModel("shop", "Customer", ["id": .auto(), "name": .char(50)])
    private let order = autodetectorModel("shop", "Order", [
        "id": .auto(), "customer": .foreignKey("Customer"), "note": .text()
    ]) { $0.uniqueTogether("customer", "note") }

    func test_createModel_waitsForItsBasesAndItsPrimaryKeyRelation() {
        let model = Model("Receipt").field("order", .oneToOne("shop.Order").primaryKey()).inheriting("Document", "crm.Paper")
        XCTAssertEqual(dependencies(CreateModel(model: model)), [
            dependency("receipt", .remove), dependency("document", .create), dependency("paper", .create, app: "crm"),
            dependency("order", .create)
        ])
        XCTAssertEqual(dependencies(CreateModel(model: Model("Plain").field("id", .auto()))), [dependency("plain", .remove)])
    }

    func test_createModel_waitsForTheRemovalOfBaseFieldsItDeclares() {
        let oldBase = autodetectorModel("shop", "Document", ["id": .auto(), "title": .char(20), "date": .date(),
                                                              "number": .integer()])
        let newBase = autodetectorModel("shop", "Document", ["id": .auto(), "number": .integer()])
        let invoice = autodetectorModel("shop", "Invoice", ["title": .char(20), "date": .date(), "payer": .foreignKey("Customer")]) {
            $0.inheriting("Document")
        }
        // The operation has lost the foreign key; the declared model is read from the new state.
        let operation = CreateModel(model: invoice.with { $0.fields.remove("payer") })
        XCTAssertEqual(dependencies(operation, from: [oldBase], to: [newBase, invoice]), [
            dependency("invoice", .remove), dependency("document", .create), dependency("document", .remove, "date"),
            dependency("document", .remove, "title")
        ])
    }

    func test_deleteModel_waitsForTheRemovalOfWhatPointsAtIt() {
        let invoice = autodetectorModel("shop", "Invoice", ["id": .auto(), "payer": .integer(), "order": .foreignKey("Order")]) {
            $0.foreignKey("invoice_payer", ["payer"], references: "Customer", ["id"])
        }
        let from = [customer, order, invoice]
        XCTAssertEqual(dependencies(DeleteModel(name: "Customer"), from: from), [
            dependency("order", .remove, "customer"), dependency("order", .alter, "customer"),
            dependency("invoice", .removeIndexOrConstraint, "invoice_payer")
        ])
        // Then its own related fields.
        XCTAssertEqual(dependencies(DeleteModel(name: "Order"), from: from), [
            dependency("invoice", .remove, "order"), dependency("invoice", .alter, "order"),
            dependency("order", .remove, "customer")
        ])
        XCTAssertEqual(dependencies(DeleteModel(name: "Missing"), from: from), [])
    }

    func test_renameModel_waitsForItsRelationsAndForWhatPointsAtIt() {
        let client = autodetectorModel("shop", "Client", ["id": .auto(), "agent": .foreignKey("crm.Agent"), "region": .integer()]) {
            $0.foreignKey("client_region", ["region"], references: "geo.Region", ["id"])
        }
        let invoice = autodetectorModel("shop", "Invoice", ["id": .auto(), "payer": .integer()]) {
            $0.foreignKey("invoice_payer", ["payer"], references: "Client", ["id"])
        }
        let orderOfClient = autodetectorModel("shop", "Order", ["id": .auto(), "customer": .foreignKey("Client")])
        XCTAssertEqual(dependencies(RenameModel(oldName: "Customer", newName: "Client"), to: [client, orderOfClient, invoice]), [
            dependency("agent", .create, app: "crm"), dependency("region", .create, app: "geo"),
            dependency("order", .create), dependency("invoice", .create)
        ])
    }

    func test_addField_waitsForItsModelWhenThatIsNew() {
        let field = Field.foreignKey("Customer")
        // The model is being created: the target, then the model itself.
        XCTAssertEqual(dependencies(AddField(modelName: "order", name: "customer", field: field), to: [customer, order]),
                       [dependency("customer", .create), dependency("order", .create)])
        // The model is there already: the removal of a field of that name, then the target.
        XCTAssertEqual(dependencies(AddField(modelName: "order", name: "customer", field: field), from: [order], to: [order]),
                       [dependency("order", .remove, "customer"), dependency("customer", .create)])
        XCTAssertEqual(dependencies(AddField(modelName: "order", name: "note", field: .text()), from: [order], to: [order]),
                       [dependency("order", .remove, "note")])
    }

    func test_addField_ofAModelInAnAppWithoutMigrationsCountsAsNew() {
        var from = makeProjectState([order])
        from.realApps = ["shop"]
        let operation = AddField(modelName: "order", name: "note", field: .text())
        XCTAssertEqual(RelationalDependencies().dependencies(of: operation, appLabel: "shop", from: from,
                                                             to: makeProjectState([order])),
                       [dependency("order", .create)])
    }

    func test_addField_ofAGeneratedColumnWaitsForTheNewColumnsItMentions() {
        let old = autodetectorModel("shop", "Line", ["id": .auto(), "price": .integer()])
        let generated = Field.generated(sql("\"price\" * \"quantity\" + \"vat\""), as: .integer())
        let new = autodetectorModel("shop", "Line", [
            "id": .auto(), "price": .integer(), "total": generated, "quantity": .integer(),
            "tax": .integer().column("vat"), "weight": .integer()
        ])
        XCTAssertEqual(dependencies(AddField(modelName: "line", name: "total", field: generated), from: [old], to: [new]), [
            dependency("line", .remove, "total"), dependency("line", .create, "quantity"), dependency("line", .create, "tax")
        ])
    }

    func test_removeField_waitsForWhatNamesTheField() {
        let generated = Field.generated(sql("upper(\"label\")"), as: .char())
        let line = autodetectorModel("shop", "Line", ["id": .auto(), "name": .char().column("label"), "shout": generated])
        // The model stays: order_with_respect_to, unique_together, indexes and constraints, generated columns.
        XCTAssertEqual(dependencies(RemoveField(modelName: "line", name: "name"), from: [line], to: [line]), [
            dependency("line", .removeOrderWithRespectTo, "name"), dependency("line", .alterFooTogether, "name"),
            dependency("line", .removeIndexOrConstraint, "name"), dependency("line", .remove, "shout")
        ])
        XCTAssertEqual(dependencies(RemoveField(modelName: "line", name: "gone"), from: [line], to: [line]).count, 3)
        // The model goes as well.
        XCTAssertEqual(dependencies(RemoveField(modelName: "line", name: "name"), from: [line]),
                       [dependency("line", .removeIndexOrConstraint, "name")])
    }

    func test_alterField_waitsForTheModelItPointsAt() {
        let field = Field.foreignKey("crm.Agent")
        XCTAssertEqual(dependencies(AlterField(modelName: "order", name: "customer", field: field), to: [order]),
                       [dependency("agent", .create, app: "crm")])
        XCTAssertEqual(dependencies(AlterField(modelName: "order", name: "note", field: .char()), to: [order]), [])
        // The AlterField in front of a RenameField names a field the new state does not have.
        XCTAssertEqual(dependencies(AlterField(modelName: "order", name: "client", field: field), to: [order]), [])
    }

    func test_alterOrderWithRespectTo_waitsForItsFieldAndForANewModel() {
        let ordered = AlterOrderWithRespectTo(name: "order", orderWithRespectTo: "customer")
        XCTAssertEqual(dependencies(ordered, to: [order]),
                       [dependency("order", .create, "customer"), dependency("order", .create)])
        XCTAssertEqual(dependencies(ordered, from: [order], to: [order]), [dependency("order", .create, "customer")])
        XCTAssertEqual(dependencies(AlterOrderWithRespectTo(name: "order", orderWithRespectTo: nil), from: [order]), [])
    }

    func test_alterUniqueTogether_waitsForTheForeignKeysItNames() {
        let operation = AlterUniqueTogether(name: "order", uniqueTogether: [["customer", "note"]])
        // The model is being deleted.
        XCTAssertEqual(dependencies(operation, from: [order]), [])
        // The model is being created: its foreign key fields, then the model.
        XCTAssertEqual(dependencies(operation, to: [order]),
                       [dependency("order", .create, "customer"), dependency("order", .create)])
        // The model is there already: the targets of the foreign keys in the new value.
        XCTAssertEqual(dependencies(operation, from: [order], to: [order]), [dependency("customer", .create)])
    }

    func test_indexesAndConstraints_waitForTheRelationsOfTheirModel() {
        let invoice = autodetectorModel("shop", "Invoice", [
            "id": .auto(), "order": .foreignKey("Order"), "client": .foreignKey("crm.Client"), "payer": .integer()
        ]) { $0.foreignKey("invoice_payer", ["payer"], references: "Customer", ["id"]) }
        let created = [dependency("invoice", .create, "client"), dependency("invoice", .create, "order"),
                       dependency("invoice", .create)]
        let kept = [dependency("order", .create), dependency("client", .create, app: "crm"), dependency("customer", .create)]
        let index = AddIndex(modelName: "invoice", index: Index("invoice_order", on: "order"))
        XCTAssertEqual(dependencies(index, to: [invoice]), created)
        XCTAssertEqual(dependencies(index, from: [invoice], to: [invoice]), kept)

        let unique = AddConstraint(modelName: "invoice", constraint: .unique("invoice_unique", "order", "client"))
        XCTAssertEqual(dependencies(unique, to: [invoice]), created)
        XCTAssertEqual(dependencies(unique, from: [invoice], to: [invoice]), kept)
        // A foreign key constraint of a new model also waits for the model it points at.
        let foreignKey = AddConstraint(modelName: "invoice", constraint: invoice.constraints[0])
        XCTAssertEqual(dependencies(foreignKey, to: [invoice]), created + [dependency("customer", .create)])
        XCTAssertEqual(dependencies(foreignKey, from: [invoice], to: [invoice]), kept)

        let altered = AlterConstraint(modelName: "invoice", name: "invoice_unique", constraint: .unique("invoice_unique", "order"))
        XCTAssertEqual(dependencies(altered, from: [invoice], to: [invoice]), kept)
        XCTAssertEqual(dependencies(altered), [])
    }

    func test_foreignKey_toASwappableModelWaitsForTheSetting() {
        let field = Field.foreignKey("crm.Agent")
        let operation = AlterField(modelName: "order", name: "customer", field: field)
        // A setting names the target.
        XCTAssertEqual(dependencies(operation, to: [order], swappables: ["STAFF_MODEL": "crm.Agent", "OTHER": "crm.Else"]),
                       [.swappable("STAFF_MODEL")])
        // The target says it is swappable.
        let agent = autodetectorModel("crm", "Agent", ["id": .auto()]) { $0.swappable("AGENT_MODEL") }
        XCTAssertEqual(dependencies(operation, to: [order, agent]), [.swappable("AGENT_MODEL")])
        // So does a model of an app without migrations.
        let state = ProjectState(models: [order], realApps: ["crm"], realModels: [agent])
        XCTAssertEqual(RelationalDependencies().dependencies(of: operation, appLabel: "shop", from: ProjectState(), to: state),
                       [.swappable("AGENT_MODEL")])
    }

    func test_dependencies_areNoneForOperationsWithoutRelations() {
        XCTAssertEqual(dependencies(RemoveIndex(modelName: "order", name: "idx"), from: [order], to: [order]), [])
        XCTAssertEqual(dependencies(RenameField(modelName: "order", oldName: "note", newName: "text"), to: [order]), [])
        XCTAssertEqual(dependencies(AlterModelTable(name: "order", table: "orders"), to: [order]), [])
    }

    func test_operationDependency_describesItselfAsDjangosNamedTuple() {
        XCTAssertEqual(OperationDependency("shop", "Order", "Customer", .remove).description,
                       "OperationDependency(app_label='shop', model_name='order', field_name='customer', type=<Type.REMOVE: 1>)")
        XCTAssertEqual(OperationDependency("shop", "order", nil, .create).description,
                       "OperationDependency(app_label='shop', model_name='order', field_name=None, type=<Type.CREATE: 0>)")
        let kinds: [OperationDependency.Kind] = [.alter, .removeOrderWithRespectTo, .alterFooTogether, .removeIndexOrConstraint]
        XCTAssertEqual(kinds.map(\.pythonRepr), [
            "<Type.ALTER: 2>", "<Type.REMOVE_ORDER_WRT: 3>", "<Type.ALTER_FOO_TOGETHER: 4>",
            "<Type.REMOVE_INDEX_OR_CONSTRAINT: 5>"
        ])
        // The name of a swappable setting keeps its case.
        let swappable = OperationDependency.swappable("AUTH_USER_MODEL")
        XCTAssertEqual([swappable.appLabel, swappable.modelName], ["__setting__", "AUTH_USER_MODEL"])
        XCTAssertNil(swappable.fieldName)
        XCTAssertEqual(swappable.kind, .create)
    }
}
