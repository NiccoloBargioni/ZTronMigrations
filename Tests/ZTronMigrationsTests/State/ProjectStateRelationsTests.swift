import XCTest
import SQLite
@testable import ZTronMigrations

/// Django: `tests/migrations/test_state.py`, class `StateRelationsTests`. Where Django's models have a
/// many-to-many field, these have a foreign key: `Comment.parent` to itself and `Post.author`.
class ProjectStateRelationsTests: XCTestCase {
    private let user = stateTestsKey("user")
    private let comment = stateTestsKey("comment")
    private let post = stateTestsKey("post")

    func test_relations_arePopulatedOnAccess() throws {
        let mutations: [(String, (inout ProjectState) throws -> Void)] = [
            ("add_model", { $0.addModel(stateModel("migrations", "Tag", ["id": .auto()])) }),
            ("remove_model", { try $0.removeModel("tests", "comment") }),
            ("rename_model", { try $0.renameModel("tests", "comment", "opinion") }),
            ("add_field", { try $0.addField("tests", "post", "next_post", .foreignKey("self"), preserveDefault: true) }),
            ("remove_field", { try $0.removeField("tests", "post", "text") }),
            ("rename_field", { try $0.renameField("tests", "comment", "user", "author") }),
            ("alter_field", { try $0.alterField("tests", "comment", "user", .integer(), preserveDefault: true) }),
            ("add_constraint", { try $0.addConstraint("tests", "post", stateForeignKey("fk", ["author"], "User", ["id"])) }),
            ("alter_model", { try $0.alterModel("tests", "post") { $0.dbTable = "POST" } })
        ]
        for (method, mutate) in mutations {
            var state = stateRelationsBase()
            try mutate(&state)
            // ProjectState's relations are populated on `relations` access.
            XCTAssertFalse(state.hasResolvedRelations, method)
            XCTAssertEqual(state.relations, state.resolveFieldsAndRelations(), method)
            XCTAssertTrue(state.hasResolvedRelations, method)
        }
    }

    func test_addModel_recordsItsRelations() {
        let state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        XCTAssertEqual([comment], state.relations[comment].keys)
        XCTAssertFalse(state.relations.contains(post))
        XCTAssertTrue(state.relations[post].isEmpty)
        XCTAssertEqual([user, comment], state.relations.keys)
        XCTAssertEqual([comment, post], state.relations["tests", "User"].keys)
    }

    func test_addModel_withoutRelationsLeavesTheMapEmpty() {
        var state = ProjectState()
        state.addModel(stateModel("migrations", "Tag", ["id": .auto()]))
        XCTAssertTrue(state.relations.isEmpty)
        XCTAssertEqual(Relations(), state.relations)
    }

    func test_addModel_ofAnotherAppIsAppended() {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        state.addModel(stateModel("tests_other", "comment", ["id": .auto(), "user": .foreignKey("tests.user")]))
        XCTAssertEqual([comment, post, ModelKey("tests_other", "comment")], state.relations[user].keys)
    }

    func test_addModel_replacingAModelReplacesItsRelations() {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        state.addModel(stateModel("tests", "Comment", ["id": .auto(), "post": .foreignKey("tests.Post")]))
        XCTAssertEqual([post], state.relations[user].keys)
        XCTAssertEqual([comment], state.relations[post].keys)
        XCTAssertEqual(["post"], state.relations[post][comment]?.fields.keys)
        XCTAssertEqual(state.relations[post], state.resolveFieldsAndRelations()[post])
        XCTAssertEqual([stateTestsKey("user"), stateTestsKey("comment"), stateTestsKey("post")], state.modelKeys)
    }

    func test_removeModel_dropsItsRelationsAndEmptyEntries() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        XCTAssertEqual([comment], state.relations[comment].keys)

        try state.removeModel("tests", "comment")
        XCTAssertEqual([post], state.relations[user].keys)
        XCTAssertFalse(state.relations.contains(comment))
        try state.removeModel("tests", "post")
        XCTAssertTrue(state.relations.isEmpty)
        try state.removeModel("tests", "user")
        XCTAssertTrue(state.relations.isEmpty)
    }

    func test_renameModel_movesItsEntries() throws {
        var state = stateRelationsBase()
        let opinion = stateTestsKey("opinion")
        XCTAssertEqual([comment, post], state.relations[user].keys)
        XCTAssertEqual([comment], state.relations[comment].keys)

        let relatedField = state.relations[user][comment]
        try state.renameModel("tests", "comment", "opinion")
        XCTAssertEqual([post, opinion], state.relations[user].keys)
        XCTAssertEqual([opinion], state.relations[opinion].keys)
        XCTAssertFalse(state.relations.contains(comment))
        XCTAssertEqual(relatedField, state.relations[user][opinion])

        try state.renameModel("tests", "user", "author")
        XCTAssertEqual([post, opinion], state.relations[stateTestsKey("author")].keys)
        XCTAssertFalse(state.relations.contains(user))
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_renameModel_withoutRelationsToItKeepsTheOthers() throws {
        var state = stateRelationsBase()
        let blog = stateTestsKey("blog")
        XCTAssertEqual([comment, post], state.relations[user].keys)
        let relatedField = state.relations[user][post]
        XCTAssertFalse(state.relations.contains(post))
        // Rename a model without relations.
        try state.renameModel("tests", "post", "blog")
        XCTAssertEqual([comment, blog], state.relations[user].keys)
        XCTAssertFalse(state.relations.contains(blog))
        XCTAssertEqual(relatedField, state.relations[user][blog])
    }

    func test_renameModel_storesTheRepointedFields() throws {
        var state = stateRelationsBase()
        try state.addField("tests", "post", "reply_to", .foreignKey("tests.Post"), preserveDefault: true)
        _ = state.relations
        try state.renameModel("tests", "post", "Entry")
        let entry = stateTestsKey("entry")
        XCTAssertEqual("tests.Entry", state.relations[entry][entry]?.fields["reply_to"]?.relation?.to)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_addField_recordsARelation() throws {
        var state = stateRelationsBase()
        XCTAssertFalse(state.relations.contains(post))
        // Add a self-referential foreign key.
        let selfField = Field.foreignKey("self").onDelete(.cascade)
        try state.addField("tests", "post", "next_post", selfField, preserveDefault: true)
        XCTAssertEqual([post], state.relations[post].keys)
        XCTAssertEqual(["next_post"], state.relations[post][post]?.fields.keys)
        XCTAssertEqual(selfField, state.relations[post][post]?.fields["next_post"])
        // Add a foreign key.
        let newField = Field.foreignKey("tests.post").onDelete(.cascade)
        try state.addField("tests", "comment", "post", newField, preserveDefault: true)
        XCTAssertEqual([post, comment], state.relations[post].keys)
        XCTAssertEqual(["post"], state.relations[post][comment]?.fields.keys)
        XCTAssertEqual(newField, state.relations[post][comment]?.fields["post"])
    }

    func test_addField_replacingAFieldReplacesItsRelation() throws {
        var state = stateRelationsBase()
        _ = state.relations
        try state.addField("tests", "comment", "user", .foreignKey("tests.Post"), preserveDefault: true)
        XCTAssertEqual([post], state.relations[user].keys)
        XCTAssertEqual([comment], state.relations[post].keys)
        XCTAssertEqual(["id", "text", "user", "parent"], try state.model("tests", "comment").fields.names)
    }

    func test_removeField_dropsItsRelation() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        // Remove a foreign key.
        try state.removeField("tests", "post", "author")
        XCTAssertEqual([comment], state.relations[user].keys)
        // Remove the other foreign key.
        try state.removeField("tests", "comment", "user")
        XCTAssertTrue(state.relations[user].isEmpty)
        XCTAssertTrue(state.relations.contains(user))
    }

    func test_removeField_withoutARelationChangesNothing() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        // Remove a non-relation field.
        try state.removeField("tests", "post", "text")
        XCTAssertEqual([comment, post], state.relations[user].keys)
    }

    func test_renameField_movesItsRelation() throws {
        var state = stateRelationsBase()
        let field = try XCTUnwrap(state.models[comment]?.fields["user"])
        XCTAssertEqual(["user"], state.relations[user][comment]?.fields.keys)
        XCTAssertEqual(field, state.relations[user][comment]?.fields["user"])

        try state.renameField("tests", "comment", "user", "author")
        let renamedField = try XCTUnwrap(state.models[comment]?.fields["author"])
        XCTAssertEqual(["author"], state.relations[user][comment]?.fields.keys)
        XCTAssertEqual(renamedField, state.relations[user][comment]?.fields["author"])
        XCTAssertEqual(field, renamedField)
    }

    func test_renameField_ontoAnExistingFieldReplacesItsRelation() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment], state.relations[comment].keys)
        // As in a Python dict, the field that had the name is overwritten and keeps its position.
        try state.renameField("tests", "comment", "user", "parent")
        XCTAssertEqual(["id", "text", "parent"], state.models[comment]?.fields.names)
        XCTAssertEqual(["parent"], state.relations[user][comment]?.fields.keys)
        XCTAssertTrue(state.relations[comment].isEmpty)
        XCTAssertEqual(state.relations[user], state.resolveFieldsAndRelations()[user])
    }

    func test_renameField_withoutARelationChangesNothing() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        // Rename a non-relation field.
        try state.renameField("tests", "post", "text", "description")
        XCTAssertEqual([comment, post], state.relations[user].keys)
    }

    func test_alterField_followsTheNewField() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        // Alter a foreign key to a non-relation field.
        try state.alterField("tests", "comment", "user", .integer(), preserveDefault: true)
        XCTAssertEqual([post], state.relations[user].keys)
        // Alter a non-relation field to a foreign key.
        let foreignKey = Field.foreignKey("tests.user")
        try state.alterField("tests", "comment", "user", foreignKey, preserveDefault: true)
        XCTAssertEqual([post, comment], state.relations[user].keys)
        XCTAssertEqual(["user"], state.relations[user][comment]?.fields.keys)
        XCTAssertEqual(foreignKey, state.relations[user][comment]?.fields["user"])
    }

    func test_alterField_toAnotherModelMovesTheRelation() throws {
        var state = stateRelationsBase()
        let other = ModelKey("tests_other", "user_other")
        state.addModel(stateModel("tests_other", "user_other", ["id": .auto()]))
        XCTAssertEqual([comment, post], state.relations[user].keys)
        XCTAssertFalse(state.relations.contains(other))
        // Alter a foreign key to point at another model.
        let foreignKey = Field.foreignKey("tests_other.user_other").onDelete(.cascade)
        try state.alterField("tests", "post", "author", foreignKey, preserveDefault: true)
        XCTAssertEqual([comment], state.relations[user].keys)
        XCTAssertEqual([post], state.relations[other].keys)
        XCTAssertEqual(foreignKey, state.relations[other][post]?.fields["author"])
    }

    func test_manyRelationsToTheSameModel() throws {
        var state = stateRelationsBase()
        let newField = Field.foreignKey("tests.user").onDelete(.cascade)
        try state.addField("tests", "comment", "reviewer", newField, preserveDefault: true)
        XCTAssertEqual([comment, post], state.relations[user].keys)
        // Two foreign keys to the same model.
        XCTAssertEqual(2, state.relations[user][comment]?.fields.count)
        XCTAssertEqual(newField, state.relations[user][comment]?.fields["reviewer"])
        // Rename the second foreign key.
        try state.renameField("tests", "comment", "reviewer", "supervisor")
        XCTAssertEqual(2, state.relations[user][comment]?.fields.count)
        XCTAssertEqual(newField, state.relations[user][comment]?.fields["supervisor"])
        // Remove the first foreign key.
        try state.removeField("tests", "comment", "user")
        XCTAssertEqual(["supervisor"], state.relations[user][comment]?.fields.keys)
        XCTAssertEqual(newField, state.relations[user][comment]?.fields["supervisor"])
    }

    // MARK: - Foreign key constraints

    func test_constraints_areRelationsKeyedByName() throws {
        var state = stateRelationsBase()
        let constraint = stateForeignKey("post_author_fk", ["author"], "tests.User", ["id"])
        try state.alterModel("tests", "post") { $0.constraints.append(constraint) }
        XCTAssertEqual(["post_author_fk"], state.relations[user][post]?.constraints.keys)
        XCTAssertEqual(constraint, state.relations[user][post]?.constraints["post_author_fk"])
        XCTAssertEqual(["author"], state.relations[user][post]?.fields.keys)
        XCTAssertEqual(false, state.relations[user][post]?.isEmpty)
    }

    func test_addConstraint_recordsARelationOnlyForAForeignKey() throws {
        var state = stateRelationsBase()
        _ = state.relations
        try state.addConstraint("tests", "post", .unique("post_text_uniq", "text"))
        XCTAssertEqual([], state.relations[user][post]?.constraints.keys)
        try state.removeConstraint("tests", "post", "post_text_uniq")
        XCTAssertEqual([], state.models[post]?.constraints)
        try state.addConstraint("tests", "post", stateForeignKey("post_comment_fk", ["id"], "Comment", ["id"]))
        XCTAssertEqual([comment, post], state.relations[comment].keys)
        XCTAssertEqual(["post_comment_fk"], state.relations[comment][post]?.constraints.keys)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_removeConstraint_dropsItsRelation() throws {
        var state = stateRelationsBase()
        try state.addConstraint("tests", "post", stateForeignKey("post_comment_fk", ["id"], "Comment", ["id"]))
        XCTAssertEqual([comment, post], state.relations[comment].keys)
        try state.removeConstraint("tests", "post", "post_comment_fk")
        XCTAssertEqual([comment], state.relations[comment].keys)
        try state.removeConstraint("tests", "post", "missing")
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_alterConstraint_movesItsRelation() throws {
        var state = stateRelationsBase()
        try state.addConstraint("tests", "post", stateForeignKey("fk", ["id"], "Comment", ["id"]))
        _ = state.relations
        try state.alterConstraint("tests", "post", "fk", stateForeignKey("fk", ["id"], "User", ["id"]))
        XCTAssertEqual([comment], state.relations[comment].keys)
        XCTAssertEqual(["fk"], state.relations[user][post]?.constraints.keys)
        try state.alterConstraint("tests", "post", "fk", .check("fk", SQLite.Expression<Int>("id") > 0))
        XCTAssertEqual([], state.relations[user][post]?.constraints.keys)
        try state.alterConstraint("tests", "post", "missing", stateForeignKey("missing", ["id"], "User", ["id"]))
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_renameModel_repointsConstraints() throws {
        var state = stateRelationsBase()
        try state.addConstraint("tests", "post", stateForeignKey("fk", ["author"], "User", ["id"]))
        try state.addConstraint("tests", "post", .unique("post_text_uniq", "text"))
        _ = state.relations
        try state.renameModel("tests", "user", "Person")
        let person = stateTestsKey("person")
        XCTAssertEqual(["fk", "post_text_uniq"], state.models[post]?.constraints.map(\.name))
        XCTAssertEqual("tests.Person", state.models[post]?.constraints.first?.foreignKey?.to)
        XCTAssertEqual("tests.Person", state.relations[person][post]?.constraints["fk"]?.foreignKey?.to)
        XCTAssertEqual("tests.Person", state.relations[person][post]?.fields["author"]?.relation?.to)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_renameField_rewritesConstraintColumns() throws {
        var state = stateRelationsBase()
        try state.addConstraint("tests", "post", stateForeignKey("fk", ["author"], "User", ["id"]))
        try state.addConstraint("tests", "user", stateForeignKey("self_fk", ["id"], "self", ["id"]))
        _ = state.relations
        // The referencing column.
        try state.renameField("tests", "post", "author", "writer")
        XCTAssertEqual(["writer"], state.models[post]?.constraints.first?.foreignKey?.fields)
        XCTAssertEqual(["writer"], state.relations[user][post]?.constraints["fk"]?.foreignKey?.fields)
        XCTAssertEqual(["writer"], state.relations[user][post]?.fields.keys)
        // The referenced column, in a constraint that names two and next to a constraint of another kind.
        try state.addField("tests", "user", "name", .char(30), preserveDefault: true)
        try state.addConstraint("tests", "comment", .unique("comment_text_uniq", "text"))
        try state.addConstraint("tests", "comment", stateForeignKey("pair_fk", ["user", "text"], "User", ["id", "name"]))
        try state.renameField("tests", "user", "id", "uid")
        XCTAssertEqual(["uid", "name"], state.models[comment]?.constraints.last?.foreignKey?.toFields)
        XCTAssertEqual(.unique("comment_text_uniq", "text"), state.models[comment]?.constraints.first)
        XCTAssertEqual(["uid"], state.models[post]?.constraints.first?.foreignKey?.toFields)
        XCTAssertEqual(["uid"], state.relations[user][post]?.constraints["fk"]?.foreignKey?.toFields)
        XCTAssertEqual(["uid"], state.models[user]?.constraints.first?.foreignKey?.fields)
        XCTAssertEqual(["uid"], state.models[user]?.constraints.first?.foreignKey?.toFields)
        XCTAssertEqual(state.relations, state.resolveFieldsAndRelations())
    }

    func test_replacingAModelWithConstraints_replacesTheirRelations() throws {
        var state = stateRelationsBase()
        try state.addConstraint("tests", "post", stateForeignKey("fk", ["id"], "Comment", ["id"]))
        _ = state.relations
        try state.alterModel("tests", "post") { $0.fields["extra"] = .integer() }
        XCTAssertEqual(["fk"], state.relations[comment][post]?.constraints.keys)
        state.addModel(stateModel("tests", "Post", ["id": .auto()]))
        XCTAssertEqual([comment], state.relations[comment].keys)
        XCTAssertEqual([comment], state.relations[user].keys)
    }

    // MARK: - The map itself

    func test_relations_ignoreWhatTheyDoNotHold() {
        var relations = Relations()
        relations.remove(.foreignKey("User"), named: "user", of: comment)
        relations.remove(stateForeignKey("fk", ["id"], "User", ["id"]), of: comment)
        relations.remove(.unique("u", "id"), of: comment)
        relations.add(.unique("u", "id"), of: comment)
        relations.add(.integer(), named: "count", of: comment)
        relations.remove(.integer(), named: "count", of: comment)
        relations.renameField("user", to: "author", of: comment)
        relations.renameModel(comment, to: post)
        relations.removeModel(comment)
        relations.refresh(stateModel("tests", "Comment", ["id": .auto()]))
        XCTAssertTrue(relations.isEmpty)
        XCTAssertEqual(Relations(), relations)
    }

    func test_relations_refreshOnlyTheValuesTheyHold() {
        var relations = Relations()
        relations.add(.foreignKey("User"), named: "user", of: comment)
        relations.add(stateForeignKey("fk", ["user"], "User", ["id"]), of: comment)
        let current = stateModel("tests", "Comment", ["user": .foreignKey("tests.Person"), "other": .foreignKey("User")])
            .constraint(stateForeignKey("fk", ["user"], "tests.Person", ["id"]))
            .constraint(stateForeignKey("other_fk", ["other"], "User", ["id"]))
        relations.refresh(current)
        XCTAssertEqual(["user"], relations[user][comment]?.fields.keys)
        XCTAssertEqual("tests.Person", relations[user][comment]?.fields["user"]?.relation?.to)
        XCTAssertEqual(["fk"], relations[user][comment]?.constraints.keys)
        XCTAssertEqual("tests.Person", relations[user][comment]?.constraints["fk"]?.foreignKey?.to)
        // A field or constraint that left the model keeps its stale value until it is removed.
        relations.refresh(stateModel("tests", "Comment", ["id": .auto()]))
        XCTAssertEqual("tests.Person", relations[user][comment]?.fields["user"]?.relation?.to)
        XCTAssertEqual("tests.Person", relations[user][comment]?.constraints["fk"]?.foreignKey?.to)
    }

    // MARK: - Copies

    func test_copy_keepsItsRelationsWhenTheOriginalChanges() throws {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        let copy = state
        try state.removeField("tests", "comment", "user")
        XCTAssertEqual([post], state.relations[user].keys)
        XCTAssertEqual([comment, post], copy.relations[user].keys)
        XCTAssertNotNil(copy.models[comment]?.fields["user"])
    }

    func test_copy_doesNotShareALaterComputation() throws {
        let original = stateRelationsBase()
        var copy = original
        try copy.removeModel("tests", "post")
        XCTAssertFalse(original.hasResolvedRelations)
        XCTAssertEqual([comment, post], original.relations[user].keys)
        XCTAssertFalse(copy.hasResolvedRelations)
        XCTAssertEqual([comment], copy.relations[user].keys)
    }

    func test_copy_sharesAnUnchangedCache() {
        let original = stateRelationsBase()
        let copy = original
        XCTAssertEqual([user, comment], original.relations.keys)
        XCTAssertTrue(copy.hasResolvedRelations)
    }

    func test_storagePrimitives_forgetTheRelations() {
        var state = stateRelationsBase()
        XCTAssertEqual([comment, post], state.relations[user].keys)
        state.setModel(stateModel("tests", "Tag", ["id": .auto(), "user": .foreignKey("User")]))
        XCTAssertFalse(state.hasResolvedRelations)
        XCTAssertEqual([comment, post, stateTestsKey("tag")], state.relations[user].keys)
        XCTAssertNil(state.dropModel(stateTestsKey("missing")))
        XCTAssertTrue(state.hasResolvedRelations)
        XCTAssertEqual("Tag", state.dropModel(stateTestsKey("tag"))?.name)
        XCTAssertFalse(state.hasResolvedRelations)
        XCTAssertEqual([comment, post], state.relations[user].keys)
    }
}
