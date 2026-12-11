import SQLite

// The trigger and view verbs with the fork's builders: each reads its arguments, calls the builder, and
// appends the operation its String twin appends with the SQL the builder returns. A verb that records
// an issue calls no builder and appends one declaration that fails validation with the first issue.

extension OperationChain {
    /// Creates a trigger on a table, built by the fork's `Table.createTrigger`.
    ///
    ///     .createTrigger("log_rename", on: galleries, .after, .update(of: [name])) {
    ///         renames.insert(old <- OLD[name], new <- NEW[name])
    ///     }
    ///
    /// The table names the model the trigger is on, as a plain `Table` names a model. A trigger without
    /// a condition leaves out `when:`. It appends what `createTrigger(_:on:_:dependsOn:)` appends for
    /// the model's name, `"app.NAME"` with `app:`, and the SQL the builder returns. A table that names no
    /// model, `.insteadOf`, an `UPDATE OF` column that is not bare, an empty body, and a fragment the
    /// builder cannot render are issues: the chain then holds the first, which validation reports.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - table: The table of the model the trigger is on.
    ///   - app: The model's app, or `nil` for the migration's app.
    ///   - timing: `.before` or `.after`.
    ///   - event: The statement that fires the trigger.
    ///   - dependsOn: The tables of the models the body touches, in the migration's app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy with the operation appended.
    public func createTrigger(_ name: String, on table: Table, app: String? = nil, _ timing: TriggerTiming,
                              _ event: TriggerEvent, dependsOn: [Table] = [],
                              @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Self {
        let trigger = TypedTrigger(name, on: table, app: app, timing, event, when: nil, body(), dependsOn: dependsOn)
        return appending([trigger.operation], unless: trigger.issues)
    }

    /// Creates a trigger on a table that runs for the rows a condition holds for, built by the fork's
    /// `Table.createTrigger`.
    ///
    ///     .createTrigger("forbid_empty_name", on: galleries, .before, .insert, when: NEW[name] == "") {
    ///         raise(.abort, "a gallery needs a name")
    ///     }
    ///
    /// It is `createTrigger(_:on:app:_:_:dependsOn:body:)` with a `WHEN` clause. The condition is an
    /// `Expression<Bool>`, an `Expression<Bool?>`, a `Select<Bool>` such as an `exists`, or an optional
    /// of one, whose `nil` gives the trigger without a `WHEN` clause.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - table: The table of the model the trigger is on.
    ///   - app: The model's app, or `nil` for the migration's app.
    ///   - timing: `.before` or `.after`.
    ///   - event: The statement that fires the trigger.
    ///   - condition: The condition of the `WHEN` clause.
    ///   - dependsOn: The tables of the models the body touches, in the migration's app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy with the operation appended.
    public func createTrigger(_ name: String, on table: Table, // swiftlint:disable:this function_parameter_count
                              app: String? = nil, _ timing: TriggerTiming, _ event: TriggerEvent,
                              when condition: some TriggerCondition, dependsOn: [Table] = [],
                              @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Self {
        let trigger = TypedTrigger(name, on: table, app: app, timing, event, when: condition.whenCondition, body(),
                                   dependsOn: dependsOn)
        return appending([trigger.operation], unless: trigger.issues)
    }

    /// Creates a trigger on a view, which runs instead of the statement that fires it, built by the
    /// fork's `View.createTrigger`.
    ///
    ///     .createTrigger("insert_summary", on: View("gallery_summary"), insteadOf: .insert) {
    ///         galleries.insert(name <- NEW[name])
    ///     }
    ///
    /// It appends what `createTrigger(_:on:_:dependsOn:)` appends for the view's name and the SQL the
    /// builder returns. A view with a database, an alias or a clause is an issue, as are the body and
    /// fragments that the trigger on a table refuses.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - view: The view the trigger is on.
    ///   - event: The statement the trigger replaces.
    ///   - dependsOn: The tables of the models the body touches, in the migration's app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy with the operation appended.
    public func createTrigger(_ name: String, on view: View, insteadOf event: TriggerEvent, dependsOn: [Table] = [],
                              @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Self {
        let trigger = TypedTrigger(name, on: view, insteadOf: event, when: nil, body(), dependsOn: dependsOn)
        return appending([trigger.operation], unless: trigger.issues)
    }

    /// Creates a trigger on a view that runs for the rows a condition holds for, instead of the statement
    /// that fires it, built by the fork's `View.createTrigger`.
    ///
    ///     .createTrigger("insert_named", on: View("gallery_summary"), insteadOf: .insert, when: NEW[name] != "") {
    ///         galleries.insert(name <- NEW[name])
    ///     }
    ///
    /// It is `createTrigger(_:on:insteadOf:dependsOn:body:)` with a `WHEN` clause, which takes what the
    /// trigger on a table takes.
    ///
    /// - Parameters:
    ///   - name: The trigger's name.
    ///   - view: The view the trigger is on.
    ///   - event: The statement the trigger replaces.
    ///   - condition: The condition of the `WHEN` clause.
    ///   - dependsOn: The tables of the models the body touches, in the migration's app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy with the operation appended.
    public func createTrigger(_ name: String, on view: View, insteadOf event: TriggerEvent,
                              when condition: some TriggerCondition, dependsOn: [Table] = [],
                              @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Self {
        let trigger = TypedTrigger(name, on: view, insteadOf: event, when: condition.whenCondition, body(),
                                   dependsOn: dependsOn)
        return appending([trigger.operation], unless: trigger.issues)
    }

    /// Creates a view, built by the fork's `View.create`.
    ///
    ///     .createView(View("gallery_summary"), as: galleries.select(name, ordinal), dependsOn: [galleries])
    ///
    /// It appends what `createView(_:_:dependsOn:)` appends for the view's name and the SQL the builder
    /// returns. A view with a database, an alias or a clause, a `dependsOn` table that names no model,
    /// and a query the builder cannot render are issues: the chain then holds the first, which
    /// validation reports.
    ///
    /// - Parameters:
    ///   - view: The view.
    ///   - query: The query the view selects.
    ///   - dependsOn: The tables of the models the query selects from, in the migration's app. Used to
    ///     order generated operations.
    /// - Returns: A copy with the operation appended.
    public func createView(_ view: View, as query: any QueryType, dependsOn: [Table] = []) -> Self {
        let typed = TypedView(view, as: query, dependsOn: dependsOn)
        return appending([typed.operation], unless: typed.issues)
    }

    /// Drops a view that an earlier migration created.
    ///
    ///     .deleteView(View("gallery_summary"))   // .deleteView("gallery_summary")
    ///
    /// It appends what `deleteView(_:)` appends for the view's name, which it does not check: the
    /// operation reports an empty name or one with a `?` as the String form does. A view with a
    /// database, an alias or a clause is an issue.
    ///
    /// - Parameter view: The view.
    /// - Returns: A copy with the operation appended.
    @_disfavoredOverload
    public func deleteView(_ view: View) -> Self {
        var issues = [String]()
        let name = typedViewName(view, issues: &issues) ?? ""
        return appending([DeleteView(name: name)], unless: issues)
    }
}
