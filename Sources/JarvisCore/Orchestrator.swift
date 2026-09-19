import Foundation

public actor JarvisAgent {
    private let registry: ProviderRegistry
    private let safety: SafetyPolicy
    private let tools: ToolExecutor
    private let audit: AuditLog
    private var messages: [Message] = []
    private var selectedProvider: String
    public init(registry: ProviderRegistry, safety: SafetyPolicy, tools: ToolExecutor, audit: AuditLog = AuditLog(), selectedProvider: String = "local") {
        self.registry = registry; self.safety = safety; self.tools = tools; self.audit = audit; self.selectedProvider = selectedProvider
    }
    public func setProvider(_ id: String) async throws { _ = try await registry.provider(id: id); selectedProvider = id }
    public func history() -> [Message] { messages }
    public func submit(text: String) async throws -> AssistantResponse {
        let message = Message(role: .user, text: text)
        messages.append(message)
        await audit.record("user_request", text)

        let provider = try await registry.provider(id: selectedProvider)
        var requestMessages = await ConversationLanguageControl.shared.messagesWithLanguageContext(messages)
        var citations: [Citation] = []

        if SearchAdvisor.shouldSearch(for: text) {
            let query = SearchAdvisor.searchQuery(from: text)
            await audit.record("web_search_started", query)
            let searchCall = ToolCall(name: ToolName.webSearch.rawValue, arguments: ["query": .string(query)])
            let searchResult = try await tools.execute(searchCall)
            await audit.record("web_search_finished", searchResult.content.prefix(500).description)
            messages.append(Message(role: .tool, text: searchResult.content))

            if let raw = searchResult.metadata["citations"]?.stringValue, !raw.isEmpty {
                citations = raw.split(separator: "\n").map { line in
                    let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
                    return Citation(title: parts.first ?? "Source", location: parts.count > 1 ? parts[1] : "", snippet: "")
                }
            }

            let searchContext = Message(
                role: .system,
                text: """
                \(LiveContext.snapshot())

                Live web search results for the user's question. Answer ONLY from these facts. \
                You do not have GPS or device location access. \
                If weather results include a city name, use that city. \
                Keep the reply short for voice. Do not read URLs aloud.
                \(searchResult.content)
                """
            )
            if let first = requestMessages.first, first.role == .system {
                requestMessages = [first, searchContext] + Array(requestMessages.dropFirst())
            } else {
                requestMessages = [searchContext] + requestMessages
            }
        }

        await audit.record("provider_request", "provider=\\(provider.id) request_size=\(requestMessages.count)")
        let start = Date()
        do {
            let response = try await provider.respond(to: ProviderRequest(messages: requestMessages, tools: Array(ToolSchema.definitions.values)))
            let duration = Date().timeIntervalSince(start)
            let merged = AssistantResponse(text: response.text, toolCalls: response.toolCalls, citations: citations.isEmpty ? response.citations : citations)
            messages.append(Message(role: .assistant, text: merged.text))
            await audit.record("model_response", merged.text, duration: duration)
            await audit.record("provider_request_completed", "provider=\(provider.id) duration=\(duration)")
            return merged
        } catch let error as CancellationError {
            let duration = Date().timeIntervalSince(start)
            await audit.record("provider_request_cancelled", "provider=\(provider.id) duration=\(duration)")
            throw error
        } catch let error {
            let duration = Date().timeIntervalSince(start)
            await audit.record("provider_request_failed", "provider=\(provider.id) duration=\(duration) error=\(error.localizedDescription)")
            throw error
        }
    }
    public func execute(_ call: ToolCall, confirmed: Bool = false) async throws -> ToolResult {
        switch safety.evaluate(call) {
        case .blocked(let reason): throw JarvisError(.policy, reason, recoverable: false)
        case .requireConfirmation(let reason) where !confirmed: throw JarvisError(.policy, "Confirmation required: \(reason)")
        case .allowed, .requireConfirmation: break
        }
        await audit.record("tool_call", "\(call.name) \(call.arguments)")
        let result = try await tools.execute(call)
        await audit.record("tool_result", result.content)
        messages.append(Message(role: .tool, text: result.content))
        return result
    }

    public func auditRecords() async -> [AuditRecord] { await audit.all() }
}
