import Foundation

public enum PolicyDecision: Sendable, Equatable { case allowed, requireConfirmation(String), blocked(String) }

public struct SafetyPolicy: Sendable {
    public let appAllowlist: Set<String>
    public init(appAllowlist: Set<String> = ["Safari", "Finder", "Notes", "Terminal", "TextEdit", "System Settings"]) { self.appAllowlist = appAllowlist }

    public func evaluate(_ call: ToolCall) -> PolicyDecision {
        guard let name = try? ToolSchema.validate(call) else { return .blocked("The tool request is invalid.") }
        switch name {
        case .openApp, .focusApp, .hideApp:
            let app = call.arguments["name"]?.stringValue ?? ""
            return appAllowlist.contains(app) ? .allowed : .requireConfirmation("\(app) is outside the app allowlist.")
        case .closeApp:
            return .requireConfirmation("Quitting an app can discard unsaved work.")
        case .captureScreen, .analyzeScreen:
            return .requireConfirmation("Screen capture can expose private information.")
        case .webSearch, .fileSearch: return .allowed
        case .runCommand:
            return commandDecision(call.arguments["command"]?.stringValue ?? "")
        }
    }

    private func commandDecision(_ command: String) -> PolicyDecision {
        let lowered = command.lowercased()
        let blocked = ["rm -rf /", "mkfs", ":(){ :|:& };:", "dd if=", "diskutil erase", "shutdown", "reboot"]
        if blocked.contains(where: lowered.contains) { return .blocked("This command matches a blocked destructive system operation.") }
        let confirmation = ["sudo", "rm ", "mv ", "chmod ", "chown ", "npm install -g", "brew install", "pip install", ".zshrc", ".bashrc", ".profile", "defaults write"]
        if confirmation.contains(where: lowered.contains) { return .requireConfirmation("This command can modify files, system settings, or installed software.") }
        return .allowed
    }
}
