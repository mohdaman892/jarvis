import AppKit
import ApplicationServices
import Foundation

public actor AppController {
    public init() {}
    public func open(name: String, callID: UUID) async throws -> ToolResult {
        guard let url = applicationURL(named: name) else { throw JarvisError(.tool, "Could not find an application named \(name).") }
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return ToolResult(toolCallID: callID, success: true, content: "Opened \(name).")
    }
    public func close(name: String, force: Bool, callID: UUID) throws -> ToolResult {
        guard let app = runningApplication(named: name) else { throw JarvisError(.tool, "\(name) is not running.") }
        let success = force ? app.forceTerminate() : app.terminate()
        return ToolResult(toolCallID: callID, success: success, content: success ? "Requested \(force ? "force quit" : "quit") for \(name)." : "macOS declined to quit \(name).")
    }
    public func focus(name: String, callID: UUID) throws -> ToolResult {
        guard let app = runningApplication(named: name) else { throw JarvisError(.tool, "\(name) is not running.") }
        let success = app.activate(options: [.activateIgnoringOtherApps])
        return ToolResult(toolCallID: callID, success: success, content: success ? "Focused \(name)." : "Could not focus \(name).")
    }
    public func hide(name: String, callID: UUID) throws -> ToolResult {
        guard let app = runningApplication(named: name) else { throw JarvisError(.tool, "\(name) is not running.") }
        let success = app.hide()
        return ToolResult(toolCallID: callID, success: success, content: success ? "Hid \(name)." : "Could not hide \(name).")
    }
    private func runningApplication(named name: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
    }
    private func applicationURL(named name: String) -> URL? {
        if let running = runningApplication(named: name), let url = running.bundleURL { return url }
        let locations = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications")]
        for location in locations {
            if let url = try? FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: nil).first(where: { $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) { return url }
        }
        return nil
    }
}

public actor ScreenService {
    public init() {}
    public func hasPermission() -> Bool { CGPreflightScreenCaptureAccess() }
    public func requestPermission() { _ = CGRequestScreenCaptureAccess() }
    public func capture(callID: UUID) throws -> ToolResult {
        guard hasPermission() else { throw JarvisError(.permission, "Screen Recording permission is required. Open System Settings and allow Jarvis Mac.") }
        guard let image = CGWindowListCreateImage(.infinite, .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) else { throw JarvisError(.tool, "Could not capture the screen.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("JarvisCaptures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("screen-\(UUID().uuidString).png")
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw JarvisError(.tool, "Could not encode screen capture.") }
        try data.write(to: url, options: .atomic)
        return ToolResult(toolCallID: callID, success: true, content: "Screenshot captured: \(url.path)", metadata: ["path": .string(url.path)])
    }
    public func context(callID: UUID) throws -> ToolResult {
        let workspace = NSWorkspace.shared
        let app = workspace.frontmostApplication
        let appName = app?.localizedName ?? "Unknown"
        let pid = app?.processIdentifier ?? 0
        let accessibility = AXUIElementCreateApplication(pid)
        var titleValue: CFTypeRef?
        AXUIElementCopyAttributeValue(accessibility, kAXFocusedWindowAttribute as CFString, &titleValue)
        var title = "Unavailable"
        if let window = titleValue {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &value)
            title = (value as? String) ?? title
        }
        return ToolResult(toolCallID: callID, success: true, content: "Active app: \(appName)\nWindow title: \(title)", metadata: ["app": .string(appName), "window_title": .string(title)])
    }
}
