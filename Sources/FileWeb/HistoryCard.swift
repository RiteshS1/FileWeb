import FileWebCore
import SwiftUI

/// Everything FileWeb has changed: what moved, from where, to where, and a way back.
struct HistoryCard: View {
    @ObservedObject var model: Model
    @State private var open: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("History").font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { model.closeHistory() }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            if let message = model.logMessage {
                Text(message).font(.callout).padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider().padding(.horizontal, 16)
            if model.log.isEmpty {
                Text("Nothing yet. Every move, tag and trip to the Trash will be listed here.")
                    .foregroundStyle(.secondary).padding(18)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { _, journal in
                            row(journal)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 420)
            }
        }
    }

    private func row(_ journal: Journal) -> some View {
        let expanded = journal.id != nil && open == journal.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button { open = expanded ? nil : journal.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundStyle(.secondary).frame(width: 10)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(journal.title).lineLimit(1).truncationMode(.middle)
                            Text(subtitle(journal)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if journal.canUndo {
                    Button("Show") { model.reveal(journal) }
                    Button("Undo") { model.undoFromLog(journal) }
                } else {
                    Text("Undone").font(.caption).foregroundStyle(.secondary)
                }
            }
            if expanded {
                ForEach(Array(journal.entries.prefix(100).enumerated()), id: \.offset) { _, entry in
                    Text(line(entry)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .padding(.leading, 20)
                }
                if journal.entries.count > 100 {
                    Text("…and \(journal.entries.count - 100) more").font(.caption).foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .opacity(journal.canUndo ? 1 : 0.55)
    }

    private func folder(_ path: String) -> String {
        model.library.display(URL(fileURLWithPath: path).deletingLastPathComponent())
    }

    /// "Today 10:40 PM · Desktop → Desktop/Screenshots"
    private func subtitle(_ journal: Journal) -> String {
        var parts: [String] = []
        if let date = journal.date { parts.append(date.formatted(date: .abbreviated, time: .shortened)) }
        if let first = journal.entries.first {
            let sources = Set(journal.entries.map { folder($0.from) })
            let from = sources.count == 1 ? folder(first.from) : "\(sources.count) folders"
            if first.tagsBefore != nil { parts.append("in \(from)") }
            else if first.to.hasPrefix(model.library.home.path + "/.Trash") { parts.append("\(from) → Trash") }
            else { parts.append("\(from) → \(folder(first.to))") }
        }
        return parts.joined(separator: " · ")
    }

    private func line(_ entry: Journal.Entry) -> String {
        let name = URL(fileURLWithPath: entry.from).lastPathComponent
        if entry.tagsBefore != nil { return "\(name)  (\(folder(entry.from)))" }
        let new = URL(fileURLWithPath: entry.to).lastPathComponent
        let renamed = new == name ? "" : " as \(new)"
        return "\(name):  \(folder(entry.from)) → \(folder(entry.to))\(renamed)"
    }
}
