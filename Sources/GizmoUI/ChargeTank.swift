import AppKit
import SwiftUI
import GizmoCore
import GizmoScene

/// The battery as a 3D model (models/battery.glb, made by
/// scripts/make-battery-model.py) in the toon look: a dark see-through box
/// with outlined edges and a cap, holding flat-coloured liquid with a wavy
/// front. The charge sets how far the liquid reaches and its colour (red
/// when low to green when full); while charging, streaks travel along the
/// tank and the front sways, faster with more power.
///
/// It's drawn by the same model engine as plugin models (the status pet),
/// never by a live 3D view of its own: that engine shows a still image
/// whenever nothing moves, and in the bar it takes no clicks, so the bar's
/// items keep working. See docs/plugins.md, "3D on the bar".
struct ChargeTank: View {
    /// 0...1.
    let level: Double
    /// Power going into the battery, W. 0 when not charging.
    let watts: Double
    /// Bar size: no dragging, clicks go to the pill.
    var compact = false

    var body: some View {
        if let url = Self.modelURL {
            ModelSceneView(url: url, options: Self.options(level: level, watts: watts, compact: compact), orbit: !compact)
                .allowsHitTesting(!compact)
        } else {
            Image(systemName: "battery.75percent").font(.system(size: 15, weight: .light))
        }
    }

    /// In the app bundle; a source checkout's models/ for `swift run`.
    static let modelURL: URL? = {
        let fm = FileManager.default
        if let r = Bundle.main.resourceURL?.appendingPathComponent("models/battery.glb"), fm.fileExists(atPath: r.path) { return r }
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("models/battery.glb")
        return fm.fileExists(atPath: src.path) ? src : nil
    }()

    /// Inside length of the tank, scene units (see the model script).
    static let innerLength = 1.94

    static func options(level: Double, watts: Double, compact: Bool) -> SceneOptions {
        var o = SceneOptions.parse(.object(["model": .string("battery.glb"), "look": .string("toon")]))
        let l = min(max(level, 0.02), 1)
        let charging = watts > 0
        o.clip = charging ? "charging" : "idle"
        o.loop = charging
        // Idle is a still pose that plays once and freezes.
        o.speed = charging ? speed(watts) : 1
        // Turned so the cap end shows; closer than the fit to the model's
        // bounding sphere, since a battery is much wider than tall.
        o.yaw = compact ? 22 : 30
        o.zoom = compact ? 1.75 : 1.6
        let c = rgb(level: l)
        let edge = -innerLength / 2 + max(innerLength * l, 0.14)
        // The body stops short of the front, so the wave hides its end.
        o.parts["liquid"] = PartOverride(color: hex(c), scale: [max(innerLength * l - 0.07, 0.01) / innerLength, 1, 1])
        o.parts["top"] = PartOverride(color: hex(c + (SIMD3(repeating: 255) - c) * 0.4))
        o.parts["front"] = PartOverride(color: hex(c), position: [edge, 0, 0])
        for k in 0..<8 {
            o.parts["dash\(k)"] = PartOverride(visible: charging, color: hex(c))
        }
        return o
    }

    // MARK: Colour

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

    static func hex(_ c: SIMD3<Double>) -> String {
        func v(_ x: Double) -> Int { Int(min(max(x, 0), 255).rounded()) }
        return String(format: "#%02x%02x%02x", v(c.x), v(c.y), v(c.z))
    }

    /// Streak speed: slow on a trickle, quick at full power.
    static func speed(_ w: Double) -> Double { w <= 0 ? 0 : 0.4 + w.squareRoot() / 6 }
}
