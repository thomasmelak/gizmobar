import Foundation
import GizmoCore

/// `ui.scene({...})` / `ui.globe({...})` options as the UI uses them.
/// Accepts the shorthand forms from the docs: `animation: "idle"` or
/// `{ clip, loop, blend }`, `popover: { size, orbit }`.
public struct SceneOptions: Sendable, Equatable {
    public var model: String?
    public var builtin: String?
    public var clip: String?
    public var loop: Bool
    public var blend: Double
    public var look: SceneDescriptor.Look
    public var size: Double
    /// Degrees per second around the vertical axis.
    public var spin: Double
    public var yaw: Double
    public var popoverSize: Double?
    public var orbit: Bool
    public var parts: [String: PartOverride]
    public var markers: [GlobeMarker]
    public var caption: String?
    /// Clip playback rate, 1 = as authored.
    public var speed: Double = 1
    /// Camera closer (> 1) or further (< 1) than the fit to the model's
    /// bounding sphere, for models much wider than tall.
    public var zoom: Double = 1
    /// Camera height as an angle above the model's centre, degrees; nil
    /// keeps the default slight look down.
    public var pitch: Double?
    /// A soft light in `color` drawn behind the model around `part`,
    /// following it as the model turns.
    public var glow: Glow?

    public struct Glow: Sendable, Equatable {
        public var part: String
        public var color: String
        /// Opacity at the centre, 0...1.
        public var strength: Double
        public init(part: String, color: String, strength: Double = 0.5) {
            self.part = part; self.color = color; self.strength = strength
        }
    }

    public static func parse(_ v: JSONValue) -> SceneOptions {
        func num(_ v: JSONValue?) -> Double? { if case .number(let n)? = v { return n }; return nil }
        func bool(_ v: JSONValue?) -> Bool? { if case .bool(let b)? = v { return b }; return nil }
        var o = SceneOptions(model: v["model"]?.string, builtin: v["builtin"]?.string, clip: nil, loop: true, blend: 0.25,
                             look: SceneDescriptor.Look(rawValue: v["look"]?.string ?? "") ?? .toon,
                             size: min(max(num(v["size"]) ?? 26, 12), 400), spin: 0, yaw: 0, popoverSize: nil, orbit: false,
                             parts: [:], markers: [], caption: v["caption"]?.string)
        o.speed = min(max(num(v["speed"]) ?? 1, 0), 10)
        o.zoom = min(max(num(v["zoom"]) ?? 1, 0.2), 5)
        o.pitch = (num(v["camera"]?["pitch"]) ?? num(v["pitch"])).map { min(max($0, -80), 80) }
        if let g = v["glow"], let part = g["part"]?.string {
            o.glow = Glow(part: part, color: g["color"]?.string ?? "#ffffff", strength: min(max(num(g["strength"]) ?? 0.5, 0), 1))
        }
        if let s = v["animation"]?.string { o.clip = s }
        else if let a = v["animation"], case .object = a {
            o.clip = a["clip"]?.string
            o.loop = bool(a["loop"]) ?? true
            o.blend = num(a["blend"]) ?? 0.25
        }
        switch v["spin"] {
        case .number(let n)?: o.spin = n
        case .string(let s)?: o.spin = ["slow": 6, "medium": 15, "fast": 40][s] ?? 0
        case .bool(true)?: o.spin = 6
        default: break
        }
        o.yaw = num(v["camera"]?["yaw"]) ?? num(v["yaw"]) ?? 0
        if let p = v["popover"], case .object(let po) = p, po["$fn"] == nil {
            o.popoverSize = num(p["size"]) ?? 240
            o.orbit = bool(p["orbit"]) ?? true
        }
        if case .object(let parts)? = v["parts"] {
            for (name, p) in parts {
                o.parts[name] = PartOverride(visible: bool(p["visible"]), color: p["color"]?.string,
                                             rotation: p["rotation"]?.array?.compactMap { num($0) },
                                             scale: p["scale"]?.array?.compactMap { num($0) },
                                             position: p["position"]?.array?.compactMap { num($0) })
            }
        }
        o.markers = (v["markers"]?.array ?? []).compactMap { m in
            guard let lat = num(m["lat"]), let lon = num(m["lon"]) else { return nil }
            return GlobeMarker(lat: lat, lon: lon, color: m["color"]?.string, pulse: bool(m["pulse"]) ?? false, label: m["label"]?.string)
        }
        return o
    }
}
