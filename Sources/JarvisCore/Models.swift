import Foundation

public enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
        else { self = .array(try container.decode([JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
    public var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    public var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var intValue: Int? { if case .number(let value) = self { Int(value) } else { nil } }
}

public struct Message: Codable, Sendable, Identifiable, Equatable {
    public enum Role: String, Codable, Sendable { case system, user, assistant, tool }
    public let id: UUID
    public let role: Role
    public let text: String
    public let createdAt: Date
    public init(id: UUID = UUID(), role: Role, text: String, createdAt: Date = .now) {
        self.id = id; self.role = role; self.text = text; self.createdAt = createdAt
    }
}

public struct ToolCall: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let arguments: [String: JSONValue]
    public init(id: UUID = UUID(), name: String, arguments: [String: JSONValue]) {
        self.id = id; self.name = name; self.arguments = arguments
    }
}

public struct ToolResult: Codable, Sendable, Equatable {
    public let toolCallID: UUID
    public let success: Bool
    public let content: String
    public let metadata: [String: JSONValue]
    public init(toolCallID: UUID, success: Bool, content: String, metadata: [String: JSONValue] = [:]) {
        self.toolCallID = toolCallID; self.success = success; self.content = content; self.metadata = metadata
    }
}

public enum AgentEvent: Sendable, Equatable {
    case transcript(String)
    case textDelta(String)
    case toolProposed(ToolCall)
    case confirmationRequired(ToolCall, reason: String)
    case toolFinished(ToolResult)
    case audioReady(URL)
    case error(JarvisError)
    case finished
}

public struct AssistantResponse: Sendable, Equatable {
    public let text: String
    public let toolCalls: [ToolCall]
    public let citations: [Citation]
    public init(text: String, toolCalls: [ToolCall] = [], citations: [Citation] = []) {
        self.text = text; self.toolCalls = toolCalls; self.citations = citations
    }
}

public struct Citation: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let location: String
    public let snippet: String
    public init(id: UUID = UUID(), title: String, location: String, snippet: String) {
        self.id = id; self.title = title; self.location = location; self.snippet = snippet
    }
}

public struct JarvisError: Error, Codable, Sendable, Equatable, LocalizedError {
    public enum Kind: String, Codable, Sendable { case validation, policy, provider, tool, permission, cancelled, unavailable }
    public let kind: Kind
    public let message: String
    public let recoverable: Bool
    public init(_ kind: Kind, _ message: String, recoverable: Bool = true) { self.kind = kind; self.message = message; self.recoverable = recoverable }
    public var errorDescription: String? { message }
}
