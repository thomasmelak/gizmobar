import AppKit
import Metal
import SceneKit
import SwiftUI
import GizmoCore

/// A 3D battery: a rounded glass shell with a metal cap, holding a volume of
/// liquid filled to the charge. The liquid's end and surface wave, and
/// bubbles rise through it; the charging power sets how fast both move, the
/// charge sets its colour (red when low to green when full). In the popover
/// it can be dragged to turn it.
struct ChargeTank: View {
    /// 0...1.
    let level: Double
    /// Power going into the battery, W. 0 when not charging.
    let watts: Double
    /// Bar size: drawn as still frames, no bubbles, no dragging.
    var compact = false

    var body: some View {
        if compact {
            ChargeTankFrames(level: level, watts: watts)
        } else {
            ChargeTankLive(level: level, watts: watts)
        }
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

    static func nsColor(_ c: SIMD3<Double>, _ alpha: Double = 1) -> NSColor {
        func v(_ x: Double) -> CGFloat { CGFloat(min(max(x, 0), 255) / 255) }
        return NSColor(srgbRed: v(c.x), green: v(c.y), blue: v(c.z), alpha: CGFloat(alpha))
    }

    static func speed(_ w: Double) -> Double { w <= 0 ? 0.15 : 0.5 + w.squareRoot() / 3.2 }
}

/// The popover's tank: a live SceneKit view you can drag to turn.
private struct ChargeTankLive: NSViewRepresentable {
    let level: Double
    let watts: Double

    func makeNSView(context: Context) -> ChargeTankView {
        let v = ChargeTankView()
        v.tank.update(level: level, watts: watts)
        return v
    }

    func updateNSView(_ v: ChargeTankView, context: Context) {
        v.tank.update(level: level, watts: watts)
    }
}

/// The bar's tank: the same scene rendered off screen into images. A live
/// SceneKit view in the bar's panel stops the bar's items taking clicks, so
/// the bar only ever shows plain images.
private struct ChargeTankFrames: View {
    let level: Double
    let watts: Double
    @State private var renderer = TankFrameRenderer()

    var body: some View {
        GeometryReader { geo in
            // Slower when the liquid barely moves (not charging).
            TimelineView(.animation(minimumInterval: watts > 0 ? 1.0 / 24 : 1.0 / 10)) { ctx in
                Image(nsImage: renderer.frame(level: level, watts: watts, size: geo.size, at: ctx.date))
                    .resizable()
            }
        }
    }
}

@MainActor
final class TankFrameRenderer {
    let tank = TankScene(compact: true)
    private let renderer: SCNRenderer?

    init() {
        renderer = MTLCreateSystemDefaultDevice().map { SCNRenderer(device: $0, options: nil) }
        renderer?.scene = tank.scene
        renderer?.pointOfView = tank.cameraNode
    }

    func frame(level: Double, watts: Double, size: CGSize, at date: Date) -> NSImage {
        tank.update(level: level, watts: watts)
        guard let renderer, size.width > 0, size.height > 0 else { return NSImage(size: size) }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
        let image = renderer.snapshot(atTime: t, with: CGSize(width: size.width * scale, height: size.height * scale),
                                      antialiasingMode: .multisampling4X)
        image.size = size
        return image
    }
}

/// The battery scene: glass shell, cap and liquid, shared by the live
/// view and the bar's frames.
@MainActor
final class TankScene {
    // Inside of the shell, scene units.
    static let innerWidth: CGFloat = 1.86
    static let innerSize: CGFloat = 0.74

    private let compact: Bool
    private(set) var scene = SCNScene()
    let cameraNode = SCNNode()
    private let battery = SCNNode()
    private let liquid = SCNNode()
    private let bubbles = SCNParticleSystem()
    private var level: Double = -1
    private var watts: Double = -1
    /// Yaw (x) and pitch (y), radians.
    var turn: CGPoint { didSet { applyTurn() } }

    init(compact: Bool) {
        self.compact = compact
        // Flatter in the bar, so it reads as a battery at 24 points tall.
        turn = compact ? CGPoint(x: -0.3, y: 0.18) : CGPoint(x: -0.45, y: 0.32)
        scene = makeScene()
        scene.background.contents = NSColor.clear
        applyTurn()
    }

    // MARK: Scene

    private func makeScene() -> SCNScene {
        let scene = SCNScene()

        let camera = SCNCamera()
        camera.fieldOfView = 24
        camera.zNear = 0.1
        cameraNode.camera = camera
        // Close enough that the battery fills the pill, with a few points
        // left above and below it.
        cameraNode.position = SCNVector3(0, 0, compact ? 3.9 : 5.6)
        scene.rootNode.addChildNode(cameraNode)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-0.7, 0.5, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 400
        scene.rootNode.addChildNode(fill)

        // Glass shell: one rounded box, so every edge meets. Clear in the
        // middle and bright towards the edges, so it reads on any background.
        let shell = SCNBox(width: Self.innerWidth + 0.14, height: Self.innerSize + 0.14, length: Self.innerSize + 0.14, chamferRadius: 0.16)
        shell.chamferSegmentCount = 8
        let glass = SCNMaterial()
        glass.lightingModel = .constant
        glass.isDoubleSided = true
        glass.shaderModifiers = [.fragment: """
            float f = 1.0 - abs(dot(normalize(_surface.normal), normalize(_surface.view)));
            float a = clamp(0.10 + 0.75 * pow(f, 2.2), 0.0, 0.85);
            _output.color = float4(a, a, a, a);
            """]
        glass.blendMode = .alpha
        glass.writesToDepthBuffer = false
        shell.materials = [glass]
        let shellNode = SCNNode(geometry: shell)
        shellNode.renderingOrder = 10
        battery.addChildNode(shellNode)

        // Outline: a slightly larger box drawn from the back faces, so the
        // battery's silhouette shows even at bar size.
        let outline = SCNBox(width: shell.width + 0.05, height: shell.height + 0.05, length: shell.length + 0.05, chamferRadius: 0.185)
        outline.chamferSegmentCount = 8
        let line = SCNMaterial()
        line.lightingModel = .constant
        line.diffuse.contents = NSColor(white: 0.92, alpha: 1)
        line.cullMode = .front
        outline.materials = [line]
        let outlineNode = SCNNode(geometry: outline)
        outlineNode.renderingOrder = 0
        battery.addChildNode(outlineNode)

        // Metal cap on the right end.
        let cap = SCNCylinder(radius: 0.17, height: 0.16)
        cap.radialSegmentCount = 32
        let metal = SCNMaterial()
        metal.lightingModel = .physicallyBased
        metal.diffuse.contents = NSColor(white: 0.75, alpha: 1)
        metal.metalness.contents = 1.0
        metal.roughness.contents = 0.3
        cap.materials = [metal]
        let capNode = SCNNode(geometry: cap)
        capNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
        // Sunk a little into the shell's end, so the two meet.
        capNode.position = SCNVector3(shell.width / 2 + 0.05, 0, 0)
        battery.addChildNode(capNode)

        liquid.renderingOrder = 1
        battery.addChildNode(liquid)

        if !compact {
            bubbles.particleSize = 0.018
            bubbles.particleSizeVariation = 0.012
            bubbles.particleVelocity = 0.35
            bubbles.particleVelocityVariation = 0.12
            bubbles.emittingDirection = SCNVector3(0, 1, 0)
            bubbles.spreadingAngle = 6
            bubbles.isAffectedByGravity = false
            bubbles.blendMode = .additive
            bubbles.birthLocation = .volume
            bubbles.particleLifeSpan = Self.innerSize * 0.85 / 0.35
        }
        scene.rootNode.addChildNode(battery)
        return scene
    }

    /// The liquid's end and top wave in the vertex stage.
    private static let wave = """
        #pragma arguments
        float amp;
        float speed;
        float halfW;
        #pragma body
        float3 p = _geometry.position.xyz;
        float t = scn_frame.time * speed;
        float endZone = smoothstep(halfW - 0.2, halfW, p.x);
        float w = sin(p.y * 7.0 + t * 2.1) * 0.6 + sin(p.z * 9.0 - t * 3.3) * 0.3 + sin(p.y * 3.0 + p.z * 4.0 + t * 1.2) * 0.4;
        _geometry.position.x += endZone * amp * w;
        float topZone = smoothstep(0.25, 0.37, p.y);
        _geometry.position.y += topZone * amp * 0.3 * sin(p.x * 6.0 - t * 2.0 + p.z * 5.0);
        """

    // MARK: State

    func update(level: Double, watts: Double) {
        let l = min(max(level, 0.02), 1)
        let levelChanged = abs(l - self.level) > 0.001
        if levelChanged { buildLiquid(l) }
        if levelChanged || abs(watts - self.watts) > 0.5 { tune(watts, l) }
        self.level = l
        self.watts = watts
    }

    private func buildLiquid(_ l: Double) {
        let width = max(Self.innerWidth * CGFloat(l), 0.06)
        let box = SCNBox(width: width, height: Self.innerSize, length: Self.innerSize, chamferRadius: min(0.12, width / 2))
        box.widthSegmentCount = 40
        box.heightSegmentCount = 8
        box.lengthSegmentCount = 8
        box.chamferSegmentCount = 6
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.15
        m.metalness.contents = 0.0
        m.transparency = 0.92
        m.shaderModifiers = [.geometry: Self.wave]
        m.setValue(Float(width / 2), forKey: "halfW")
        box.materials = [m]
        liquid.geometry = box
        liquid.position = SCNVector3(-Self.innerWidth / 2 + width / 2, 0, 0)
        if !compact {
            bubbles.emitterShape = SCNBox(width: width * 0.9, height: 0.05, length: Self.innerSize * 0.8, chamferRadius: 0)
            if liquid.particleSystems?.isEmpty ?? true { liquid.addParticleSystem(bubbles) }
        }
    }

    private func tune(_ watts: Double, _ l: Double) {
        guard let m = liquid.geometry?.firstMaterial else { return }
        let c = ChargeTank.rgb(level: l)
        m.diffuse.contents = ChargeTank.nsColor(c)
        m.emission.contents = ChargeTank.nsColor(c * 0.3)
        m.setValue(Float(ChargeTank.speed(watts)), forKey: "speed")
        m.setValue(Float(0.012 + min(watts, 140) / 140 * 0.03), forKey: "amp")
        if !compact {
            bubbles.birthRate = watts > 0 ? CGFloat(6 + watts / 2) : 0
            bubbles.particleColor = ChargeTank.nsColor(c * 0.4 + 150, 0.6)
        }
    }

    private func applyTurn() {
        battery.eulerAngles = SCNVector3(turn.y, turn.x, 0)
    }
}

/// The popover's live view of the scene; drag to turn it.
@MainActor
final class ChargeTankView: SCNView {
    let tank = TankScene(compact: false)
    private var dragFrom: CGPoint?

    init() {
        super.init(frame: .zero, options: nil)
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 60
        rendersContinuously = true
        scene = tank.scene
        pointOfView = tank.cameraNode
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        dragFrom = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = dragFrom else { return }
        let p = convert(event.locationInWindow, from: nil)
        var turn = tank.turn
        turn.x += (p.x - from.x) * 0.012
        turn.y = min(max(turn.y - (p.y - from.y) * 0.012, -1.2), 1.2)
        tank.turn = turn
        dragFrom = p
    }

    override func mouseUp(with event: NSEvent) {
        dragFrom = nil
    }
}
