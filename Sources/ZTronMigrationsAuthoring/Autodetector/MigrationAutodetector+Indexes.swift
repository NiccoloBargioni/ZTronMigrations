import ZTronMigrations

// The generators for indexes: added, removed and renamed.

extension MigrationAutodetector {
    // Django: django.db.migrations.autodetector.MigrationAutodetector.create_altered_indexes
    /// Works out, for every kept model, which indexes were added, removed and renamed.
    ///
    /// Django also records the `index_together` values an index replaces
    /// (`renamed_index_together_values`), for an `AlterIndexTogether` it no longer generates.
    func createAlteredIndexes() throws {
        for key in keptModelKeys.sorted() {
            let oldModel = try self.oldModel(for: key)
            let newModel = try self.newModel(for: key)
            var changes = IndexChanges(
                added: newModel.indexes.filter { !oldModel.indexes.contains($0) },
                removed: oldModel.indexes.filter { !newModel.indexes.contains($0) },
                renamed: []
            )
            var removeFromAdded = [Index]()
            var removeFromRemoved = [Index]()
            // Find renamed indexes.
            for newIndex in changes.added {
                // Indexes are the same except for the names.
                for oldIndex in changes.removed
                where newIndex.name != oldIndex.name && newIndex == named(oldIndex, newIndex.name) {
                    changes.renamed.append((oldIndex.name, newIndex.name, nil))
                    removeFromAdded.append(newIndex)
                    removeFromRemoved.append(oldIndex)
                }
            }
            // Find index_together changed to indexes.
            for removedValue in removedIndexTogether(key, oldModel, newModel) {
                let candidates = changes.added.filter { index in
                    index.fields == removedValue && index.expressions.isEmpty && index.condition == nil
                }
                if candidates.count == 1, let renamedIndex = candidates.first {
                    removeFromAdded.append(renamedIndex)
                    changes.renamed.append((nil, renamedIndex.name, removedValue))
                }
            }
            // Remove renamed indexes from the lists of added and removed indexes.
            changes.added.removeAll { removeFromAdded.contains($0) }
            changes.removed.removeAll { removeFromRemoved.contains($0) }
            alteredIndexes[key] = changes
        }
    }

    /// An index under another name.
    private func named(_ index: Index, _ name: String) -> Index {
        var copy = index
        copy.name = name
        return copy
    }

    // Django: the `removed_values` of the `index_together` loop in
    // django.db.migrations.autodetector.MigrationAutodetector.create_altered_indexes
    /// The `index_together` values of the old model that the new one no longer has, in the order the
    /// old model declares them.
    private func removedIndexTogether(_ key: ModelKey, _ oldModel: Model, _ newModel: Model) -> [[String]] {
        let (oldValue, newValue) = fooTogether(\.indexTogether, key, oldModel, newModel)
        return oldValue.filter { !newValue.contains($0) }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_added_indexes
    func generateAddedIndexes() {
        for (key, changes) in alteredIndexes.pairs {
            for index in changes.added {
                addOperation(key.app, AddIndex(modelName: key.name, index: index))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_removed_indexes
    func generateRemovedIndexes() {
        for (key, changes) in alteredIndexes.pairs {
            for index in changes.removed {
                addOperation(key.app, RemoveIndex(modelName: key.name, name: index.name))
            }
        }
    }

    // Django: django.db.migrations.autodetector.MigrationAutodetector.generate_renamed_indexes
    func generateRenamedIndexes() {
        for (key, changes) in alteredIndexes.pairs {
            for renamed in changes.renamed {
                addOperation(key.app, RenameIndex(modelName: key.name, newName: renamed.newName,
                                                  oldName: renamed.oldName, oldFields: renamed.oldFields))
            }
        }
    }
}
