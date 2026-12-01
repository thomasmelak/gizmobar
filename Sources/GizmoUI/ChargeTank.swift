import SwiftUI
import GizmoCore

/// A battery lying on its side, drawn in perspective, filling with liquid
/// to the charge level. The charge sets the liquid's colour (red when low,
/// through amber and yellow, to green when full); the charging power sets
/// how fast its surface waves and the inflow streaks move.
struct ChargeTank: View {
    /// 0...1.
    let level: Double
    /// Power going into the battery, W. 0 when not charging.
    let watts: Double
    /// Bar size: thinner outline, fewer streaks, no glow.
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: compact ? 1.0 / 30 : 1.0 / 60, paused: false)) { context in
            let t = context.date.timeIntervalSinceReferenceDate * (reduceMotion ? 0.2 : 1)
            Canvas { g, size in
                draw(g, size, t: t)
            }
        }
        .accessibilityLabel("Battery \(Int((level * 100).rounded())) percent, charging at \(Int(watts.rounded())) watts")
    }

    // MARK: Colour and speed

    /// Charge (0...1) to colour.
    static let stops: [(Double, SIMD3<Double>)] = [
        (0, [255, 59, 48]), (0.15, [255, 59, 48]), (0.35, [255, 149, 0]),
        (0.6, [255, 214, 10]), (0.85, [52, 199, 89]), (1, [52, 199, 89]),
    ]

    static func rgb(level: Double) -> SIMD3<Double> {
        let l = min(max(level, 0), 1)
        for i in 1..<stops.count where l <= stops[i].0 {
            let (a, ca) = stops[i - 1], (b, cb) = stops[i]
            let f = (l - a) / max(b - a, 0.0001)
            return ca + (cb - ca) * f
        }
        return stops[stops.count - 1].1
    }

    static func color(_ c: SIMD3<Double>, _ shade: Double = 1, _ alpha: Double = 1) -> Color {
        func v(_ x: Double) -> Double { min(max(x * shade, 0), 255) / 255 }
        return Color(red: v(c.x), green: v(c.y), blue: v(c.z), opacity: alpha)
    }

    static func speed(_ w: Double) -> Double { w <= 0 ? 0.15 : 0.5 + w.squareRoot() / 3.2 }

    /// Surface offset along 0...1.
    static func wave(_ x: Double, _ t: Double, _ amp: Double) -> Double {
        amp * (sin(x * 7 + t * 2.1) * 0.6 + sin(x * 13 - t * 3.3) * 0.3 + sin(x * 3 + t * 1.2) * 0.4)
    }

    // MARK: Drawing

    private func draw(_ g: GraphicsContext, _ size: CGSize, t: Double) {
        let c = Self.rgb(level: level)
        let w = size.width, h = size.height
        // Front face F, pushed back by `d` (up and to the right) for depth.
        let dx = compact ? max(2.5, h * 0.14) : min(w, h) * 0.13
        let d = CGSize(width: dx, height: -dx * 0.6)
        let nub = compact ? max(2, w * 0.07) : w * 0.035
        let x0 = compact ? 0.5 : w * 0.05
        let x1 = w - dx - nub - (compact ? 0.5 : w * 0.05)
        let yT = compact ? -d.height + 0.5 : h * 0.3
        let yB = compact ? h - 0.5 : h * 0.84
        let front = CGRect(x: x0, y: yT, width: x1 - x0, height: yB - yT)
        let radius = compact ? 1.5 : 5
        let p = min(max(level, 0), 1)
        let s = Self.speed(watts) * t
        let amp = (compact ? 0.5 : 3.5) * (0.4 + min(watts, 140) / 90)
        let fillX = x0 + (x1 - x0) * p
        let lw = compact ? 0.7 : 1.1
        let line = Color.white.opacity(compact ? 0.6 : 0.45)

        func quad(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ e: CGPoint) -> Path {
            var q = Path()
            q.move(to: a); q.addLine(to: b); q.addLine(to: c); q.addLine(to: e); q.closeSubpath()
            return q
        }
        func back(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x + d.width, y: pt.y + d.height) }
        let tl = CGPoint(x: x0, y: yT), tr = CGPoint(x: x1, y: yT), br = CGPoint(x: x1, y: yB)
        let topFace = quad(tl, back(tl), back(tr), tr)
        let sideFace = quad(tr, back(tr), back(br), br)
        let frontFace = Path(roundedRect: front, cornerRadius: radius)

        // Empty glass: faint faces, the side darker.
        g.fill(topFace, with: .color(.white.opacity(0.06)))
        g.fill(sideFace, with: .color(.white.opacity(0.03)))
        g.fill(frontFace, with: .color(.white.opacity(0.03)))

        // Liquid, clipped to the inside of the battery.
        var inside = g
        var hull = frontFace
        hull.addPath(topFace)
        inside.clip(to: hull)

        if p > 0.005 {
            let edge = min(fillX, x1)
            // Wave along the liquid's leading edge, front and back.
            func edgeX(_ y: Double) -> Double { min(edge + Self.wave(y, s, amp), x1) }
            var face = Path()
            face.move(to: tl)
            for i in 0...30 {
                let y = Double(i) / 30
                face.addLine(to: CGPoint(x: edgeX(y), y: yT + (yB - yT) * y))
            }
            face.addLine(to: CGPoint(x: x0, y: yB))
            face.closeSubpath()
            inside.fill(face, with: .linearGradient(
                Gradient(colors: [Self.color(c, 1.15, 0.95), Self.color(c, 0.95, 0.95), Self.color(c, 0.5, 0.95)]),
                startPoint: CGPoint(x: 0, y: yT), endPoint: CGPoint(x: 0, y: yB)))
            // The end of the liquid seen through the empty glass.
            if edge < x1 - 0.5 {
                let a = CGPoint(x: edgeX(0), y: yT), b = CGPoint(x: edgeX(1), y: yB)
                inside.fill(quad(a, back(a), back(b), b), with: .color(Self.color(c, 0.7, 0.35)))
            }
            // Liquid surface on top.
            let topEdge = CGPoint(x: edgeX(0), y: yT)
            inside.fill(quad(tl, back(tl), back(topEdge), topEdge), with: .linearGradient(
                Gradient(colors: [Self.color(c, 1.45, 0.85), Self.color(c, 1.2, 0.6)]),
                startPoint: tl, endPoint: back(tl)))
            // Full: the side shows the liquid too.
            if p > 0.995 { g.fill(sideFace, with: .color(Self.color(c, 0.6, 0.9))) }
        }

        // Charge flowing in: streaks inside the empty part, from the cap end
        // toward the liquid, on the front and the top only.
        if watts > 0, p < 0.995 {
            let n = compact ? 3 : 8
            let lead = max(x1 - fillX, 1)
            for i in 0..<n {
                let ph = (s * 0.35 + Double(i) * 0.618).truncatingRemainder(dividingBy: 1)
                let lane = Double(i) / Double(max(n - 1, 1))
                // Lanes on the top face (depth) and down the front face.
                let onTop = i % 3 == 0 && !compact
                let x = x1 - ph * lead
                let base = onTop
                    ? CGPoint(x: x + d.width * (0.3 + 0.4 * lane), y: yT + d.height * (0.3 + 0.4 * lane))
                    : CGPoint(x: x, y: yT + (yB - yT) * (0.15 + 0.7 * lane))
                var streak = Path()
                streak.move(to: base)
                streak.addLine(to: CGPoint(x: base.x + (compact ? 2.5 : w * 0.03), y: base.y))
                let fade = min(ph * 4, 1) * (1 - ph)
                inside.stroke(streak, with: .color(Self.color(c, 1.4, fade * 0.9)), lineWidth: compact ? 0.7 : 1.6)
            }
        }

        // Glass sheen across the upper front.
        let sheen = CGRect(x: x0 + radius, y: yT + (yB - yT) * 0.1, width: x1 - x0 - 2 * radius, height: (yB - yT) * 0.12)
        g.fill(Path(roundedRect: sheen, cornerRadius: sheen.height / 2),
               with: .linearGradient(Gradient(colors: [.white.opacity(compact ? 0.12 : 0.18), .white.opacity(0)]),
                                     startPoint: CGPoint(x: sheen.minX, y: 0), endPoint: CGPoint(x: sheen.maxX, y: 0)))

        // Outline: front, top and side edges.
        g.stroke(frontFace, with: .color(line), lineWidth: lw)
        var edges = Path()
        edges.move(to: CGPoint(x: x0 + radius * 0.6, y: yT))
        edges.addLine(to: back(CGPoint(x: x0 + radius * 0.6, y: yT)))
        edges.addLine(to: back(tr))
        edges.addLine(to: back(br))
        edges.addLine(to: br)
        edges.move(to: tr)
        edges.addLine(to: back(tr))
        g.stroke(edges, with: .color(line), lineWidth: lw)

        // Cap: a small block on the side face's centre.
        let mid = CGPoint(x: x1 + d.width / 2, y: (yT + yB) / 2 + d.height / 2)
        let capH = (yB - yT) * 0.4
        let capFront = CGRect(x: mid.x, y: mid.y - capH / 2, width: nub, height: capH)
        let capDepth = CGSize(width: d.width * 0.35, height: d.height * 0.35)
        let ctl = CGPoint(x: capFront.minX, y: capFront.minY), ctr = CGPoint(x: capFront.maxX, y: capFront.minY)
        let cbr = CGPoint(x: capFront.maxX, y: capFront.maxY)
        func capBack(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x + capDepth.width, y: pt.y + capDepth.height) }
        g.fill(quad(ctl, capBack(ctl), capBack(ctr), ctr), with: .color(Color(white: 0.78)))
        g.fill(quad(ctr, capBack(ctr), capBack(cbr), cbr), with: .color(Color(white: 0.42)))
        g.fill(Path(capFront), with: .color(Color(white: 0.6)))

        // Glow around the liquid's edge, stronger with more power.
        if !compact, watts > 0, p > 0.005 {
            let r = (yB - yT) * 1.1
            let cy = (yT + yB) / 2
            var glow = g
            glow.blendMode = .plusLighter
            glow.fill(Path(ellipseIn: CGRect(x: fillX - r, y: cy - r, width: 2 * r, height: 2 * r)),
                      with: .radialGradient(Gradient(colors: [Self.color(c, 1, min(0.3, 0.06 + watts / 500)), Self.color(c, 1, 0)]),
                                            center: CGPoint(x: fillX, y: cy), startRadius: 0, endRadius: r))
        }
    }
}
