import AppKit
import AVFoundation
import Metal
import SwiftUI

/// Developer switches. They only work with FILEWEB_HOME set, so never on real folders.
///   --snapshot <dir>  render stills and videos for 1, 3 and all files, off screen
///   --window <png>    capture the real command bar window (--query text, --pick search)
///   --script "a; b"   type each command, press Enter, and report what happened
///   --show            open the bar at launch, then run normally
///   --demo            run gather, animation and undo, then report and quit
enum Developer {
    static func run(_ controller: PanelController) -> Bool {
        let arguments = CommandLine.arguments
        let model = controller.model
        guard model.practice else { return false }
        if let i = arguments.firstIndex(of: "--snapshot"), arguments.count > i + 1 {
            snapshot(model, into: URL(fileURLWithPath: arguments[i + 1]))
            return true
        }
        if let i = arguments.firstIndex(of: "--window"), arguments.count > i + 1 {
            window(controller, into: URL(fileURLWithPath: arguments[i + 1]))
            return true
        }
        if let i = arguments.firstIndex(of: "--script"), arguments.count > i + 1 {
            script(controller, arguments[i + 1].components(separatedBy: ";"))
            return true
        }
        if arguments.contains("--show") {
            // Opens the bar and then carries on as the normal app, for testing by hand.
            // A Dock icon, so tools that drive the app can find it.
            DispatchQueue.main.async { NSApp.setActivationPolicy(.regular); controller.show() }
            return false
        }
        if arguments.contains("--demo") {
            demo(controller)
            return true
        }
        return false
    }

    private static func snapshot(_ model: Model, into folder: URL) {
        model.open()
        model.text = "gather screenshots into Screenshots"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let all = model.chosen
            guard !all.isEmpty else { print("nothing to film"); return NSApp.terminate(nil) }
            // Repeating the practice files shows how a much bigger haul looks.
            for count in [1, 3, all.count, 100, 228] {
                film((0..<count).map { all[$0 % all.count] }, thumbnails: model.thumbnails, tag: "n\(count)", into: folder)
            }
            NSApp.terminate(nil)
        }
    }

    /// Shows the real panel with `--query` typed in and captures just that window.
    private static func window(_ controller: PanelController, into url: URL) {
        let arguments = CommandLine.arguments
        controller.show()
        if let i = arguments.firstIndex(of: "--query"), arguments.count > i + 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { controller.model.text = arguments[i + 1] }
        }
        if let i = arguments.firstIndex(of: "--pick"), arguments.count > i + 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                controller.model.pick(.to)
                controller.model.pickerText = arguments[i + 1]
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(controller.windowNumber), url.path]
            try? capture.run()
            capture.waitUntilExit()
            print("window capture exit: \(capture.terminationStatus)")
            NSApp.terminate(nil)
        }
    }

    private static func script(_ controller: PanelController, _ commands: [String]) {
        let model = controller.model
        model.styleOverride = .off
        controller.show()
        func next(_ rest: ArraySlice<String>) {
            guard let command = rest.first?.trimmingCharacters(in: .whitespaces) else {
                return NSApp.terminate(nil)
            }
            if command == "undo" {
                model.undo()
                print("> undo\n  \(model.outcome?.headline ?? "-")")
                return next(rest.dropFirst())
            }
            model.text = command
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let plan = model.plan
                print("> \(command)")
                print("  \(model.query.action.label): \(model.chosen.count) of \(model.items.count)"
                      + (plan?.destination.map { " -> \(model.library.display($0))" } ?? "")
                      + (plan?.problem.map { "  [\($0)]" } ?? ""))
                // Finding opens files, which a test run should not do.
                if model.query.action != .find && model.query.action != .open {
                    controller.run(command: true)
                    print("  \(model.outcome?.headline ?? "nothing done")")
                    model.outcome?.failures.forEach { print("  failed: \($0.name): \($0.reason)") }
                }
                next(rest.dropFirst())
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { next(commands[...]) }
    }

    private static func film(_ files: [URL], thumbnails: [URL: NSImage], tag: String, into folder: URL) {
        guard let renderer = WebRenderer() else { return print("Metal is not available") }
        let size = CGSize(width: 1440, height: 900)
        let points = WebScene.startPoints(for: files, icons: [:], in: size)
        let scene = WebScene(renderer: renderer, size: size, perch: CGPoint(x: 1014, y: 122), points: points,
                             images: files.map { thumbnails[$0] }, folderName: "Screenshots")
        // A stand-in for the glass bar, which the real panel draws.
        let bar = renderer.texture(width: 1360, height: 132) { context in
            context.setFillColor(CGColor(gray: 1, alpha: 0.22))
            context.addPath(CGPath(roundedRect: CGRect(x: 2, y: 2, width: 1356, height: 128),
                                   cornerWidth: 64, cornerHeight: 64, transform: nil))
            context.fillPath()
            ("gather screenshots" as NSString).draw(at: NSPoint(x: 60, y: 36), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48, weight: .light), .foregroundColor: NSColor.white])
        }

        let width = 1440, height = 900
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: descriptor) else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        // A plain wallpaper, baked into the clear colour.
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.23, green: 0.42, blue: 0.62, alpha: 1)

        func frame(_ t: Float) -> CGImage? {
            var canvas = scene.draw(at: t)
            canvas.shake = [0, 0]
            canvas.quad(center: [720, 92], size: [680, 66], color: [1, 1, 1, 1], texture: bar, paint: .image)
            renderer.render(canvas, size: scene.size, pass: pass)?.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        let drop = scene.duration - 2.05
        let moments: [(String, Float)] = [("1-first-shot", 0.6), ("2-weaving", drop * 0.6), ("3-web", drop - 0.05),
                                          ("4-sack", drop + 0.55), ("5-catch", drop + 0.95), ("6-done", drop + 1.45)]
        for (name, t) in moments {
            if let image = frame(t) {
                write(NSBitmapImageRep(cgImage: image), to: folder.appendingPathComponent("\(tag)-\(name).png"))
            }
        }

        let movie = folder.appendingPathComponent("\(tag).mp4")
        try? FileManager.default.removeItem(at: movie)
        guard let writer = try? AVAssetWriter(outputURL: movie, fileType: .mp4) else { return }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var slowest = 0.0
        let total = Int(scene.duration * 60)
        for n in 0..<total {
            let start = CACurrentMediaTime()
            guard let image = frame(Float(n) / 60), let pool = adaptor.pixelBufferPool else { break }
            slowest = max(slowest, CACurrentMediaTime() - start)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { break }
            CVPixelBufferLockBaseAddress(buffer, [])
            CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { usleep(2000) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 60))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        print(String(format: "video: %.1f s, %d frames, slowest frame incl. readback %.1f ms",
                     scene.duration, total, slowest * 1000))
    }

    private static func write(_ rep: NSBitmapImageRep, to url: URL) {
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// `--demo [count] [esc|click]`: the real panel and overlay, then a report.
    private static func demo(_ controller: PanelController) {
        let model = controller.model
        let arguments = Array(CommandLine.arguments.drop { $0 != "--demo" }.dropFirst())
        let wanted = arguments.compactMap { Int($0) }.first
        let desktop = model.library.home.appendingPathComponent("Desktop")
        func shots() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: desktop.path)) ?? []).filter { $0.hasPrefix("Screenshot") }.count
        }
        func after(_ seconds: Double, _ work: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
        /// Hands the overlay the same event a key press or click would.
        func send(_ type: NSEvent.EventType) {
            guard let window = NSApp.windows.first(where: { String(describing: Swift.type(of: $0)) == "OverlayWindow" })
            else { return print("no overlay window") }
            let event = type == .keyDown
                ? NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                : NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                     clickCount: 1, pressure: 1)
            if let event { window.sendEvent(event) }
        }

        model.styleOverride = .full
        controller.show()
        after(1) { model.text = "gather screenshots into Demo" }
        after(4) {
            if let wanted { model.excluded = Set(model.items.map(\.url).dropFirst(wanted)) }
            let count = model.chosen.count
            let began = CACurrentMediaTime()
            controller.run()
            print("chosen \(count), setup \(Int((CACurrentMediaTime() - began) * 1000)) ms")
            if arguments.contains("esc") { after(1.5) { send(.keyDown) } }
            if arguments.contains("click") { after(1.5) { send(.leftMouseDown) } }
            after(2.5) { print("  at 2.5 s: frames \(controller.framesDrawn), loose \(shots())") }
            after(8) {
                print("  result: \(model.outcome?.headline ?? "none, back in the bar"), loose \(shots())")
                if model.canUndo { model.undo(); print("  undo: \(model.outcome?.headline ?? "none")") }
                print("  end: loose \(shots()), Demo folder \(FileManager.default.fileExists(atPath: desktop.appendingPathComponent("Demo").path) ? "left" : "gone")")
                NSApp.terminate(nil)
            }
        }
    }
}
