import Foundation

public struct CommandRequest: Codable, Sendable, Equatable {
    public let command: String
    public let workingDirectory: URL
    public let timeout: TimeInterval
    public let networkRequired: Bool
    public let destructive: Bool
    public let expectedOutputMode: String
    public init(command: String, workingDirectory: URL, timeout: TimeInterval = 30, networkRequired: Bool = false, destructive: Bool = false, expectedOutputMode: String = "text") {
        self.command = command; self.workingDirectory = workingDirectory; self.timeout = min(max(timeout, 1), 120); self.networkRequired = networkRequired; self.destructive = destructive; self.expectedOutputMode = expectedOutputMode
    }
}

public struct CommandResult: Codable, Sendable, Equatable {
    public let stdout: String; public let stderr: String; public let exitCode: Int32; public let duration: TimeInterval; public let timedOut: Bool
}

public actor CommandRunner {
    public init() {}
    public func run(_ request: CommandRequest) async throws -> CommandResult {
        guard FileManager.default.fileExists(atPath: request.workingDirectory.path) else { throw JarvisError(.validation, "Working directory does not exist.") }
        let started = Date()
        let process = Process()
        let stdout = Pipe(); let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", request.command]
        process.currentDirectoryURL = request.workingDirectory
        process.standardOutput = stdout; process.standardError = stderr
        try process.run()
        let didFinish = await withTaskGroup(of: Bool.self) { group in
            group.addTask { process.waitUntilExit(); return true }
            group.addTask { try? await Task.sleep(for: .seconds(request.timeout)); return false }
            let result = await group.next() ?? false; group.cancelAll(); return result
        }
        if !didFinish && process.isRunning { process.terminate() }
        let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return CommandResult(stdout: Redactor.redact(out), stderr: Redactor.redact(err), exitCode: process.terminationStatus, duration: Date().timeIntervalSince(started), timedOut: !didFinish)
    }
}

public enum Redactor {
    public static func redact(_ value: String) -> String {
        let patterns = ["(?i)(api[_-]?key|token|password|secret)\\s*[=:]\\s*[^\\s]+", "sk-[A-Za-z0-9_-]+"]
        return patterns.reduce(value) { partial, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return partial }
            return regex.stringByReplacingMatches(in: partial, range: NSRange(partial.startIndex..., in: partial), withTemplate: "[REDACTED]")
        }
    }
}
