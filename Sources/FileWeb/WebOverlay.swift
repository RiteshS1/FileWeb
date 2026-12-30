import AppKit
import Carbon.HIToolbox
import MetalKit

private final class OverlayWindow: NSPanel {
    var onKey: (Int) -> Void = { _ in }
    var onClick: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { onKey(Int(event.keyCode)) }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { onClick() } else { super.sendEvent(event) }
    }
}

/// Full-screen playback. Esc cancels; a click skips to the end.
/// `commit` moves the files (once, at the first catch); `revert` puts them back.
final class WebOverlay: NSObject, MTKViewDelegate {
    private let window: OverlayWindow
    private let renderer: WebRenderer
    private let scene: WebScene
    private let speed: Float
    private var began: CFTimeInterval = 0
    private var committed = false
    private var commit: (() -> Void)?
    private var finish: (() -> Void)?
    private var revert: () -> Void
    private(set) var frames = 0

    init(screen: NSScreen, renderer: WebRenderer, scene: WebScene, speed: Float,
         commit: @escaping () -> Void, revert: @escaping () -> Void, finish: @escaping () -> Void) {
        self.revert = revert
        self.renderer = renderer
        self.scene = scene
        self.speed = speed
        self.commit = commit
        self.finish = finish
        window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .statusBar

        let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.preferredFramesPerSecond = screen.maximumFramesPerSecond
        view.layer?.isOpaque = false
        view.delegate = self
        window.contentView = view

        window.onKey = { [weak self] code in if code == kVK_Escape { self?.cancel() } }
        window.onClick = { [weak self] in self?.end() }
    }

    func start() {
        began = CACurrentMediaTime()
        window.makeKeyAndOrderFront(nil)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard finish != nil else { return }
        let t = Float(CACurrentMediaTime() - began) * speed
        if t >= scene.commitTime { move() }
        if t >= scene.duration { return end() }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        renderer.render(scene.draw(at: t), size: scene.size, pass: pass, present: drawable)
        frames += 1
    }

    private func move() {
        guard !committed else { return }
        committed = true
        commit?()
    }

    /// Esc leaves everything as it was, putting the files back if they have moved.
    private func cancel() {
        guard finish != nil else { return }
        if committed { revert() } else { commit = nil }
        close()
    }

    private func end() {
        move()
        close()
    }

    private func close() {
        guard let finish else { return }
        self.finish = nil
        (window.contentView as? MTKView)?.isPaused = true
        window.orderOut(nil)
        finish()
    }
}
