import AppKit
import FileWebCore
import QuickLookThumbnailing

enum AnimationStyle: String, CaseIterable {
    case full, short, off
    var title: String { rawValue.capitalized }
    var speed: Float { self == .short ? 2 : 1 }
}

struct Outcome {
    var headline: String
    var failures: [Failure] = []
    var folder: URL?
    var canUndo = false
    /// Files that "them" now means.
    var files: [URL] = []
}

struct Suggestion: Identifiable {
    var title: String
    var command: String
    var id: String { command }

    /// Looks at what is loose right now, so every line has something to act on.
    static func current(library: Library) -> [Suggestion] {
        func loose(_ folder: String) -> [FileItem] {
            (try? library.items(in: library.home.appendingPathComponent(folder), deep: false)) ?? []
        }
        let desktop = loose("Desktop"), downloads = loose("Downloads")
        var found: [Suggestion] = []
        func offer(_ n: Int, _ one: String, _ many: String, _ command: String) {
            if n > 0 { found.append(Suggestion(title: "\(n) \(n == 1 ? one : many)", command: command)) }
        }
        offer(desktop.filter { $0.kinds.contains(.screenshot) }.count, "loose screenshot on your Desktop", "loose screenshots on your Desktop",
              "gather screenshots into Screenshots")
        offer(desktop.filter { $0.kinds.contains(.recording) }.count, "screen recording on your Desktop", "screen recordings on your Desktop",
              "move screen recordings into Recordings")
        offer(downloads.filter { $0.kinds.contains(.installer) }.count, "installer in Downloads", "installers in Downloads",
              "find installers in downloads")
        let cutoff = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()
        offer(downloads.filter { !$0.isFolder && max($0.lastUsed ?? .distantPast, $0.added, $0.modified) < cutoff }.count,
              "download untouched for 6 months", "downloads untouched for 6 months", "unused in downloads not used in 6 months")
        return found
    }
}

final class Model: ObservableObject {
    enum Stage { case welcome, browse, done, history }

    let library: Library
    /// True when FILEWEB_HOME points at a practice folder instead of your real one.
    let practice: Bool
    private(set) var mover: Mover
    private let memoryURL: URL
    private(set) var memory: Memory
    private var folders: [URL] = []
    private let queue = DispatchQueue(label: "fileweb.search", qos: .userInitiated)
    private var generation = 0

    @Published var stage: Stage
    @Published var text = "" { didSet { if text != oldValue { typed() } } }
    /// Parsed from `text`; the slot menus edit it directly.
    @Published var query = Query()
    @Published var plan: Plan?
    @Published var searching = false
    @Published var cursor = 0
    @Published var listFocused = false
    @Published var excluded: Set<URL> = []
    @Published var outcome: Outcome?
    /// True while the web plays: only the bar stays on screen.
    @Published var playing = false
    @Published var focusRequests = 0
    @Published var thumbnails: [URL: NSImage] = [:]
    @Published var frequent: [FileItem] = []
    /// Newest first.
    @Published var log: [Journal] = []
    @Published var logMessage: String?
    /// Commands that would do something right now.
    @Published var suggestions: [Suggestion] = []
    @Published var realPositions = UserDefaults.standard.bool(forKey: "realPositions") {
        didSet { UserDefaults.standard.set(realPositions, forKey: "realPositions") }
    }

    /// The folder picker, when open.
    @Published var picking: Slot?
    @Published var pickerText = "" { didSet { pickerCursor = 0 } }
    @Published var pickerCursor = 0

    var pickerResults: [URL] {
        Array(Engine(library: library, folders: folders).search(pickerText).prefix(60))
    }

    func pick(_ slot: Slot) {
        pickerText = ""
        picking = slot
    }

    func closePicker() {
        picking = nil
        focusRequests += 1
    }

    func choose(_ folder: URL, for slot: Slot) {
        edit { q in
            switch slot {
            case .from:
                q.source = .folder(folder)
                q.previous = false
            case .to:
                q.destination = Target(.folder(folder))
            case .item(let typed):
                if let typed { q.folders.removeAll { $0 == typed } }
                if !q.folders.contains(folder.path) { q.folders.append(folder.path) }
                q.kinds = []
                q.words = []
            }
        }
        if picking != nil { closePicker() }
    }

    /// What "them" refers to.
    private(set) var previous: [URL] = []
    private var requested: Set<URL> = []

    var onboarded: Bool { practice || UserDefaults.standard.bool(forKey: "onboarded") }

    /// For test runs, so they never change your saved setting.
    var styleOverride: AnimationStyle?

    var animationStyle: AnimationStyle {
        get { styleOverride ?? AnimationStyle(rawValue: UserDefaults.standard.string(forKey: "animation") ?? "") ?? .full }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "animation") }
    }

    init() {
        let override = ProcessInfo.processInfo.environment["FILEWEB_HOME"]
        practice = override != nil
        let home = override.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        library = Library(home: home)
        let support = override != nil ? home.appendingPathComponent(".fileweb")
            : home.appendingPathComponent("Library/Application Support/FileWeb")
        mover = Mover(home: home, journalURL: support.appendingPathComponent("history.json"))
        memoryURL = support.appendingPathComponent("memory.json")
        memory = Memory.load(from: memoryURL)
        stage = .welcome
        if onboarded { stage = .browse }
    }

    var items: [FileItem] { plan?.items ?? [] }
    /// With nothing saying which files, nothing is ticked until you tick it.
    private var startsTicked: Bool { query.narrows || query.everything || query.action == .find }
    func isTicked(_ url: URL) -> Bool { startsTicked != excluded.contains(url) }
    var chosen: [URL] { items.map(\.url).filter(isTicked) }
    var canUndo: Bool { mover.latest != nil }
    var undoTitle: String { mover.latest.map { "Undo: \($0.title)" } ?? "Undo" }
    var knownTags: [String] {
        Array(Set(memory.tags + items.flatMap(\.tags))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Called each time the bar opens.
    func open() {
        outcome = nil
        picking = nil
        text = ""
        query = Query()
        plan = nil
        excluded = []
        cursor = 0
        listFocused = false
        guard onboarded else { return }
        stage = .browse
        let library = library, picks = memory.picks
        queue.async { [weak self] in
            let folders = library.folders()
            let top = picks.sorted { $0.value > $1.value }.prefix(30)
            var frequent = top.compactMap { library.item(at: URL(fileURLWithPath: $0.key)) }
            if frequent.count < 6 {
                let recent = library.everywhere.prefix(2).flatMap { (try? library.items(in: $0, deep: false)) ?? [] }
                let known = Set(frequent.map(\.url))
                frequent += Engine.sort(recent.filter { !known.contains($0.url) && !$0.isFolder }, .newest)
            }
            let shown = Array(frequent.prefix(4))
            let suggestions = Suggestion.current(library: library)
            DispatchQueue.main.async {
                self?.folders = folders
                self?.frequent = shown
                self?.suggestions = suggestions
                self?.replan()
            }
        }
    }

    func start(_ example: String) {
        UserDefaults.standard.set(true, forKey: "onboarded")
        open()
        text = example
    }

    private func typed() {
        guard stage != .welcome else { return }
        picking = nil
        if ["history", "log"].contains(text.trimmingCharacters(in: .whitespaces).lowercased()) {
            showHistory()
            return
        }
        if stage == .history { stage = .browse }
        if stage == .done {
            if text.isEmpty { return }
            stage = .browse
        }
        query = Parser().parse(text)
        excluded = []
        cursor = 0
        listFocused = false
        replan()
    }

    // MARK: - History

    func showHistory() {
        guard stage != .welcome else { return }
        log = mover.history.reversed()
        logMessage = nil
        stage = .history
    }

    func closeHistory() {
        stage = .browse
        if !text.isEmpty { text = "" }
        focusRequests += 1
    }

    func undoFromLog(_ journal: Journal) {
        do {
            let report = try mover.undo(journal.id)
            logMessage = "\(count(report.done)) put back"
                + (report.failures.first.map { ". \(report.failures.count) could not be: \($0.name), \($0.reason)" } ?? "")
        } catch {
            logMessage = error.localizedDescription
        }
        log = mover.history.reversed()
    }

    /// Selects what that action left behind, wherever it still exists.
    func reveal(_ journal: Journal) {
        let files = journal.entries.map { URL(fileURLWithPath: $0.to) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty { logMessage = "Those files are no longer where FileWeb left them." }
        else { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    /// A slot menu changed something.
    func edit(_ change: (inout Query) -> Void) {
        change(&query)
        excluded = []
        cursor = 0
        replan()
    }

    func replan() {
        generation += 1
        let wanted = generation
        guard query != Query() else {
            plan = nil
            searching = false
            return
        }
        searching = true
        let engine = Engine(library: library, folders: folders)
        let query = query, previous = previous, picks = memory.picks
        queue.async { [weak self] in
            // Skip work that typing has already overtaken.
            guard let self, DispatchQueue.main.sync(execute: { self.generation }) == wanted else { return }
            let plan = engine.plan(query, previous: previous, picks: picks)
            DispatchQueue.main.async {
                guard self.generation == wanted else { return }
                self.plan = plan
                self.searching = false
                self.cursor = min(self.cursor, max(plan.items.count - 1, 0))
                plan.items.prefix(300).forEach { self.thumbnail(for: $0.url) }
            }
        }
    }

    /// Folders to offer in From and To.
    func folderChoices(_ phrase: String?) -> [URL] {
        let engine = Engine(library: library, folders: folders)
        var result = phrase.map { Array(engine.matches($0).prefix(5)) } ?? []
        for url in folders.filter({ $0.deletingLastPathComponent().path == library.home.path }) where !result.contains(url) {
            result.append(url)
        }
        return result
    }

    var allFolders: [URL] { folders }

    func moveCursor(_ step: Int) {
        guard !items.isEmpty else { return }
        cursor = listFocused ? min(max(cursor + step, 0), items.count - 1) : min(cursor, items.count - 1)
        listFocused = true
    }

    func toggle(_ file: URL) {
        if excluded.remove(file) == nil { excluded.insert(file) }
    }

    func toggleAll() {
        let all = Set(items.map(\.url))
        let tick = chosen.count < all.count
        excluded = tick == startsTicked ? [] : all
    }

    func thumbnail(for file: URL) {
        guard requested.insert(file).inserted else { return }
        let request = QLThumbnailGenerator.Request(
            fileAt: file, size: CGSize(width: 80, height: 80), scale: 2, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] result, _ in
            guard let image = result?.nsImage else { return }
            DispatchQueue.main.async { self?.thumbnails[file] = image }
        }
    }

    // MARK: - Actions

    func openFiles(_ files: [URL], reveal: Bool) {
        guard !files.isEmpty else { return }
        if reveal {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        } else {
            files.prefix(10).forEach { NSWorkspace.shared.open($0) }
        }
        memory.picked(files)
        memory.save(to: memoryURL)
        previous = files
    }

    func move(_ files: [URL], into folder: URL) {
        perform { [self] in
            let report = try mover.move(files, into: folder)
            for entry in mover.latest?.entries ?? [] where !report.done.isEmpty {
                memory.moved(URL(fileURLWithPath: entry.from), to: URL(fileURLWithPath: entry.to))
            }
            memory.picked(report.done)
            return Outcome(headline: "Moved \(count(report.done)) into “\(folder.lastPathComponent)”",
                           failures: report.failures, folder: folder, canUndo: !report.done.isEmpty, files: report.done)
        }
    }

    func trash(_ files: [URL]) {
        perform { [self] in
            let report = try mover.moveToTrash(files)
            return Outcome(headline: "Moved \(count(report.done)) to the Trash",
                           failures: report.failures, canUndo: !report.done.isEmpty)
        }
    }

    func tag(_ files: [URL], add: [String], remove: [String]) {
        perform { [self] in
            let report = try mover.tag(files, add: add, remove: remove)
            memory.learned(add)
            memory.picked(report.done)
            let names = (add + remove).map { "#\($0)" }.joined(separator: " ")
            return Outcome(headline: "\(add.isEmpty ? "Removed \(names) from" : "Tagged \(names) on") \(count(report.done))",
                           failures: report.failures, canUndo: !report.done.isEmpty, files: report.done)
        }
    }

    func undo() {
        perform { [self] in
            let report = try mover.undo()
            return Outcome(headline: "Undone: \(count(report.done)) restored", failures: report.failures,
                           canUndo: canUndo, files: report.done)
        }
    }

    /// Esc during the animation: put back what this run moved, and only that.
    func revert() {
        guard outcome?.canUndo == true else { return }
        _ = try? mover.undo()
        outcome = nil
        stage = .browse
        replan()
    }

    private func count(_ files: [URL]) -> String { "\(files.count) \(files.count == 1 ? "item" : "items")" }

    private func perform(_ work: () throws -> Outcome) {
        do {
            let result = try work()
            outcome = result
            if !result.files.isEmpty { previous = result.files }
        } catch {
            outcome = Outcome(headline: error.localizedDescription, canUndo: canUndo)
        }
        memory.save(to: memoryURL)
        generation += 1
        text = ""
        query = Query()
        plan = nil
        searching = false
        excluded = []
        stage = .done
    }
}
