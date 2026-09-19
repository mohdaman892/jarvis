import Foundation

public struct DuckDuckGoSearchProvider: WebSearchProvider {
    public init() {}
    public func search(query: String) async throws -> [SearchResult] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var components = URLComponents(string: "https://api.duckduckgo.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "no_html", value: "1"), URLQueryItem(name: "no_redirect", value: "1")]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw JarvisError(.provider, "Web search request failed.") }
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        var results: [SearchResult] = []
        if let abstractURL = root["AbstractURL"] as? String, let url = URL(string: abstractURL), let text = root["AbstractText"] as? String, !text.isEmpty {
            results.append(SearchResult(title: root["Heading"] as? String ?? url.host ?? "Result", url: url, snippet: text))
        }
        collectTopics(root["RelatedTopics"] as? [[String: Any]] ?? [], into: &results)
        return Array(results.prefix(8))
    }
    private func collectTopics(_ topics: [[String: Any]], into results: inout [SearchResult]) {
        for topic in topics {
            if let nested = topic["Topics"] as? [[String: Any]] { collectTopics(nested, into: &results); continue }
            guard let link = topic["FirstURL"] as? String, let url = URL(string: link), let text = topic["Text"] as? String else { continue }
            results.append(SearchResult(title: text.split(separator: " - ", maxSplits: 1).first.map(String.init) ?? url.host ?? "Result", url: url, snippet: text))
        }
    }
}

public actor CachedWebSearchProvider: WebSearchProvider {
    private struct Cached: Sendable { let results: [SearchResult]; let expiresAt: Date }
    private let upstream: any WebSearchProvider
    private let ttl: TimeInterval
    private var cache: [String: Cached] = [:]
    public init(upstream: any WebSearchProvider = DuckDuckGoSearchProvider(), ttl: TimeInterval = 300) { self.upstream = upstream; self.ttl = ttl }
    public func search(query: String) async throws -> [SearchResult] {
        let key = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = cache[key], cached.expiresAt > .now { return cached.results }
        let results = try await upstream.search(query: key)
        cache[key] = Cached(results: results, expiresAt: Date().addingTimeInterval(ttl))
        return results
    }
}

public enum SearchAdvisor {
    private static let liveInfoSignals = [
        "latest", "today", "current", "news", "price", "weather", "release", "documentation", "docs",
        "who is", "what is the", "when did", "how much", "stock", "score", "match result"
    ]

    private static let explicitSearchPhrases = [
        "search for", "search the web", "search online", "web search", "google ",
        "look up", "look online", "find online", "browse for", "internet pe",
        "search karo", "google karo", "web pe dhundo", "online dhundo"
    ]

    public static func shouldSearch(for text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return false }
        if explicitSearchPhrases.contains(where: { lower.contains($0) }) { return true }
        return liveInfoSignals.contains { lower.contains($0) }
    }

    public static func searchQuery(from text: String) -> String {
        var query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = query.lowercased()
        for phrase in explicitSearchPhrases.sorted(by: { $0.count > $1.count }) {
            if let range = lower.range(of: phrase) {
                query = String(query[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        for prefix in ["jarvis,", "jarvis", "hey jarvis,"] {
            if query.lowercased().hasPrefix(prefix) {
                query = String(query.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return query.isEmpty ? text : query
    }

    public static func citations(for results: [SearchResult]) -> [Citation] {
        results.map { Citation(title: $0.title, location: $0.url.absoluteString, snippet: $0.snippet) }
    }
}
