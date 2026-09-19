import Foundation

struct BackendCitation: Codable, Equatable {
  let title: String
  let location: String
  let snippet: String
}

struct BackendChatResponse: Codable, Equatable {
  let text: String
  let displayText: String
  let speechText: String
  let citations: [BackendCitation]
  let searchedWeb: Bool

  enum CodingKeys: String, CodingKey {
    case text
    case displayText = "display_text"
    case speechText = "speech_text"
    case citations
    case searchedWeb = "searched_web"
  }
}

struct BackendHealth: Codable {
  let status: String
  let provider: String
  let providers: [String]
  let hindiMode: Bool
  let indexedFiles: Int

  enum CodingKeys: String, CodingKey {
    case status, provider, providers
    case hindiMode = "hindi_mode"
    case indexedFiles = "indexed_files"
  }
}

enum BackendClientError: LocalizedError {
  case invalidURL
  case unreachable(String)
  case http(Int, String)
  case decode(String)

  var errorDescription: String? {
    switch self {
    case .invalidURL: return "Backend URL is invalid."
    case .unreachable(let detail): return "Cannot reach Jarvis backend. Start it with: bash Scripts/run-backend.sh\n\(detail)"
    case .http(let code, let body): return "Backend HTTP \(code): \(body)"
    case .decode(let detail): return "Backend response decode failed: \(detail)"
    }
  }
}

actor BackendClient {
  private let baseURL: URL
  private let session: URLSession

  init(baseURL: URL? = nil) {
    let raw = ProcessInfo.processInfo.environment["JARVIS_BACKEND_URL"] ?? "http://127.0.0.1:8765"
    self.baseURL = baseURL ?? URL(string: raw) ?? URL(string: "http://127.0.0.1:8765")!
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 180
    config.timeoutIntervalForResource = 300
    self.session = URLSession(configuration: config)
  }

  func health() async throws -> BackendHealth {
    try await get("/health", as: BackendHealth.self)
  }

  func setProvider(_ id: String) async throws {
    struct Body: Encodable { let provider_id: String }
    _ = try await put("/v1/provider", body: Body(provider_id: id), as: EmptyResponse.self)
  }

  func setHindiMode(_ enabled: Bool) async throws {
    struct Body: Encodable { let enabled: Bool }
    _ = try await put("/v1/language/hindi", body: Body(enabled: enabled), as: EmptyResponse.self)
  }

  func submit(text: String, hindiMode: Bool) async throws -> BackendChatResponse {
    struct Body: Encodable { let text: String; let hindi_mode: Bool }
    return try await post("/v1/chat", body: Body(text: text, hindi_mode: hindiMode), as: BackendChatResponse.self)
  }

  func cancel() async throws {
    _ = try await post("/v1/chat/cancel", body: EmptyBody(), as: EmptyResponse.self)
  }

  private struct EmptyBody: Encodable {}
  private struct EmptyResponse: Decodable {}

  private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
    guard let url = URL(string: path, relativeTo: baseURL) else { throw BackendClientError.invalidURL }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    return try await perform(request, as: type)
  }

  private func post<B: Encodable, T: Decodable>(_ path: String, body: B, as type: T.Type) async throws -> T {
    try await request(path, method: "POST", body: body, as: type)
  }

  private func put<B: Encodable, T: Decodable>(_ path: String, body: B, as type: T.Type) async throws -> T {
    try await request(path, method: "PUT", body: body, as: type)
  }

  private func request<B: Encodable, T: Decodable>(_ path: String, method: String, body: B, as type: T.Type) async throws -> T {
    guard let url = URL(string: path, relativeTo: baseURL) else { throw BackendClientError.invalidURL }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(body)
    return try await perform(request, as: type)
  }

  private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw BackendClientError.unreachable(error.localizedDescription)
    }
    guard let http = response as? HTTPURLResponse else {
      throw BackendClientError.unreachable("No HTTP response from backend.")
    }
    guard (200..<300).contains(http.statusCode) else {
      let body = String(data: data, encoding: .utf8) ?? "No response body"
      throw BackendClientError.http(http.statusCode, body)
    }
    do {
      return try JSONDecoder().decode(T.self, from: data)
    } catch {
      throw BackendClientError.decode(error.localizedDescription)
    }
  }
}

enum LogRedactor {
  static func redact(_ value: String) -> String {
    let patterns = ["(?i)(api[_-]?key|token|password|secret)\\s*[=:]\\s*[^\\s]+", "sk-[A-Za-z0-9_-]+"]
    return patterns.reduce(value) { partial, pattern in
      guard let regex = try? NSRegularExpression(pattern: pattern) else { return partial }
      let range = NSRange(partial.startIndex..., in: partial)
      return regex.stringByReplacingMatches(in: partial, range: range, withTemplate: "[REDACTED]")
    }
  }
}
