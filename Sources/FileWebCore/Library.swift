import CoreServices
import Foundation

/// Reads names and file system metadata. Never opens a file.
public struct Library: Sendable {
    public let home: URL
    /// Stops a runaway search in an enormous folder.
    public var limit = 20_000

    public init(home: URL) { self.home = home.standardizedFileURL }

    /// Searched when no folder is named.
    public var everywhere: [URL] {
        ["Desktop", "Downloads", "Documents", "Pictures", "Movies"]
            .map { home.appendingPathComponent($0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// A folder holding one of these is a project: moving files out of it would break it,
    /// so searches do not look inside.
    static let projectMarkers: Set<String> = [
        ".git", "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml",
        "requirements.txt", "pom.xml", "build.gradle", "Makefile", "Gemfile", "composer.json",
    ]
    static let skippedFolders: Set<String> = ["node_modules", "venv", "__pycache__", "Pods", "DerivedData"]

    public static func isProject(_ folder: URL) -> Bool {
        projectMarkers.contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey, .addedToDirectoryDateKey,
        .contentModificationDateKey, .tagNamesKey,
    ]

    /// Visible items in `folder`. With `deep`, also those in ordinary subfolders.
    public func items(in folder: URL, deep: Bool, maxDepth: Int = 6) throws -> [FileItem] {
        var result: [FileItem] = []
        var queue: [(URL, Int)] = [(folder, 0)]
        var first = true
        while !queue.isEmpty && result.count < limit {
            let (current, depth) = queue.removeFirst()
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: current, includingPropertiesForKeys: Self.keys, options: [.skipsHiddenFiles])
            } catch {
                if first { throw error }
                continue
            }
            first = false
            for url in children {
                guard let item = item(at: url) else { continue }
                result.append(item)
                if deep, item.isFolder, depth < maxDepth, !Self.skippedFolders.contains(item.name),
                   !Self.isProject(url) {
                    queue.append((url, depth + 1))
                }
            }
        }
        return result
    }

    /// Nil for symbolic links and items that have gone away.
    public func item(at url: URL) -> FileItem? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let v = try? fresh.resourceValues(forKeys: Set(Self.keys)), v.isSymbolicLink != true else { return nil }
        // A package (an app, a Pages file) is one item, not a folder to look inside.
        let isFolder = v.isDirectory == true && v.isPackage != true
        let name = url.lastPathComponent
        var capture = false
        var lastUsed: Date?
        if let metadata = MDItemCreateWithURL(nil, url as CFURL) {
            lastUsed = MDItemCopyAttribute(metadata, "kMDItemLastUsedDate" as CFString) as? Date
            capture = (MDItemCopyAttribute(metadata, "kMDItemIsScreenCapture" as CFString) as? NSNumber)?.boolValue ?? false
        }
        let modified = v.contentModificationDate ?? .distantPast
        // With no record of an opening, macOS can report the modification date instead.
        if let used = lastUsed, abs(used.timeIntervalSince(modified)) < 1 { lastUsed = nil }
        return FileItem(url: url.standardizedFileURL,
                        kinds: FileKind.kinds(name: name, isFolder: isFolder, isScreenCapture: capture),
                        size: Int64(v.fileSize ?? 0), added: v.addedToDirectoryDate ?? modified,
                        modified: modified, lastUsed: lastUsed, tags: v.tagNames ?? [])
    }

    /// Folders a person could mean by name, nearest the top first.
    public func folders(maxDepth: Int = 3) -> [URL] {
        var result: [URL] = []
        var queue: [(URL, Int)] = [(home, 0)]
        while !queue.isEmpty && result.count < 4000 {
            let (current, depth) = queue.removeFirst()
            let children = (try? FileManager.default.contentsOfDirectory(
                at: current, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                guard v?.isDirectory == true, v?.isPackage != true, v?.isSymbolicLink != true else { continue }
                let name = url.lastPathComponent
                if depth == 0 && (name == "Library" || name == "Applications") { continue }
                if Self.skippedFolders.contains(name) { continue }
                result.append(url.standardizedFileURL)
                if depth + 1 < maxDepth && !Self.isProject(url) { queue.append((url, depth + 1)) }
            }
        }
        return result
    }

    /// "Desktop/Screenshots" rather than the whole path.
    public func display(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path == home.path { return "Home" }
        return path.hasPrefix(home.path + "/") ? String(path.dropFirst(home.path.count + 1)) : path
    }
}
