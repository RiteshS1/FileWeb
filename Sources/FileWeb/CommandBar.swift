import FileWebCore
import SwiftUI

struct CommandBar: View {
    @ObservedObject var model: Model
    var run: (_ command: Bool) -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 10) {
            bar
            if !model.playing {
                Group {
                    switch model.stage {
                    case .welcome: WelcomeCard(model: model)
                    case .done: DoneCard(model: model)
                    case .history: HistoryCard(model: model)
                    case .browse:
                        if let slot = model.picking { FolderPicker(model: model, slot: slot) }
                        else if model.query == Query() { HomeCard(model: model) }
                        else { ResultsCard(model: model, run: run) }
                    }
                }
                .frame(width: PanelController.width - 2 * PanelController.inset)
                .glass(26)
            }
            Spacer(minLength: 0)
        }
        .padding(PanelController.inset)
        .frame(width: PanelController.width, height: PanelController.height, alignment: .top)
    }

    private var bar: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
            TextField("Find, move or tag anything…", text: $model.text)
                .textFieldStyle(.plain)
                .font(.system(size: 22, weight: .light))
                .focused($typing)
                .disabled(model.stage == .welcome || model.playing)
                .onAppear { typing = true }
                .onChange(of: model.focusRequests) { _, _ in typing = true }
            if model.searching { ProgressView().controlSize(.small) }
            // While the web plays, the spider has left the bar to do the work.
            SpiderView().opacity(model.playing ? 0 : 1)
        }
        .padding(.leading, 22).padding(.trailing, 14)
        .frame(height: PanelController.barHeight)
        .glass(PanelController.barHeight / 2)
    }
}

private struct WelcomeCard: View {
    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Say what to find or tidy. The spider does the rest.").font(.title3.bold())
            Text("FileWeb reads file names, dates, sizes and tags, never what is inside. macOS will ask before it can open your folders. Nothing moves until you press Enter, and nothing leaves this Mac.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(["find pdfs added this month", "gather screenshots into Screenshots", "5 biggest files in downloads"],
                    id: \.self) { example in
                Button { model.start(example) } label: {
                    Text(example).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                }
                .controlSize(.large)
            }
            Text("Open any time with ⌃⌥Space.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
    }
}

/// Shown before anything is typed: what you pick most, and things to try.
private struct HomeCard: View {
    @ObservedObject var model: Model

    private let examples = [
        "move logos to a logo folder inside screenshots", "unused installers older than 3 months",
        "tag invoice pdfs as finance", "biggest videos added this year",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !model.frequent.isEmpty {
                heading(model.memory.picks.isEmpty ? "Recently added" : "Picked often")
                ForEach(model.frequent) { item in
                    Button { model.openFiles([item.url], reveal: false) } label: {
                        HStack(spacing: 10) {
                            Thumbnail(model: model, url: item.url)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(model.library.display(item.url.deletingLastPathComponent()))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.suggestions.isEmpty {
                heading("Try")
                ForEach(examples, id: \.self) { line($0, $0, "text.cursor") }
            } else {
                heading("Worth tidying")
                ForEach(model.suggestions) { line($0.title, $0.command, "sparkles") }
            }
            line("History: see and undo what has moved   ⌘Y", "history", "clock.arrow.circlepath")
        }
        .padding(12)
    }

    private func line(_ title: String, _ command: String, _ symbol: String) -> some View {
        Button { model.text = command } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 4)
    }
}

struct Thumbnail: View {
    @ObservedObject var model: Model
    let url: URL

    var body: some View {
        Group {
            if let image = model.thumbnails[url] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "doc").foregroundStyle(.secondary)
            }
        }
        .frame(width: 34, height: 26)
        .onAppear { model.thumbnail(for: url) }
    }
}

private struct ResultsCard: View {
    @ObservedObject var model: Model
    var run: (Bool) -> Void

    private static let size: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            SlotBar(model: model)
            if let plan = model.plan {
                if let problem = plan.problem { banner(problem, "questionmark.circle") }
                if let slot = plan.choosing { choices(plan, slot) }
                ForEach(plan.notes, id: \.self) { banner($0, "info.circle") }
                if let folder = plan.folderInstead {
                    Button {
                        model.edit { $0.folders = [model.library.display(folder)]; $0.kinds = []; $0.words = [] }
                    } label: {
                        Label("Move the “\(folder.lastPathComponent)” folder itself instead", systemImage: "folder")
                    }
                    .buttonStyle(.link)
                    .padding(.horizontal, 18).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let also = plan.alsoHere {
                    Button { model.edit { $0.kinds.insert(also.kind) } } label: {
                        Label("Also take \(also.count) \(also.count == 1 ? String(also.kind.label.dropLast()) : also.kind.label) from here",
                              systemImage: "plus.circle")
                    }
                    .buttonStyle(.link)
                    .padding(.horizontal, 18).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
                if plan.items.isEmpty {
                    if plan.problem == nil { nothing(plan) }
                } else {
                    Divider().padding(.horizontal, 16)
                    list
                }
                footer(plan)
            }
        }
    }

    /// One click instead of retyping the name.
    private func choices(_ plan: Plan, _ slot: Slot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(plan.choices, id: \.self) { folder in
                Button { model.choose(folder, for: slot) } label: {
                    Label("Use \(model.library.display(folder))", systemImage: "folder")
                }
            }
            HStack {
                Button("Search folders…") { model.pick(slot) }
                if let name = plan.confirmNew {
                    Button("Create new “\(name)”") { model.edit { $0.allowNew = true } }
                }
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func banner(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.callout).padding(.horizontal, 18).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Nothing matched: offer the ways out.
    private func nothing(_ plan: Plan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nothing matches in \(plan.sources.map(model.library.display).joined(separator: ", ")).")
                .foregroundStyle(.secondary)
            HStack {
                if model.query.source != nil {
                    Button("Look everywhere") { model.edit { $0.source = nil; if $0.action == .move { $0.action = .find } } }
                }
                ForEach(model.query.words, id: \.self) { word in
                    Button("Drop “\(word)”") { model.edit { $0.words.removeAll { $0 == word } } }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        row(index, item).id(item.id)
                    }
                }
                .padding(8)
            }
            .frame(height: min(CGFloat(model.items.count) * 39 + 16, 300))
            .onChange(of: model.cursor) { _, row in
                if model.items.indices.contains(row) { proxy.scrollTo(model.items[row].id) }
            }
        }
    }

    private func row(_ index: Int, _ item: FileItem) -> some View {
        let ticked = model.isTicked(item.url)
        let current = model.listFocused && index == model.cursor
        return HStack(spacing: 10) {
            Button { model.toggle(item.url) } label: {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(ticked ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ticked ? "Selected" : "Not selected")
            Thumbnail(model: model, url: item.url)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    ForEach(item.tags.prefix(3), id: \.self) { tag in
                        Text("#\(tag)").font(.caption2).padding(.horizontal, 5)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                }
                Text(model.library.display(item.url.deletingLastPathComponent()))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(item.isFolder ? "Folder" : Self.size.string(fromByteCount: item.size))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Text(item.added, format: .dateTime.day().month(.abbreviated).year(.twoDigits))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 10).frame(height: 38)
        .contentShape(Rectangle())
        .background(current ? Color.primary.opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(count: 2) { model.openFiles([item.url], reveal: false) }
        .onTapGesture { model.cursor = index; model.listFocused = true }
        .contextMenu {
            Button("Open") { model.openFiles([item.url], reveal: false) }
            Button("Show in Finder") { model.openFiles([item.url], reveal: true) }
        }
    }

    private func footer(_ plan: Plan) -> some View {
        let n = model.chosen.count
        let items = "\(n) \(n == 1 ? "item" : "items")"
        let primary: String
        switch model.query.action {
        case .find: primary = "⏎ Open · ⌘⏎ Show in Finder"
        case .open: primary = "⏎ Open \(items)"
        case .move: primary = "⏎ Move \(items)"
        case .tag: primary = "⏎ Tag \(items)"
        case .untag: primary = "⏎ Untag \(items)"
        case .trash: primary = "⌘⏎ Move \(items) to Trash"
        }
        return VStack(spacing: 6) {
            Divider()
            HStack(spacing: 14) {
                Button(n == model.items.count && n > 0 ? "Untick all" : "Tick all") { model.toggleAll() }
                    .buttonStyle(.link).disabled(model.items.isEmpty)
                Text("\(n) of \(model.items.count) · ↑↓ then Space")
                Spacer()
                Button(primary) { run(model.query.action == .trash) }
                    .buttonStyle(.plain).fontWeight(.semibold)
                    .disabled(plan.problem != nil || n == 0 || model.searching)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.bottom, 10).padding(.top, 4)
        }
    }
}

private struct FolderPicker: View {
    @ObservedObject var model: Model
    let slot: Slot
    @FocusState private var searching: Bool

    private var title: String {
        switch slot {
        case .from: return "Take from"
        case .to: return "Move into"
        case .item: return "Which folder?"
        }
    }

    var body: some View {
        let results = model.pickerResults
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.headline)
                TextField("Search folders…", text: $model.pickerText)
                    .textFieldStyle(.roundedBorder).focused($searching)
                Button("Cancel") { model.closePicker() }
            }
            .padding(14)
            Divider().padding(.horizontal, 16)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(results.enumerated()), id: \.element) { index, folder in
                            Button { model.choose(folder, for: slot) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text(folder.lastPathComponent).lineLimit(1)
                                    Spacer()
                                    Text(model.library.display(folder.deletingLastPathComponent()))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                }
                                .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
                                .background(index == model.pickerCursor ? Color.primary.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .id(folder)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 300)
                .onChange(of: model.pickerCursor) { _, row in
                    if results.indices.contains(row) { proxy.scrollTo(results[row]) }
                }
            }
            HStack {
                Text(results.isEmpty ? "No folder matches." : "↑↓ then ⏎ · Esc to cancel")
                Spacer()
                Button("Choose in Finder…") { browse() }.buttonStyle(.link)
            }
            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 8)
        }
        .onAppear { searching = true }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.library.home
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { model.choose(url.standardizedFileURL, for: slot) }
    }
}

private struct DoneCard: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let outcome = model.outcome {
                HStack(spacing: 12) {
                    Image(systemName: outcome.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(outcome.failures.isEmpty ? Color.green : .orange)
                    Text(outcome.headline).font(.title3.weight(.semibold)).lineLimit(2)
                    Spacer()
                    if outcome.canUndo { Button("Undo ⌘Z") { model.undo() } }
                    if let folder = outcome.folder {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                    }
                }
                if !outcome.files.isEmpty {
                    Text("Keep going: “tag them as …” or “move them to …”.").font(.callout).foregroundStyle(.secondary)
                }
                if !outcome.failures.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(outcome.failures.enumerated()), id: \.offset) { _, failure in
                                Text("\(failure.name): \(failure.reason)").font(.callout)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
        .padding(18)
    }
}
