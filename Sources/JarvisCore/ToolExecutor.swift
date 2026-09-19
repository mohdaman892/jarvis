import Foundation

public actor ToolExecutor {
    private let commandRunner: CommandRunner
    private let fileIndexer: FileIndexer
    private let appController: AppController
    private let screenService: ScreenService
    private let webSearch: any WebSearchProvider
    public init(commandRunner: CommandRunner = CommandRunner(), fileIndexer: FileIndexer = FileIndexer(), appController: AppController = AppController(), screenService: ScreenService = ScreenService(), webSearch: any WebSearchProvider = CachedWebSearchProvider(upstream: CompositeWebSearchProvider())) {
        self.commandRunner = commandRunner; self.fileIndexer = fileIndexer; self.appController = appController; self.screenService = screenService; self.webSearch = webSearch
    }
    public func indexFiles(at roots: [URL]) async { await fileIndexer.index(roots: roots) }
    public func execute(_ call: ToolCall) async throws -> ToolResult {
        let tool = try ToolSchema.validate(call)
        switch tool {
        case .runCommand:
            let command = call.arguments["command"]!.stringValue!
            let cwd = URL(fileURLWithPath: call.arguments["cwd"]?.stringValue ?? FileManager.default.currentDirectoryPath)
            let timeout = TimeInterval(call.arguments["timeout"]?.intValue ?? 30)
            let result = try await commandRunner.run(.init(command: command, workingDirectory: cwd, timeout: timeout, networkRequired: call.arguments["network_required"]?.boolValue ?? false, destructive: call.arguments["destructive"]?.boolValue ?? false, expectedOutputMode: call.arguments["expected_output_mode"]?.stringValue ?? "text"))
            return ToolResult(toolCallID: call.id, success: result.exitCode == 0 && !result.timedOut, content: result.timedOut ? "Command timed out.\n\(result.stderr)" : result.stdout + (result.stderr.isEmpty ? "" : "\nSTDERR:\n\(result.stderr)"), metadata: ["exit_code": .number(Double(result.exitCode)), "duration": .number(result.duration)])
        case .fileSearch:
            let found = await fileIndexer.search(query: call.arguments["query"]!.stringValue!, limit: call.arguments["limit"]?.intValue ?? 8)
            let text = found.map { "\($0.path): \($0.snippet)" }.joined(separator: "\n")
            return ToolResult(toolCallID: call.id, success: true, content: text, metadata: ["count": .number(Double(found.count))])
        case .webSearch:
            let results = try await webSearch.search(query: call.arguments["query"]!.stringValue!)
            let citations = SearchAdvisor.citations(for: results).map { "\($0.title): \($0.location)" }.joined(separator: "\n")
            return ToolResult(toolCallID: call.id, success: true, content: results.map { "\($0.title)\n\($0.url.absoluteString)\n\($0.snippet)" }.joined(separator: "\n\n"), metadata: ["citations": .string(citations)])
        case .openApp: return try await appController.open(name: call.arguments["name"]!.stringValue!, callID: call.id)
        case .closeApp: return try await appController.close(name: call.arguments["name"]!.stringValue!, force: call.arguments["force"]?.boolValue ?? false, callID: call.id)
        case .focusApp: return try await appController.focus(name: call.arguments["name"]!.stringValue!, callID: call.id)
        case .hideApp: return try await appController.hide(name: call.arguments["name"]!.stringValue!, callID: call.id)
        case .captureScreen: return try await screenService.capture(callID: call.id)
        case .analyzeScreen: return try await screenService.context(callID: call.id)
        }
    }
}
