import Foundation

public struct FileIndexEntry: Codable, Sendable, Equatable {
    public let path: String; public let modifiedAt: Date; public let type: String; public let content: String
}

public actor FileIndexer {
    private var entries: [String: FileIndexEntry] = [:]
    private let excludedNames: Set<String> = [".git", ".build", "node_modules", "DerivedData", ".DS_Store", ".env"]
    public init() {}
    public func index(roots: [URL]) {
        for root in roots { index(root: root) }
    }
    public func search(query: String, limit: Int = 8) -> [FileSearchResult] {
        let tokens = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !tokens.isEmpty else { return [] }
        return entries.values.compactMap { entry in
            let haystack = "\(entry.path) \(entry.content)".lowercased()
            let matches = tokens.reduce(0) { $0 + (haystack.contains($1) ? 1 : 0) }
            guard matches > 0 else { return nil }
            let score = Double(matches) / Double(tokens.count) + (entry.path.lowercased().contains(query.lowercased()) ? 0.5 : 0)
            let snippet = snippet(in: entry.content, query: tokens.first ?? "")
            return FileSearchResult(path: entry.path, snippet: snippet, score: score)
        }.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
    }
    public func count() -> Int { entries.count }
    private func index(root: URL) {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return }
        for case let url as URL in enumerator {
            if url.pathComponents.contains(where: excludedNames.contains) { enumerator.skipDescendants(); continue }
            guard let resource = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]), resource.isRegularFile == true, (resource.fileSize ?? 0) <= 2_000_000 else { continue }
            guard let data = try? Data(contentsOf: url), let content = String(data: data, encoding: .utf8) else { continue }
            entries[url.path] = FileIndexEntry(path: url.path, modifiedAt: resource.contentModificationDate ?? .distantPast, type: url.pathExtension, content: content)
        }
    }
    private func snippet(in content: String, query: String) -> String {
        guard let range = content.range(of: query, options: .caseInsensitive) else { return String(content.prefix(180)) }
        let start = content.index(range.lowerBound, offsetBy: -80, limitedBy: content.startIndex) ?? content.startIndex
        let end = content.index(range.upperBound, offsetBy: 100, limitedBy: content.endIndex) ?? content.endIndex
        return String(content[start..<end]).replacingOccurrences(of: "\n", with: " ")
    }
}

public final class FileWatcher: @unchecked Sendable {
    private var task: Task<Void, Never>?
    public init() {}
    public func watch(roots: [URL], indexer: FileIndexer, interval: Duration = .seconds(20)) {
        task?.cancel()
        task = Task { while !Task.isCancelled { await indexer.index(roots: roots); try? await Task.sleep(for: interval) } }
    }
    public func stop() { task?.cancel(); task = nil }
    deinit { stop() }
}
