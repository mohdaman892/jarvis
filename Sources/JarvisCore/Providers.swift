import Foundation

public enum ProviderCapability: String, Sendable, Hashable { case chat, tools, transcription, speech, vision, webSearch, fileSearch, streaming }
public struct ProviderRequest: Sendable { public let messages: [Message]; public let tools: [ToolDefinition]; public init(messages: [Message], tools: [ToolDefinition] = []) { self.messages = messages; self.tools = tools } }

public protocol ChatProvider: Sendable { func respond(to request: ProviderRequest) async throws -> AssistantResponse }
public protocol TranscriptionProvider: Sendable { func transcribe(audioURL: URL) async throws -> String }
public protocol SpeechProvider: Sendable { func synthesize(text: String) async throws -> URL }
public protocol VisionProvider: Sendable { func analyze(imageURL: URL, question: String?) async throws -> AssistantResponse }
public protocol WebSearchProvider: Sendable { func search(query: String) async throws -> [SearchResult] }
public protocol FileSearchProvider: Sendable { func searchFiles(query: String, limit: Int) async throws -> [FileSearchResult] }
public protocol StreamingProvider: Sendable { func stream(to request: ProviderRequest) -> AsyncThrowingStream<AgentEvent, Error> }

public protocol AssistantProvider: ChatProvider, TranscriptionProvider, SpeechProvider, VisionProvider, WebSearchProvider, FileSearchProvider, StreamingProvider {
    var id: String { get }
    var capabilities: Set<ProviderCapability> { get }
}

public struct SearchResult: Codable, Sendable, Equatable { public let title: String; public let url: URL; public let snippet: String; public let date: Date?; public init(title: String, url: URL, snippet: String, date: Date? = nil) { self.title = title; self.url = url; self.snippet = snippet; self.date = date } }
public struct FileSearchResult: Codable, Sendable, Equatable { public let path: String; public let snippet: String; public let score: Double; public init(path: String, snippet: String, score: Double) { self.path = path; self.snippet = snippet; self.score = score } }

public enum OllamaConnectionControl {
    public static func cancelInFlightRequest() async {
        await OllamaRequestCoordinator.shared.cancelInFlight()
    }
}

public actor ConversationLanguageControl {
    public static let shared = ConversationLanguageControl()

    public static let englishSystemPrompt = """
    You are Jarvis, a helpful local voice assistant on macOS. \
    ALWAYS respond in English only. Do not use Hindi or Devanagari script. \
    Never guess today's date, weather, or news — use only facts provided in the conversation. \
    Keep replies concise and natural for spoken delivery.
    """

    public static let hindiSystemPrompt = """
    You are Jarvis, a helpful local voice assistant on macOS. \
    The user may speak in Hinglish (mixing Hindi and English words in the same sentence). \
    Understand mixed input naturally. \
    ALWAYS respond in Hindi using Devanagari script only. \
    Never use English words, Latin script, or English filler phrases \
    (such as okay, sure, well, so, I, you, the, yes, no). \
    Do not use bullet points, numbered lists, or markdown. \
    Write short spoken sentences. \
    Keep replies concise and natural for spoken delivery.
    """

    private var hindiModeEnabled = false

    public func setHindiMode(_ enabled: Bool) { hindiModeEnabled = enabled }
    public func isHindiModeEnabled() -> Bool { hindiModeEnabled }

    public func activeSystemPrompt() -> String {
        hindiModeEnabled ? Self.hindiSystemPrompt : Self.englishSystemPrompt
    }

    /// Prepends a language system message when the conversation has none yet.
    public func messagesWithLanguageContext(_ messages: [Message]) -> [Message] {
        guard !messages.contains(where: { $0.role == .system }) else { return messages }
        let prompt = """
        \(activeSystemPrompt())

        \(LiveContext.snapshot())
        """
        return [Message(role: .system, text: prompt)] + messages
    }
}

public actor ProviderRegistry {
    private var providers: [String: any AssistantProvider] = [:]
    public init() {}
    public func register(_ provider: any AssistantProvider) { providers[provider.id] = provider }
    public func provider(id: String) throws -> any AssistantProvider { guard let provider = providers[id] else { throw JarvisError(.unavailable, "Provider \(id) is not registered.") }; return provider }
    public func ids() -> [String] { providers.keys.sorted() }
}

public struct LocalDemoProvider: AssistantProvider {
    public let id = "local"
    public let capabilities: Set<ProviderCapability> = [.chat, .tools, .vision, .webSearch, .fileSearch, .streaming]
    public init() {}
    public func respond(to request: ProviderRequest) async throws -> AssistantResponse {
        let input = request.messages.last(where: { $0.role == .user })?.text ?? ""
        let hindi = await ConversationLanguageControl.shared.isHindiModeEnabled()
        if hindi {
            return AssistantResponse(text: "मैंने सुना: \(input). क्लाउड रीज़निंग के लिए OpenAI या Gemini कॉन्फ़िगर करें।")
        }
        return AssistantResponse(text: "I heard: \(input). Configure OpenAI or Gemini for cloud reasoning.")
    }
    public func transcribe(audioURL: URL) async throws -> String { throw JarvisError(.unavailable, "Local transcription is supplied by the macOS speech service, not this provider.") }
    public func synthesize(text: String) async throws -> URL { throw JarvisError(.unavailable, "Local speech is supplied by AVSpeechSynthesizer, not this provider.") }
    public func analyze(imageURL: URL, question: String?) async throws -> AssistantResponse { AssistantResponse(text: "A screenshot was captured at \(imageURL.lastPathComponent). Configure a vision provider to analyze it.") }
    public func search(query: String) async throws -> [SearchResult] { [] }
    public func searchFiles(query: String, limit: Int) async throws -> [FileSearchResult] { [] }
    public func stream(to request: ProviderRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { continuation in Task { do { let response = try await respond(to: request); continuation.yield(.textDelta(response.text)); continuation.yield(.finished); continuation.finish() } catch { continuation.finish(throwing: error) } } } }
}

public struct OpenAIProvider: AssistantProvider {
    public let id = "openai"; public let apiKey: String; public let model: String
    public let capabilities: Set<ProviderCapability> = [.chat, .tools, .vision, .webSearch, .streaming]
    public init(apiKey: String, model: String = "gpt-4.1") { self.apiKey = apiKey; self.model = model }
    public func respond(to request: ProviderRequest) async throws -> AssistantResponse {
        let input = request.messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        let body: [String: Any] = ["model": model, "input": input]
        let data = try JSONSerialization.data(withJSONObject: body)
        var urlRequest = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        urlRequest.httpMethod = "POST"; urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization"); urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type"); urlRequest.httpBody = data
        let (responseData, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = Redactor.redact(String(data: responseData, encoding: .utf8) ?? "No response body").prefix(1_200)
            throw JarvisError(.provider, "OpenAI HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0): \(body)")
        }
        let json = try JSONSerialization.jsonObject(with: responseData) as? [String: Any]
        let output = json?["output"] as? [[String: Any]] ?? []
        let content = output.flatMap { $0["content"] as? [[String: Any]] ?? [] }
        let text = content.compactMap { $0["text"] as? String }.joined()
        let finalText = text.isEmpty ? "No text response returned." : text
        return AssistantResponse(text: finalText)
    }
    public func transcribe(audioURL: URL) async throws -> String { throw JarvisError(.unavailable, "Audio upload adapter is not configured in this build.") }
    public func synthesize(text: String) async throws -> URL { throw JarvisError(.unavailable, "Use the native macOS speech service or extend this adapter for cloud TTS.") }
    public func analyze(imageURL: URL, question: String?) async throws -> AssistantResponse { throw JarvisError(.unavailable, "Vision message encoding is not configured in this build.") }
    public func search(query: String) async throws -> [SearchResult] { [] }
    public func searchFiles(query: String, limit: Int) async throws -> [FileSearchResult] { [] }
    public func stream(to request: ProviderRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { continuation in Task { do { let result = try await respond(to: request); continuation.yield(.textDelta(result.text)); continuation.yield(.finished); continuation.finish() } catch { continuation.finish(throwing: error) } } } }
}

public struct GeminiProvider: AssistantProvider {
    public let id = "gemini"; public let apiKey: String; public let model: String
    public let capabilities: Set<ProviderCapability> = [.chat, .tools, .vision, .webSearch, .streaming]
    public init(apiKey: String, model: String = "gemini-3.5-flash") { self.apiKey = apiKey; self.model = model }
    public func respond(to request: ProviderRequest) async throws -> AssistantResponse {
        let prompt = request.messages.map { "\($0.role.rawValue): \($0.text)" }.joined(separator: "\n")
        let body = ["contents": [["parts": [["text": prompt]]]]]
        var urlRequest = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
        urlRequest.httpMethod = "POST"; urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type"); urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key"); urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = Redactor.redact(String(data: data, encoding: .utf8) ?? "No response body").prefix(1_200)
            throw JarvisError(.provider, "Gemini HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0): \(body)")
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let text = ((((json?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()) ?? "No text response returned."
        return AssistantResponse(text: text)
    }
    public func transcribe(audioURL: URL) async throws -> String { throw JarvisError(.unavailable, "Audio upload adapter is not configured in this build.") }
    public func synthesize(text: String) async throws -> URL { throw JarvisError(.unavailable, "Use the native macOS speech service or extend this adapter for cloud TTS.") }
    public func analyze(imageURL: URL, question: String?) async throws -> AssistantResponse { throw JarvisError(.unavailable, "Vision message encoding is not configured in this build.") }
    public func search(query: String) async throws -> [SearchResult] { [] }
    public func searchFiles(query: String, limit: Int) async throws -> [FileSearchResult] { [] }
    public func stream(to request: ProviderRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { continuation in Task { do { let result = try await respond(to: request); continuation.yield(.textDelta(result.text)); continuation.yield(.finished); continuation.finish() } catch { continuation.finish(throwing: error) } } } }
}

private actor OllamaRequestCoordinator {
    static let shared = OllamaRequestCoordinator()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        config.httpMaximumConnectionsPerHost = 1
        config.waitsForConnectivity = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()
    private var inFlight: Task<(Data, HTTPURLResponse), Error>?

    func cancelInFlight() {
        inFlight?.cancel()
        inFlight = nil
    }

    func chat(at endpoint: URL, body: [String: Any]) async throws -> (Data, HTTPURLResponse) {
        inFlight?.cancel()
        let payload = try JSONSerialization.data(withJSONObject: body)
        let task = Task<(Data, HTTPURLResponse), Error> {
            try Task.checkCancellation()
            var urlRequest = URLRequest(url: endpoint)
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = payload
            let (data, response) = try await Self.session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw JarvisError(.provider, "Ollama returned a non-HTTP response.")
            }
            return (data, http)
        }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }
}

public struct OllamaProvider: AssistantProvider {
    public let id = "ollama"
    public let model: String
    public let baseURL: URL
    public let capabilities: Set<ProviderCapability> = [.chat, .tools, .vision, .streaming]
    public init(model: String, baseURL: URL = URL(string: "http://127.0.0.1:11434")!) {
        self.model = model
        self.baseURL = baseURL
    }
    private func ollamaMessages(from messages: [Message]) -> [[String: String]] {
        messages.map { message in
            switch message.role {
            case .user: ["role": "user", "content": message.text]
            case .assistant: ["role": "assistant", "content": message.text]
            case .system: ["role": "system", "content": message.text]
            case .tool: ["role": "user", "content": "[Tool result]\n\(message.text)"]
            }
        }
    }
    private func trimmedMessages(from messages: [Message]) -> [Message] {
        let limit = Int(ProcessInfo.processInfo.environment["OLLAMA_MAX_MESSAGES"] ?? "8") ?? 8
        return Array(messages.suffix(max(limit, 2)))
    }
    private var thinkEnabled: Bool {
        ProcessInfo.processInfo.environment["OLLAMA_THINK"]?.lowercased() == "true"
    }
    private func extractAssistantText(from json: [String: Any]?) -> String {
        let message = json?["message"] as? [String: Any]
        return (message?["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    public func respond(to request: ProviderRequest) async throws -> AssistantResponse {
        let messages = ollamaMessages(from: trimmedMessages(from: request.messages))
        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": false,
            "think": thinkEnabled,
            "keep_alive": "10m"
        ]
        let endpoint = baseURL.appendingPathComponent("api/chat")
        do {
            let (data, http) = try await OllamaRequestCoordinator.shared.chat(at: endpoint, body: body)
            guard (200..<300).contains(http.statusCode) else {
                let responseBody = Redactor.redact(String(data: data, encoding: .utf8) ?? "No response body").prefix(1_200)
                throw JarvisError(.provider, "Ollama HTTP \(http.statusCode): \(responseBody)")
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let text = extractAssistantText(from: json)
            guard !text.isEmpty else {
                throw JarvisError(.provider, "Ollama returned an empty reply for model \(model). If this is a thinking model, keep OLLAMA_THINK=false.")
            }
            return AssistantResponse(text: text)
        } catch let error as JarvisError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw JarvisError(.provider, "Cannot reach Ollama at \(baseURL.absoluteString). Start it with 'ollama serve' and ensure model \(model) is installed. Details: \(error.localizedDescription)")
        }
    }
    public func transcribe(audioURL: URL) async throws -> String { throw JarvisError(.unavailable, "Ollama transcription requires a speech-capable model adapter.") }
    public func synthesize(text: String) async throws -> URL { throw JarvisError(.unavailable, "Ollama speech output requires a text-to-speech adapter.") }
    public func analyze(imageURL: URL, question: String?) async throws -> AssistantResponse { throw JarvisError(.unavailable, "Ollama vision is not configured in this adapter yet.") }
    public func search(query: String) async throws -> [SearchResult] { [] }
    public func searchFiles(query: String, limit: Int) async throws -> [FileSearchResult] { [] }
    public func stream(to request: ProviderRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { continuation in Task { do { let result = try await respond(to: request); continuation.yield(.textDelta(result.text)); continuation.yield(.finished); continuation.finish() } catch { continuation.finish(throwing: error) } } } }
}
