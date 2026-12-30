import AppKit
import FileWebCore
import SwiftUI

/// The sentence as editable slots: action, what, from, to.
struct SlotBar: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                actionMenu
                fromMenu
                if model.query.action == .move { toMenu }
                if model.query.action == .tag || model.query.action == .untag { tagMenu }
                Spacer()
                sortMenu
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.label) { chip in
                        Button { model.edit(chip.remove) } label: {
                            HStack(spacing: 4) {
                                Text(chip.label)
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(0.6)
                            }
                            .font(.callout)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Remove this filter")
                    }
                    filterMenu
                    Button { model.pick(.item(nil)) } label: { Label("Pick a folder", systemImage: "folder.badge.plus") }
                        .buttonStyle(.plain).font(.callout).help("Act on a whole folder")
                }
            }
        }
        .padding(14)
    }

    private struct Chip {
        var label: String
        var remove: (inout Query) -> Void
    }

    private var chips: [Chip] {
        let q = model.query
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated).year(.twoDigits)
        var result: [Chip] = []
        for folder in q.folders {
            result.append(Chip(label: "the folder “\((folder as NSString).lastPathComponent)”") { $0.folders.removeAll { $0 == folder } })
        }
        for kind in q.kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Chip(label: kind.label) { $0.kinds.remove(kind) })
        }
        for word in q.words { result.append(Chip(label: "has “\(word)”") { $0.words.removeAll { $0 == word } }) }
        if q.action != .untag {
            for tag in q.tags { result.append(Chip(label: "#\(tag)") { $0.tags.removeAll { $0 == tag } }) }
        }
        if let d = q.addedAfter { result.append(Chip(label: "added since \(d.formatted(day))") { $0.addedAfter = nil }) }
        if let d = q.addedBefore { result.append(Chip(label: "added before \(d.formatted(day))") { $0.addedBefore = nil }) }
        if let d = q.modifiedAfter { result.append(Chip(label: "changed since \(d.formatted(day))") { $0.modifiedAfter = nil }) }
        if let d = q.usedAfter { result.append(Chip(label: "opened since \(d.formatted(day))") { $0.usedAfter = nil }) }
        if let d = q.unusedSince { result.append(Chip(label: "unused since \(d.formatted(day))") { $0.unusedSince = nil }) }
        if q.neverOpened { result.append(Chip(label: "never opened") { $0.neverOpened = false }) }
        if let n = q.minSize { result.append(Chip(label: "over \(Self.bytes(n))") { $0.minSize = nil }) }
        if let n = q.maxSize { result.append(Chip(label: "under \(Self.bytes(n))") { $0.maxSize = nil }) }
        if let n = q.count { result.append(Chip(label: "first \(n)") { $0.count = nil }) }
        if q.previous { result.append(Chip(label: "the last files") { $0.previous = false }) }
        return result
    }

    private static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    private var actionMenu: some View {
        slot(model.query.action.label, "bolt") {
            ForEach(Action.allCases, id: \.self) { action in
                Button(action.label) { model.edit { $0.action = action } }
            }
        }
    }

    /// The last two folders say enough, and keep the row inside the card.
    private func short(_ url: URL) -> String {
        let parts: [String] = model.library.display(url).split(separator: "/").map { part -> String in
            part.count > 18 ? String(part.prefix(16)) + "…" : String(part)
        }
        return parts.suffix(2).joined(separator: "/")
    }

    private var fromLabel: String {
        switch model.query.source {
        case .folder(let url): return short(url)
        default:
            let sources = model.plan?.sources ?? []
            return sources.count == 1 ? short(sources[0]) : "Everywhere"
        }
    }

    private var fromMenu: some View {
        button("From \(fromLabel)", "folder") { model.pick(.from) }
    }

    private var toLabel: String {
        guard let url = model.plan?.destination else { return "To…" }
        return "To \(short(url))" + (model.plan?.destinationIsNew == true ? " (new)" : "")
    }

    private var toMenu: some View {
        button(toLabel, "tray.and.arrow.down") { model.pick(.to) }
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Search your folders")
    }

    private var tagMenu: some View {
        let tags = model.query.newTags
        return slot(tags.isEmpty ? "Which tag?" : tags.map { "#\($0)" }.joined(separator: " "), "tag") {
            ForEach(model.knownTags, id: \.self) { tag in
                Button(tag) { model.edit { $0.newTags = [tag]; if $0.action == .untag { $0.tags = [tag] } } }
            }
            if model.knownTags.isEmpty { Text("Type “as college” to make one") }
        }
    }

    private var sortMenu: some View {
        slot(model.query.order == nil ? "Sort" : "Sorted", "arrow.up.arrow.down") {
            ForEach(Order.allCases, id: \.self) { order in
                Button(order.label) { model.edit { $0.order = order } }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Menu("Type") {
                ForEach(FileKind.allCases.filter { $0 != .other }, id: \.self) { kind in
                    Button(kind.label) { model.edit { $0.kinds.insert(kind) } }
                }
            }
            Menu("Date added") {
                ForEach([("Today", 0), ("Last 7 days", 7), ("Last 30 days", 30), ("Last year", 365)], id: \.0) { item in
                    Button(item.0) { model.edit { $0.addedAfter = Self.daysAgo(item.1) } }
                }
                Button("Older than 3 months") { model.edit { $0.addedBefore = Self.daysAgo(90) } }
            }
            Menu("Last used") {
                Button("Not used for 3 months") { model.edit { $0.unusedSince = Self.daysAgo(90) } }
                Button("Never opened") { model.edit { $0.neverOpened = true } }
                Button("Opened this week") { model.edit { $0.usedAfter = Self.daysAgo(7) } }
            }
            Menu("Size") {
                ForEach([1, 10, 100, 1000], id: \.self) { mb in
                    Button("Over \(Self.bytes(Int64(mb) * 1_000_000))") { model.edit { $0.minSize = Int64(mb) * 1_000_000 } }
                }
            }
            if !model.knownTags.isEmpty {
                Menu("Tag") {
                    ForEach(model.knownTags, id: \.self) { tag in Button(tag) { model.edit { $0.tags = [tag] } } }
                }
            }
        } label: {
            Label("Filter", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private static func daysAgo(_ days: Int) -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today
    }

    private func slot<Content: View>(_ title: String, _ symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Label(title, systemImage: symbol).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
