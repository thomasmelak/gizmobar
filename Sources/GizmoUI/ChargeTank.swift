import AppKit
import SwiftUI
import GizmoCore
import GizmoScene

/// The battery as a 3D model (models/battery.glb, made by
/// scripts/make-battery-model.py): a glass shell with a metal cap, holding
/// liquid filled to the charge. The charge sets the liquid's length and
/// colour (red when low to green when full); while charging, bubbles rise
/// through it, faster with more power.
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

    /// Bubbles' x along the inside, as a fraction of its length (see the
    /// model script).
    static let bubbleSpots = (0..<8).map { 0.07 + 0.86 * Double($0) / 7 }

    static func options(level: Double, watts: Double, compact: Bool) -> SceneOptions {
        var o = SceneOptions.parse(.object(["model": .string("battery.glb"), "look": .string("pbr")]))
        let l = min(max(level, 0.02), 1)
        let charging = watts > 0
        o.clip = charging ? "charging" : "idle"
        o.loop = charging
        // Idle is a still pose that plays once and freezes.
        o.speed = charging ? speed(watts) : 1
        // Turned so the cap end shows; closer than the fit to the model's
        // bounding sphere, since a battery is much wider than tall.
        o.yaw = compact ? 22 : 30
        o.zoom = compact ? 1.75 : 1.3
        o.parts["liquid"] = PartOverride(color: hex(rgb(level: l)), scale: [l, 1, 1])
        for (k, spot) in bubbleSpots.enumerated() {
            o.parts["bubble\(k)"] = PartOverride(visible: charging && spot < l - 0.03)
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

    /// Bubble speed: a slow rise on a trickle, quick at full power.
    static func speed(_ w: Double) -> Double { w <= 0 ? 0 : 0.4 + w.squareRoot() / 6 }
}
