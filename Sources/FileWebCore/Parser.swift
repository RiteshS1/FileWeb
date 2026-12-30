import Foundation

/// Turns a sentence into a `Query` with fixed rules. No AI, no network.
/// Words it has no rule for are searched for in names and tags, so it never dead-ends.
public struct Parser {
    public var now: Date
    public var calendar: Calendar

    public init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    private struct Token {
        var text: String
        var lower: String
        var quoted: Bool
    }

    static let verbs: [String: Action] = [
        "find": .find, "show": .find, "search": .find, "list": .find, "where": .find, "see": .find,
        "move": .move, "put": .move, "gather": .move, "collect": .move, "organize": .move,
        "organise": .move, "shift": .move, "send": .move, "create": .move, "make": .move,
        "tidy": .move, "clean": .move, "group": .move,
        "tag": .tag, "label": .tag, "sign": .tag, "untag": .untag,
        "delete": .trash, "trash": .trash, "remove": .trash, "bin": .trash, "erase": .trash,
        "open": .open, "launch": .open,
    ]
    /// "put X in Y" means Y is where it goes; "move X in downloads" is read as where X is.
    static let placingVerbs: Set<String> = ["put", "gather", "collect", "group", "create", "make", "shift", "send"]
    static let markers: Set<String> = ["to", "into", "from", "in", "inside", "under", "on", "within"]
    static let fillers: Set<String> = [
        "the", "a", "an", "my", "all", "of", "with", "and", "then", "also", "please", "hey", "can", "you",
        "i", "want", "need", "me", "that", "which", "are", "is", "was", "do", "does", "for", "some",
        "file", "files", "item", "items", "stuff", "things", "scattered", "together", "up", "out",
        "new", "separate", "folder", "named", "called", "there", "these", "those", "them", "it",
        "one", "ones", "downloaded", "added", "saved", "only", "just", "any",
    ]
    static let standardFolders: Set<String> = ["desktop", "downloads", "documents", "pictures", "movies", "music"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                         "september", "october", "november", "december"]

    public func parse(_ input: String) -> Query {
        var tokens = Self.tokenize(input)
        var q = Query()
        guard !tokens.isEmpty else { return q }
        if let reason = unsupported(tokens) {
            q.unsupported = reason
            return q
        }

        takeTags(&tokens, &q)
        takeSizes(&tokens, &q)
        takeTimes(&tokens, &q)
        takeOrder(&tokens, &q)
        let verb = takeAction(&tokens, &q)
        takeNewTags(&tokens, &q)
        takePlaces(&tokens, verb: verb, &q)
        takeFolderItems(&tokens, &q)
        takeSubject(tokens, &q)
        return q
    }

    // MARK: - Steps

    static let folderTypos: Set<String> = [
        "folfer", "foler", "foldr", "fodler", "floder", "fokder", "foldet", "folser", "flder", "folde", "fodler",
    ].reduce(into: []) { $0.insert($1) }
    /// Words that point at a folder already there.
    static let pointing: Set<String> = ["current", "existing", "same", "present"]

    private static func tokenize(_ input: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var quoted = false
        func flush(_ wasQuoted: Bool) {
            var text = current
            current = ""
            if !wasQuoted { text = text.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:")) }
            // A slip in "folder" must not become part of a folder's name.
            if !wasQuoted && folderTypos.contains(text.lowercased()) { text = "folder" }
            if !text.isEmpty { tokens.append(Token(text: text, lower: text.lowercased(), quoted: wasQuoted)) }
        }
        for c in input {
            if c == "\"" || c == "“" || c == "”" {
                flush(quoted)
                quoted.toggle()
            } else if c.isWhitespace && !quoted {
                flush(false)
            } else {
                current.append(c)
            }
        }
        flush(quoted)
        return tokens
    }

    private func word(_ tokens: [Token], _ i: Int) -> String {
        tokens.indices.contains(i) && !tokens[i].quoted ? tokens[i].lower : ""
    }

    /// Requests that would otherwise be read as a search for the verb itself.
    private func unsupported(_ tokens: [Token]) -> String? {
        let polite: Set<String> = ["please", "can", "you", "hey", "i", "want", "need", "to"]
        let words = tokens.indices.map { word(tokens, $0) }.drop { polite.contains($0) }
        guard let first = words.first else { return nil }
        let next = words.dropFirst().first ?? ""
        if words.contains("permanently") || words.contains("forever") {
            return "FileWeb never deletes for good. It can move files to the Trash, where you can still get them back."
        }
        if first == "empty" && words.contains(where: { ["trash", "bin"].contains($0) }) {
            return "FileWeb doesn’t empty the Trash. Do that in Finder when you are sure."
        }
        // A lone word, or "copy of …", is more likely part of a file's name.
        guard !next.isEmpty, next != "of" else { return nil }
        switch first {
        case "rename": return "FileWeb can’t rename yet. In Finder, select the file and press Return."
        case "copy", "duplicate": return "FileWeb moves files but doesn’t copy them. Use Finder for a copy."
        case "compress", "unzip": return "FileWeb can’t compress or unzip. Right-click the file in Finder."
        case "print", "email", "upload", "convert":
            return "FileWeb can’t \(first) files. It can find, move, tag, open and trash them."
        default: return nil
        }
    }

    /// `#college`, `tag:college`, `tagged college`, `with tag college`.
    private func takeTags(_ tokens: inout [Token], _ q: inout Query) {
        var i = 0
        while i < tokens.count {
            let w = word(tokens, i)
            if w.hasPrefix("#"), w.count > 1 {
                q.tags.append(String(tokens[i].text.dropFirst()))
                tokens.remove(at: i)
            } else if w.hasPrefix("tag:"), w.count > 4 {
                q.tags.append(String(tokens[i].text.dropFirst(4)))
                tokens.remove(at: i)
            } else if (w == "tagged" || w == "signed") && i + 1 < tokens.count && word(tokens, i + 1) != "as" {
                q.tags.append(tokens[i + 1].text)
                tokens.removeSubrange(i...(i + 1))
            } else if w == "with" && word(tokens, i + 1) == "tag" && i + 2 < tokens.count {
                q.tags.append(tokens[i + 2].text)
                tokens.removeSubrange(i...(i + 2))
            } else {
                i += 1
            }
        }
    }

    private static func bytes(_ number: String, _ unit: String) -> Int64? {
        guard let n = Double(number), n >= 0, n < 1_000_000 else { return nil }
        let scale: Double
        switch unit {
        case "kb", "k": scale = 1_000
        case "mb", "m", "mbs": scale = 1_000_000
        case "gb", "g", "gbs": scale = 1_000_000_000
        default: return nil
        }
        return Int64(n * scale)
    }

    private func takeSizes(_ tokens: inout [Token], _ q: inout Query) {
        let bigger: Set<String> = ["bigger", "larger", "over", "above", "more", "heavier"]
        let smaller: Set<String> = ["smaller", "under", "below", "less", "lighter"]
        var i = 0
        while i < tokens.count {
            let w = word(tokens, i)
            guard bigger.contains(w) || smaller.contains(w) else { i += 1; continue }
            var j = i + 1
            if word(tokens, j) == "than" { j += 1 }
            let first = word(tokens, j)
            let digits = first.prefix { $0.isNumber || $0 == "." }
            var unit = String(first.dropFirst(digits.count))
            var end = j
            if unit.isEmpty { unit = word(tokens, j + 1); end = j + 1 }
            guard !digits.isEmpty, let size = Self.bytes(String(digits), unit) else { i += 1; continue }
            if bigger.contains(w) { q.minSize = size } else { q.maxSize = size }
            tokens.removeSubrange(i...end)
        }
    }

    private func ago(_ n: Int, _ unit: String) -> Date? {
        let parts: [String: (Calendar.Component, Int)] = [
            "day": (.day, 1), "days": (.day, 1), "week": (.day, 7), "weeks": (.day, 7),
            "month": (.month, 1), "months": (.month, 1), "year": (.year, 1), "years": (.year, 1),
        ]
        guard let (component, factor) = parts[unit], n > 0, n < 10_000 else { return nil }
        return calendar.date(byAdding: component, value: -n * factor, to: now)
    }

    /// A named period starting at `i`, and how many words it took.
    private func window(_ tokens: [Token], _ i: Int) -> (from: Date, to: Date?, length: Int)? {
        let w = word(tokens, i), next = word(tokens, i + 1)
        let today = calendar.startOfDay(for: now)
        func start(_ unit: Calendar.Component) -> Date { calendar.dateInterval(of: unit, for: now)?.start ?? today }
        if w == "today" { return (today, nil, 1) }
        if w == "yesterday", let d = calendar.date(byAdding: .day, value: -1, to: today) { return (d, today, 1) }
        let units: [String: Calendar.Component] = ["week": .weekOfYear, "month": .month, "year": .year]
        if w == "this", let unit = units[next] { return (start(unit), nil, 2) }
        if w == "last" || w == "past" {
            if let unit = units[next], let from = calendar.date(byAdding: unit, value: -1, to: start(unit)) {
                return (from, start(unit), 2)
            }
            if let n = Int(next), let from = ago(n, word(tokens, i + 2)) { return (from, nil, 3) }
        }
        if let index = Self.months.firstIndex(where: { $0 == w || (w.count >= 3 && w != "mar" && $0.hasPrefix(w)) }) {
            var parts = DateComponents()
            parts.month = index + 1
            parts.day = 1
            let explicit = Int(next).flatMap { (1990...2200).contains($0) ? $0 : nil }
            parts.year = explicit ?? calendar.component(.year, from: now)
            guard var from = calendar.date(from: parts) else { return nil }
            // "from october" said in March means last October.
            if explicit == nil && from > now { from = calendar.date(byAdding: .year, value: -1, to: from) ?? from }
            return (from, calendar.date(byAdding: .month, value: 1, to: from), explicit == nil ? 1 : 2)
        }
        return nil
    }

    private func takeTimes(_ tokens: inout [Token], _ q: inout Query) {
        let addedWords: Set<String> = ["added", "downloaded", "created", "saved"]
        let modifiedWords: Set<String> = ["modified", "edited", "changed"]
        let usedWords: Set<String> = ["opened", "used"]
        var i = 0
        while i < tokens.count {
            let w = word(tokens, i), next = word(tokens, i + 1)

            if (w == "older" || w == "newer") && next == "than",
               let n = Int(word(tokens, i + 2)), let date = ago(n, word(tokens, i + 3)) {
                if w == "older" { q.addedBefore = date } else { q.addedAfter = date }
                tokens.removeSubrange(i...(i + 3))
                continue
            }
            if w == "never" && usedWords.contains(next) {
                q.neverOpened = true
                tokens.removeSubrange(i...(i + 1))
                continue
            }
            // "unused", "not opened in 3 months", "haven't used for a year".
            let negated = ["not", "haven't", "havent", "don't", "dont"].contains(w)
            if w == "unused" || w == "untouched" || (negated && usedWords.union(["use", "open"]).contains(next)) {
                var j = w == "unused" || w == "untouched" ? i + 1 : i + 2
                if ["in", "for", "since"].contains(word(tokens, j)) { j += 1 }
                if ["the", "a"].contains(word(tokens, j)) { j += 1 }
                if ["last", "past"].contains(word(tokens, j)) { j += 1 }
                var date = ago(90, "days")
                if let n = Int(word(tokens, j)), let d = ago(n, word(tokens, j + 1)) {
                    date = d
                    j += 2
                } else if let d = ago(1, word(tokens, j)) {
                    date = d
                    j += 1
                }
                q.unusedSince = date
                tokens.removeSubrange(i..<min(j, tokens.count))
                continue
            }

            var j = i
            var field = 0
            var said = false
            if addedWords.contains(w) { j += 1; said = true }
            else if modifiedWords.contains(w) { field = 1; j += 1; said = true }
            else if usedWords.contains(w) { field = 2; j += 1; said = true }
            if ["in", "from", "since", "during"].contains(word(tokens, j)) { j += 1; said = true }
            if word(tokens, j) == "the" { j += 1 }
            // A bare month is more likely part of a name ("Sept resume").
            let isMonth = Self.months.contains { $0.hasPrefix(word(tokens, j)) && word(tokens, j).count >= 3 }
            if let found = window(tokens, j), said || !isMonth {
                switch field {
                case 1: q.modifiedAfter = found.from
                case 2: q.usedAfter = found.from
                default:
                    q.addedAfter = found.from
                    q.addedBefore = found.to
                }
                tokens.removeSubrange(i..<(j + found.length))
                continue
            }
            if w == "recently" || w == "recent" {
                if usedWords.contains(next) {
                    q.usedAfter = ago(7, "days")
                    tokens.removeSubrange(i...(i + 1))
                } else {
                    q.addedAfter = ago(7, "days")
                    tokens.remove(at: i)
                }
                continue
            }
            i += 1
        }
    }

    private func takeOrder(_ tokens: inout [Token], _ q: inout Query) {
        let orders: [String: Order] = [
            "newest": .newest, "latest": .newest, "oldest": .oldest, "biggest": .largest, "largest": .largest,
            "heaviest": .largest, "frequent": .mostPicked, "favourite": .mostPicked, "favorite": .mostPicked,
            "favourites": .mostPicked, "favorites": .mostPicked,
        ]
        var i = 0
        while i < tokens.count {
            let w = word(tokens, i), next = word(tokens, i + 1)
            if ["most", "frequently", "often"].contains(w) && ["used", "picked", "opened"].contains(next) {
                q.order = .mostPicked
                tokens.removeSubrange(i...(i + 1))
                if i > 0 && word(tokens, i - 1) == "most" { tokens.remove(at: i - 1); i -= 1 }
            } else if let order = orders[w] {
                q.order = order
                var end = i
                if let n = Int(next), n > 0 { q.count = n; end = i + 1 }
                else if let n = Int(word(tokens, i - 1)), n > 0, i > 0 { q.count = n; tokens.remove(at: i - 1); i -= 1; end = i }
                tokens.removeSubrange(i...end)
            } else {
                i += 1
            }
        }
    }

    private func takeAction(_ tokens: inout [Token], _ q: inout Query) -> String? {
        // "remove tag x from …" is about tags, not the Trash.
        for i in tokens.indices where ["remove", "delete"].contains(word(tokens, i)) && ["tag", "tags"].contains(word(tokens, i + 1)) {
            q.action = .untag
            tokens.removeSubrange(i...(i + 1))
            return "untag"
        }
        for i in tokens.indices where word(tokens, i) == "add" && word(tokens, i + 1) == "tag" {
            q.action = .tag
            tokens.removeSubrange(i...(i + 1))
            return "add tag"
        }
        var verb: String?
        var i = 0
        while i < tokens.count {
            let w = word(tokens, i)
            // "where is …", "show me …": only the first verb, and later "and move" style verbs.
            if let action = Self.verbs[w], verb == nil || word(tokens, i - 1) == "and" || word(tokens, i - 1) == "then" {
                // "create a folder … and move them": moving wins over creating.
                q.action = action
                verb = w == "move" && verb.map(Self.placingVerbs.contains) == true ? verb : w
                tokens.remove(at: i)
                continue
            }
            i += 1
        }
        return verb
    }

    /// The words after "as" (tag), or after "add tag".
    private func takeNewTags(_ tokens: inout [Token], _ q: inout Query) {
        guard q.action == .tag || q.action == .untag else { return }
        func split(_ slice: ArraySlice<Token>) -> [String] {
            slice.filter { !["and", "tag", "tags"].contains($0.lower) }
                .flatMap { $0.text.split(separator: ",").map(String.init) }
        }
        if let i = tokens.indices.first(where: { ["as", "with"].contains(word(tokens, $0)) }) {
            q.newTags = split(tokens[(i + 1)...])
            tokens.removeSubrange(i...)
        } else if let i = tokens.indices.first(where: { ["to", "from"].contains(word(tokens, $0)) }), i > 0 {
            // "add tag college to pdfs" / "remove tag college from them".
            q.newTags = split(tokens[..<i])
            tokens.removeSubrange(...i)
        } else if !q.tags.isEmpty {
            q.newTags = q.tags
            q.tags = []
        }
        if q.action == .untag { q.tags += q.newTags.filter { !q.tags.contains($0) } }
    }

    private func takePlaces(_ tokens: inout [Token], verb: String?, _ q: inout Query) {
        struct Phrase {
            var marker: String
            var words: [Token]
            var saidFolder: Bool
        }
        var subject: [Token] = []
        var phrases: [Phrase] = []
        var closed = false
        for (index, token) in tokens.enumerated() {
            let w = token.quoted ? "" : token.lower
            let endings: Set<String> = ["them", "there", "it", "these", "those", "all", "together"]
            let naming = phrases.last.map { ["to", "into"].contains($0.marker) && !$0.words.isEmpty } ?? false
            if Self.markers.contains(w) && !(w == "to" && naming && !closed) {
                phrases.append(Phrase(marker: w, words: [], saidFolder: false))
                closed = false
            } else if phrases.isEmpty {
                subject.append(token)
            } else if ["folder", "named", "called"].contains(w) {
                phrases[phrases.count - 1].saidFolder = true
            } else if ["a", "an", "the", "my", "new", "separate", "this"].contains(w)
                        && phrases[phrases.count - 1].words.isEmpty && token.text == w {
                // Capitalised, as in "My Shots", it is part of the name.
                continue
            } else if closed || endings.contains(w)
                        || (w == "and" && (index + 1 == tokens.count || endings.contains(word(tokens, index + 1)))) {
                // Back to talking about the files ("… and move them there").
                closed = true
                subject.append(token)
            } else {
                phrases[phrases.count - 1].words.append(token)
            }
        }

        // "create a logo folder inside screenshots": the name sits before the marker.
        let creating = verb == "create" || verb == "make"
        let named = phrases.contains { ["to", "into", "in"].contains($0.marker) && !$0.words.isEmpty }
        if let f = subject.firstIndex(where: { !$0.quoted && $0.lower == "folder" }), creating || !named {
            var name: [Token] = []
            var after = f + 1
            if after < subject.count, ["named", "called"].contains(subject[after].lower) {
                after += 1
                name = Array(subject[after...].prefix { !["and", "them", "there"].contains($0.lower) })
                subject.removeSubrange(f..<(after + name.count))
            } else if q.action == .move, creating {
                var start = f
                while start > 0, !Self.fillers.contains(subject[start - 1].lower) { start -= 1 }
                name = Array(subject[start..<f])
                subject.removeSubrange(start...f)
            }
            if !name.isEmpty {
                phrases.insert(Phrase(marker: "into", words: name, saidFolder: true), at: 0)
            }
        }

        let hasTo = phrases.contains { ["to", "into"].contains($0.marker) && !$0.words.isEmpty }
        let refersBack = subject.contains { ["them", "these", "those", "it"].contains($0.lower) }
        let moving = q.action == .move
        var parent: String?
        let toIndex = phrases.lastIndex { ["to", "into"].contains($0.marker) && !$0.words.isEmpty }
        for (index, phrase) in phrases.enumerated() where !phrase.words.isEmpty {
            var words = phrase.words
            while words.count > 1, !words[0].quoted, Self.pointing.contains(words[0].lower) {
                words.removeFirst()
                q.existingOnly = true
            }
            let text = words.map(\.text).joined(separator: " ")
            let isStandard = Self.standardFolders.contains(text.lowercased())
            switch phrase.marker {
            case "to" where moving, "into" where moving:
                if q.destination == nil { q.destination = Target(.phrase(text)) }
            case "from", "on":
                q.source = .phrase(text)
            case "inside", "under", "within":
                // "move everything inside X into Y": said before the destination, X is where from.
                if moving && !(toIndex.map { index < $0 } ?? false) { parent = text } else { q.source = .phrase(text) }
            case "in":
                let places = moving && !hasTo && q.destination == nil
                    && (phrase.saidFolder || refersBack || verb.map(Self.placingVerbs.contains) == true || !isStandard)
                if places {
                    q.destination = Target(.phrase(text))
                } else if moving && q.destination != nil {
                    parent = text
                } else {
                    q.source = .phrase(text)
                }
            default:
                subject.append(contentsOf: phrase.words)
            }
        }
        if let parent {
            if q.destination != nil { q.destination?.parent = parent }
            else { q.destination = Target(.phrase(parent)) }
        }
        // "to the trash" is the Trash, not a new folder called "trash".
        let bins: Set<String> = ["trash", "bin", "recycle bin"]
        if moving, case .phrase(let text) = q.destination?.place, bins.contains(text.lowercased()) {
            q.action = .trash
            q.destination = nil
        }
        if case .phrase(let text) = q.source, bins.contains(text.lowercased()) {
            q.unsupported = "FileWeb doesn’t look inside the Trash. Open it in Finder to put things back."
        }
        tokens = subject
    }

    /// "the screen recordings folder" is that folder; "files of the … folder" is what is in it.
    private func takeFolderItems(_ tokens: inout [Token], _ q: inout Query) {
        let nouns: Set<String> = ["folder", "directory", "dir"]
        let edges: Set<String> = [
            "the", "a", "an", "my", "this", "that", "whole", "entire", "all", "of", "and", "me", "i",
            "please", "hey", "can", "you", "want", "need", "just", "also", "then",
            "current", "existing", "same", "present",
        ]
        let holding: Set<String> = ["file", "files", "content", "contents", "everything", "all", "items", "stuff"]
        var i = 0
        while i < tokens.count {
            guard nouns.contains(word(tokens, i)) else { i += 1; continue }
            var start = i
            while start > 0, tokens[start - 1].quoted || !edges.union(holding).contains(word(tokens, start - 1)) {
                start -= 1
            }
            var end = i + 1
            var name = Array(tokens[start..<i])
            if name.isEmpty {
                // "folder projects", "the folder called Old Shots".
                if ["named", "called"].contains(word(tokens, end)) { end += 1 }
                let after = end
                while end < tokens.count, tokens[end].quoted || !["and", "them", "there"].contains(word(tokens, end)) {
                    end += 1
                }
                name = Array(tokens[after..<end])
            }
            guard !name.isEmpty else { i += 1; continue }
            let text = name.map(\.text).joined(separator: " ")
            var k = start - 1
            while k >= 0 && ["the", "my", "this", "that"].contains(word(tokens, k)) { k -= 1 }
            let inside = word(tokens, k) == "of" && (0..<k).contains { holding.contains(word(tokens, $0)) }
            if inside {
                q.source = .phrase(text)
                q.everything = true
                start = k
            } else {
                q.folders.append(text)
            }
            tokens.removeSubrange(start..<end)
            i = start
        }
    }

    /// What is left says which files.
    private func takeSubject(_ tokens: [Token], _ q: inout Query) {
        var rest: [Token] = []
        var i = 0
        var refersBack = false
        while i < tokens.count {
            let w = word(tokens, i)
            if w == "screen" && ["shot", "shots"].contains(word(tokens, i + 1)) {
                q.kinds.insert(.screenshot); i += 2; continue
            }
            if w == "screen" && ["recording", "recordings"].contains(word(tokens, i + 1)) {
                q.kinds.insert(.recording); i += 2; continue
            }
            if ["them", "these", "those", "it"].contains(w) { refersBack = true }
            if ["all", "everything"].contains(w) { q.everything = true }
            if tokens[i].quoted {
                q.words.append(tokens[i].lower)
            } else if let kind = Self.kind(w) {
                q.kinds.insert(kind)
            } else if !Self.fillers.contains(w) && w != "everything" && !Self.isPartialVerb(w, alone: tokens.count == 1) {
                rest.append(tokens[i])
            }
            i += 1
        }
        q.words += rest.map { Self.singular($0.lower) }
        q.previous = refersBack && q.kinds.isEmpty && q.words.isEmpty
    }

    static func isPartialVerb(_ word: String, alone: Bool) -> Bool {
        alone && word.count >= 2 && ["move", "gather", "find", "show", "trash"].contains { $0.hasPrefix(word) }
    }

    /// One spelling for comparing: case, accents and the odd spaces macOS puts in names
    /// ("10.40.24\u{202F}PM") don't count.
    static func fold(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .map { $0.isWhitespace ? " " : $0 })
    }

    static func singular(_ word: String) -> String {
        guard word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.contains(".") else { return word }
        return String(word.dropLast())
    }

    static func kind(_ word: String) -> FileKind? {
        if let exact = FileKind.allCases.first(where: { $0.words.contains(word) }) { return exact }
        // Small typos, only on long words so real names are left alone.
        guard word.count >= 7 else { return nil }
        return FileKind.allCases.first { kind in kind.words.contains { $0.count >= 7 && distance(word, $0) == 1 } }
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }
}
