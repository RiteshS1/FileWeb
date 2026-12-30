import AppKit
import Carbon.HIToolbox
import ServiceManagement

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var controller: PanelController!
    private var hotKey: HotKey?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = PanelController(model: Model())
        if Developer.run(controller) { return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: "FileWeb")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            self?.controller.toggle()
        }
        if !controller.model.onboarded { controller.show() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = add(menu, hotKey?.registered == true ? "Open FileWeb   ⌃⌥Space" : "Open FileWeb", #selector(openPanel))
        open.target = self
        let undo = add(menu, controller.model.undoTitle, #selector(undoLast))
        undo.isEnabled = controller.model.canUndo
        menu.autoenablesItems = false
        add(menu, "History…", #selector(openHistory))

        let animation = NSMenu()
        for style in AnimationStyle.allCases {
            let item = add(animation, style.title, #selector(setAnimation))
            item.representedObject = style.rawValue
            item.state = controller.model.animationStyle == style ? .on : .off
        }
        let parent = NSMenuItem(title: "Animation", action: nil, keyEquivalent: "")
        parent.submenu = animation
        menu.addItem(parent)
        add(menu, "Start threads from real icons", #selector(toggleIcons)).state =
            controller.model.realPositions ? .on : .off
        add(menu, "Open at login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        // Says which build is running: an old copy stays alive until it is quit.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        menu.addItem(NSMenuItem(title: "Version \(version)", action: nil, keyEquivalent: ""))
        menu.items.last?.isEnabled = false
        menu.addItem(NSMenuItem(title: "Quit FileWeb", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func toggleIcons() { controller.model.realPositions.toggle() }
    @objc private func openPanel() { controller.show() }
    @objc private func openHistory() { controller.show(); controller.model.showHistory() }
    @objc private func undoLast() { controller.model.undo(); controller.show(reset: false) }
    @objc private func setAnimation(_ item: NSMenuItem) {
        if let raw = item.representedObject as? String, let style = AnimationStyle(rawValue: raw) {
            controller.model.animationStyle = style
        }
    }
}

/// System-wide shortcut through Carbon, which needs no Accessibility permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    var registered: Bool { ref != nil }

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            Unmanaged<HotKey>.fromOpaque(data!).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4657_4542), id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }
}
