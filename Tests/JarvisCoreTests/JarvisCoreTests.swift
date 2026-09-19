import XCTest
@testable import JarvisCore

final class JarvisCoreTests: XCTestCase {
    func testToolSchemaRejectsMissingArguments() {
        let call = ToolCall(name: "open_app", arguments: [:])
        XCTAssertThrowsError(try ToolSchema.validate(call))
    }
    func testSafetyBlocksDestructiveCommand() {
        let call = ToolCall(name: "run_command", arguments: ["command": .string("rm -rf /")])
        XCTAssertEqual(SafetyPolicy().evaluate(call), .blocked("This command matches a blocked destructive system operation."))
    }
    func testSafetyRequiresConfirmationForSudo() {
        let call = ToolCall(name: "run_command", arguments: ["command": .string("sudo whoami")])
        guard case .requireConfirmation = SafetyPolicy().evaluate(call) else { return XCTFail("Expected confirmation") }
    }
    func testCommandRunnerCapturesOutput() async throws {
        let runner = CommandRunner()
        let result = try await runner.run(.init(command: "printf jarvis", workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)))
        XCTAssertEqual(result.stdout, "jarvis")
        XCTAssertEqual(result.exitCode, 0)
    }
    func testLocalProviderResponds() async throws {
        let response = try await LocalDemoProvider().respond(to: ProviderRequest(messages: [Message(role: .user, text: "hello")]))
        XCTAssertTrue(response.text.contains("hello"))
    }
    func testLanguageControlDefaultsToEnglish() async {
        let control = ConversationLanguageControl.shared
        await control.setHindiMode(false)
        let enabled = await control.isHindiModeEnabled()
        let prompt = await control.activeSystemPrompt()
        XCTAssertFalse(enabled)
        XCTAssertTrue(prompt.contains("English"))
    }
    func testLanguageControlInjectsEnglishSystemMessage() async {
        let control = ConversationLanguageControl.shared
        await control.setHindiMode(false)
        let messages = await control.messagesWithLanguageContext([Message(role: .user, text: "hi")])
        XCTAssertEqual(messages.first?.role, .system)
        XCTAssertTrue(messages.first?.text.contains("English") ?? false)
    }
    func testLanguageControlInjectsHindiSystemMessage() async {
        let control = ConversationLanguageControl.shared
        await control.setHindiMode(true)
        let messages = await control.messagesWithLanguageContext([Message(role: .user, text: "namaste")])
        XCTAssertEqual(messages.first?.role, .system)
        XCTAssertTrue(messages.first?.text.contains("Hindi") ?? false)
        await control.setHindiMode(false)
    }
    func testLocalProviderRespondsInHindiMode() async throws {
        await ConversationLanguageControl.shared.setHindiMode(true)
        let response = try await LocalDemoProvider().respond(to: ProviderRequest(messages: [Message(role: .user, text: "hello")]))
        XCTAssertTrue(response.text.contains("सुना"))
        await ConversationLanguageControl.shared.setHindiMode(false)
    }
    func testFileIndexerFindsFilenameAndContent() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-index-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("project-notes.txt")
        try? "Jarvis supports voice commands and screenshot analysis.".write(to: file, atomically: true, encoding: .utf8)
        let indexer = FileIndexer(); await indexer.index(roots: [root])
        let results = await indexer.search(query: "screenshot")
        XCTAssertEqual(URL(fileURLWithPath: results.first?.path ?? "").standardizedFileURL.path, file.standardizedFileURL.path)
    }
    func testSpokenTextFormatterStripsPunctuationForTTS() {
        let input = "Hello, world! How are you?"
        let output = SpokenTextFormatter.forTTS(input)
        XCTAssertFalse(output.contains(","))
        XCTAssertFalse(output.contains("!"))
        XCTAssertFalse(output.contains("?"))
        XCTAssertTrue(output.contains("Hello"))
    }
    func testSpokenTextFormatterStripsEmojisAndSymbols() {
        let input = "Great job 👍 — check https://example.com now!!!"
        let output = SpokenTextFormatter.plainText(input)
        XCTAssertFalse(output.contains("👍"))
        XCTAssertFalse(output.contains("https://"))
        XCTAssertFalse(output.contains("!!!"))
        XCTAssertTrue(output.localizedCaseInsensitiveContains("great job"))
    }
    func testSpokenTextFormatterSanitizesHindiFillers() {
        let input = "Okay, यह एक जवाब है। Sure, समझ गया।"
        let output = SpokenTextFormatter.sanitizeHindiResponse(input)
        XCTAssertFalse(output.lowercased().contains("okay"))
        XCTAssertFalse(output.lowercased().contains("sure"))
        XCTAssertTrue(output.contains("यह"))
    }
    func testSearchAdvisorDetectsExplicitSearch() {
        XCTAssertTrue(SearchAdvisor.shouldSearch(for: "Jarvis search for latest iPhone price"))
        XCTAssertTrue(SearchAdvisor.shouldSearch(for: "what is the weather today"))
        XCTAssertFalse(SearchAdvisor.shouldSearch(for: "summarize this paragraph"))
    }
    func testSearchAdvisorExtractsQuery() {
        XCTAssertEqual(
            SearchAdvisor.searchQuery(from: "search for swift 6 release date").lowercased(),
            "swift 6 release date"
        )
    }
    func testWeatherSearchDetectsQuery() {
        XCTAssertTrue(WeatherSearch.isWeatherQuery("what is the weather today"))
        XCTAssertEqual(WeatherSearch.location(from: "weather in Mumbai"), "Mumbai")
    }
    func testLiveContextIncludesDate() {
        XCTAssertTrue(LiveContext.snapshot().contains("Current date and time"))
    }
    func testSearchAdvisorIdentifiesLiveInformation() {
        XCTAssertTrue(SearchAdvisor.shouldSearch(for: "What is the latest Swift documentation?"))
        XCTAssertFalse(SearchAdvisor.shouldSearch(for: "Summarize this paragraph."))
    }
}
