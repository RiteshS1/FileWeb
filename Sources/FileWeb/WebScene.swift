import AppKit
import Metal
import simd

private typealias V = SIMD2<Float>

private func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }
private func progress(_ t: Float, _ from: Float, _ length: Float) -> Float { clamp01((t - from) / length) }
private func easeOut(_ x: Float) -> Float { 1 - pow(1 - x, 3) }
private func easeIn(_ x: Float) -> Float { x * x * x }
private func overshoot(_ x: Float) -> Float { 1 + 2.7 * pow(x - 1, 3) + 1.7 * pow(x - 1, 2) }
private func mix2(_ a: V, _ b: V, _ t: Float) -> V { a + (b - a) * t }
private func noise(_ n: Int) -> Float {
    let x = sin(Float(n) * 127.1 + 311.7) * 43758.547
    return x - floor(x)
}
private func bezier(_ a: V, _ c: V, _ b: V, _ t: Float) -> V { mix2(mix2(a, c, t), mix2(c, b, t), t) }
private func smooth(_ x: Float) -> Float { x * x * (3 - 2 * x) }
private func smoother(_ x: Float) -> Float { x * x * x * (x * (x * 6 - 15) + 10) }
private func turn(_ v: V, _ a: Float) -> V { V(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a)) }

/// The whole shot as a function of time, so any frame can be drawn on its own.
///
/// A spider drops from the search bar and shoots one thread to one file after
/// another. Each file is carried onto an orb web that weaves itself. A big haul
/// gets several webs in different directions. The webs bunch up and fall
/// together into one folder.
final class WebScene {
    private struct Tile {
        var home: V
        var node: V
        var cell: Int
        var fire: Float
        var tilt: Float
        var web = 0
    }

    private struct Web {
        var center: V
        var radius: Float
    }

    /// More files, more webs.
    static func webCount(_ files: Int) -> Int { files <= 24 ? 1 : files <= 70 ? 2 : files <= 150 ? 3 : 4 }

    /// Left to right, as fractions of the screen, clear of the search bar and the folder.
    private static func webs(_ n: Int, in size: V) -> [Web] {
        let places: [V]
        let radius: Float
        switch n {
        case 1: places = [V(0.5, 0.44)]; radius = min(size.y * 0.248, size.x * 0.3)
        case 2: places = [V(0.27, 0.43), V(0.73, 0.43)]; radius = min(size.y * 0.21, size.x * 0.16)
        case 3: places = [V(0.2, 0.5), V(0.5, 0.38), V(0.8, 0.5)]; radius = min(size.y * 0.18, size.x * 0.12)
        default:
            places = [V(0.16, 0.55), V(0.34, 0.37), V(0.66, 0.37), V(0.84, 0.55)]
            radius = min(size.y * 0.165, size.x * 0.103)
        }
        return places.map { Web(center: $0 * size, radius: radius) }
    }

    static let flight: Float = 0.24
    static let carry: Float = 0.7
    private static let spokes = 16
    private static let rings = 9
    private static let cells = 16
    private static let cell = 160

    let size: SIMD2<Float>
    let duration: Float
    /// Files move as the first one is caught, so real icons vanish under their copies.
    let commitTime: Float = 0.45
    private var webs: [Web] = []
    private let spider: V
    private let perch: V
    private let folderAt: V
    private var tiles: [Tile] = []
    private let tileSize: Float
    private let woven: Float
    private let drop: Float
    private var spokeAngle: [Float] = []
    private var spokeReach: [Float] = []

    private var atlas: MTLTexture?
    private var back: MTLTexture?
    private var front: MTLTexture?
    private var label: MTLTexture?

    /// Icon spots from Finder where known, otherwise a stable scatter below the bar.
    static func startPoints(for files: [URL], icons: [String: CGPoint], in size: CGSize) -> [CGPoint] {
        files.enumerated().map { i, file in
            if let p = icons[file.lastPathComponent.precomposedStringWithCanonicalMapping] {
                return CGPoint(x: min(p.x, size.width - 40), y: min(max(p.y, 40), size.height - 40))
            }
            let u = (Double(i) * 0.754877 + 0.08).truncatingRemainder(dividingBy: 1)
            let v = (Double(i) * 0.569840 + 0.71).truncatingRemainder(dividingBy: 1)
            return CGPoint(x: size.width * (0.05 + 0.9 * u), y: size.height * (0.24 + 0.52 * v))
        }
    }

    /// `perch` is the point under the search bar the spider hangs from.
    init(renderer: WebRenderer, size: CGSize, perch: CGPoint, points: [CGPoint], images: [NSImage?], folderName: String) {
        self.size = V(Float(size.width), Float(size.height))
        self.perch = V(Float(perch.x), Float(perch.y))
        spider = self.perch + V(0, 44)
        folderAt = V(Float(size.width) / 2, Float(size.height) * 0.815)

        for i in 0..<Self.spokes {
            spokeAngle.append((Float(i) + (noise(i + 3) - 0.5) * 0.35) / Float(Self.spokes) * 2 * .pi - .pi / 2)
            spokeReach.append(1.14 + noise(i + 41) * 0.2)
        }

        let count = points.count
        let webs = Self.webs(Self.webCount(count), in: self.size)
        self.webs = webs
        // Each web takes the files nearest its side, so threads rarely cross.
        var webOf = [Int](repeating: 0, count: count)
        for (rank, i) in points.indices.sorted(by: { points[$0].x < points[$1].x }).enumerated() {
            webOf[i] = rank * webs.count / count
        }
        let each = (count + webs.count - 1) / webs.count
        tileSize = count == 1 ? 168 : count <= 3 ? 136 : count <= 8 ? 108 : count <= 20 ? 82
            : each <= 36 ? 52 : each <= 50 ? 46 : 40
        let angles = spokeAngle
        let layouts = webs.indices.map { web in
            Self.layout(count: webOf.filter { $0 == web }.count, angles: angles, radius: webs[web].radius)
        }
        var filled = [Int](repeating: 0, count: webs.count)
        // The first few are slow enough to follow one by one; the rest quicken.
        let span: Float = count < 2 ? 0 : min(0.45 * Float(count - 1), 2.2)
        tiles = points.enumerated().map { i, p in
            let along: Float = count < 2 ? 0 : Float(i) / Float(count - 1)
            let web = webOf[i], nodes = layouts[web], k = filled[web]
            filled[web] += 1
            var node = webs[web].center + nodes[k % nodes.count]
            // Extra files pile onto the same knots.
            let layer = k / nodes.count
            if layer > 0 { node += V(noise(i) - 0.5, noise(i + 7) - 0.5) * 16 }
            return Tile(home: V(Float(p.x), Float(p.y)), node: node, cell: i % (Self.cells * Self.cells),
                        fire: 0.45 + span * pow(along, 0.6), tilt: (noise(i + 19) - 0.5) * (count == 1 ? 0.04 : 0.16), web: web)
        }
        let settled = (tiles.map(\.fire).max() ?? 0.45) + Self.flight + Self.carry
        woven = max(settled, 2.2)
        drop = woven + 0.55
        duration = drop + 2.05

        buildTextures(renderer, images: images, count: count, folderName: folderName)
    }

    /// Where the files sit on the web: one in the middle, a few on a ring, many on three rings.
    private static func layout(count: Int, angles: [Float], radius: Float) -> [V] {
        func at(_ spoke: Int, _ fraction: Float) -> V {
            let a = angles[((spoke % spokes) + spokes) % spokes]
            return V(cos(a), sin(a)) * radius * fraction
        }
        switch count {
        case 0, 1: return [V(0, 0)]
        case 2: return [at(12, 0.5), at(4, 0.5)]
        case 3: return [at(0, 0.56), at(5, 0.56), at(11, 0.56)]
        case 4...8: return (0..<count).map { at($0 * spokes / count, 0.62) }
        case 9...16: return (0..<count).map { at($0, $0 % 2 == 0 ? 0.74 : 0.46) }
        default:
            var nodes = [V(0, 0)]
            for i in 0..<8 { nodes.append(at(i * 2, 0.3)) }
            for i in 0..<16 { nodes.append(at(i, 0.6)) }
            for i in 0..<16 { nodes.append(at(i, 0.9)) }
            return nodes
        }
    }

    // MARK: - Textures

    private func buildTextures(_ renderer: WebRenderer, images: [NSImage?], count: Int, folderName: String) {
        let cell = CGFloat(Self.cell)
        atlas = renderer.texture(width: Self.cells * Self.cell, height: Self.cells * Self.cell) { context in
            for i in 0..<min(images.count, Self.cells * Self.cells) {
                let origin = CGPoint(x: CGFloat(i % Self.cells) * cell, y: CGFloat(i / Self.cells) * cell)
                let card = CGRect(origin: origin, size: CGSize(width: cell, height: cell)).insetBy(dx: 8, dy: 26)
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -6), blur: 10, color: CGColor(gray: 0, alpha: 0.5))
                context.setFillColor(CGColor(gray: 0.98, alpha: 1))
                context.addPath(CGPath(roundedRect: card, cornerWidth: 10, cornerHeight: 10, transform: nil))
                context.fillPath()
                context.restoreGState()
                let inner = card.insetBy(dx: 4, dy: 4)
                context.saveGState()
                context.addPath(CGPath(roundedRect: inner, cornerWidth: 7, cornerHeight: 7, transform: nil))
                context.clip()
                if let image = images[i], image.size.width > 0, image.size.height > 0 {
                    let scale = max(inner.width / image.size.width, inner.height / image.size.height)
                    let fit = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    image.draw(in: CGRect(x: inner.midX - fit.width / 2, y: inner.midY - fit.height / 2,
                                          width: fit.width, height: fit.height),
                               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                } else {
                    context.setFillColor(CGColor(gray: 0.8, alpha: 1))
                    context.fill(inner)
                }
                context.restoreGState()
            }
        }

        func shade(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
        func fill(_ context: CGContext, _ path: CGPath, _ top: CGColor, _ bottom: CGColor, shadow: CGFloat) {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -shadow / 2), blur: shadow, color: CGColor(gray: 0, alpha: 0.45))
            context.addPath(path)
            context.setFillColor(bottom)
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(path)
            context.clip()
            let gradient = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1])!
            let box = path.boundingBox
            context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY),
                                       end: CGPoint(x: box.midX, y: box.maxY), options: [])
            context.restoreGState()
        }
        // The folder's back, with its tab.
        back = renderer.texture(width: 512, height: 384) { context in
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 40, y: 92))
            p.addQuadCurve(to: CGPoint(x: 72, y: 56), control: CGPoint(x: 40, y: 56))
            p.addLine(to: CGPoint(x: 182, y: 56))
            p.addCurve(to: CGPoint(x: 238, y: 96), control1: CGPoint(x: 212, y: 56), control2: CGPoint(x: 212, y: 96))
            p.addLine(to: CGPoint(x: 440, y: 96))
            p.addQuadCurve(to: CGPoint(x: 472, y: 128), control: CGPoint(x: 472, y: 96))
            p.addLine(to: CGPoint(x: 472, y: 320))
            p.addQuadCurve(to: CGPoint(x: 440, y: 352), control: CGPoint(x: 472, y: 352))
            p.addLine(to: CGPoint(x: 72, y: 352))
            p.addQuadCurve(to: CGPoint(x: 40, y: 320), control: CGPoint(x: 40, y: 352))
            p.closeSubpath()
            fill(context, p, shade(0.24, 0.62, 0.87), shade(0.11, 0.42, 0.68), shadow: 30)
        }
        // The front flap, with a lit top edge.
        front = renderer.texture(width: 512, height: 256) { context in
            let p = CGPath(roundedRect: CGRect(x: 28, y: 12, width: 456, height: 222),
                           cornerWidth: 34, cornerHeight: 34, transform: nil)
            fill(context, p, shade(0.62, 0.87, 0.99), shade(0.27, 0.66, 0.91), shadow: 14)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.75))
            context.setLineWidth(3)
            context.move(to: CGPoint(x: 56, y: 15))
            context.addLine(to: CGPoint(x: 456, y: 15))
            context.strokePath()
        }
        label = renderer.texture(width: 800, height: 176) { _ in
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
            shadow.shadowBlurRadius = 9
            func line(_ text: String, _ y: CGFloat, _ points: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat) {
                (text as NSString).draw(in: NSRect(x: 20, y: y, width: 760, height: points * 1.4), withAttributes: [
                    .font: NSFont.systemFont(ofSize: points, weight: weight),
                    .foregroundColor: NSColor.white.withAlphaComponent(alpha),
                    .paragraphStyle: style, .shadow: shadow])
            }
            line(folderName, 12, 52, .semibold, 1)
            line(count == 1 ? "1 file" : "\(count) files", 90, 40, .regular, 0.75)
        }
    }

    // MARK: - Shapes

    /// The fall: everything on the web passes through this. It cinches into a
    /// sack (the rim lagging behind the middle), lifts a little, then drops.
    private func warp(_ p: V, at t: Float, web: Web) -> (V, Float) {
        guard t > drop - 0.001 else { return (p, 1) }
        let offset = p - web.center
        let out = clamp01(simd_length(offset) / (web.radius * 1.3))
        let gather = smoother(progress(t, drop + out * 0.08, 0.55))
        let fall = progress(t, drop + 0.55 + out * 0.025, 0.52)
        var q = web.center + offset * (1 - 0.91 * gather)
        q.y += sin(.pi * progress(t, drop + 0.2, 0.42)) * -34
        let mouth = folderAt + V(0, -26)
        let g = fall * fall
        q += (mouth - web.center) * V(g, g)
        return (q, 1 - 0.72 * gather)
    }

    /// Silk with a soft shadow and a thin bright core.
    private func silk(_ canvas: inout Canvas, _ path: [V], width: Float, alpha: Float) {
        guard alpha > 0.004 else { return }
        canvas.ribbon(path.map { $0 + V(3, 6) }, color: [0, 0, 0, 0.3 * alpha], paint: .soft) { _ in width * 3 }
        canvas.ribbon(path, color: [0.7, 0.82, 1, 0.2 * alpha], paint: .soft) { _ in width * 4.5 }
        canvas.ribbon(path, color: [0.96, 0.98, 1, alpha]) { _ in width }
    }

    private func line(_ a: V, _ b: V, sag: Float, wave: Float, phase: Float, segments: Int) -> [V] {
        let d = b - a
        let n = V(-d.y, d.x) / max(simd_length(d), 0.001)
        return (0...segments).map { i in
            let s = Float(i) / Float(segments)
            var p = a + d * s
            p.y += sag * 4 * s * (1 - s)
            p += n * (wave * sin(.pi * s) * sin(s * 15 - phase))
            return p
        }
    }

    private func spokePoint(_ web: Web, _ i: Int, _ fraction: Float) -> V {
        let a = spokeAngle[i % Self.spokes]
        return web.center + V(cos(a), sin(a)) * web.radius * fraction
    }

    /// Hub, spokes, outer frame, then one long spiral from the inside out.
    private func orbWeb(_ canvas: inout Canvas, _ web: Web, at t: Float, fade: Float) {
        let center = web.center
        let breathe = 1 + 0.006 * sin(t * 4.2)
        // Each point of the web is placed through the fall, so it collapses as cloth.
        func bent(_ path: [V]) -> [V] { path.map { warp(center + ($0 - center) * breathe, at: t, web: web).0 } }
        let loosen = 1 - progress(t, drop + 0.1, 0.35)   // anchors let go

        for i in 0..<Self.spokes {
            let grow = smooth(progress(t, 0.6 + Float(i * 7 % Self.spokes) * 0.045, 0.45))
            guard grow > 0 else { continue }
            let reach = spokeReach[i] * grow * (0.62 + 0.38 * (t > drop ? loosen : 1))
            let spoke = (0...14).map { center + (spokePoint(web, i, reach) - center) * (Float($0) / 14) }
            silk(&canvas, bent(spoke), width: 1.5, alpha: 0.9 * fade)
        }
        for i in 0..<Self.spokes {
            let grow = smooth(progress(t, 1.05 + Float(i) * 0.03, 0.3))
            guard grow > 0 else { continue }
            let a = spokePoint(web, i, spokeReach[i]), b = spokePoint(web, i + 1, spokeReach[(i + 1) % Self.spokes])
            let dip = mix2((a + b) / 2, center, 0.1)
            let frame = (0...10).map { bezier(a, dip, b, Float($0) / 10 * grow) }
            silk(&canvas, bent(frame), width: 1.1, alpha: 0.8 * fade * loosen)
        }

        // The spiral: one thread, sagging towards the hub between spokes.
        let total = Self.rings * Self.spokes
        let laid = smooth(progress(t, 1.0, max(woven - 1.0, 1))) * Float(total)
        for step in 0..<total where Float(step) < laid {
            func fraction(_ n: Int) -> Float { 0.12 + 0.88 * Float(n) / Float(total) }
            let i = step % Self.spokes
            let a = spokePoint(web, i, fraction(step) * (0.97 + 0.06 * noise(step)))
            let b = spokePoint(web, i + 1, fraction(step + 1) * (0.97 + 0.06 * noise(step + 1)))
            let dip = mix2((a + b) / 2, center, 0.17)
            let part = min(laid - Float(step), 1)
            let curve = (0...7).map { bezier(a, dip, b, Float($0) / 7 * part) }
            silk(&canvas, bent(curve), width: 0.95, alpha: 0.82 * fade)
        }
        let knot = smooth(progress(t, 0.9, 0.5))
        if knot > 0 {
            for ring in 1...3 {
                let loop = (0...32).map { n -> V in
                    let a = Float(n) / 32 * 2 * .pi * knot
                    return center + V(cos(a), sin(a)) * (Float(ring) * 5 + 2 * sin(a * 7 + Float(ring)))
                }
                silk(&canvas, bent(loop), width: 1, alpha: 0.75 * fade)
            }
        }
    }

    // MARK: - Files and spider

    private func tilePose(_ tile: Tile, at t: Float) -> (spot: V, angle: Float, scale: Float) {
        let hit = tile.fire + Self.flight
        let p = smoother(progress(t, hit, Self.carry))
        let lift = V(0, -70 - 0.08 * simd_distance(tile.home, tile.node))
        var spot = bezier(tile.home, mix2(tile.home, tile.node, 0.5) + lift, tile.node, p)
        // A small jolt when caught, and a settle-swing on arrival.
        let caught = t - hit
        if caught > 0 { spot.y += sin(caught * 34) * exp(-caught * 9) * 7 }
        let landed = t - hit - Self.carry
        if landed > 0 { spot.y += sin(landed * 15) * exp(-landed * 6) * 9 }
        let start: Float = tileSize > 100 ? 0.5 : 0.82
        return (spot, tile.tilt * p, start + (1 - start) * p)
    }

    private func drawSpider(_ canvas: inout Canvas, at position: V, facing: V, step: Float, alpha: Float) {
        guard alpha > 0 else { return }
        let unit: Float = 36
        let angle = atan2(facing.y, facing.x) - .pi / 2
        // Unit coords have the head towards +y, which is "forward" here.
        func place(_ p: V) -> V { position + turn(p * unit, angle) }
        let ink: SIMD4<Float> = [0.06, 0.07, 0.1, alpha]
        let rim: SIMD4<Float> = [0.75, 0.86, 1, 0.75 * alpha]
        canvas.quad(center: position, size: V(repeating: 110), color: [0.6, 0.75, 1, 0.3 * alpha], paint: .glow)
        for pass in [(rim, Float(2.2)), (ink, Float(0))] {
            for leg in Spider.legs(step: step) {
                let curve = (0...10).map { place(bezier(leg[0], leg[1] * 1.08, leg[2], Float($0) / 10)) }
                canvas.ribbon(curve, color: pass.0) { s in 3.6 - 2.2 * s + pass.1 }
            }
            for part in [Spider.abdomen, Spider.head] {
                canvas.quad(center: place(part.center), size: part.radius * unit * 2 + V(repeating: pass.1),
                            angle: angle, color: pass.0, paint: .disc)
            }
        }
        canvas.quad(center: place(Spider.abdomen.center + V(-0.09, 0.08)), size: V(repeating: 9),
                    color: [0.6, 0.72, 0.95, 0.55 * alpha], paint: .glow)
        for eye in Spider.eyes {
            canvas.quad(center: place(eye), size: V(repeating: 5), color: [1, 0.25, 0.2, alpha], paint: .disc)
        }
    }

    // MARK: - Frame

    func draw(at t: Float) -> Canvas {
        var canvas = Canvas()
        let appear = smooth(progress(t, 0, 0.35))
        let leave = 1 - smooth(progress(t, duration - 0.4, 0.4))

        canvas.quad(center: size / 2, size: size, color: [0.01, 0.02, 0.05, 0.58 * appear * leave], paint: .flat)
        canvas.quad(center: size / 2, size: size, color: [0, 0, 0.02, 0.4 * appear * leave], paint: .vignette)
        for web in webs {
            canvas.quad(center: web.center, size: V(repeating: web.radius * 3.4),
                        color: [0.3, 0.45, 0.8, 0.16 * appear * (1 - progress(t, drop + 0.4, 0.5))], paint: .glow)
        }

        // The folder rises as the web finishes; its flap swings open for the catch.
        let rise = overshoot(progress(t, woven - 0.5, 0.6))
        let open = smooth(progress(t, drop + 0.1, 0.4)) * (1 - smooth(progress(t, drop + 1.12, 0.22)))
        let landed = t - (drop + 1.12)
        var squash = V(1, 1)
        if landed > 0 { squash += V(0.09, -0.1) * (sin(landed * 24) * exp(-landed * 7)) }
        let width: Float = 214 * squash.x, tall = 0.9 * squash.y
        let base = folderAt + V(0, 82 + (1 - rise) * 260)
        func corners(_ w: Float, _ top: Float, _ bottom: Float, _ flare: Float) -> [V] {
            [base + V(-w / 2 - flare, -top), base + V(w / 2 + flare, -top),
             base + V(-w / 2, -bottom), base + V(w / 2, -bottom)]
        }
        if rise > 0 {
            canvas.quad(center: base + V(0, -60), size: V(520, 420),
                        color: [0.35, 0.65, 1, (0.22 + 0.3 * open) * leave], paint: .glow)
            canvas.sheet(corners(width, 177 * tall, 0, 0), texture: back, alpha: leave)
        }

        for web in webs { orbWeb(&canvas, web, at: t, fade: (1 - progress(t, drop + 0.75, 0.35)) * leave) }

        // Where the spider is and what it is aiming at.
        let descend = overshoot(progress(t, 0.02, 0.4))
        let climb = smooth(progress(t, woven + 0.1, 0.5))
        var at = mix2(perch, spider, descend * (1 - climb))
        var aim = size / 2
        var recoil: Float = 0
        var latest: Float = -1
        for tile in tiles where tile.fire <= t && tile.fire > latest {
            latest = tile.fire
            aim = tilePose(tile, at: t).spot
            recoil = exp(-(t - tile.fire) * 14)
        }
        let facing = simd_normalize(aim - at + V(0, 0.001))
        at -= facing * recoil * 9

        // Shoot, catch, carry: one thread per file.
        for tile in tiles {
            let shot = progress(t, tile.fire, Self.flight)
            guard shot > 0 else { continue }
            let pose = tilePose(tile, at: t)
            let hit = tile.fire + Self.flight
            let docked = progress(t, hit + Self.carry, 0.3)
            if shot < 1 {
                let head = mix2(at, pose.spot, easeOut(shot))
                silk(&canvas, line(at, head, sag: 0, wave: 13 * (1 - shot), phase: t * 40, segments: 30), width: 2.1, alpha: 1)
                canvas.quad(center: head, size: V(repeating: 26), color: [1, 1, 1, 0.95], paint: .glow)
            } else if docked < 1 {
                // The dragline lets go of the spider and settles back to the hub as a strand.
                let web = webs[tile.web]
                let start = mix2(at, warp(web.center, at: t, web: web).0, smooth(progress(t, hit + 0.25, Self.carry - 0.1)))
                let end = warp(pose.spot, at: t, web: web).0
                silk(&canvas, line(start, end, sag: 16 * progress(t, hit, 0.3), wave: 7 * exp(-(t - hit) * 6),
                                   phase: t * 45, segments: 22), width: 1.8, alpha: (1 - docked) * leave)
            }
            let flash = progress(t, hit, 0.3)
            if flash > 0 && flash < 1 {
                canvas.quad(center: pose.spot, size: V(repeating: tileSize * (0.6 + 1.1 * flash)),
                            color: [0.9, 0.95, 1, 0.6 * (1 - flash)], paint: .glow)
            }
        }

        // The files, each wrapped in a few strands once caught.
        let gone = progress(t, drop + 1.05, 0.12)
        let cells = Float(Self.cells)
        for tile in tiles {
            let pose = tilePose(tile, at: t)
            let (spot, shrink) = warp(pose.spot, at: t, web: webs[tile.web])
            let side = tileSize * pose.scale * shrink
            let region = SIMD4<Float>(Float(tile.cell % Self.cells) / cells, Float(tile.cell / Self.cells) / cells,
                                      1 / cells, 1 / cells)
            canvas.quad(center: spot, size: V(repeating: side), angle: pose.angle,
                        color: [1, 1, 1, appear * (1 - gone) * leave], texture: atlas, region: region, paint: .image)
            let wrapped = progress(t, tile.fire + Self.flight, 0.25) * (1 - gone)
            if wrapped > 0 && (tiles.count <= 60 || tile.cell % 3 == 0) {
                for k in 0..<2 {
                    let y = (Float(k) - 0.5) * side * 0.3
                    let a = spot + turn(V(-side * 0.47, y - side * 0.12), pose.angle)
                    let b = spot + turn(V(side * 0.47, y + side * 0.12), pose.angle)
                    canvas.ribbon([a, mix2(a, b, wrapped)], color: [1, 1, 1, 0.55 * wrapped * leave]) { _ in 1.1 }
                }
            }
        }

        // Silk wound round the bundle until it is a cocoon.
        let cinch = smooth(progress(t, drop + 0.25, 0.45)) * (1 - gone)
        for web in webs where cinch > 0 {
            let (heart, _) = warp(web.center, at: t, web: web)
            let r: Float = tiles.count <= 3 ? 46 : webs.count == 1 ? 54 : 40
            canvas.quad(center: heart, size: V(r * 3.4, r * 2.9), color: [0.85, 0.92, 1, 0.45 * cinch * leave], paint: .glow)
            canvas.quad(center: heart, size: V(r * 2, r * 1.7), color: [0.92, 0.95, 1, 0.5 * cinch * leave], paint: .disc)
            for loop in 0..<26 {
                let tiltBy = noise(loop + 5) * 6.28
                let squeeze = 0.18 + 0.62 * noise(loop + 70)
                let start = noise(loop + 9) * 6.28 + t * 2.5
                let sweep = 6.28 * cinch * (0.55 + 0.45 * noise(loop + 31))
                let arc = (0...28).map { n -> V in
                    let a = start + Float(n) / 28 * sweep
                    return heart + turn(V(cos(a) * r, sin(a) * r * squeeze), tiltBy)
                }
                canvas.ribbon(arc, color: [1, 1, 1, 0.62 * cinch * leave]) { s in 0.5 + 1.1 * sin(.pi * s) }
            }
        }

        if rise > 0 {
            // The flap leans toward the viewer as it opens.
            canvas.sheet(corners(width * 1.04, (132 - 48 * open) * tall, -6, 30 * open), texture: front, alpha: leave)
        }
        if landed > 0 && landed < 0.6 {
            let p = landed / 0.6
            let ring = (0...64).map { n -> V in
                let a = Float(n) / 64 * 2 * .pi
                return folderAt + V(cos(a), sin(a) * 0.5) * (120 + 220 * easeOut(p))
            }
            canvas.ribbon(ring, color: [0.75, 0.88, 1, 0.6 * (1 - p)], paint: .soft) { _ in 20 * (1 - p) + 3 }
            for i in 0..<26 {
                let a = -.pi * (0.1 + 0.8 * noise(i * 3))
                let speed = 150 + 260 * noise(i * 3 + 1)
                let spot = folderAt + V(cos(a), sin(a)) * speed * landed + V(0, -40 + 420 * landed * landed)
                canvas.quad(center: spot, size: V(repeating: 4 + 6 * noise(i)), color: [1, 1, 1, 1 - p], paint: .glow)
            }
        }
        let named = smooth(progress(t, woven - 0.2, 0.4))
        if named > 0 {
            canvas.quad(center: base + V(0, 38), size: V(400, 88), color: [1, 1, 1, named * leave],
                        texture: label, paint: .image)
        }

        // The spider on its dragline, above everything.
        if climb < 1 {
            silk(&canvas, line(perch, at, sag: 0, wave: 2 * recoil, phase: t * 30, segments: 10), width: 1, alpha: appear)
            drawSpider(&canvas, at: at, facing: facing, step: t * 9 * (recoil + 0.25), alpha: appear * (1 - climb) * leave)
        }
        return canvas
    }
}
