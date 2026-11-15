import ZTronMigrations

// The generators for model options: `unique_together`, the table and its comment, the options without
// a schema effect and `order_with_respect_to`.

extension MigrationAutodetector {
    // Django: the values computed by
    // django.db.migrations.autodetector.MigrationAutodetector._get_altered_foo_together_operations
    /// The old and the new value of `unique_together` or `index_together`, each without duplicates and
    /// in the order it is declared. Django compares them as sets.
    ///
    /// The old value is run through the field renames exactly as Django runs it: a name is replaced
    /// when it is the new name of a renamed field.
    func fooTogether(_ option: KeyPath<Model, [[String]]>, _ key: ModelKey, _ oldModel: Model,
                     _ newModel: Model) -> (old: [[String]], new: [[String]]) {
        let renamed = oldModel[keyPath: option].map { unique in
            unique.map { renamedFields[FieldKey(key, $0)] ?? $0 }
        }
        return (withoutDuplicates(renamed), withoutDuplicates(newModel[keyPath: option]))
    }

    private func withoutDuplicates(_ values: [[String]]) -> [[String]] {
        var result = [[String]]()
        for value in values where !result.contains(value) {
            result.append(value)
        }
        return result
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector._get_altered_foo_together_operations,
    // for unique_together
    /// The kept models whose `unique_together` changed, with the old and the new value.
    private func alteredUniqueTogether() throws -> [(key: ModelKey, old: [[String]], new: [[String]])] {
        var result = [(key: ModelKey, old: [[String]], new: [[String]])]()
        for key in keptModelKeys.sorted() {
            let (oldValue, newValue) = fooTogether(\.uniqueTogether, key, try oldModel(for: key), try newModel(for: key))
            if Set(oldValue) != Set(newValue) {
                result.append((key, oldValue, newValue))
            }
        }
        return result
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_removed_altered_unique_together
    /// Shrinks `unique_together` to what both the old and the new value hold, before fields are
    /// removed.
    func generateRemovedAlteredUniqueTogether() throws {
        for altered in try alteredUniqueTogether() {
            let removalValue = altered.new.filter { altered.old.contains($0) }
            if !removalValue.isEmpty || !altered.old.isEmpty {
                addOperation(altered.key.app, AlterUniqueTogether(name: altered.key.name, uniqueTogether: removalValue))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_unique_together
    /// Sets `unique_together` to its new value, after fields were added.
    func generateAlteredUniqueTogether() throws {
        for altered in try alteredUniqueTogether() {
            let removalValue = altered.new.filter { altered.old.contains($0) }
            if altered.new != removalValue {
                addOperation(altered.key.app, AlterUniqueTogether(name: altered.key.name, uniqueTogether: altered.new))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_db_table
    func generateAlteredDbTable() throws {
        for key in keptModelKeys.union(keptUnmanagedKeys).sorted() {
            let newTable = try newModel(for: key).dbTable
            if try oldModel(for: key).dbTable != newTable {
                addOperation(key.app, AlterModelTable(name: key.name, table: newTable))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_db_table_comment
    func generateAlteredDbTableComment() throws {
        for key in keptModelKeys.union(keptUnmanagedKeys).sorted() {
            let newComment = try newModel(for: key).dbTableComment
            if try oldModel(for: key).dbTableComment != newComment {
                addOperation(key.app, AlterModelTableComment(name: key.name, tableComment: newComment))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_options
    /// Works out if any non-schema-affecting options have changed and makes an operation to represent
    /// them in state changes (in case code in migrations needs them).
    func generateAlteredOptions() throws {
        let modelsToCheck = keptModelKeys.union(keptUnmanagedKeys)
            // unmanaged converted to managed
            .union(oldUnmanagedKeys.intersection(newModelKeys))
            // managed converted to unmanaged
            .union(oldModelKeys.intersection(newUnmanagedKeys))
        for key in modelsToCheck.sorted() {
            let newOptions = alterOptions(try newModel(for: key))
            if alterOptions(try oldModel(for: key)) != newOptions {
                addOperation(key.app, AlterModelOptions(name: key.name, options: newOptions))
            }
        }
    }

    // Django: `old_options` and `new_options` in
    // django.db.migrations.autodetector.MigrationAutodetector.generate_altered_options
    /// The options of a model that `AlterModelOptions` owns. `managed` is among them only when it
    /// is `false`, as it is in the options of a Django model state only when the model says so.
    private func alterOptions(_ model: Model) -> [String: OptionValue] {
        var options = model.extras.filter { ProjectState.alterOptionKeys.contains($0.key) }
        if !model.managed {
            options["managed"] = .bool(false)
        }
        return options
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_altered_order_with_respect_to
    func generateAlteredOrderWithRespectTo() throws {
        for key in keptModelKeys.sorted() {
            let orderWithRespectTo = try newModel(for: key).orderWithRespectTo
            if try oldModel(for: key).orderWithRespectTo != orderWithRespectTo {
                // Actually generate the operation
                addOperation(key.app, AlterOrderWithRespectTo(name: key.name, orderWithRespectTo: orderWithRespectTo))
            }
        }
    }

    // Django: none; `WITHOUT ROWID` and `STRICT` are table options of SQLite (design 4.11)
    /// Refuses a change that no operation can express: whether a kept table is `WITHOUT ROWID` or
    /// `STRICT`. Both are fixed when a table is created.
    ///
    /// - Throws: `MigrationError.command` naming the model and the options that changed.
    func checkTableOptions() throws {
        for key in keptModelKeys.sorted() {
            let oldModel = try self.oldModel(for: key)
            let newModel = try self.newModel(for: key)
            let changed = [
                oldModel.isWithoutRowid != newModel.isWithoutRowid ? "WITHOUT ROWID" : nil,
                oldModel.isStrict != newModel.isStrict ? "STRICT" : nil
            ].compactMap { $0 }
            if !changed.isEmpty {
                throw MigrationError.command(
                    "Model \(pythonRepr(newModel.label)) changes whether its table is " +
                        "\(changed.joined(separator: " and ")), which no migration operation can express. " +
                        "Write a migration by hand that creates the table anew and copies its rows."
                )
            }
        }
    }
}
