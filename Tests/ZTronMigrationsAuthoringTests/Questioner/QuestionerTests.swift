import XCTest
import SQLite
@testable import ZTronMigrations
@testable import ZTronMigrationsAuthoring

/// A terminal with scripted input that records everything shown.
final class ScriptedPrompt: PromptIO, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String]
    private var shown = ""

    init(_ lines: String...) {
        self.lines = lines
    }

    func write(_ text: String) {
        lock.lock()
        shown += text
        lock.unlock()
    }

    func readLine() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return lines.isEmpty ? nil : lines.removeFirst()
    }

    var output: String {
        lock.lock()
        defer { lock.unlock() }
        return shown
    }
}

private func exitCode(_ error: Error) -> Int32? {
    if case .command(_, let code)? = error as? MigrationError {
        return code
    }
    return nil
}

private func literal(_ value: Binding??) -> String? {
    value.map { quoteValue($0) ?? "?" }
}

class NonInteractiveQuestionerTests: XCTestCase {
    func test_notNullAddition_givesUpWithDjangosReason() {
        XCTAssertThrowsError(try NonInteractiveQuestioner().askNotNullAddition("rating", model: "gallery")) { error in
            XCTAssertEqual(
                "Field 'rating' on model 'gallery' not migrated: it is impossible to add a non-nullable field " +
                    "without specifying a default.",
                "\(error)"
            )
            XCTAssertEqual(3, exitCode(error))
        }
    }

    func test_notNullAlteration_providesNothingAndSaysSo() {
        let output = BufferedOutput()
        guard case .notProvided = NonInteractiveQuestioner(output: output).askNotNullAlteration("rating", model: "gallery")
        else { return XCTFail("expected notProvided") }
        XCTAssertEqual("Field 'rating' on model 'gallery' given a default of NOT PROVIDED and must be corrected.\n",
                       output.text)
        guard case .notProvided = NonInteractiveQuestioner().askNotNullAlteration("rating", model: "gallery")
        else { return XCTFail("expected notProvided") }
    }

    func test_renamesAndMerges_areDeclined() {
        let questioner = NonInteractiveQuestioner()
        XCTAssertFalse(questioner.askRename("gallery", from: "position", to: "ordinal", kind: "IntegerField"))
        XCTAssertFalse(questioner.askRenameModel("ztron", from: "Gallery", to: "Album"))
        XCTAssertFalse(questioner.askMerge("ztron"))
        XCTAssertNoThrow(questioner.askUniqueCallableDefaultAddition("code", model: "gallery"))
    }
}

class InteractiveQuestionerTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_794_052_800) // 2026-11-07 12:00:00 UTC

    private func questioner(_ prompt: ScriptedPrompt) -> InteractiveQuestioner {
        let noon = noon
        return InteractiveQuestioner(prompt, now: { noon })
    }

    func test_init_usesTheTerminalByDefault() {
        XCTAssertNotNil(InteractiveQuestioner())
    }

    func test_notNullAddition_asksForAOneOffDefault() throws {
        let prompt = ScriptedPrompt("x", "7", "1", "", "nonsense !", "42")
        XCTAssertEqual("42", literal(.some(try questioner(prompt).askNotNullAddition("rating", model: "gallery"))))
        XCTAssertEqual([
            "It is impossible to add a non-nullable field 'rating' to gallery without specifying a default. " +
                "This is because the database needs something to populate existing rows.",
            "Please select a fix:",
            " 1) Provide a one-off default now (will be set on all existing rows with a null value for this column)",
            " 2) Quit and manually define a default value on the field.",
            "Select an option: Please select a valid option: Please select a valid option: " +
                "Please enter the default value as a SQL literal.",
            "NULL, TRUE, FALSE, CURRENT_TIMESTAMP, CURRENT_DATE and CURRENT_TIME are available.",
            "Type 'exit' to exit this prompt",
            ">>> Please enter a value, or 'exit' (without quotes) to exit.",
            ">>> Not a SQL literal: nonsense !",
            ">>> "
        ].joined(separator: "\n"), prompt.output)
    }

    func test_notNullAddition_quitsWithExitCodeThree() {
        XCTAssertThrowsError(try questioner(ScriptedPrompt("2")).askNotNullAddition("rating", model: "gallery")) { error in
            XCTAssertEqual(3, exitCode(error))
            XCTAssertEqual("Quit: define a default value on the field and run again.", "\(error)")
        }
    }

    func test_askDefault_exitsOnRequestOrEndOfInput() {
        XCTAssertThrowsError(try questioner(ScriptedPrompt("1", "exit")).askNotNullAddition("f", model: "m")) { error in
            XCTAssertEqual(1, exitCode(error))
        }
        let prompt = ScriptedPrompt("1")
        XCTAssertThrowsError(try questioner(prompt).askNotNullAddition("f", model: "m")) { error in
            XCTAssertEqual(1, exitCode(error))
            XCTAssertEqual("Cancelled.", "\(error)")
        }
        XCTAssertTrue(prompt.output.hasSuffix(">>> \nCancelled.\n"))
    }

    func test_choice_cancelsAtEndOfInput() {
        let prompt = ScriptedPrompt()
        XCTAssertThrowsError(try questioner(prompt).askNotNullAddition("f", model: "m")) { error in
            XCTAssertEqual(1, exitCode(error))
        }
        XCTAssertTrue(prompt.output.hasSuffix("Select an option: \nCancelled.\n"))
    }

    func test_notNullAlteration_offersToIgnore() throws {
        let prompt = ScriptedPrompt("2")
        guard case .notProvided = try questioner(prompt).askNotNullAlteration("rating", model: "gallery")
        else { return XCTFail("expected notProvided") }
        XCTAssertTrue(prompt.output.hasPrefix(
            "It is impossible to change a nullable field 'rating' on gallery to non-nullable without providing a " +
                "default. This is because the database needs something to populate existing rows.\n" +
                "Please select a fix:\n 1) Provide a one-off default now"
        ))
        XCTAssertTrue(prompt.output.contains(
            " 2) Ignore for now. Existing rows that contain NULL values will have to be handled manually, for " +
                "example with a runSwift or runSQL operation.\n 3) Quit and manually define a default value on the field.\n"
        ))
    }

    func test_notNullAlteration_takesADefaultOrQuits() throws {
        guard case .value(let value) = try questioner(ScriptedPrompt("1", "'x'")).askNotNullAlteration("f", model: "m")
        else { return XCTFail("expected a value") }
        XCTAssertEqual("'x'", quoteValue(value))
        XCTAssertThrowsError(try questioner(ScriptedPrompt("3")).askNotNullAlteration("f", model: "m")) { error in
            XCTAssertEqual(3, exitCode(error))
        }
    }

    func test_rename_asksYesOrNo() {
        let prompt = ScriptedPrompt("maybe", "", "Yes")
        XCTAssertTrue(questioner(prompt).askRename("gallery", from: "position", to: "ordinal", kind: "IntegerField"))
        XCTAssertEqual("Was gallery.position renamed to gallery.ordinal (a IntegerField)? [y/N] " +
                       "Please answer yes or no: Please answer yes or no: ", prompt.output)
        XCTAssertFalse(questioner(ScriptedPrompt("n")).askRename("m", from: "a", to: "b", kind: "Field"))
        XCTAssertFalse(questioner(ScriptedPrompt("")).askRename("m", from: "a", to: "b", kind: "Field"))
        XCTAssertFalse(questioner(ScriptedPrompt()).askRename("m", from: "a", to: "b", kind: "Field"))
        XCTAssertFalse(questioner(ScriptedPrompt("what")).askRename("m", from: "a", to: "b", kind: "Field"))
    }

    func test_renameModel_andMerge_useDjangosQuestions() {
        let rename = ScriptedPrompt("y")
        XCTAssertTrue(questioner(rename).askRenameModel("ztron", from: "Gallery", to: "Album"))
        XCTAssertEqual("Was the model ztron.Gallery renamed to Album? [y/N] ", rename.output)
        let merge = ScriptedPrompt("y")
        XCTAssertTrue(questioner(merge).askMerge("ztron"))
        XCTAssertEqual("\nMerging will only work if the operations printed above do not conflict\n" +
                       "with each other (working on different fields or models)\n" +
                       "Should these migration branches be merged? [y/N] ", merge.output)
    }

    func test_uniqueCallableDefault_continuesOrQuits() {
        let prompt = ScriptedPrompt("1")
        XCTAssertNoThrow(try questioner(prompt).askUniqueCallableDefaultAddition("code", model: "gallery"))
        XCTAssertTrue(prompt.output.hasPrefix(
            "Callable default on unique field gallery.code will not generate unique values upon migrating.\n" +
                "Please choose how to proceed:\n\n 1) Continue making this migration"
        ))
        XCTAssertThrowsError(try questioner(ScriptedPrompt("2")).askUniqueCallableDefaultAddition("c", model: "m")) {
            XCTAssertEqual(3, exitCode($0))
        }
    }
}

class DryRunQuestionerTests: XCTestCase {
    func test_dryRun_asksNobodyForDefaults() {
        let prompt = ScriptedPrompt("y", "y", "y")
        let questioner = DryRunQuestioner(InteractiveQuestioner(prompt))
        XCTAssertNil(questioner.askNotNullAddition("f", model: "m"))
        guard case .value(let value) = questioner.askNotNullAlteration("f", model: "m") else {
            return XCTFail("expected a value")
        }
        XCTAssertNil(value)
        XCTAssertNoThrow(questioner.askUniqueCallableDefaultAddition("f", model: "m"))
        XCTAssertEqual("", prompt.output)
        XCTAssertTrue(questioner.askRename("m", from: "a", to: "b", kind: "Field"))
        XCTAssertTrue(questioner.askRenameModel("ztron", from: "A", to: "B"))
        XCTAssertTrue(questioner.askMerge("ztron"))
    }
}

class SQLLiteralTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_794_052_800)

    private func parse(_ text: String) -> String? {
        literal(SQLLiteral.parse(text, now: noon))
    }

    func test_parse_readsNumbers() {
        XCTAssertEqual("42", parse("42"))
        XCTAssertEqual("-7", parse(" -7 "))
        XCTAssertEqual("7", parse("+7"))
        XCTAssertEqual("1.5", parse("1.5"))
        XCTAssertEqual("-0.001", parse("-1e-3"))
        XCTAssertEqual("255", parse("0xff"))
        XCTAssertEqual("-255", parse("-0xFF"))
    }

    func test_parse_readsTextAndBlobs() {
        XCTAssertEqual("'it''s'", parse("'it''s'"))
        XCTAssertEqual("''", parse("''"))
        XCTAssertEqual("X'00ff'", parse("X'00ff'"))
        XCTAssertEqual("X''", parse("x''"))
    }

    func test_parse_readsKeywords() {
        XCTAssertEqual("NULL", parse("null"))
        XCTAssertEqual("1", parse("TRUE"))
        XCTAssertEqual("0", parse("False"))
        XCTAssertEqual("'2026-11-07 12:00:00'", parse("CURRENT_TIMESTAMP"))
        XCTAssertEqual("'2026-11-07'", parse("current_date"))
        XCTAssertEqual("'12:00:00'", parse("CURRENT_TIME"))
    }

    func test_parse_rejectsEverythingElse() {
        for text in ["", "abc", "1 + 2", "'open", "X'0'", "X'zz'", "- 'a'", "1 2", "\"quoted\"", "?", "0xzz", "(1)", "'"] {
            XCTAssertNil(parse(text), text)
        }
    }
}
