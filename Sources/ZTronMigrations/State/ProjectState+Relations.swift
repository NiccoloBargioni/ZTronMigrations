extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.resolve_fields_and_relations
    /// Computes the relations of every model, in the order the models were added.
    ///
    /// Django also gives each field its name here; a `Field` has none, because the model's field list
    /// holds it.
    func resolveFieldsAndRelations() -> Relations {
        var relations = Relations()
        for model in orderedModels {
            relations.add(model)
        }
        return relations
    }
}
