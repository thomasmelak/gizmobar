import AppKit
import SwiftUI
import GizmoCore
import GizmoScene

/// The battery as a 3D model (models/battery.glb, made by
/// scripts/make-battery-model.py) in the toon look: an AA cell lying on its
/// side, a see-through tube with outlined edges and a plus terminal, holding
/// liquid shaded light at the surface to deep at the bottom, with a soft
/// glow around it. The charge sets how far the liquid reaches and its
/// colour (red when low to green when full). On battery the liquid is flat
/// and still; while charging its front waves and sways and streaks travel
/// along the tube, faster with more power, and the glow brightens.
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
    /// Where the liquid is on screen, from the model view, so the glow
    /// follows it as the popover's model spins or is dragged.
    @State private var liquid: CGRect?

    var body: some View {
        if let url = Self.modelURL {
            ModelSceneView(url: url, options: Self.options(level: level, watts: watts, compact: compact), orbit: !compact,
                           track: compact ? nil : "liquid", onTrack: compact ? nil : { r in
                               DispatchQueue.main.async { liquid = r }
                           })
                .allowsHitTesting(!compact)
                .background { glow }
        } else {
            Image(systemName: "battery.75percent").font(.system(size: 15, weight: .light))
        }
    }

    /// A soft light in the liquid's colour around the liquid, brighter while
    /// charging. Plain SwiftUI behind the model, so it costs nothing to draw.
    private var glow: some View {
        let l = min(max(level, 0.02), 1)
        let c = Self.rgb(level: l)
        let strength = watts > 0 && l < 0.995 ? 0.5 + min(watts, 96) / 96 * 0.3 : 0.3
        return GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            // On the liquid as the model view reports it; before that (and
            // in the bar, which doesn't turn) the tube spans roughly the
            // middle 80% of the frame, side-on.
            let box = liquid ?? CGRect(x: w * 0.1, y: h * 0.3, width: w * 0.8 * l, height: h * 0.4)
            Ellipse()
                .fill(RadialGradient(colors: [Self.color(c, 1, strength), Self.color(c, 1, strength * 0.35), Self.color(c, 1, 0)],
                                     center: .center, startRadius: 0, endRadius: liquid == nil ? max(w * (0.15 + 0.3 * l), h * 0.5) : max(box.width * 0.6, h * 0.5)))
                .frame(width: liquid == nil ? w * (0.3 + 0.6 * l) + h : box.width * 1.1 + h, height: h * (compact ? 1.3 : 1.1))
                .position(x: box.midX, y: box.midY)
                .blur(radius: compact ? 2 : 8)
        }
        .allowsHitTesting(false)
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
        // Taking charge: power going in and not full. Plugged in but full or
        // paused (charge limit, heat) is at rest like on battery.
        let charging = watts > 0 && l < 0.995
        // Only the popover animates. A clip looping in the bar redraws it
        // all the time and starves the bar's clicks, so the bar shows a
        // still: the wavy front and the glow say it's charging.
        let animate = charging && !compact
        o.clip = animate ? "charging" : "idle"
        o.loop = animate
        // Idle is a still pose that plays once and freezes.
        o.speed = animate ? speed(watts) : 1
        // The bar shows it straight side-on, lying flat. The popover turns it
        // so the plus end shows and sees it a little from above, so the
        // liquid's top shows. Both sit closer than the fit to the model's
        // bounding sphere, since a battery is much wider than tall.
        o.yaw = compact ? 0 : 30
        o.pitch = compact ? 0 : 18
        o.zoom = compact ? 1.65 : 1.35
        // The popover turns it slowly on its own; the bar stays still.
        o.spin = compact ? 0 : 15
        let c = rgb(level: l)
        let edge = -innerLength / 2 + max(innerLength * l, 0.14)
        // The body stops short of the front, so the wave hides its end.
        o.parts["liquid"] = PartOverride(color: hex(c), scale: [max(innerLength * l - 0.07, 0.01) / innerLength, 1, 1])
        // Wavy end while charging, flat and still on battery; their faces a
        // shade darker than the liquid, so the end reads as a surface.
        o.parts["front"] = PartOverride(visible: charging, color: hex(c), position: [edge, 0, 0])
        o.parts["flat"] = PartOverride(visible: !charging, color: hex(c), position: [edge, 0, 0])
        o.parts["wave"] = PartOverride(color: hex(c * 0.72))
        o.parts["flatface"] = PartOverride(color: hex(c * 0.72))
        for k in 0..<8 {
            o.parts["dash\(k)"] = PartOverride(visible: animate, color: hex(c))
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
