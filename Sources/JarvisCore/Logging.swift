import Foundation

public struct AuditRecord: Codable, Sendable, Identifiable {
    public let id: UUID; public let timestamp: Date; public let category: String; public let detail: String; public let duration: TimeInterval?
    public init(category: String, detail: String, duration: TimeInterval? = nil) { id = UUID(); timestamp = .now; self.category = category; self.detail = Redactor.redact(detail); self.duration = duration }
}

public actor AuditLog {
    private var records: [AuditRecord] = []
    public init() {}
    public func record(_ category: String, _ detail: String, duration: TimeInterval? = nil) { records.append(AuditRecord(category: category, detail: detail, duration: duration)) }
    public func all() -> [AuditRecord] { records }
}
