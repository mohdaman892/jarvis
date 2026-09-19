import Foundation

public enum ToolName: String, CaseIterable, Sendable {
    case openApp = "open_app", closeApp = "close_app", focusApp = "focus_app", hideApp = "hide_app"
    case runCommand = "run_command", webSearch = "web_search", fileSearch = "file_search"
    case captureScreen = "capture_screen", analyzeScreen = "analyze_screen"
}

public struct ToolDefinition: Sendable {
    public let name: ToolName
    public let required: Set<String>
    public let optional: Set<String>
    public let safetySensitive: Bool
}

public enum ToolSchema {
    public static let definitions: [ToolName: ToolDefinition] = [
        .openApp: .init(name: .openApp, required: ["name"], optional: [], safetySensitive: false),
        .closeApp: .init(name: .closeApp, required: ["name"], optional: ["force"], safetySensitive: true),
        .focusApp: .init(name: .focusApp, required: ["name"], optional: [], safetySensitive: false),
        .hideApp: .init(name: .hideApp, required: ["name"], optional: [], safetySensitive: false),
        .runCommand: .init(name: .runCommand, required: ["command"], optional: ["cwd", "timeout", "network_required", "destructive", "expected_output_mode"], safetySensitive: true),
        .webSearch: .init(name: .webSearch, required: ["query"], optional: [], safetySensitive: false),
        .fileSearch: .init(name: .fileSearch, required: ["query"], optional: ["limit"], safetySensitive: false),
        .captureScreen: .init(name: .captureScreen, required: [], optional: ["display"], safetySensitive: true),
        .analyzeScreen: .init(name: .analyzeScreen, required: [], optional: ["question", "path"], safetySensitive: true)
    ]

    public static func validate(_ call: ToolCall) throws -> ToolName {
        guard let name = ToolName(rawValue: call.name), let definition = definitions[name] else {
            throw JarvisError(.validation, "Unknown tool: \(call.name)")
        }
        let keys = Set(call.arguments.keys)
        let missing = definition.required.subtracting(keys)
        guard missing.isEmpty else { throw JarvisError(.validation, "Missing arguments for \(call.name): \(missing.sorted().joined(separator: ", "))") }
        let extras = keys.subtracting(definition.required.union(definition.optional))
        guard extras.isEmpty else { throw JarvisError(.validation, "Unsupported arguments for \(call.name): \(extras.sorted().joined(separator: ", "))") }
        for key in definition.required where call.arguments[key]?.stringValue?.isEmpty != false {
            throw JarvisError(.validation, "Argument \(key) must be a non-empty string")
        }
        return name
    }
}
