import Foundation

public struct Journal: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var from: String
        public var to: String
        /// Set for tag changes: what to restore.
        public var tagsBefore: [String]?
        /// True once undo has put this one back.
        public var restored: Bool?
    }
    public var title: String
    public var createdFolders: [String]
    public var entries: [Entry]
    public var id: UUID? = UUID()
    public var date: Date? = Date()
    /// Set once everything is put back. The record stays in the log.
    public var undoneAt: Date?
    public var canUndo: Bool { undoneAt == nil }
}

public struct Failure: Equatable, Sendable {
    public var name: String
    public var reason: String
}

public struct MoveError: LocalizedError {
    public var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public struct Report: Sendable {
    public var done: [URL]
    public var failures: [Failure]
}

/// The only code that changes anything. Never overwrites, never deletes for good,
/// and writes down what it will do before doing it.
public struct Mover: Sendable {
    public let home: URL
    public let journalURL: URL
    static let historyLimit = 500
    /// Overridable so tests don't fill the real Trash.
    public var trash: @Sendable (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let moved = result as URL? else { throw MoveError("The Trash did not report where it went.") }
        return moved
    }

    public init(home: URL, journalURL: URL) {
        self.home = home.standardizedFileURL
        self.journalURL = journalURL
    }

    // MARK: - Safety

    /// Folders that macOS or the user's apps rely on.
    static let fixedFolders: Set<String> = [
        "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public", "Library", "Applications",
    ]

    /// Why this item must not be moved, or nil if it may be.
    public func refusal(for url: URL) -> String? {
        guard let relative = relative(url) else { return "It is outside your home folder." }
        let parts = relative.split(separator: "/").map(String.init)
        if parts.isEmpty { return "That is your home folder." }
        if parts.count == 1 && Self.fixedFolders.contains(parts[0]) { return "macOS needs that folder where it is." }
        if parts[0] == "Library" { return "FileWeb leaves ~/Library alone." }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "Hidden files are left alone." }
        return nil
    }

    /// Why files must not be put here, or nil if they may be.
    public func refusal(forDestination url: URL) -> String? {
        guard let relative = relative(url) else { return "Destinations must be inside your home folder." }
        let parts = relative.split(separator: "/").map(String.init)
        if parts.first == "Library" { return "FileWeb leaves ~/Library alone." }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "Hidden folders are left alone." }
        if parts.contains(where: { $0.hasSuffix(".app") || $0.hasSuffix(".photoslibrary") }) {
            return "That is inside an app or library."
        }
        return nil
    }

    /// The path below home, following symlinks so none can lead outside it.
    private func relative(_ url: URL) -> String? {
        let base = home.resolvingSymlinksInPath().path
        // Resolve the parent: the item itself may not exist yet.
        var existing = url.standardizedFileURL
        var tail: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path) && existing.path != "/" {
            tail.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var path = existing.resolvingSymlinksInPath().path
        for part in tail { path += "/" + part }
        if path == base { return "" }
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : nil
    }

    // MARK: - Actions

    public func move(_ files: [URL], into folder: URL) throws -> Report {
        if let reason = refusal(forDestination: folder) { throw MoveError(reason) }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw MoveError("“\(folder.lastPathComponent)” already exists and is a file.")
        }
        var missing: [String] = []
        var walk = folder.standardizedFileURL
        while !fm.fileExists(atPath: walk.path) {
            missing.insert(walk.path, at: 0)
            walk.deleteLastPathComponent()
        }

        var failures: [Failure] = []
        var taken = Set<String>()
        var planned: [Journal.Entry] = []
        for file in files {
            let name = file.lastPathComponent
            if let reason = refusal(for: file) {
                failures.append(Failure(name: name, reason: reason))
            } else if (folder.path + "/").hasPrefix(file.path + "/") {
                failures.append(Failure(name: name, reason: "A folder can’t go inside itself."))
            } else if file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path {
                failures.append(Failure(name: name, reason: "It is already there."))
            } else {
                planned.append(.init(from: file.path, to: freeURL(for: name, in: folder, taken: &taken).path))
            }
        }
        guard !planned.isEmpty else { return Report(done: [], failures: failures) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let title = "Move \(planned.count) to \(folder.lastPathComponent)"
        return try run(Journal(title: title, createdFolders: missing, entries: planned), failures: failures) { entry in
            try fm.moveItem(atPath: entry.from, toPath: entry.to)
            return entry
        }
    }

    public func moveToTrash(_ files: [URL]) throws -> Report {
        var failures: [Failure] = []
        var planned: [Journal.Entry] = []
        for file in files {
            if let reason = refusal(for: file) {
                failures.append(Failure(name: file.lastPathComponent, reason: reason))
            } else {
                planned.append(.init(from: file.path, to: ""))
            }
        }
        guard !planned.isEmpty else { return Report(done: [], failures: failures) }
        let journal = Journal(title: "Trash \(planned.count)", createdFolders: [], entries: planned)
        return try run(journal, failures: failures) { entry in
            var done = entry
            done.to = try trash(URL(fileURLWithPath: entry.from)).path
            return done
        }
    }

    /// Adds or removes Finder tags.
    public func tag(_ files: [URL], add: [String] = [], remove: [String] = []) throws -> Report {
        let removing = Set(remove.map { $0.lowercased() })
        var failures: [Failure] = []
        var planned: [Journal.Entry] = []
        for file in files {
            if let reason = refusal(for: file) {
                failures.append(Failure(name: file.lastPathComponent, reason: reason))
                continue
            }
            planned.append(.init(from: file.path, to: file.path, tagsBefore: Tags.read(file)))
        }
        guard !planned.isEmpty else { return Report(done: [], failures: failures) }
        let title = add.isEmpty ? "Remove tag from \(planned.count)" : "Tag \(planned.count)"
        return try run(Journal(title: title, createdFolders: [], entries: planned), failures: failures) { entry in
            var tags = (entry.tagsBefore ?? []).filter { !removing.contains($0.lowercased()) }
            for tag in add where !tags.contains(where: { $0.lowercased() == tag.lowercased() }) { tags.append(tag) }
            try Tags.write(tags, to: URL(fileURLWithPath: entry.from))
            return entry
        }
    }

    private func run(_ journal: Journal, failures: [Failure],
                     step: (Journal.Entry) throws -> Journal.Entry) throws -> Report {
        var failures = failures
        let older = history
        // Saved before touching anything, so an interrupted run can still be undone.
        try save(older + [journal])
        var done: [Journal.Entry] = []
        for (i, entry) in journal.entries.enumerated() {
            do {
                done.append(try step(entry))
                // Trash locations are only known afterwards, so record as we go.
                if entry.to.isEmpty {
                    var partial = journal
                    partial.entries = done + journal.entries.dropFirst(i + 1)
                    try save(older + [partial])
                }
            } catch {
                failures.append(Failure(name: URL(fileURLWithPath: entry.from).lastPathComponent,
                                        reason: error.localizedDescription))
            }
        }
        if done.isEmpty {
            journal.createdFolders.reversed().forEach(removeIfEmpty)
            try save(older)
        } else {
            var finished = journal
            finished.entries = done
            try save(older + [finished])
        }
        return Report(done: done.map { URL(fileURLWithPath: $0.to) }, failures: failures)
    }

    // MARK: - Undo

    /// Every action, oldest first, including undone ones.
    public var history: [Journal] {
        guard let data = try? Data(contentsOf: journalURL) else { return [] }
        return (try? JSONDecoder().decode([Journal].self, from: data)) ?? []
    }

    /// What `undo()` would reverse.
    public var latest: Journal? { history.last(where: \.canUndo) }

    /// Reverses one action, by default the most recent. Items that can't be restored stay undoable.
    public func undo(_ id: UUID? = nil) throws -> Report {
        var all = history
        guard let index = all.lastIndex(where: { $0.canUndo && (id == nil || $0.id == id) })
        else { throw MoveError("There is nothing to undo.") }
        var journal = all[index]
        // Restoring old tags would wipe out a newer change to the same file.
        let retagged = Set(all[(index + 1)...].filter(\.canUndo).flatMap(\.entries)
            .filter { $0.tagsBefore != nil && $0.restored != true }.map(\.from))
        let fm = FileManager.default
        var restored: [URL] = []
        var failures: [Failure] = []
        for i in journal.entries.indices.reversed() where journal.entries[i].restored != true {
            let entry = journal.entries[i]
            let name = URL(fileURLWithPath: entry.from).lastPathComponent
            do {
                if let tags = entry.tagsBefore {
                    if retagged.contains(entry.from) { throw MoveError("Undo the newer tag change on it first.") }
                    try Tags.write(tags, to: URL(fileURLWithPath: entry.from))
                } else {
                    let atSource = fm.fileExists(atPath: entry.from)
                    let atDestination = !entry.to.isEmpty && fm.fileExists(atPath: entry.to)
                    if atSource && !atDestination { // never moved
                        journal.entries[i].restored = true
                        continue
                    }
                    if !atDestination { throw MoveError("It is no longer where FileWeb put it.") }
                    if atSource { throw MoveError("Another file now has its old name.") }
                    try fm.createDirectory(at: URL(fileURLWithPath: entry.from).deletingLastPathComponent(),
                                           withIntermediateDirectories: true)
                    try fm.moveItem(atPath: entry.to, toPath: entry.from)
                }
                journal.entries[i].restored = true
                restored.append(URL(fileURLWithPath: entry.from))
            } catch {
                failures.append(Failure(name: name, reason: error.localizedDescription))
            }
        }
        if journal.entries.allSatisfy({ $0.restored == true }) {
            journal.createdFolders.reversed().forEach(removeIfEmpty)
            journal.undoneAt = Date()
        }
        all[index] = journal
        try save(all)
        return Report(done: restored, failures: failures)
    }

    private func save(_ journals: [Journal]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A log that can't be read is set aside, never written over.
        if let old = try? Data(contentsOf: journalURL), (try? JSONDecoder().decode([Journal].self, from: old)) == nil {
            let aside = journalURL.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString).json")
            try fm.moveItem(at: journalURL, to: aside)
        }
        try JSONEncoder().encode(Array(journals.suffix(Self.historyLimit))).write(to: journalURL, options: .atomic)
    }

    private func freeURL(for name: String, in folder: URL, taken: inout Set<String>) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var n = 2
        while taken.contains(candidate.lowercased())
            || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            n += 1
        }
        taken.insert(candidate.lowercased())
        return folder.appendingPathComponent(candidate)
    }

    /// rmdir only succeeds on an empty folder, so it cannot take a file with it.
    private func removeIfEmpty(_ path: String) {
        if (try? FileManager.default.contentsOfDirectory(atPath: path)) == [".DS_Store"] {
            try? FileManager.default.removeItem(atPath: path + "/.DS_Store")
        }
        rmdir(path)
    }
}
