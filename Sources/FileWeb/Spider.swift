import simd
import SwiftUI

/// One spider, drawn from the same numbers in the bar (SwiftUI) and in the web (Metal).
/// Unit coordinates: about -1...1, head towards +y.
enum Spider {
    static let abdomen = (center: SIMD2<Float>(0, -0.3), radius: SIMD2<Float>(0.3, 0.4))
    static let head = (center: SIMD2<Float>(0, 0.16), radius: SIMD2<Float>(0.2, 0.2))
    static let eyes: [SIMD2<Float>] = [[-0.075, 0.27], [0.075, 0.27]]

    /// Eight legs as (hip, knee, foot). `step` wiggles them.
    static func legs(step: Float) -> [[SIMD2<Float>]] {
        let knees: [SIMD2<Float>] = [[0.5, 0.72], [0.72, 0.34], [0.74, -0.18], [0.54, -0.52]]
        let feet: [SIMD2<Float>] = [[0.66, 1.12], [1.12, 0.5], [1.1, -0.6], [0.7, -1.04]]
        var legs: [[SIMD2<Float>]] = []
        for side in [Float(-1), 1] {
            for i in 0..<4 {
                let swing = sin(step + Float(i) * 1.7 + (side > 0 ? 0 : .pi)) * 0.055
                let hip = SIMD2<Float>(side * 0.12, 0.2 - Float(i) * 0.11)
                let knee = SIMD2<Float>(side * knees[i].x, knees[i].y + swing)
                let foot = SIMD2<Float>(side * (feet[i].x + swing), feet[i].y + swing)
                legs.append([hip, knee, foot])
            }
        }
        return legs
    }
}

struct SpiderView: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            SwiftUI.Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                // Mostly still, with a small fidget now and then.
                let step = sin(time * 0.9) > 0.8 ? Float(time * 11) : 0
                let unit = size.height * 0.4
                func place(_ p: SIMD2<Float>) -> CGPoint {
                    CGPoint(x: size.width / 2 + CGFloat(p.x) * unit, y: size.height / 2 - CGFloat(p.y) * unit)
                }
                for leg in Spider.legs(step: step) {
                    var path = Path()
                    path.move(to: place(leg[0]))
                    path.addQuadCurve(to: place(leg[2]), control: place(leg[1] * 1.08))
                    context.stroke(path, with: .color(.primary), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
                for part in [Spider.abdomen, Spider.head] {
                    let c = place(part.center)
                    let w = CGFloat(part.radius.x) * unit, h = CGFloat(part.radius.y) * unit
                    context.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - h, width: w * 2, height: h * 2)),
                                 with: .color(.primary))
                }
                for eye in Spider.eyes {
                    let c = place(eye)
                    context.fill(Path(ellipseIn: CGRect(x: c.x - 1.3, y: c.y - 1.3, width: 2.6, height: 2.6)),
                                 with: .color(.red))
                }
            }
        }
        .frame(width: 42, height: 42)
    }
}
