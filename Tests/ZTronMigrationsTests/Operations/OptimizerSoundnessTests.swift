import XCTest
import SQLite
@testable import ZTronMigrations

/// One case of the optimizer soundness property: the models that exist beforehand, and the list of
/// operations the optimizer is given.
struct GeneratedOperations {
    /// The number of the case, which seeds the generator.
    let number: Int

    /// `CreateModel` operations for the models that exist before the list. The optimizer never sees them.
    let setup: [any MigrationOperation]

    /// The operations the optimizer is given.
    let operations: [any MigrationOperation]

    /// What the list contains that a property has to know about, or that the generator has to produce.
    let traits: Set<OperationListGenerator.Trait>
}

/// Builds valid lists of operations by simulation: it keeps the state its operations lead to, and
/// only ever appends an operation that applies to that state and that a database can follow. So a
/// field that an index, a constraint or an option names is not removed, a model that a foreign key
/// points at is not deleted, and no two indexes share a name.
///
/// Django's optimizer is not sound for every valid list, and neither is this port of it. The
/// generator leaves out the patterns below, each of which was seen to fail before it was left out:
///
///  - The name a `RenameModel` moved away from is not used again. Django's `RenameModel.reduce` asks
///    a later operation about the new name only, so `RenameModel(A, B)`, `CreateModel(A)`,
///    `RenameModel(B, C)` becomes `CreateModel(C)`. And `RenameModel(A, B)`, `RenameModel(B, A)`
///    becomes `RenameModel(A, A)`, for which Django's `ProjectState.rename_model` deletes the model.
///  - A model is not renamed once an operation of the list has a foreign key to it. Such an operation
///    and the `RenameModel` pass each other in both directions, because Django's `reduce` only asks
///    whether the rename references the model of the operation: `CreateModel(A)`,
///    `CreateModel(R)` with a key to `A`, `RenameModel(A, B)` becomes `CreateModel(B)`,
///    `CreateModel(R)` with a key to `A`.
///  - The field that `order_with_respect_to` names is not renamed. Django's
///    `ProjectState.rename_field` leaves the option alone and `CreateModel.reduce` renames it.
///  - `AlterConstraint` alters the last constraint of its model. Django's `CreateModel.reduce` moves
///    an altered constraint to the end of the list, `ProjectState.alter_constraint` keeps its place.
///    The constraint is altered into itself: the operation is for what is not part of the schema,
///    and a `Constraint` has nothing of the kind.
///  - A table name belongs to one model name. Django's `AlterModelTable` operations of two models
///    pass each other, so a list that hands a table name on can be reordered into taking it first.
///  - `AlterModelOptions` never sets `managed`, and no field operation has `preserveDefault: false`.
///    Django's `CreateModel.reduce` takes both in, and then creates no table, or keeps a default
///    that `ProjectState.add_field` drops.
///
/// Two more are about the names Django derives for indexes, which a database keeps when a column is
/// renamed: a field name that a `RenameField` moved away from while `unique_together` or
/// `index_together` covered the field is not used again on that model, and a column named with
/// `column(_:)` gets a name of its own. Either would create an index under a name that is taken.
///
/// A foreign key points at a primary key, and no column is generated. A key to a named field, and a
/// generated column, pass the `RenameField` of the field they name as the second pattern does.
final class OperationListGenerator {
    enum Trait {
        /// A model has `index_together` at some point.
        case indexTogether

        /// The list drops an index that a session may not have created yet.
        case pendingIndexes

        /// A `RenameField` renames a field that is one of the fields of an index.
        case renamesIndexedField

        /// A `RenameField` renames a field that the SQL of a check or of a condition names.
        case renamesCheckedField

        /// An `AddIndex` names a field that a `RenameField` of the list renamed.
        case indexesRenamedField

        /// The SQL of an `AddConstraint` names a field that a `RenameField` of the list renamed.
        case checksRenamedField
    }

    /// What the generator remembers about a model, beyond its state.
    private struct Notes {
        /// `true` for a model that an operation of the list created.
        var isNew = false

        /// The field names a `RenameField` moved away from while a set of fields covered the field.
        var retiredFields = Set<String>()

        /// The fields that a `RenameField` of the list gave their name.
        var renamedFields = Set<String>()
    }

    static let app = "q9"

    private static let modelNames = ["Pony", "Rider", "Stable", "Jockey"]
    private static let fieldNames = ["pink", "weight", "green", "yellow", "blue", "red"]
    private static let indexNames = ["ix_a", "ix_b", "ix_c", "ix_d"]
    private static let constraintNames = ["con_a", "con_b", "con_c"]

    private typealias Maker = (OperationListGenerator) -> () -> (any MigrationOperation)?

    /// Every operation the generator knows, with its share of the draws.
    private let makers: [(weight: Int, make: Maker)] = [
        (6, OperationListGenerator.createModel), (3, OperationListGenerator.deleteModel),
        (5, OperationListGenerator.renameModel), (5, OperationListGenerator.alterModelTable),
        (2, OperationListGenerator.alterModelTableComment), (4, OperationListGenerator.alterModelOptions),
        (5, OperationListGenerator.alterUniqueTogether), (1, OperationListGenerator.alterIndexTogether),
        (3, OperationListGenerator.alterOrderWithRespectTo), (10, OperationListGenerator.addField),
        (6, OperationListGenerator.removeField), (9, OperationListGenerator.alterField),
        (8, OperationListGenerator.renameField), (6, OperationListGenerator.addIndex),
        (4, OperationListGenerator.removeIndex), (4, OperationListGenerator.renameIndex),
        (6, OperationListGenerator.addConstraint), (4, OperationListGenerator.removeConstraint),
        (4, OperationListGenerator.alterConstraint)
    ]

    private var random: SeededGenerator

    /// The state after the operations generated so far.
    private var state = ProjectState()

    private var traits = Set<Trait>()

    /// The model and the field, index or constraint the last operation was about. The next one is
    /// likely to be about them again, which is what makes reductions fire.
    private var focusModel: String?
    private var focusName: String?

    /// How many columns were named so far.
    private var namedColumns = 0

    /// By model name in lower case.
    private var notes = [String: Notes]()

    /// Model names, in lower case, that a `RenameModel` of the list moved away from.
    private var renamedAway = Set<String>()

    /// Model names, in lower case, that an operation of the list has a foreign key to from another model.
    private var foreignKeyTargets = Set<String>()

    private init(seed: UInt64) {
        random = SeededGenerator(seed: seed)
    }

    /// The case with the given number, which is the same one every time: up to three models that
    /// exist beforehand, and a list of 2 to 12 operations.
    static func makeCase(_ number: Int, seed: UInt64) throws -> GeneratedOperations {
        // The seeds of two runs are far apart, so that they share no case.
        let generator = OperationListGenerator(seed: seed &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(number))
        let setup = try generator.operations(generator.roll(4), from: [(1, OperationListGenerator.createModel)])
        // The models of the setup predate the list: nothing the optimizer sees created them or refers to them.
        generator.notes = [:]
        generator.foreignKeyTargets = []
        generator.focusModel = nil
        let operations = try generator.operations(2 + generator.roll(11), from: generator.makers)
        return GeneratedOperations(number: number, setup: setup, operations: operations, traits: generator.traits)
    }

    private func operations(_ count: Int, from makers: [(weight: Int, make: Maker)]) throws -> [any MigrationOperation] {
        var operations = [any MigrationOperation]()
        while operations.count < count, let operation = draw(from: makers) {
            try operation.stateForwards(Self.app, &state)
            operations.append(operation)
        }
        return operations
    }

    /// Draws makers by weight until one has an operation that applies to the state. When luck runs
    /// out the first maker that has one is taken: a state without models has room for `CreateModel` only.
    private func draw(from makers: [(weight: Int, make: Maker)]) -> (any MigrationOperation)? {
        let total = makers.reduce(0) { $0 + $1.weight }
        for _ in 0..<32 {
            var ticket = roll(total)
            let maker = makers.first { maker in
                ticket -= maker.weight
                return ticket < 0
            }
            if let operation = maker?.make(self)() {
                return operation
            }
        }
        return makers.lazy.compactMap { $0.make(self)() }.first
    }
}

// MARK: - Random choices

extension OperationListGenerator {
    private func roll(_ bound: Int) -> Int {
        Int.random(in: 0..<bound, using: &random)
    }

    private func chance(_ percent: Int) -> Bool {
        roll(100) < percent
    }

    private func pick<Item>(_ items: [Item]) -> Item? {
        items.isEmpty ? nil : items[roll(items.count)]
    }

    /// An item, more often than not the one in focus when it is among them.
    private func prefer<Item>(_ items: [Item], _ isInFocus: (Item) -> Bool) -> Item? {
        if chance(65), let item = items.first(where: isInFocus) {
            return item
        }
        return pick(items)
    }

    private func someModel(_ isCandidate: (Model) -> Bool = { _ in true }) -> Model? {
        prefer(state.orderedModels.filter(isCandidate)) { $0.name == focusModel }
    }

    private func someName(_ names: [String]) -> String? {
        prefer(names) { $0 == focusName }
    }

    /// One field, more often than not the one in focus, and now and then a second one.
    private func someFields(_ names: [String]) -> [String] {
        guard let first = someName(names) else {
            return []
        }
        guard chance(40), let second = pick(names.filter { $0 != first }) else {
            return [first]
        }
        return chance(50) ? [first, second] : [second, first]
    }

    private func focus(_ model: String, _ name: String? = nil) {
        focusModel = model
        focusName = name
    }

    /// A model's name as an operation spells it: now and then in lower case, because operations
    /// compare the names of models without their case.
    private func spelled(_ name: String) -> String {
        chance(20) ? name.lowercased() : name
    }
}

// MARK: - What the state has room for

extension OperationListGenerator {
    private var freeModelNames: [String] {
        Self.modelNames.filter { name in
            state.models[ModelKey(Self.app, name)] == nil && !renamedAway.contains(name.lowercased())
        }
    }

    private func freeFieldNames(_ model: Model) -> [String] {
        let retired = notes[model.nameLower]?.retiredFields ?? []
        return Self.fieldNames.filter { !model.fields.contains($0) && !retired.contains($0) }
    }

    /// The index names without the ones SQLite has: the indexes of every model, and the unique
    /// constraints with a condition, which are unique indexes.
    private var freeIndexNames: [String] {
        let used = indexNamesInUse
        return Self.indexNames.filter { !used.contains($0) }
    }

    private var indexNamesInUse: Set<String> {
        Set(state.orderedModels.flatMap { model in
            model.indexes.map(\.name) + model.constraints.filter(Self.isPartial).map(\.name)
        })
    }

    private static func isPartial(_ constraint: Constraint) -> Bool {
        if case .unique(_, _, .some) = constraint.kind {
            return true
        }
        return false
    }

    private static func uniqueFields(_ constraint: Constraint) -> [String] {
        if case .unique(let fields, _, _) = constraint.kind {
            return fields
        }
        return []
    }

    private func column(_ field: String, of model: Model) -> String {
        model.fields[field]?.column(named: field) ?? field
    }

    /// Whether the SQL names the column of the field.
    private func mentions(_ fragments: [SQLFragment], _ field: String, of model: Model) -> Bool {
        fragments.contains { sqlMentions($0.template, column(field, of: model)) }
    }

    /// Whether the field is one of the fields of the index, or is named by its condition.
    private func names(_ index: Index, _ field: String, of model: Model) -> Bool {
        index.fieldNames.contains(field) || mentions(index.condition.map { [$0] } ?? [], field, of: model)
    }

    private func isInTogether(_ field: String, _ model: Model) -> Bool {
        (model.uniqueTogether + model.indexTogether).contains { $0.contains(field) }
    }

    /// Whether an option, an index or a constraint of the model names the field. Such a field
    /// cannot be removed: Django and this package both refuse to write the table then.
    private func isCovered(_ field: String, in model: Model) -> Bool {
        isInTogether(field, model) || model.orderWithRespectTo == field ||
            model.indexes.contains { names($0, field, of: model) } ||
            model.constraints.contains { Self.uniqueFields($0).contains(field) || mentions($0.fragments, field, of: model) }
    }

    private func isReferenced(_ model: Model) -> Bool {
        state.orderedModels.contains { other in
            other.key != model.key && other.references(model.key, app: Self.app)
        }
    }

    /// Whether the fields of a `unique_together` set are also the fields of an index, of a unique
    /// constraint with a condition, or the one field of a foreign key, which has an index of its own.
    private func sharesFieldsWithAnIndex(_ fields: [String], in model: Model) -> Bool {
        let partial = model.constraints.filter(Self.isPartial).map(Self.uniqueFields)
        let foreignKeys = model.fields.pairs.filter { $0.field.relation != nil }.map { [$0.name] }
        return (model.indexes.map(\.fieldNames) + partial + foreignKeys).contains(fields)
    }
}

// MARK: - What the generator remembers

extension OperationListGenerator {
    private func forget(_ model: Model) {
        notes[model.nameLower] = nil
        foreignKeyTargets.remove(model.nameLower)
    }

    /// Remembers the model an operation of `model` has a foreign key to.
    private func noteForeignKey(_ field: Field, of model: String) {
        guard let relation = field.relation else {
            return
        }
        let target = resolveRelation(relation.to, app: Self.app, model: model).name
        if target != model.lowercased() {
            foreignKeyTargets.insert(target)
        }
    }

    /// Remembers that an operation drops an index of `model` by its name. Django creates the indexes
    /// of a new table when the session ends, so inside the session there may be nothing to drop.
    private func noteDroppedIndex(of model: Model) {
        if notes[model.nameLower]?.isNew == true {
            traits.insert(.pendingIndexes)
        }
    }

    private func isRenamed(_ field: String, in model: Model) -> Bool {
        notes[model.nameLower]?.renamedFields.contains(field) == true
    }
}

// MARK: - Parts of a model

extension OperationListGenerator {
    /// A field of one of the kinds the property covers. A foreign key points at another model that
    /// exists, or at the model itself.
    private func randomField(of model: String) -> Field {
        let plain: [Field] = [.integer(), .char(20), .float().null(), .integer().default(0), .integer().dbDefault(7)]
        let kind = roll(plain.count + 4)
        if kind < plain.count {
            return plain[kind]
        }
        if kind == plain.count {
            namedColumns += 1
            return .integer().column("col_\(namedColumns)")
        }
        let others = state.orderedModels.map(\.name).filter { $0.lowercased() != model.lowercased() }
        guard kind > plain.count + 1, let other = pick(others) else {
            return .foreignKey("self").null()
        }
        return .foreignKey(chance(50) ? spelled(other) : "\(Self.app).\(other)")
    }

    /// One or two sets of one or two fields.
    private func randomTogether(_ names: [String]) -> [[String]] {
        var sets = [[String]]()
        for _ in 0...roll(2) {
            let fields = someFields(names)
            if !fields.isEmpty, !sets.contains(fields) {
                sets.append(fields)
            }
        }
        return sets
    }

    /// An index on one or two fields of the model, now and then descending or partial.
    private func randomIndex(on model: Model) -> Index? {
        let fields = someFields(model.fields.names).map { chance(25) ? "-" + $0 : $0 }
        guard let name = pick(freeIndexNames), !fields.isEmpty else {
            return nil
        }
        let index = Index(name: name, fields: fields)
        guard chance(25), let field = someName(model.fields.names) else {
            return index
        }
        return index.where(SQLite.Expression<Int>(column(field, of: model)) >= 0)
    }

    /// A check on one column or on two, a unique constraint, or a unique constraint with a condition.
    private func randomConstraint(on model: Model) -> Constraint? {
        let taken = Set(model.constraints.map(\.name))
        let fields = someFields(model.fields.names)
        guard let name = pick(Self.constraintNames.filter { !taken.contains($0) }), let field = fields.first else {
            return nil
        }
        let value = SQLite.Expression<Int>(column(field, of: model))
        let kind = roll(10)
        if kind < 5 {
            return fields.count < 2 ? .check(name, value >= 0)
                : .check(name, value >= SQLite.Expression<Int>(column(fields[1], of: model)))
        }
        if kind < 8 || indexNamesInUse.contains(name) {
            return Constraint(name: name, kind: .unique(fields: fields, expressions: [], condition: nil))
        }
        return .unique(name, fields, where: value > 0)
    }

    /// The model with a few of the options `CreateModel` can carry.
    private func decorated(_ model: Model) -> Model {
        var model = model
        let names = model.fields.names
        if chance(15) {
            model = model.table("\(model.nameLower)_t1")
        }
        if chance(20) {
            model.uniqueTogether = randomTogether(names)
        }
        if chance(3) {
            model.indexTogether = randomTogether(names)
        }
        if chance(20), let index = randomIndex(on: model) {
            model = model.index(index)
        }
        if chance(20), let constraint = randomConstraint(on: model) {
            model = model.constraint(constraint)
        }
        if chance(10) {
            model.orderWithRespectTo = pick(names)
        }
        if chance(15) {
            model = model.option("verbose_name", "zero")
        }
        return model
    }
}

// MARK: - Model operations

extension OperationListGenerator {
    private func createModel() -> (any MigrationOperation)? {
        guard let name = pick(freeModelNames) else {
            return nil
        }
        var model = Model(name)
        for _ in 0...roll(3) {
            if let fieldName = pick(Self.fieldNames.filter({ !model.fields.contains($0) })) {
                model = model.field(fieldName, randomField(of: name))
            }
        }
        model = decorated(model)
        for (_, field) in model.fields.pairs {
            noteForeignKey(field, of: name)
        }
        if !model.indexTogether.isEmpty {
            traits.insert(.indexTogether)
        }
        notes[name.lowercased()] = Notes(isNew: true)
        focus(name)
        return CreateModel(model: model)
    }

    private func deleteModel() -> (any MigrationOperation)? {
        guard let model = someModel({ !self.isReferenced($0) }) else {
            return nil
        }
        forget(model)
        return DeleteModel(name: spelled(model.name))
    }

    private func renameModel() -> (any MigrationOperation)? {
        guard let model = someModel({ !self.foreignKeyTargets.contains($0.nameLower) }),
              let newName = pick(freeModelNames) else {
            return nil
        }
        notes[newName.lowercased()] = notes[model.nameLower]
        forget(model)
        renamedAway.insert(model.nameLower)
        focus(newName)
        return RenameModel(oldName: spelled(model.name), newName: newName)
    }

    private func alterModelTable() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let tables = [nil, "\(model.nameLower)_t1", "\(model.nameLower)_t2"]
        return AlterModelTable(name: spelled(model.name), table: tables[roll(tables.count)])
    }

    private func alterModelTableComment() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let comments = [nil, "first", "second"]
        return AlterModelTableComment(name: spelled(model.name), tableComment: comments[roll(comments.count)])
    }

    private func alterModelOptions() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let options: [[String: OptionValue]] = [
            [:], ["verbose_name": "one"], ["verbose_name": "two"], ["get_latest_by": "pink"],
            ["ordering": ["pink"], "verbose_name": "one"]
        ]
        return AlterModelOptions(name: spelled(model.name), options: options[roll(options.count)])
    }

    private func alterUniqueTogether() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let sets = chance(25) ? [] : randomTogether(model.fields.names)
        // Django's `_delete_composed_index` takes a pending index with the same columns for the one
        // it has to drop, forgets it, and leaves the unique index in the database.
        if model.uniqueTogether.contains(where: { !sets.contains($0) && sharesFieldsWithAnIndex($0, in: model) }) {
            traits.insert(.pendingIndexes)
        }
        return AlterUniqueTogether(name: spelled(model.name), uniqueTogether: sets)
    }

    private func alterIndexTogether() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let sets = chance(25) ? [] : randomTogether(model.fields.names)
        if !sets.isEmpty {
            traits.insert(.indexTogether)
        }
        return AlterIndexTogether(name: spelled(model.name), indexTogether: sets)
    }

    private func alterOrderWithRespectTo() -> (any MigrationOperation)? {
        guard let model = someModel() else {
            return nil
        }
        focus(model.name)
        let field = chance(40) ? nil : pick(model.fields.names)
        return AlterOrderWithRespectTo(name: spelled(model.name), orderWithRespectTo: field)
    }
}

// MARK: - Field operations

extension OperationListGenerator {
    private func addField() -> (any MigrationOperation)? {
        guard let model = someModel(), let name = pick(freeFieldNames(model)) else {
            return nil
        }
        let field = randomField(of: model.name)
        noteForeignKey(field, of: model.name)
        focus(model.name, name)
        return AddField(modelName: spelled(model.name), name: name, field: field)
    }

    private func removeField() -> (any MigrationOperation)? {
        guard let model = someModel(),
              let name = someName(model.fields.names.filter({ !isCovered($0, in: model) })) else {
            return nil
        }
        notes[model.nameLower]?.renamedFields.remove(name)
        focus(model.name, name)
        return RemoveField(modelName: spelled(model.name), name: name)
    }

    private func alterField() -> (any MigrationOperation)? {
        guard let model = someModel(), let name = someName(model.fields.names) else {
            return nil
        }
        let field = randomField(of: model.name)
        noteForeignKey(field, of: model.name)
        focus(model.name, name)
        return AlterField(modelName: spelled(model.name), name: name, field: field)
    }

    private func renameField() -> (any MigrationOperation)? {
        guard let model = someModel(),
              let name = someName(model.fields.names.filter({ $0 != model.orderWithRespectTo })),
              let newName = pick(freeFieldNames(model)) else {
            return nil
        }
        if model.indexes.contains(where: { $0.fieldNames.contains(name) }) {
            traits.insert(.renamesIndexedField)
        }
        if mentions(model.indexes.compactMap(\.condition) + model.constraints.flatMap(\.fragments), name, of: model) {
            traits.insert(.renamesCheckedField)
        }
        var modelNotes = notes[model.nameLower] ?? Notes()
        if isInTogether(name, model) {
            modelNotes.retiredFields.insert(name)
        }
        modelNotes.renamedFields.remove(name)
        modelNotes.renamedFields.insert(newName)
        notes[model.nameLower] = modelNotes
        focus(model.name, newName)
        return RenameField(modelName: spelled(model.name), oldName: name, newName: newName)
    }
}

// MARK: - Index and constraint operations

extension OperationListGenerator {
    private func addIndex() -> (any MigrationOperation)? {
        guard let model = someModel(), let index = randomIndex(on: model) else {
            return nil
        }
        if model.fields.names.contains(where: { isRenamed($0, in: model) && names(index, $0, of: model) }) {
            traits.insert(.indexesRenamedField)
        }
        focus(model.name, index.name)
        return AddIndex(modelName: spelled(model.name), index: index)
    }

    private func removeIndex() -> (any MigrationOperation)? {
        guard let model = someModel({ !$0.indexes.isEmpty }), let name = someName(model.indexes.map(\.name)) else {
            return nil
        }
        noteDroppedIndex(of: model)
        focus(model.name, name)
        return RemoveIndex(modelName: spelled(model.name), name: name)
    }

    /// Renames an index by its name, or the index of an `index_together` set by its fields.
    private func renameIndex() -> (any MigrationOperation)? {
        guard let model = someModel({ !$0.indexes.isEmpty || !$0.indexTogether.isEmpty }),
              let newName = pick(freeIndexNames) else {
            return nil
        }
        focus(model.name, newName)
        if let fields = pick(model.indexTogether), model.indexes.isEmpty || chance(50) {
            return RenameIndex(modelName: spelled(model.name), newName: newName, oldFields: fields)
        }
        guard let oldName = someName(model.indexes.map(\.name)) else {
            return nil
        }
        // SQLite cannot rename an index, so it is dropped and created again.
        noteDroppedIndex(of: model)
        return RenameIndex(modelName: spelled(model.name), newName: newName, oldName: oldName)
    }

    private func addConstraint() -> (any MigrationOperation)? {
        guard let model = someModel(), let constraint = randomConstraint(on: model) else {
            return nil
        }
        if model.fields.names.contains(where: { isRenamed($0, in: model) && mentions(constraint.fragments, $0, of: model) }) {
            traits.insert(.checksRenamedField)
        }
        focus(model.name, constraint.name)
        return AddConstraint(modelName: spelled(model.name), constraint: constraint)
    }

    private func removeConstraint() -> (any MigrationOperation)? {
        guard let model = someModel({ !$0.constraints.isEmpty }),
              let name = someName(model.constraints.map(\.name)),
              let constraint = model.constraints.first(where: { $0.name == name }) else {
            return nil
        }
        if Self.isPartial(constraint) {
            noteDroppedIndex(of: model)
        }
        focus(model.name, constraint.name)
        return RemoveConstraint(modelName: spelled(model.name), name: constraint.name)
    }

    private func alterConstraint() -> (any MigrationOperation)? {
        guard let model = someModel({ !$0.constraints.isEmpty }), let constraint = model.constraints.last else {
            return nil
        }
        focus(model.name, constraint.name)
        return AlterConstraint(modelName: spelled(model.name), name: constraint.name, constraint: constraint)
    }
}

// Quality gate Q9 of the design, optimizer soundness, on seeded random lists of operations: what a
// list does to the state, and to a database, is the same once the optimizer has been over it.
class OptimizerSoundnessTests: ModelOperationTestCase {
    private static let seed: UInt64 = 2026
    private static let cases = 10_000

    /// How many of the cases the database property looks at. It compares the 4,415 of them that the
    /// optimizer changed and that have no `index_together`, which takes about 20 seconds.
    private static let databaseCases = 7_500

    private let app = OperationListGenerator.app

    /// The operations the generator has to produce: every one that has a `reduce` of its own.
    private static let operationTypes: Set<String> = [
        "CreateModel", "DeleteModel", "RenameModel", "AlterModelTable", "AlterModelTableComment", "AlterModelOptions",
        "AlterUniqueTogether", "AlterIndexTogether", "AlterOrderWithRespectTo", "AddField", "RemoveField", "AlterField",
        "RenameField", "AddIndex", "RemoveIndex", "RenameIndex", "AddConstraint", "RemoveConstraint", "AlterConstraint"
    ]

    // MARK: - Property A: the state

    func test_optimizedOperations_leaveTheSameState() throws {
        var failures = [String]()
        var shortened = 0
        var produced = Set<String>()
        var traits = [OperationListGenerator.Trait: Int]()
        for number in 0..<Self.cases {
            let generated = try OperationListGenerator.makeCase(number, seed: Self.seed)
            let optimized = MigrationOptimizer.optimize(generated.operations, app)
            produced.formUnion(generated.operations.map { String(describing: type(of: $0)) })
            for trait in generated.traits {
                traits[trait, default: 0] += 1
            }
            if optimized.count < generated.operations.count {
                shortened += 1
            }
            if let difference = try stateDifference(generated, optimized) {
                failures.append(report(difference, generated, optimized))
            }
        }
        assertNone(failures)
        XCTAssertEqual(Self.operationTypes, produced)
        // A property about lists the optimizer leaves alone would prove nothing.
        XCTAssertGreaterThan(shortened * 100, Self.cases * 30, "the optimizer shortened \(shortened) of \(Self.cases) lists")
        // Among them, indexes and checks on a field that is renamed: added before the rename, and after it.
        for trait in [OperationListGenerator.Trait.renamesIndexedField, .renamesCheckedField, .indexesRenamedField,
                      .checksRenamedField] {
            XCTAssertGreaterThan(traits[trait] ?? 0, 300, "\(trait)")
        }
    }

    /// What tells the state after the optimized operations from the state after the generated ones.
    private func stateDifference(_ generated: GeneratedOperations, _ optimized: [any MigrationOperation]) throws -> String? {
        let before = try makeState(app, after: generated.setup)
        let expected = try makeState(app, after: generated.operations, from: before)
        let actual: ProjectState
        do {
            actual = try makeState(app, after: optimized, from: before)
        } catch {
            return "the optimized operations do not apply to the state: \(error)"
        }
        let keys = Set(expected.models.keys)
        guard keys == Set(actual.models.keys) else {
            return "the optimized operations leave the models \(actual.models.keys.sorted()) instead of \(keys.sorted())"
        }
        let different = keys.sorted().filter { key in
            guard let lhs = expected.models[key], let rhs = actual.models[key] else {
                return true
            }
            return !lhs.hasSameState(as: rhs)
        }
        return different.isEmpty ? nil : "the optimized operations leave another state of \(different)"
    }

    // MARK: - Property B: the database

    /// Both lists are applied to a fresh database, each in one session as a migration is, and the
    /// two schemas are compared.
    ///
    /// The lists the optimizer leaves alone are skipped, and so are the lists with `index_together`:
    /// Django's `_remake_table` does not hand that option to the table it builds, so its indexes are
    /// gone after a remake, and whether a list remakes a table depends on how it was optimized.
    ///
    /// A list that drops an index which may still be pending runs one operation per session, as a
    /// history of one migration per operation does. Django creates the indexes of a new table, and of
    /// a new foreign key, when the session ends. Inside the session `RemoveIndex` and `RenameIndex`
    /// fail with "no such index", and the removal of a `unique_together` set forgets a pending
    /// index on the same columns instead of dropping its own.
    func test_optimizedOperations_buildTheSameSchema() throws {
        var failures = [String]()
        var compared = 0
        for number in 0..<Self.databaseCases {
            let generated = try OperationListGenerator.makeCase(number, seed: Self.seed)
            let optimized = MigrationOptimizer.optimize(generated.operations, app)
            guard !generated.traits.contains(.indexTogether), !sameOperations(optimized, generated.operations) else {
                continue
            }
            compared += 1
            if let difference = try schemaDifference(generated, optimized) {
                failures.append(report(difference, generated, optimized))
            }
        }
        assertNone(failures)
        XCTAssertEqual(4415, compared)
    }

    /// What tells the schema the optimized operations build from the schema the generated ones build.
    private func schemaDifference(_ generated: GeneratedOperations, _ optimized: [any MigrationOperation]) throws -> String? {
        let sessionPerOperation = generated.traits.contains(.pendingIndexes)
        let expected: [String]
        do {
            expected = try schema(after: generated.setup, then: generated.operations, sessionPerOperation)
        } catch {
            return "the generated operations do not apply to a database: \(error)"
        }
        let actual: [String]
        do {
            actual = try schema(after: generated.setup, then: optimized, sessionPerOperation)
        } catch {
            return "the optimized operations do not apply to a database: \(error)"
        }
        guard expected != actual else {
            return nil
        }
        let missing = expected.filter { !actual.contains($0) }.map { "\n  - " + $0 }.joined()
        let unexpected = actual.filter { !expected.contains($0) }.map { "\n  + " + $0 }.joined()
        return "the optimized operations build another schema:" + missing + unexpected
    }

    /// The schema of a fresh database after the setup, in a session of its own, and the operations.
    private func schema(after setup: [any MigrationOperation], then operations: [any MigrationOperation],
                        _ sessionPerOperation: Bool) throws -> [String] {
        db = try Connection()
        var state = try apply(app, setup)
        for session in sessionPerOperation ? operations.map({ [$0] }) : [operations] {
            state = try apply(app, session, to: state)
        }
        return try schemaLines()
    }

    /// The schema without the order of anything: per table its columns, foreign keys, indexes and
    /// checks, then the triggers and views.
    ///
    /// The order of a table's columns is left out on purpose. A table remake puts an altered column
    /// last, as Django's does, so two lists that remake a table at different points order its columns
    /// differently.
    private func schemaLines() throws -> [String] {
        var lines = try db.prepare("SELECT type, name, tbl_name, sql FROM sqlite_master WHERE type IN ('trigger', 'view')")
            .map { Self.text($0) }
        for table in try tableNames() {
            var columns = Set<String>()
            for row in try db.prepare("PRAGMA table_xinfo(\(quoteName(table)))") {
                // name, type, notnull, dflt_value, pk, hidden
                lines.append("\(table) column " + Self.text([row[1], (row[2] as? String)?.lowercased()] + row[3...6]))
                columns.insert(row[1] as? String ?? "")
            }
            for row in try db.prepare("PRAGMA foreign_key_list(\(quoteName(table)))") {
                // table, from, to, on_update, on_delete
                lines.append("\(table) foreign key " + Self.text(Array(row[2...6])))
            }
            lines += try indexLines(table)
            // SQLite has no pragma for checks, so they are read from the table's statement, by the
            // parser the schema editor uses: each with its name and the columns it mentions.
            let sql = try db.scalar("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?", table) as? String
            for check in Introspection.parseTableConstraints(sql ?? "", columns: columns) where check.check {
                lines.append("\(table) check \(check.name) on " + Self.text(check.columns))
            }
        }
        return lines.sorted()
    }

    /// The indexes of a table: name, uniqueness, origin, columns with their direction, and condition.
    private func indexLines(_ table: String) throws -> [String] {
        try db.prepare("PRAGMA index_list(\(quoteName(table)))").map { row in
            let name = row[1] as? String ?? ""
            // seqno, cid, name, desc, coll, key
            let columns = try db.prepare("PRAGMA index_xinfo(\(quoteName(name)))").filter { $0[5] as? Int64 == 1 }.map { column in
                Self.text([column[2]]) + (column[3] as? Int64 == 1 ? " DESC" : "")
            }
            let sql = try db.scalar("SELECT sql FROM sqlite_master WHERE type = 'index' AND name = ?", name) as? String
            let condition = sql.flatMap { sql in sql.range(of: " WHERE ").map { String(sql[$0.upperBound...]) } }
            // unique, origin, partial
            return "\(table) index \(Self.stableName(name)) " + Self.text(Array(row[2...4])) +
                " on " + columns.joined(separator: ", ") + " where " + (condition ?? "NULL")
        }
    }

    /// The name of an index, unless Django derived it from the table and the columns.
    ///
    /// A derived name holds the names the table and the columns had when the index was created, and
    /// stays as it is when they are renamed; a table remake then creates the index under its current
    /// name. So two lists that reach the same schema by different routes may name these indexes
    /// differently, which is why Django finds them by their columns. SQLite's own names for the
    /// indexes of unique constraints depend on the order the constraints were written in.
    private static func stableName(_ name: String) -> String {
        if name.hasPrefix("sqlite_autoindex_") {
            return "(automatic)"
        }
        var stem = Substring(name)
        var suffix = ""
        for candidate in ["_uniq", "_idx"] where stem.hasSuffix(candidate) {
            stem = stem.dropLast(candidate.count)
            suffix = candidate
        }
        let digest = stem.suffix(9)
        let isDerived = digest.count == 9 && digest.hasPrefix("_") &&
            digest.dropFirst().allSatisfy { $0.isHexDigit && !$0.isUppercase }
        return isDerived ? "(derived\(suffix))" : name
    }

    private static func text(_ values: [Binding?]) -> String {
        values.map { $0.map { "\($0)" } ?? "NULL" }.joined(separator: " | ")
    }

    // MARK: - Reporting

    /// A failure that can be reproduced: the case and its seed, and both lists of operations.
    private func report(_ difference: String, _ generated: GeneratedOperations, _ optimized: [any MigrationOperation]) -> String {
        """
        case \(generated.number) of seed \(Self.seed): \(difference)
        models before:
        \(Self.listed(generated.setup))
        operations:
        \(Self.listed(generated.operations))
        optimized:
        \(Self.listed(optimized))
        """
    }

    private static func listed(_ operations: [any MigrationOperation]) -> String {
        operations.isEmpty ? "  (nothing)" : operations.map { "  " + $0.describe() }.joined(separator: "\n")
    }

    private func assertNone(_ failures: [String], file: StaticString = #filePath, line: UInt = #line) {
        for failure in failures.prefix(3) {
            XCTFail(failure, file: file, line: line)
        }
        if failures.count > 3 {
            XCTFail("\(failures.count) cases fail; these are the first three", file: file, line: line)
        }
    }
}
