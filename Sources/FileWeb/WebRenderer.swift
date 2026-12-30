import AppKit
import Metal
import simd

/// Draws the web with Metal: shaded silk ribbons, soft glows and textured tiles.
/// Coordinates are points with the origin at the top left, like Finder's.
struct Vertex {
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
    var color: SIMD4<Float>
    var mode: Float
}

enum Paint: Float { case silk = 0, image = 1, glow = 2, soft = 3, flat = 4, vignette = 5, disc = 6 }

struct Canvas {
    struct Batch { var texture: MTLTexture?; var start: Int; var count: Int }
    private(set) var vertices: [Vertex] = []
    private(set) var batches: [Batch] = []
    var shake = SIMD2<Float>(0, 0)

    private mutating func use(_ texture: MTLTexture?, adding count: Int) {
        if let last = batches.last, texture == nil || last.texture === texture || last.texture == nil {
            batches[batches.count - 1].count += count
            if texture != nil { batches[batches.count - 1].texture = texture }
        } else {
            batches.append(Batch(texture: texture, start: vertices.count, count: count))
        }
    }

    /// A strip along `points`; `width` is given the position along it, 0...1.
    mutating func ribbon(_ points: [SIMD2<Float>], color: SIMD4<Float>, paint: Paint = .silk,
                         width: (Float) -> Float) {
        guard points.count > 1, color.w > 0.004 else { return }
        var left: [SIMD2<Float>] = [], right: [SIMD2<Float>] = []
        left.reserveCapacity(points.count)
        right.reserveCapacity(points.count)
        for i in points.indices {
            let d = points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)]
            let length = max(simd_length(d), 0.0001)
            let half = width(Float(i) / Float(points.count - 1)) / 2 + 0.6
            let n = SIMD2<Float>(-d.y, d.x) / length * half
            left.append(points[i] + n + shake)
            right.append(points[i] - n + shake)
        }
        use(nil, adding: (points.count - 1) * 6)
        for i in 0..<(points.count - 1) {
            let a = Vertex(position: left[i], uv: [-1, 0], color: color, mode: paint.rawValue)
            let b = Vertex(position: right[i], uv: [1, 0], color: color, mode: paint.rawValue)
            let c = Vertex(position: left[i + 1], uv: [-1, 0], color: color, mode: paint.rawValue)
            let d = Vertex(position: right[i + 1], uv: [1, 0], color: color, mode: paint.rawValue)
            vertices.append(contentsOf: [a, b, c, b, d, c])
        }
    }

    /// A textured shape with free corners (top left, top right, bottom left, bottom right).
    mutating func sheet(_ p: [SIMD2<Float>], texture: MTLTexture?, alpha: Float) {
        guard alpha > 0.004 else { return }
        let uv: [SIMD2<Float>] = [[0, 0], [1, 0], [0, 1], [1, 1]]
        use(texture, adding: 6)
        for i in [0, 1, 2, 1, 3, 2] {
            vertices.append(Vertex(position: p[i] + shake, uv: uv[i], color: [1, 1, 1, alpha], mode: Paint.image.rawValue))
        }
    }

    mutating func quad(center: SIMD2<Float>, size: SIMD2<Float>, angle: Float = 0, color: SIMD4<Float>,
                       texture: MTLTexture? = nil, region: SIMD4<Float> = [0, 0, 1, 1], paint: Paint) {
        guard color.w > 0.004 else { return }
        let c = cos(angle), s = sin(angle)
        func corner(_ x: Float, _ y: Float) -> Vertex {
            let p = SIMD2<Float>(x * size.x / 2, y * size.y / 2)
            let turned = SIMD2<Float>(p.x * c - p.y * s, p.x * s + p.y * c)
            let uv: SIMD2<Float> = paint == .image
                ? [region.x + (x + 1) / 2 * region.z, region.y + (y + 1) / 2 * region.w]
                : [x, y]
            return Vertex(position: center + turned + shake, uv: uv, color: color, mode: paint.rawValue)
        }
        use(texture, adding: 6)
        let a = corner(-1, -1), b = corner(1, -1), d = corner(-1, 1), e = corner(1, 1)
        vertices.append(contentsOf: [a, b, d, b, e, d])
    }
}

final class WebRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float2 position; float2 uv; float4 color; float mode; };
    struct Pixel { float4 position [[position]]; float2 uv; float4 color; float mode [[flat]]; };

    vertex Pixel place(uint i [[vertex_id]], device const Vertex *v [[buffer(0)]],
                       constant float2 &size [[buffer(1)]]) {
        Pixel out;
        float2 p = v[i].position / size * 2.0 - 1.0;
        out.position = float4(p.x, -p.y, 0, 1);
        out.uv = v[i].uv; out.color = v[i].color; out.mode = v[i].mode;
        return out;
    }

    fragment float4 paint(Pixel in [[stage_in]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float4 c = in.color;
        if (in.mode < 0.5) {                       // silk: a lit cylinder
            float u = abs(in.uv.x);
            float edge = saturate((1.0 - u) / max(fwidth(in.uv.x), 0.001));
            float round = sqrt(saturate(1.0 - in.uv.x * in.uv.x));
            float shine = exp(-pow((in.uv.x + 0.3) * 4.0, 2.0));
            float3 rgb = c.rgb * (0.62 + 0.38 * round) + shine * 0.22 * c.rgb;
            float a = c.a * edge;
            return float4(saturate(rgb) * a, a);
        }
        if (in.mode < 1.5) {                       // image, premultiplied
            return image.sample(smooth, in.uv) * c.a;
        }
        if (in.mode < 2.5) {                       // radial glow
            float a = c.a * pow(saturate(1.0 - length(in.uv)), 2.0);
            return float4(c.rgb * a, a);
        }
        if (in.mode > 5.5) {                       // solid anti-aliased disc
            float d = length(in.uv);
            float a = c.a * saturate((1.0 - d) / max(fwidth(d), 0.001));
            return float4(c.rgb * a, a);
        }
        if (in.mode > 3.5) {                       // screen dim: flat, or darker to the edges
            float a = in.mode < 4.5 ? c.a : c.a * smoothstep(0.35, 1.35, length(in.uv));
            return float4(c.rgb * a, a);
        }
        float a = c.a * pow(saturate(1.0 - abs(in.uv.x)), 1.5);   // soft edged ribbon
        return float4(c.rgb * a, a);
    }
    """

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "place")
        descriptor.fragmentFunction = library.makeFunction(name: "paint")
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = .bgra8Unorm
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.sourceAlphaBlendFactor = .one
        target.destinationRGBBlendFactor = .oneMinusSourceAlpha
        target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    /// Draws into `width` x `height` pixels by running `draw` in a CGContext with a top-left origin.
    func texture(width: Int, height: Int, draw: (CGContext) -> Void) -> MTLTexture? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(context)
        NSGraphicsContext.restoreGraphicsState()

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: descriptor), let data = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: data, bytesPerRow: width * 4)
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
        }
        return texture
    }

    @discardableResult
    func render(_ canvas: Canvas, size: SIMD2<Float>, pass: MTLRenderPassDescriptor,
                present drawable: MTLDrawable? = nil) -> MTLCommandBuffer? {
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        if !canvas.vertices.isEmpty,
           let buffer = device.makeBuffer(bytes: canvas.vertices,
                                          length: MemoryLayout<Vertex>.stride * canvas.vertices.count) {
            var size = size
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
            for batch in canvas.batches {
                encoder.setFragmentTexture(batch.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: batch.start, vertexCount: batch.count)
            }
        }
        encoder.endEncoding()
        if let drawable { commands.present(drawable) }
        commands.commit()
        return commands
    }
}
