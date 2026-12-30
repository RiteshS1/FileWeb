import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PanelController {
    let model: Model
    private var panel: NSPanel!
    private var monitor: Any?
    private var overlay: WebOverlay?
    private lazy var renderer = WebRenderer()
    private var icons: [String: CGPoint] = [:]
    private var watching: AnyCancellable?

    init(model: Model) {
        self.model = model
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: CommandBar(model: model) { [weak self] command in self?.run(command: command) })
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        // Turning real positions on asks Finder straight away, while the reason is on screen.
        watching = model.$realPositions.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshIcons() }
    }

    static let width: CGFloat = 720
    static let height: CGFloat = 640
    /// The bar's place inside the panel; the spider's perch is worked out from these.
    static let inset: CGFloat = 20
    static let barHeight: CGFloat = 66

    func toggle() { panel.isVisible && overlay == nil ? panel.orderOut(nil) : show() }

    func show(reset: Bool = true) {
        guard overlay == nil else { return }
        if reset { model.open() }
        model.playing = false
        panel.level = .floating
        if let screen = NSScreen.main {
            let top = screen.visibleFrame.maxY - screen.visibleFrame.height * 0.06
            panel.setFrame(NSRect(x: screen.frame.midX - Self.width / 2, y: top - Self.height,
                                  width: Self.width, height: Self.height), display: true)
        }
        panel.makeKeyAndOrderFront(nil)
        model.focusRequests += 1
        refreshIcons()
    }

    /// Fetched ahead of time so pressing Enter never waits on Finder.
    private func refreshIcons() {
        icons = [:]
        guard model.realPositions, !model.practice else { return }
        IconLocator.positions { [weak self] found in self?.icons = found }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        let command = event.modifierFlags.contains(.command)
        let browsing = model.stage == .browse
        // The folder picker has its own field; only these keys are ours.
        if browsing, let slot = model.picking {
            let results = model.pickerResults
            switch Int(event.keyCode) {
            case kVK_Escape: model.closePicker()
            case kVK_DownArrow: model.pickerCursor = min(model.pickerCursor + 1, max(results.count - 1, 0))
            case kVK_UpArrow: model.pickerCursor = max(model.pickerCursor - 1, 0)
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if results.indices.contains(model.pickerCursor) { model.choose(results[model.pickerCursor], for: slot) }
            default: return false
            }
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if model.stage == .history { model.closeHistory() }
            else if model.text.isEmpty { panel.orderOut(nil) } else { model.text = "" }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            switch model.stage {
            case .welcome: model.start("find files added this week")
            case .browse: run(command: command)
            case .done: model.open(); model.focusRequests += 1
            case .history: break
            }
        case kVK_DownArrow where browsing:
            model.moveCursor(1)
        case kVK_UpArrow where browsing:
            model.moveCursor(-1)
        case kVK_Space where browsing && model.listFocused:
            if model.items.indices.contains(model.cursor) { model.toggle(model.items[model.cursor].url) }
        case kVK_ANSI_Z where command && model.text.isEmpty && model.canUndo:
            if model.stage == .history, let last = model.log.first(where: \.canUndo) { model.undoFromLog(last) }
            else { model.undo() }
        case kVK_ANSI_Y where command:
            model.showHistory()
        default:
            return false
        }
        return true
    }

    /// Enter. `command` is ⌘, which shows files in Finder and is required to Trash.
    func run(command: Bool = false) {
        guard overlay == nil, model.stage == .browse, !model.searching,
              let plan = model.plan, plan.problem == nil else { return }
        let files = model.chosen
        switch model.query.action {
        case .find:
            let items = model.items
            guard items.indices.contains(model.cursor) else { return }
            model.openFiles([items[model.cursor].url], reveal: command)
            panel.orderOut(nil)
        case .open:
            guard !files.isEmpty else { return }
            model.openFiles(files, reveal: command)
            panel.orderOut(nil)
        case .tag:
            if !files.isEmpty { model.tag(files, add: model.query.newTags, remove: []) }
        case .untag:
            if !files.isEmpty { model.tag(files, add: [], remove: model.query.newTags) }
        case .trash:
            if command && !files.isEmpty { model.trash(files) }
        case .move:
            if let destination = plan.destination, !files.isEmpty { animate(files, into: destination) }
        }
    }

    private func animate(_ files: [URL], into destination: URL) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let style = reduceMotion ? .off : model.animationStyle
        var isDirectory: ObjCBool = false
        // Don't put on a show for a move that cannot happen.
        let blocked = model.mover.refusal(forDestination: destination) != nil
            || files.allSatisfy { model.mover.refusal(for: $0) != nil }
            || (FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue)
        guard style != .off, !blocked, let screen = panel.screen ?? NSScreen.main, let renderer = renderer else {
            model.move(files, into: destination)
            return
        }
        model.playing = true
        // Finder's positions are for the primary display only.
        let desktop = model.library.home.appendingPathComponent("Desktop").path
        let onDesktop = files.allSatisfy { $0.deletingLastPathComponent().path == desktop }
        let positions = onDesktop && screen == NSScreen.screens.first ? icons : [:]
        let points = WebScene.startPoints(for: files, icons: positions, in: screen.frame.size)
        let perch = CGPoint(x: panel.frame.maxX - screen.frame.minX - Self.inset - 46,
                            y: screen.frame.maxY - panel.frame.maxY + Self.inset + Self.barHeight - 4)
        let scene = WebScene(renderer: renderer, size: screen.frame.size, perch: perch, points: points,
                             images: files.map { model.thumbnails[$0] }, folderName: destination.lastPathComponent)
        overlay = WebOverlay(screen: screen, renderer: renderer, scene: scene, speed: style.speed,
                             commit: { [weak self] in self?.model.move(files, into: destination) },
                             revert: { [weak self] in self?.model.revert() },
                             finish: { [weak self] in
                                 guard let self else { return }
                                 self.overlay = nil
                                 self.show(reset: false)
                             })
        // The bar stays on top, so the spider drops out from under it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        overlay?.start()
    }

    var windowNumber: Int { panel.windowNumber }
    var framesDrawn: Int { overlay?.frames ?? 0 }
}
