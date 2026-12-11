import SQLite

// The trigger and view declarations of the current schema with the fork's builders. Each reads its
// arguments as the matching verb does and declares what the String call declares with the SQL the
// builder returns. What it cannot read becomes an issue of the migrator, which every verb and
// `validate()` report before touching a database, and nothing is declared.

extension Migrator {
    /// Declares a trigger on a table of the current schema, built by the fork's `Table.createTrigger`.
    ///
    ///     Migrator().trigger("ztron", "touch", on: galleries, .after, .update) {
    ///         galleries.filter(name == NEW[name]).update(touched <- true)
    ///     }
    ///
    /// It reads its arguments as `createTrigger(_:on:app:_:_:dependsOn:body:)` does, and declares what
    /// `trigger(_:_:on:_:dependsOn:)` declares for the model's name and the SQL the builder returns.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The trigger's name.
    ///   - table: The table of the model the trigger is on.
    ///   - app: The model's app, or `nil` for the declaring app.
    ///   - timing: `.before` or `.after`.
    ///   - event: The statement that fires the trigger.
    ///   - dependsOn: The tables of the models the body touches, in the declaring app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy of the migrator.
    public func trigger(_ label: String, _ name: String, on table: Table, // swiftlint:disable:this function_parameter_count
                        app: String? = nil, _ timing: TriggerTiming, _ event: TriggerEvent, dependsOn: [Table] = [],
                        @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Migrator {
        declaring(label, TypedTrigger(name, on: table, app: app, timing, event, when: nil, body(), dependsOn: dependsOn))
    }

    /// Declares a trigger on a table of the current schema that runs for the rows a condition holds
    /// for, built by the fork's `Table.createTrigger`.
    ///
    ///     Migrator().trigger("ztron", "forbid_empty_name", on: galleries, .before, .insert, when: NEW[name] == "") {
    ///         raise(.abort, "a gallery needs a name")
    ///     }
    ///
    /// It is `trigger(_:_:on:app:_:_:dependsOn:body:)` with a `WHEN` clause, whose condition is what
    /// the matching `createTrigger` takes.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The trigger's name.
    ///   - table: The table of the model the trigger is on.
    ///   - app: The model's app, or `nil` for the declaring app.
    ///   - timing: `.before` or `.after`.
    ///   - event: The statement that fires the trigger.
    ///   - condition: The condition of the `WHEN` clause.
    ///   - dependsOn: The tables of the models the body touches, in the declaring app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy of the migrator.
    public func trigger(_ label: String, _ name: String, on table: Table, // swiftlint:disable:this function_parameter_count
                        app: String? = nil, _ timing: TriggerTiming, _ event: TriggerEvent,
                        when condition: some TriggerCondition, dependsOn: [Table] = [],
                        @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Migrator {
        declaring(label, TypedTrigger(name, on: table, app: app, timing, event, when: condition.whenCondition, body(),
                                      dependsOn: dependsOn))
    }

    /// Declares a trigger on a view of the current schema, which runs instead of the statement that
    /// fires it, built by the fork's `View.createTrigger`.
    ///
    ///     Migrator().trigger("ztron", "insert_summary", on: View("gallery_summary"), insteadOf: .insert) {
    ///         galleries.insert(name <- NEW[name])
    ///     }
    ///
    /// It reads its arguments as `createTrigger(_:on:insteadOf:dependsOn:body:)` does, and declares what
    /// `trigger(_:_:on:_:dependsOn:)` declares for the view's name and the SQL the builder returns.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The trigger's name.
    ///   - view: The view the trigger is on.
    ///   - event: The statement the trigger replaces.
    ///   - dependsOn: The tables of the models the body touches, in the declaring app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy of the migrator.
    public func trigger(_ label: String, _ name: String, on view: View, insteadOf event: TriggerEvent,
                        dependsOn: [Table] = [],
                        @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Migrator {
        declaring(label, TypedTrigger(name, on: view, insteadOf: event, when: nil, body(), dependsOn: dependsOn))
    }

    /// Declares a trigger on a view of the current schema that runs for the rows a condition holds for,
    /// instead of the statement that fires it, built by the fork's `View.createTrigger`.
    ///
    ///     Migrator().trigger("ztron", "insert_named", on: View("gallery_summary"), insteadOf: .insert,
    ///                        when: NEW[name] != "") {
    ///         galleries.insert(name <- NEW[name])
    ///     }
    ///
    /// It is `trigger(_:_:on:insteadOf:dependsOn:body:)` with a `WHEN` clause.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - name: The trigger's name.
    ///   - view: The view the trigger is on.
    ///   - event: The statement the trigger replaces.
    ///   - condition: The condition of the `WHEN` clause.
    ///   - dependsOn: The tables of the models the body touches, in the declaring app. Used to order
    ///     generated operations.
    ///   - body: The statements the trigger runs for each row.
    /// - Returns: A copy of the migrator.
    public func trigger(_ label: String, _ name: String, on view: View, // swiftlint:disable:this function_parameter_count
                        insteadOf event: TriggerEvent, when condition: some TriggerCondition, dependsOn: [Table] = [],
                        @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> Migrator {
        declaring(label, TypedTrigger(name, on: view, insteadOf: event, when: condition.whenCondition, body(),
                                      dependsOn: dependsOn))
    }

    /// Declares a view of the current schema, built by the fork's `View.create`.
    ///
    ///     Migrator().view("ztron", View("gallery_summary"), galleries.select(name, ordinal), dependsOn: [galleries])
    ///
    /// It reads its arguments as `createView(_:as:dependsOn:)` does, and declares what
    /// `view(_:_:_:dependsOn:)` declares for the view's name and the SQL the builder returns.
    ///
    /// - Parameters:
    ///   - label: The app's label.
    ///   - view: The view.
    ///   - query: The query the view selects.
    ///   - dependsOn: The tables of the models the query selects from, in the declaring app. Used to
    ///     order generated operations.
    /// - Returns: A copy of the migrator.
    public func view(_ label: String, _ view: View, _ query: any QueryType, dependsOn: [Table] = []) -> Migrator {
        let typed = TypedView(view, as: query, dependsOn: dependsOn)
        guard typed.issues.isEmpty else {
            return with { $0.issues += typed.issues }
        }
        let operation = typed.operation
        return self.view(label, operation.name, operation.sql, dependsOn: operation.dependsOn)
    }

    /// Declares the trigger the String call declares, or, when the reading recorded issues, only them.
    private func declaring(_ label: String, _ trigger: TypedTrigger) -> Migrator {
        guard trigger.issues.isEmpty else {
            return with { $0.issues += trigger.issues }
        }
        let operation = trigger.operation
        return self.trigger(label, operation.name, on: operation.model, operation.sql, dependsOn: operation.dependsOn)
    }
}
