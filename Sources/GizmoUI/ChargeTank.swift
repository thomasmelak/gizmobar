import SwiftUI
import GizmoCore

/// A battery lying on its side, drawn in perspective, filling with liquid
/// to the charge level. The charging power sets the liquid's colour (blue
/// trickle, green, amber, pink from 90 W) and how fast its surface waves and
/// the inflow streaks from the plug end move.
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

    static let stops: [(Double, SIMD3<Double>)] = [
        (0, [79, 163, 255]), (15, [79, 163, 255]), (30, [61, 220, 151]),
        (60, [255, 176, 32]), (110, [255, 61, 129]), (1000, [255, 61, 129]),
    ]

    static func rgb(_ w: Double) -> SIMD3<Double> {
        for i in 1..<stops.count where w <= stops[i].0 {
            let (a, ca) = stops[i - 1], (b, cb) = stops[i]
            let f = (w - a) / max(b - a, 1)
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
        let c = Self.rgb(watts)
        let w = size.width, h = size.height
        // Body, leaving room for the depth and the terminal on the right.
        let depth = compact ? max(2, h * 0.12) : min(w, h) * 0.12
        let nub = compact ? max(2, w * 0.06) : w * 0.04
        let x0 = compact ? 1.0 : w * 0.06
        let x1 = w - depth - nub - (compact ? 1 : w * 0.06)
        let hh = compact ? (h - depth * 0.6) * 0.42 : h * 0.24
        let cy = h / 2 + depth * 0.3
        let p = min(max(level, 0), 1)
        let s = Self.speed(watts) * t
        let amp = (compact ? 0.6 : 4) * (0.4 + min(watts, 140) / 90)
        let fillX = x0 + (x1 - x0) * p
        let up = CGSize(width: depth, height: -depth * 0.6)
        let radius = compact ? 2.0 : 6

        // Top face of the shell (behind everything).
        var top = Path()
        top.move(to: CGPoint(x: x0, y: cy - hh))
        top.addLine(to: CGPoint(x: x0 + up.width, y: cy - hh + up.height))
        top.addLine(to: CGPoint(x: x1 + up.width, y: cy - hh + up.height))
        top.addLine(to: CGPoint(x: x1, y: cy - hh))
        g.fill(top, with: .color(.white.opacity(0.05)))

        if p > 0.005 {
            // Liquid front face, its leading edge a travelling wave.
            var front = Path()
            front.move(to: CGPoint(x: x0, y: cy - hh))
            for i in 0...30 {
                let y = Double(i) / 30
                front.addLine(to: CGPoint(x: min(fillX + Self.wave(y, s, amp), x1), y: cy - hh + 2 * hh * y))
            }
            front.addLine(to: CGPoint(x: x0, y: cy + hh))
            front.closeSubpath()
            let body = Path(roundedRect: CGRect(x: x0, y: cy - hh, width: x1 - x0, height: 2 * hh), cornerRadius: radius)
            var clipped = g
            clipped.clip(to: body)
            clipped.fill(front, with: .linearGradient(
                Gradient(colors: [Self.color(c, 1.2, 0.95), Self.color(c, 1, 0.95), Self.color(c, 0.45, 0.95)]),
                startPoint: CGPoint(x: 0, y: cy - hh), endPoint: CGPoint(x: 0, y: cy + hh)))

            // Liquid top face.
            let edge = min(fillX + Self.wave(0, s, amp), x1)
            var surface = Path()
            surface.move(to: CGPoint(x: x0, y: cy - hh))
            surface.addLine(to: CGPoint(x: x0 + up.width, y: cy - hh + up.height))
            surface.addLine(to: CGPoint(x: edge + up.width, y: cy - hh + up.height))
            surface.addLine(to: CGPoint(x: edge, y: cy - hh))
            g.fill(surface, with: .color(Self.color(c, 1.35, 0.7)))
        }

        // Inflow streaks from the plug end toward the liquid.
        if watts > 0, p < 0.995 {
            let n = compact ? 3 : 7
            let lead = compact ? 4.0 : w * 0.06
            for i in 0..<n {
                let ph = (s * 0.35 + Double(i) / Double(n)).truncatingRemainder(dividingBy: 1)
                let y = cy - hh * 0.7 + Double(i) / Double(max(n - 1, 1)) * hh * 1.4
                let x = x1 + lead - ph * (x1 - fillX + lead)
                var streak = Path()
                streak.move(to: CGPoint(x: x, y: y))
                streak.addLine(to: CGPoint(x: x + (compact ? 3 : w * 0.035), y: y))
                g.stroke(streak, with: .color(Self.color(c, 1.4, (1 - ph) * 0.8)), lineWidth: compact ? 0.8 : 2)
            }
        }

        // Shell outline.
        let line = Color.white.opacity(compact ? 0.55 : 0.4)
        let lw = compact ? 0.8 : 1.2
        g.stroke(Path(roundedRect: CGRect(x: x0, y: cy - hh, width: x1 - x0, height: 2 * hh), cornerRadius: radius),
                 with: .color(line), lineWidth: lw)
        var rim = Path()
        rim.move(to: CGPoint(x: x0 + radius, y: cy - hh))
        rim.addLine(to: CGPoint(x: x0 + radius + up.width, y: cy - hh + up.height))
        rim.addLine(to: CGPoint(x: x1 - radius + up.width, y: cy - hh + up.height))
        rim.addLine(to: CGPoint(x: x1 - radius, y: cy - hh))
        rim.move(to: CGPoint(x: x1 + up.width, y: cy - hh + up.height + radius * 0.5))
        rim.addLine(to: CGPoint(x: x1 + up.width, y: cy + hh + up.height))
        rim.addLine(to: CGPoint(x: x1, y: cy + hh))
        g.stroke(rim, with: .color(line), lineWidth: lw)

        // Terminal.
        let nubRect = CGRect(x: x1 + up.width * 0.5 + (compact ? 1 : 2), y: cy - hh * 0.35 + up.height * 0.5,
                             width: nub, height: hh * 0.7)
        g.fill(Path(roundedRect: nubRect, cornerRadius: compact ? 1 : 2), with: .color(Color(white: 0.62)))

        // Glow around the liquid's edge, stronger with more power.
        if !compact, watts > 0 {
            let r = hh * 2.2
            var glow = g
            glow.blendMode = .plusLighter
            glow.fill(Path(ellipseIn: CGRect(x: fillX - r, y: cy - r, width: 2 * r, height: 2 * r)),
                      with: .radialGradient(Gradient(colors: [Self.color(c, 1, min(0.35, 0.08 + watts / 500)), Self.color(c, 1, 0)]),
                                            center: CGPoint(x: fillX, y: cy), startRadius: 0, endRadius: r))
        }
    }
}
