import XCTest
import SQLite
@testable import ZTronMigrations

class MigrationLoaderRealModelsTests: XCTestCase {
    func test_projectState_seesTheModelsOfUnmigratedApps() throws {
        let person = Model("Person").field("id", .auto())
        let migrator = Migrator()
            .unmigrated("accounts", person)
            .app("ztron", Migration("0001_initial").appending(StubCreateModel(
                model: Model("Profile").field("id", .auto()).field("person", .foreignKey("accounts.Person"))
            )))
        let loader = try MigrationLoader(migrator, connection: nil)
        let state = try loader.projectState()
        XCTAssertEqual(["accounts"], state.realApps)
        XCTAssertNil(state.models[ModelKey("accounts", "person")])
        let profile = try state.model("ztron", "Profile")
        let relation = try XCTUnwrap(profile.fields["person"]?.relation)
        XCTAssertEqual("id", try state.relatedField(of: relation, from: profile).name)
        XCTAssertEqual("integer", try state.datatype(of: XCTUnwrap(profile.fields["person"]), in: profile))
    }

    func test_makeState_keepsRealModelsOutOfAnEmptyGraph() throws {
        let graph = MigrationGraph<Migration>()
        XCTAssertEqual(ProjectState(), try graph.makeState(realApps: ["accounts"], realModels: [Model("Person")]))
    }
}
