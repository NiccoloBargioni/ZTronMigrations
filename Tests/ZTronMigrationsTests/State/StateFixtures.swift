import SQLite
@testable import ZTronMigrations

/// A model of `app` with the given fields, the counterpart of `ModelState(app_label, name, fields)`.
func stateModel(_ app: String, _ name: String, _ fields: KeyValuePairs<String, Field> = [:]) -> Model {
    var model = Model(name)
    for (fieldName, field) in fields {
        model = model.field(fieldName, field)
    }
    return model.with { $0.appLabel = app }
}

/// The key of a model of the `tests` app.
func stateTestsKey(_ name: String) -> ModelKey {
    ModelKey("tests", name)
}

/// The state Django's `StateRelationsTests.get_base_project_state` builds, with foreign keys where
/// Django has many-to-many fields: `Comment.user`, `Comment.parent` (to itself) and `Post.author`.
func stateRelationsBase() -> ProjectState {
    var state = ProjectState()
    state.addModel(stateModel("tests", "User", ["id": .auto()]))
    state.addModel(stateModel("tests", "Comment", [
        "id": .auto(), "text": .text(), "user": .foreignKey("tests.User").onDelete(.cascade),
        "parent": .foreignKey("self")
    ]))
    state.addModel(stateModel("tests", "Post", [
        "id": .auto(), "text": .text(), "author": .foreignKey("tests.User")
    ]))
    return state
}

/// A foreign key constraint from `fields` to `toFields` of `model`.
func stateForeignKey(_ name: String, _ fields: [String], _ model: String, _ toFields: [String]) -> Constraint {
    .foreignKey(name, fields, references: model, toFields)
}
