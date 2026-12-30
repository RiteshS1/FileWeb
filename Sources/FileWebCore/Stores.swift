import Foundation

/// Finder tags: they travel with the file and show in Finder and Spotlight.
public enum Tags {
    public static func read(_ url: URL) -> [String] {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
    }

    public static func write(_ tags: [String], to url: URL) throws {
        try (url as NSURL).setResourceValue(tags as NSArray, forKey: .tagNamesKey)
    }
}

/// How often each file has been picked through FileWeb, and which tags it has seen.
public struct Memory: Codable, Equatable, Sendable {
    public var picks: [String: Int] = [:]
    public var tags: [String] = []

    public init() {}

    public static func load(from url: URL) -> Memory {
        (try? JSONDecoder().decode(Memory.self, from: Data(contentsOf: url))) ?? Memory()
    }

    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    public mutating func picked(_ files: [URL]) {
        for file in files { picks[file.path, default: 0] += 1 }
    }

    /// The count follows a file when FileWeb moves it.
    public mutating func moved(_ from: URL, to: URL) {
        if let n = picks.removeValue(forKey: from.path) { picks[to.path, default: 0] += n }
    }

    public mutating func learned(_ new: [String]) {
        for tag in new where !tags.contains(where: { $0.lowercased() == tag.lowercased() }) { tags.append(tag) }
    }
}
