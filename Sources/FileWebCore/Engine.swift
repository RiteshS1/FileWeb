import Foundation

/// What a query would do, worked out but not done.
public struct Plan: Sendable {
    public var query: Query
    public var items: [FileItem] = []
    public var sources: [URL] = []
    public var destination: URL?
    public var destinationIsNew = false
    public var notes: [String] = []
    /// A folder sharing its name with the files asked for, in case the folder itself was meant.
    public var folderInstead: URL?
    /// Another kind sitting in the same place, offered but not included.
    public var alsoHere: (kind: FileKind, count: Int)?
    /// Folders to click instead, when a name did not quite match.
    public var choices: [URL] = []
    public var choosing: Slot?
    /// A new folder's name that needs a yes because similar ones exist.
    public var confirmNew: String?
    /// Why nothing can run yet.
    public var problem: String?
}

/// Which part of a request a folder answers.
public enum Slot: Equatable, Sendable {
    case from, to
    /// A folder being acted on, replacing what was typed (nil to add one).
    case item(String?)
}

public struct Engine: Sendable {
    public let library: Library
    /// Folders known by name, from `Library.folders()`.
    public var folders: [URL]

    public init(library: Library, folders: [URL]) {
        self.library = library
        self.folders = folders
    }

    // MARK: - Folders by name

    /// Best matches first. "proj cli" finds Projects/client.
    public func matches(_ phrase: String, inside parent: URL? = nil) -> [URL] {
        let wanted = phrase.lowercased().split { $0 == "/" || $0 == " " }.map(String.init)
        let whole = phrase.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !wanted.isEmpty else { return [] }
        var scored: [(URL, Int, Int)] = []
        for folder in folders {
            if let parent, !folder.path.hasPrefix(parent.path + "/") { continue }
            let name = folder.lastPathComponent.lowercased()
            let path = library.display(folder).lowercased()
            let parts = path.split(separator: "/").map(String.init)
            let score: Int
            if path == whole { score = 0 }
            else if name == whole { score = 1 }
            else if whole.contains("/") && path.hasSuffix("/" + whole) { score = 1 }
            else if Parser.singular(name) == Parser.singular(whole) { score = 2 }
            else if whole.count >= 3 && name.hasPrefix(whole) { score = 3 }
            else if wanted.count > 1 && Self.inOrder(wanted, parts) { score = 4 }
            else if whole.count >= 5 && Parser.distance(name, whole) == 1 { score = 5 }
            else { continue }
            scored.append((folder, score, parts.count))
        }
        return scored.sorted { ($0.1, $0.2, $0.0.path) < ($1.1, $1.2, $1.0.path) }.map(\.0)
    }

    /// Each typed word starts a later path component, the last one being the folder itself.
    private static func inOrder(_ wanted: [String], _ parts: [String]) -> Bool {
        var next = 0
        for (i, part) in parts.enumerated() where next < wanted.count {
            if part.hasPrefix(wanted[next]) && (next < wanted.count - 1 || i == parts.count - 1) { next += 1 }
        }
        return next == wanted.count
    }

    /// Only an exact or near-exact name counts when deciding whether a destination exists,
    /// so "logo" never silently lands in "logo-archive".
    private func existing(_ phrase: String, inside parent: URL?) -> URL? {
        let whole = phrase.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let found = matches(phrase, inside: parent).first { folder in
            let name = folder.lastPathComponent.lowercased()
            return name == whole || Parser.singular(name) == Parser.singular(whole)
                || library.display(folder).lowercased().hasSuffix(whole)
                // "proj cli": several partial words are specific enough.
                || (whole.contains(" ") && Self.inOrder(whole.split(separator: " ").map(String.init),
                                                         library.display(folder).lowercased().split(separator: "/").map(String.init)))
        }
        if let parent, let found, found.deletingLastPathComponent().path != parent.path { return nil }
        return found
    }

    static func clean(_ name: String) -> String? {
        var s = name.replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        return s.isEmpty ? nil : String(s.prefix(100))
    }

    /// The folder a destination means, creating nothing.
    public func resolve(_ target: Target, near base: URL) -> (url: URL, isNew: Bool)? {
        var parent: URL?
        if let name = target.parent {
            parent = matches(name).first ?? Self.clean(name).map { base.appendingPathComponent($0, isDirectory: true) }
        }
        switch target.place {
        case .folder(let url):
            return (url, !FileManager.default.fileExists(atPath: url.path))
        case .phrase(let phrase):
            if let found = existing(phrase, inside: parent) { return (found, false) }
            var parts = phrase.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { return nil }
            var url = parent ?? base
            // "projects/client" grows from the Projects folder wherever it is.
            if parent == nil, parts.count > 1, let head = existing(parts[0], inside: nil) {
                url = head
                parts.removeFirst()
            }
            for part in parts {
                guard let safe = Self.clean(part) else { return nil }
                url.appendPathComponent(safe, isDirectory: true)
            }
            return (url.standardizedFileURL, !FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: - Planning

    public func plan(_ query: Query, previous: [URL] = [], picks: [String: Int] = [:]) -> Plan {
        var plan = Plan(query: query)
        if let reason = query.unsupported {
            plan.problem = reason
            return plan
        }
        let desktop = library.home.appendingPathComponent("Desktop", isDirectory: true)
        let downloads = library.home.appendingPathComponent("Downloads", isDirectory: true)

        // Where to look.
        var named: URL?
        switch query.source {
        case .folder(let url): named = url
        case .phrase(let phrase):
            named = matches(phrase).first
            if named == nil {
                plan.problem = "There is no folder called “\(phrase)”."
                plan.choices = similar(to: phrase)
                plan.choosing = .from
                return plan
            }
        case nil: break
        }

        // "a logo folder inside screenshots" means organise what is in Screenshots.
        if named == nil, query.action == .move, let parent = query.destination?.parent {
            named = matches(parent).first
        }

        var deep = false
        var roots: [URL]
        if let named {
            roots = [named]
            // Searching looks all the way down; moving takes only what is loose.
            deep = query.action == .find || query.action == .open
        } else if query.action == .move {
            roots = [query.kinds == [.installer] ? downloads : desktop]
        } else {
            roots = library.everywhere
            deep = true
        }

        var found: [FileItem] = []
        if !query.folders.isEmpty {
            found = folderItems(query, within: named, picks: picks, plan: &plan)
            roots = Array(Set(found.map { $0.url.deletingLastPathComponent() }))
            if roots.isEmpty { roots = named.map { [$0] } ?? library.everywhere }
        } else if query.previous {
            found = previous.compactMap(library.item(at:))
            if found.isEmpty { plan.problem = "I don’t have a “them” yet. Say which files." }
            roots = Array(Set(found.map { $0.url.deletingLastPathComponent() }))
        } else {
            let everything = gather(roots, deep: deep, plan: &plan)
            found = everything.filter { matches($0, query, picks) }
            // "Gather screenshots" leaves recordings behind unless someone mentions them.
            let pairs: [FileKind: FileKind] = [.screenshot: .recording, .recording: .screenshot]
            if query.action == .move, query.kinds.count == 1, query.words.isEmpty,
               let other = query.kinds.first.flatMap({ pairs[$0] }) {
                var wanted = query
                wanted.kinds = [other]
                let count = everything.filter { matches($0, wanted, picks) }.count
                if count > 0 { plan.alsoHere = (other, count) }
            }
            // A typo must not dead-end a search. Only for looking: never for moving or trashing.
            if found.isEmpty && !query.words.isEmpty && (query.action == .find || query.action == .open) {
                found = everything.filter { matches($0, query, picks, typos: true) }
                if !found.isEmpty { plan.notes.append("No exact match, so these are close spellings.") }
            }
            // Nothing where we guessed: look further and say so.
            if found.isEmpty && named == nil && query.action == .move && query.narrows {
                let wider = gather(library.everywhere, deep: false, plan: &plan).filter { matches($0, query, picks) }
                if !wider.isEmpty {
                    found = wider
                    plan.notes.append("Nothing on the \(roots[0].lastPathComponent), so I looked in Downloads, Documents and more.")
                    roots = library.everywhere
                }
            }
        }
        plan.sources = roots

        for i in found.indices { found[i].picks = picks[found[i].url.path] ?? 0 }
        found = Self.sort(found, query.order ?? (query.action == .find ? .mostPicked : .newest))
        // With no order asked for, the best name match comes first.
        if query.order == nil && query.action == .find && !query.words.isEmpty {
            found = found.enumerated()
                .sorted { a, b in
                    let (x, y) = (Self.relevance(a.element, query.words), Self.relevance(b.element, query.words))
                    return x == y ? a.offset < b.offset : x > y
                }
                .map(\.element)
        }
        if let count = query.count { found = Array(found.prefix(count)) }

        // Where it goes.
        // Some things must stay put; say which and why.
        if query.action == .move || query.action == .trash {
            let rules = mover
            let refused = found.compactMap { item in rules.refusal(for: item.url).map { (item, $0) } }
            if let (item, reason) = refused.first {
                let kept = Set(refused.map(\.0.url))
                found.removeAll { kept.contains($0.url) }
                let why = "“\(item.name)” stays where it is. \(reason)"
                if found.isEmpty { plan.problem = why } else { plan.notes.append(why) }
            }
        }

        // Where it goes.
        if query.action == .move {
            if let target = query.destination {
                let base = named ?? (query.previous ? roots.first : nil) ?? desktop
                if let resolved = resolve(target, near: base) {
                    plan.destination = resolved.url
                    plan.destinationIsNew = resolved.isNew
                    checkDestination(resolved.url, named: named, found: &found, plan: &plan)
                } else {
                    plan.problem = "That folder name can’t be used."
                }
            } else if plan.problem == nil {
                plan.problem = "Where to? Pick a folder in To, or type “into …”."
            }
        }
        if query.action == .tag || query.action == .untag, query.newTags.isEmpty {
            plan.problem = "Which tag? Type “as …” or pick one."
        }
        if query.action == .tag, !found.isEmpty, !query.newTags.isEmpty,
           found.allSatisfy({ item in query.newTags.allSatisfy { tag in item.tags.contains { Parser.fold($0) == Parser.fold(tag) } } }) {
            plan.problem = found.count == 1 ? "It already has that tag." : "All \(found.count) already have that tag."
        }
        if query.action == .trash && !query.narrows {
            plan.problem = "Say which files before I move anything to the Trash."
        }
        if query.action == .move, query.folders.isEmpty, !query.previous, query.source == nil,
           query.kinds.count + query.words.count == 1 {
            let label = query.kinds.first?.label ?? query.words[0]
            let wanted = Parser.singular(Parser.fold(label))
            let target = plan.destination?.standardizedFileURL.path
            plan.folderInstead = matches(label).first { folder in
                Parser.singular(Parser.fold(folder.lastPathComponent)) == wanted
                    && !(target.map { ($0 + "/").hasPrefix(folder.path + "/") } ?? false)
                    && mover.refusal(for: folder) == nil
            }
        }
        plan.items = found
        return plan
    }

    /// Only used for its rules about what may move; it never writes from here.
    private var mover: Mover {
        Mover(home: library.home, journalURL: library.home.appendingPathComponent(".fileweb-unused"))
    }

    /// The folders a person named, as items.
    private func folderItems(_ query: Query, within: URL?, picks: [String: Int], plan: inout Plan) -> [FileItem] {
        var rest = query
        rest.kinds = [.folder]
        rest.words = []
        var result: [FileItem] = []
        for name in query.folders {
            let wanted = Parser.singular(Parser.fold(name))
            if name.hasPrefix("/") {
                if let item = library.item(at: URL(fileURLWithPath: name)), matches(item, rest, picks) { result.append(item) }
                continue
            }
            var hits = matches(name, inside: within).filter {
                Parser.singular(Parser.fold($0.lastPathComponent)) == wanted
                    || Parser.fold(library.display($0)).hasSuffix(Parser.fold(name))
            }
            if hits.isEmpty {
                plan.problem = "There is no folder called “\(name)”."
                plan.choices = similar(to: name)
                plan.choosing = .item(name)
                continue
            }
            // Changing the wrong one of two same-named folders is worse than asking.
            if query.action != .find && query.action != .open {
                let top = hits.map(\.pathComponents.count).min() ?? 0
                hits = hits.filter { $0.pathComponents.count == top }
                if hits.count > 1 {
                    let list = hits.prefix(3).map(library.display).joined(separator: ", ")
                    plan.problem = "There are \(hits.count) folders called “\(name)”: \(list). Type the path, like “\(library.display(hits[0])) folder”."
                    continue
                }
            }
            result += hits.compactMap(library.item(at:)).filter { matches($0, rest, picks) }
        }
        return result
    }

    /// Takes out what would not really move, and says why when nothing is left to do.
    private func checkDestination(_ destination: URL, named: URL?, found: inout [FileItem], plan: inout Plan) {
        let path = destination.standardizedFileURL.path
        let name = destination.lastPathComponent
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue {
            plan.problem = "“\(name)” is a file, so nothing can go inside it."
            return
        }
        if let reason = mover.refusal(forDestination: destination) {
            plan.problem = reason
            return
        }
        if plan.query.folders.isEmpty, named?.standardizedFileURL.path == path {
            plan.problem = "From and To are both “\(name)”, so there is nothing to move."
            found = []
            return
        }
        let inside = found.filter { $0.isFolder && (path == $0.url.path || path.hasPrefix($0.url.path + "/")) }
        let there = found.filter { $0.url.deletingLastPathComponent().path == path }
        let skipped = Set((inside + there).map(\.url))
        found.removeAll { skipped.contains($0.url) }
        var reasons: [String] = []
        if let folder = inside.first { reasons.append("“\(folder.name)” can’t go inside itself.") }
        if let file = there.first {
            reasons.append(there.count == 1 ? "“\(file.name)” is already in “\(name)”."
                           : "\(there.count) are already in “\(name)”.")
        }
        if found.isEmpty, !reasons.isEmpty { plan.problem = reasons.joined(separator: " ") }
        else { plan.notes += reasons }
        // A near miss must never quietly become a new folder.
        if plan.destinationIsNew && plan.problem == nil {
            let near = similar(to: name)
            if plan.query.existingOnly || (!near.isEmpty && !plan.query.allowNew) {
                plan.problem = "There is no folder called “\(name)” yet."
                plan.choices = near
                plan.choosing = .to
                if !plan.query.existingOnly { plan.confirmNew = name }
            }
        }
    }

    private func gather(_ roots: [URL], deep: Bool, plan: inout Plan) -> [FileItem] {
        var seen = Set<String>()
        var all: [FileItem] = []
        for root in roots {
            do {
                for item in try library.items(in: root, deep: deep) where seen.insert(item.url.path).inserted {
                    all.append(item)
                }
            } catch CocoaError.fileReadNoPermission {
                plan.notes.append("No access to \(library.display(root)). Allow it in System Settings › Privacy & Security › Files and Folders.")
            } catch {
                // A folder that isn't there simply has nothing in it.
            }
        }
        if all.count >= library.limit { plan.notes.append("Stopped at \(library.limit) items. Name a folder to narrow it.") }
        return all
    }

    /// Whole name, then start of name, then start of a word, then anywhere. Picks break near ties.
    static func relevance(_ item: FileItem, _ words: [String]) -> Int {
        let stem = Parser.fold((item.name as NSString).deletingPathExtension)
        let parts = stem.split { !$0.isLetter && !$0.isNumber }
        let score = words.map(Parser.fold).reduce(0) { total, word in
            if stem == word { return total + 8 }
            if stem.hasPrefix(word) { return total + 4 }
            if parts.contains(where: { $0.hasPrefix(word) }) { return total + 2 }
            return total + 1
        }
        return score * 4 + min(item.picks, 3)
    }

    /// One wrong, missing, extra or swapped letter in a word of four or more.
    static func nearly(_ word: String, in name: String) -> Bool {
        guard word.count >= 4 else { return false }
        return name.split { !$0.isLetter && !$0.isNumber }.contains { part in
            let part = String(part)
            let start = String(part.prefix(word.count))
            if Parser.distance(word, part) <= 1 || Parser.distance(word, start) <= 1 { return true }
            return part.count == word.count && part.sorted() == word.sorted()
                && zip(part, word).filter { $0 != $1 }.count == 2
        }
    }

    func matches(_ item: FileItem, _ q: Query, _ picks: [String: Int], typos: Bool = false) -> Bool {
        // Folders only when asked for, or found by name.
        if item.isFolder && !q.kinds.contains(.folder) && !(q.action == .find && (!q.words.isEmpty || !q.tags.isEmpty)) {
            return false
        }
        if !q.kinds.isEmpty && q.kinds.isDisjoint(with: item.kinds) { return false }
        let name = Parser.fold(item.name)
        let tags = item.tags.map(Parser.fold)
        for word in q.words.map(Parser.fold)
        where !name.contains(word) && !tags.contains(where: { $0.contains(word) }) && !(typos && Self.nearly(word, in: name)) {
            return false
        }
        for tag in q.tags where !tags.contains(Parser.fold(tag)) { return false }
        if let d = q.addedAfter, item.added < d { return false }
        if let d = q.addedBefore, item.added >= d { return false }
        if let d = q.modifiedAfter, item.modified < d { return false }
        if let d = q.usedAfter, (item.lastUsed ?? .distantPast) < d { return false }
        // Unused: neither opened nor added or changed since.
        if let d = q.unusedSince, max(item.lastUsed ?? .distantPast, item.added, item.modified) >= d { return false }
        if q.neverOpened && (item.lastUsed != nil || (picks[item.url.path] ?? 0) > 0) { return false }
        if let n = q.minSize, item.size < n { return false }
        if let n = q.maxSize, item.size > n { return false }
        return true
    }

    /// Folders spelled almost like `name`, or containing all its words. Nearest first.
    public func similar(to name: String) -> [URL] {
        func squash(_ s: String) -> String { Parser.fold(s).filter { $0.isLetter || $0.isNumber } }
        let typed = squash((name as NSString).lastPathComponent)
        guard typed.count >= 4 else { return [] }
        let parts = Parser.fold(name).split(separator: " ").map { Parser.singular(String($0)) }
        var scored: [(URL, Int)] = []
        for folder in folders {
            let other = squash(folder.lastPathComponent)
            // "2025" next to "2026" is a series, not a typo.
            if typed.filter({ !$0.isNumber }) == other.filter({ !$0.isNumber }), typed != other { continue }
            let distance = Parser.distance(typed, other)
            if distance <= (typed.count >= 6 ? 3 : 1) {
                scored.append((folder, distance))
            } else if parts.allSatisfy({ Parser.fold(folder.lastPathComponent).contains($0) }) {
                scored.append((folder, 4))
            }
        }
        return Array(scored.sorted { ($0.1, $0.0.pathComponents.count, $0.0.path) < ($1.1, $1.0.pathComponents.count, $1.0.path) }
            .map(\.0).prefix(3))
    }

    /// For the folder picker: every typed word somewhere in the path, a slip or two forgiven.
    public func search(_ text: String) -> [URL] {
        let words = Parser.fold(text).split { $0 == " " || $0 == "/" }.map(String.init)
        func order(_ list: [URL]) -> [URL] {
            list.sorted { ($0.pathComponents.count, $0.path.lowercased()) < ($1.pathComponents.count, $1.path.lowercased()) }
        }
        // Exact matches first, then the ones that need a letter forgiven.
        var exact: [URL] = [], close: [URL] = []
        for folder in folders {
            let path = Parser.fold(library.display(folder))
            if words.allSatisfy({ path.contains($0) }) { exact.append(folder) }
            else if words.allSatisfy({ path.contains($0) || Self.nearly($0, in: path) }) { close.append(folder) }
        }
        let result = order(exact) + order(close)
        return result + (text.isEmpty ? [] : similar(to: text).filter { !result.contains($0) })
    }

    public static func sort(_ items: [FileItem], _ order: Order) -> [FileItem] {
        func byName(_ a: FileItem, _ b: FileItem) -> Bool {
            let r = a.name.localizedStandardCompare(b.name)
            return r == .orderedSame ? a.url.path < b.url.path : r == .orderedAscending
        }
        return items.sorted { a, b in
            switch order {
            case .newest: return a.added == b.added ? byName(a, b) : a.added > b.added
            case .oldest: return a.added == b.added ? byName(a, b) : a.added < b.added
            case .largest: return a.size == b.size ? byName(a, b) : a.size > b.size
            case .mostPicked:
                if a.picks != b.picks { return a.picks > b.picks }
                let (x, y) = (a.lastUsed ?? a.added, b.lastUsed ?? b.added)
                return x == y ? byName(a, b) : x > y
            case .name: return byName(a, b)
            }
        }
    }
}
