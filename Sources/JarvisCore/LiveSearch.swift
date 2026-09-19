import Foundation

public enum LiveContext {
    public static func snapshot() -> String {
        let timeZoneID = ProcessInfo.processInfo.environment["JARVIS_TIMEZONE"] ?? "Asia/Kolkata"
        let timeZone = TimeZone(identifier: timeZoneID) ?? .current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.timeZone = timeZone
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        let city = ProcessInfo.processInfo.environment["JARVIS_DEFAULT_CITY"] ?? "not set"
        return """
        Current date and time: \(formatter.string(from: Date())) (\(timeZoneID)).
        Default city for weather (no GPS available): \(city).
        Use only the live search facts below. Do not invent dates, weather, or locations.
        """
    }
}

public enum WeatherSearch {
    private static let weatherSignals = ["weather", "temperature", "rain", "forecast", "mausam", "मौसम"]

    public static func isWeatherQuery(_ text: String) -> Bool {
        let lower = text.lowercased()
        return weatherSignals.contains { lower.contains($0) }
    }

    public static func location(from text: String) -> String {
        let lower = text.lowercased()
        if let marker = lower.range(of: " in ") {
            let tail = String(text[marker.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "?", with: "")
            let words = tail.split(whereSeparator: \.isWhitespace).map(String.init)
            if let first = words.first, !first.isEmpty {
                return words.prefix(3).joined(separator: " ")
            }
        }
        for marker in [" at ", " for "] {
            if let range = lower.range(of: marker) {
                let tail = String(text[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "?", with: "")
                let words = tail.split(whereSeparator: \.isWhitespace).map(String.init)
                if let first = words.first, !first.isEmpty {
                    return words.prefix(3).joined(separator: " ")
                }
            }
        }
        if let city = ProcessInfo.processInfo.environment["JARVIS_DEFAULT_CITY"], !city.isEmpty {
            return city
        }
        return "Delhi"
    }

    public static func fetch(location: String) async throws -> String {
        let encoded = location.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? location
        guard let url = URL(string: "https://wttr.in/\(encoded)?format=j1") else {
            throw JarvisError(.provider, "Invalid weather location.")
        }
        var request = URLRequest(url: url)
        request.setValue("curl/8.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw JarvisError(.provider, "Weather lookup failed for \(location).")
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let current = (json?["current_condition"] as? [[String: Any]])?.first ?? [:]
        let tempC = current["temp_C"] as? String ?? "?"
        let desc = ((current["weatherDesc"] as? [[String: Any]])?.first?["value"] as? String) ?? "unknown"
        let humidity = current["humidity"] as? String ?? "?"
        let wind = current["windspeedKmph"] as? String ?? "?"
        let feels = current["FeelsLikeC"] as? String ?? tempC
        return "\(location): \(desc), \(tempC)°C (feels \(feels)°C), humidity \(humidity)%, wind \(wind) km/h."
    }
}

public struct CompositeWebSearchProvider: WebSearchProvider {
    private let duckDuckGo = DuckDuckGoSearchProvider()

    public init() {}

    public func search(query: String) async throws -> [SearchResult] {
        var results: [SearchResult] = []
        if WeatherSearch.isWeatherQuery(query) {
            let location = WeatherSearch.location(from: query)
            if let summary = try? await WeatherSearch.fetch(location: location) {
                results.append(SearchResult(title: "Weather: \(location)", url: URL(string: "https://wttr.in/\(location)")!, snippet: summary))
            }
        }
        let webResults = try await duckDuckGo.search(query: query)
        results.append(contentsOf: webResults)
        return Array(results.prefix(8))
    }
}
