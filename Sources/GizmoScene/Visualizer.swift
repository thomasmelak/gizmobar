#if canImport(AppKit) && canImport(MetalKit)
import AppKit
import Metal
import MetalKit
import simd
import GizmoCore

/// Where a visualizer sits; sets the camera, depth and frame rate.
public enum VisualizerPlacement: Sendable, Equatable {
    /// Behind the track title in the bar pill.
    case bar
    /// The large one in the popover.
    case popup
    /// A small one in a list row.
    case row
    /// Full screen Now Playing: more bands, denser ridges, more points per ridge,
    /// multisampled edges and up to 120 fps.
    case fullscreen
}

/// What the view needs to know; set from SwiftUI.
public struct VisualizerConfig: Sendable, Equatable {
    public var source: String?
    public var playing: Bool
    public var style: VisualizerStyle
    public var placement: VisualizerPlacement
    /// One to three hex colors, e.g. from the album art.
    public var colors: [String]
    public var opacity: Float
    public var bars: Int

    public init(source: String?, playing: Bool, style: VisualizerStyle, placement: VisualizerPlacement,
                colors: [String], opacity: Float = 1, bars: Int = 32)
    {
        self.source = source
        self.playing = playing
        self.style = style
        self.placement = placement
        self.colors = colors
        self.opacity = opacity
        self.bars = bars
    }
}

/// A Metal view that pulls audio from `AudioFrameHub` once per frame, runs
/// it through `CavaAnalyzer` and draws. It never touches SwiftUI state, so
/// a frame redraws only this layer. Runs at 30 fps on the bar and 60 in the
/// popover (up to 120 full screen), and stops when paused and settled, hidden, or out of a window.
@MainActor
public final class VisualizerView: MTKView, MTKViewDelegate {
    public private(set) var config: VisualizerConfig
    private var analyzer: CavaAnalyzer
    private let renderer: VisualizerRenderer?
    private var lastTime: CFTimeInterval = 0
    /// Seconds a ridge takes to cross the field, eased toward the tempo.
    private var travel: Double = 0.35
    private var occlusionObserver: NSObjectProtocol?
    /// Our own display link, in `.common` mode so frames keep coming while
    /// the mouse is tracking or SwiftUI is busy (MTKView's loop stalls then).
    private var link: CADisplayLink?
    /// The popover's window reports itself occluded until it has ordered
    /// in, so assume a new window is visible until it says otherwise.
    private var visible = false

    public init(config: VisualizerConfig) {
        self.config = config
        analyzer = Self.analyzer(config)
        let device = VisualizerRenderer.device
        renderer = device.flatMap { VisualizerRenderer(device: $0) }
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        sampleCount = Self.samples(config.placement)
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        layer?.isOpaque = false
        autoResizeDrawable = true
        enableSetNeedsDisplay = false
        isPaused = true
        delegate = self
        apply(config, force: true)
    }

    required init(coder: NSCoder) { fatalError() }

    /// Full screen runs longer FFTs so its many bands each get their own
    /// bins. Ridges are stereo: the left channel on the left, the right on
    /// the right.
    static func analyzer(_ c: VisualizerConfig) -> CavaAnalyzer {
        CavaAnalyzer(settings: .init(bars: c.bars, fftScale: c.placement == .fullscreen ? 2 : 1,
                                     stereo: c.style == .ridgeline))
    }

    /// Frame rate per placement. Full screen asks for 120 so ProMotion
    /// displays get it; 60 Hz screens just cap at 60.
    static func fps(_ p: VisualizerPlacement) -> Float {
        switch p {
        case .fullscreen: 120
        case .popup: 60
        case .bar, .row: 30
        }
    }

    /// 4x MSAA full screen, where the ridges are big enough for stair-steps
    /// on the occluded edges to show; one sample everywhere else.
    static func samples(_ p: VisualizerPlacement) -> Int {
        guard p == .fullscreen, let d = VisualizerRenderer.device, d.supportsTextureSampleCount(4) else { return 1 }
        return 4
    }

    public override var isOpaque: Bool { false }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Updates from SwiftUI; cheap when nothing changed.
    public func apply(_ c: VisualizerConfig, force: Bool = false) {
        guard force || c != config else { return }
        if c.bars != config.bars || c.source != config.source || c.placement != config.placement || c.style != config.style {
            analyzer = Self.analyzer(c)
        }
        if c.style != config.style || c.placement != config.placement { renderer?.reset() }
        if c.placement != config.placement { sampleCount = Self.samples(c.placement) }
        config = c
        let fps = Self.fps(c.placement)
        preferredFramesPerSecond = Int(fps)
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: fps / 2, maximum: fps, preferred: fps)
        renderer?.setColors(c.colors)
        wake()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = occlusionObserver { NotificationCenter.default.removeObserver(o) }
        occlusionObserver = nil
        link?.invalidate()
        link = nil
        visible = window != nil
        fixScale()
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let w = self.window else { return }
                    self.visible = w.occlusionState.contains(.visible)
                    self.wake()
                }
            }
            let l = displayLink(target: self, selector: #selector(tick))
            let fps = Float(preferredFramesPerSecond)
            l.preferredFrameRateRange = CAFrameRateRange(minimum: fps / 2, maximum: fps, preferred: fps)
            l.isPaused = true
            l.add(to: .main, forMode: .common)
            link = l
        }
        wake()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fixScale()
    }

    /// A view that joins a window while the window is still zero-sized (as
    /// popovers are before they're laid out) gets a layer contentsScale of
    /// 0, and then every frame draws but nothing shows. Keep it at the
    /// window's backing scale.
    private func fixScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard scale > 0, let layer, layer.contentsScale != scale else { return }
        layer.contentsScale = scale
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fixScale()
        if link?.isPaused ?? true, visible, newSize.width > 0 { draw() }
    }

    /// Frames drawn so far, for tests.
    private(set) var framesDrawn = 0

    @objc private func tick(_ l: CADisplayLink) { draw() }

    /// Runs the loop while there's something to show and someone to see it.
    private func wake() {
        let run = visible && (config.playing || !analyzer.isSettled)
        if run, link?.isPaused ?? true { lastTime = 0 }
        link?.isPaused = !run
        if !run, visible { draw() } // leave a settled frame
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let renderer, drawableSize.width > 0, drawableSize.height > 0, renderer.beginFrame() else { return }
        if layer?.contentsScale == 0 { fixScale() }
        let now = CACurrentMediaTime()
        let dt = lastTime == 0 ? 1.0 / Double(preferredFramesPerSecond) : min(now - lastTime, 0.1)
        lastTime = now
        analyzer.update(source: config.source, playing: config.playing, dt: dt,
                        fakeWhenMissing: config.placement != .row)
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable else {
            renderer.cancelFrame()
            return
        }
        framesDrawn += 1
        // Ease toward the song's tempo instead of jumping.
        let target = VisualizerRenderer.travel(bpm: analyzer.beat.bpm)
        travel += (target - travel) * min(1, dt * 1.5)
        _ = renderer.draw(analyzer.bars, dt: dt, travel: travel, pulse: analyzer.beat.pulse,
                          config: config, pass: pass, drawable: drawable, samples: sampleCount,
                      viewport: SIMD2(Float(drawableSize.width), Float(drawableSize.height)),
                      scale: Float(window?.backingScaleFactor ?? 2))
        if !config.playing, analyzer.isSettled { link?.isPaused = true }
    }
}

/// Draws ridgelines or bars. Pipelines are built once per device.
@MainActor
final class VisualizerRenderer {
    static let device = MTLCreateSystemDefaultDevice()
    private static var cache: [Int: Pipelines] = [:]

    struct Pipelines {
        let fill, glow, line, bars: MTLRenderPipelineState
        let writeDepth, testDepth, noDepth: MTLDepthStencilState
    }

    /// Matches `Uniforms` in the shader.
    struct Uniforms {
        var mvp = matrix_identity_float4x4
        var c0 = SIMD4<Float>(1, 1, 1, 1)
        var c1 = SIMD4<Float>(1, 1, 1, 1)
        var c2 = SIMD4<Float>(1, 1, 1, 1)
        var viewport = SIMD2<Float>(1, 1)
        var width: Float = 1
        var height: Float = 1
        var gap: Float = 0.2
        var lineWidth: Float = 2
        var rows: UInt32 = 1
        var points: UInt32 = 64
        var head: UInt32 = 0
        var opacity: Float = 1
        /// 1 on a beat, falling to 0.
        var pulse: Float = 0
        /// Copies of the field across the drawn width: 1 draws it once;
        /// more mirrors it outward on both sides (full screen).
        var span: Float = 1
        /// Vertices per drawn ridge (`points` times `span`).
        var vpoints: UInt32 = 64
    }

    /// Camera and size of the ridge field per placement.
    struct Ridge {
        var fov: Float, eye: SIMD3<Float>, target: SIMD3<Float>
        var rows: Int, gap: Float, width: Float, height: Float, lineWidth: Float, glow: Bool
        /// Points along each ridge; more makes smoother curves on big views.
        var points = 64

        static func `for`(_ p: VisualizerPlacement) -> Ridge {
            switch p {
            case .bar: Ridge(fov: 26, eye: [0, 1.0, 3.2], target: [0, 0.62, -1.4], rows: 18, gap: 0.22, width: 7.6, height: 1.5, lineWidth: 1, glow: true)
            case .popup: Ridge(fov: 32, eye: [0, 1.45, 3.3], target: [0, 0.25, -2.2], rows: 30, gap: 0.19, width: 6.0, height: 1.25, lineWidth: 1, glow: true)
            case .row: Ridge(fov: 26, eye: [0, 1.0, 3.2], target: [0, 0.62, -1.4], rows: 8, gap: 0.3, width: 7.6, height: 1.5, lineWidth: 0.75, glow: false)
            // The popup's camera over a longer field, with eight times the
            // points per ridge (about two per band). Drawn as a landscape
            // (see `landscape`): its width follows the view's shape.
            case .fullscreen: Ridge(fov: 32, eye: [0, 1.45, 3.3], target: [0, 0.25, -2.2], rows: 64, gap: 0.14, width: 6.0, height: 1.1, lineWidth: 1.25, glow: true, points: 512)
            }
        }
    }

    static let points = 64
    /// Seconds a ridge takes to travel from the back to the front, whatever
    /// the frame rate or row count, when there's no tempo to follow. Short,
    /// so what reaches the front is close to what you're hearing.
    static let travel: Double = 0.35

    /// One beat, kept short enough that the front stays close to the music.
    static func travel(bpm: Double?) -> Double {
        guard let bpm, bpm > 0 else { return travel }
        return min(max(60 / bpm, 0.25), 0.6)
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var buffers: [MTLBuffer] = []
    private var frame = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var history: [Float] = []
    private var rows = 0
    private var points = 0
    private var head = 0
    private var rowClock: Double = 0
    private var colors: [SIMD4<Float>] = [[1, 1, 1, 1], [1, 1, 1, 1], [1, 1, 1, 1]]

    init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(), Self.pipelines(device, samples: 1) != nil else { return nil }
        self.device = device
        self.queue = queue
    }

    func reset() { rows = 0; points = 0 }

    /// Takes a slot for one frame, or false when the GPU is still behind;
    /// the caller skips the frame instead of blocking the main thread.
    func beginFrame() -> Bool { inFlight.wait(timeout: .now()) == .success }
    func cancelFrame() { inFlight.signal() }

    func setColors(_ hex: [String]) { colors = Self.stops(hex) }

    func draw(_ bars: [Float], dt: Double, travel: Double, pulse: Float,
              config: VisualizerConfig, pass: MTLRenderPassDescriptor,
              drawable: MTLDrawable?, samples: Int = 1, viewport: SIMD2<Float>, scale: Float) -> MTLCommandBuffer?
    {
        guard let pipelines = Self.pipelines(device, samples: samples) else { inFlight.signal(); return nil }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment?.loadAction = .clear
        pass.depthAttachment?.clearDepth = 1
        guard let cmd = queue.makeCommandBuffer() else { inFlight.signal(); return nil }
        let sem = inFlight
        cmd.addCompletedHandler { _ in sem.signal() }
        if let enc = cmd.makeRenderCommandEncoder(descriptor: pass) {
            switch config.style {
            case .ridgeline: drawRidges(bars, dt: dt, travel: travel, pulse: pulse, config: config, enc: enc,
                                        pipelines: pipelines, viewport: viewport, scale: scale)
            case .bars: drawBars(bars, config: config, enc: enc, pipelines: pipelines, viewport: viewport)
            case .off: break
            }
            enc.endEncoding()
        }
        if let drawable { cmd.present(drawable) }
        cmd.commit()
        return cmd
    }

    // MARK: Ridgeline

    private func drawRidges(_ bars: [Float], dt: Double, travel: Double, pulse: Float, config: VisualizerConfig, enc: MTLRenderCommandEncoder,
                            pipelines: Pipelines, viewport: SIMD2<Float>, scale: Float)
    {
        let r = Ridge.for(config.placement)
        let p = r.points
        if rows != r.rows || points != p {
            rows = r.rows
            points = p
            history = [Float](repeating: 0, count: rows * p)
            head = 0
            rowClock = 0
            let len = history.count * MemoryLayout<Float>.stride
            buffers = (0..<3).compactMap { _ in device.makeBuffer(length: len, options: .storageModeShared) }
        }
        // Push a new ridge at a steady rate; the newest (at the back) follows
        // the live bars in between.
        rowClock += dt
        let n = config.bars
        let ridge = bars.count == n * 2
            ? Self.stereo(left: Monstercat.apply(Array(bars[..<n])), right: Monstercat.apply(Array(bars[n...])), points: p)
            : Self.mirrored(Monstercat.apply(bars), points: p)
        let interval = travel / Double(rows)
        // Faster than the frame rate: push several rows per frame, eased from
        // the last ridge to this one so they don't repeat.
        let steps = min(Int(rowClock / interval), rows)
        if steps > 0 {
            rowClock -= Double(steps) * interval
            if rowClock > interval { rowClock = 0 }
            let last = Array(history[head * p..<(head + 1) * p])
            for k in 1...steps {
                head = (head + rows - 1) % rows
                let t = Float(k) / Float(steps)
                history.replaceSubrange(head * p..<(head + 1) * p, with: zip(last, ridge).map { $0 + ($1 - $0) * t })
            }
        } else {
            history.replaceSubrange(head * p..<(head + 1) * p, with: ridge)
        }
        guard buffers.count == 3 else { return }
        let buf = buffers[frame % 3]
        frame += 1
        history.withUnsafeBytes { buf.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }

        let aspect = viewport.x / max(viewport.y, 1)
        // Full screen flies over a landscape: the whole spectrum spans the
        // front edge, mirrored copies carry it past both sides, and the
        // front ridge sits on the bottom edge. Elsewhere the field fits the view.
        let (mvp, width, span) = config.placement == .fullscreen
            ? Self.landscape(r, aspect: aspect)
            : (Self.fitted(r, aspect: aspect, margin: SIMD2(4, 4) / viewport * 2), r.width, Float(1))
        let vp = min(Int((Float(p) * span).rounded(.up)), 8192)
        var u = Uniforms(mvp: mvp, c0: colors[0], c1: colors[1], c2: colors[2], viewport: viewport,
                         width: width, height: r.height, gap: r.gap, lineWidth: r.lineWidth * scale * (1 + pulse * 0.6),
                         rows: UInt32(rows), points: UInt32(p), head: UInt32(head), opacity: config.opacity, pulse: pulse,
                         span: span, vpoints: UInt32(vp))
        let stride = MemoryLayout<Uniforms>.stride
        enc.setVertexBytes(&u, length: stride, index: 0)
        enc.setFragmentBytes(&u, length: stride, index: 0)
        enc.setVertexBuffer(buf, offset: 0, index: 1)

        // 1. Each ridge's silhouette, depth only, so ridges hide the ones behind.
        enc.setRenderPipelineState(pipelines.fill)
        enc.setDepthStencilState(pipelines.writeDepth)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vp * 2, instanceCount: rows)
        // 2. A soft glow under the front ridge.
        if r.glow {
            enc.setRenderPipelineState(pipelines.glow)
            enc.setDepthStencilState(pipelines.noDepth)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vp * 2, instanceCount: 1)
        }
        // 3. The ridge lines, as screen-space ribbons.
        enc.setRenderPipelineState(pipelines.line)
        enc.setDepthStencilState(pipelines.testDepth)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vp * 2, instanceCount: rows)
    }

    // MARK: Bars

    private func drawBars(_ bars: [Float], config: VisualizerConfig, enc: MTLRenderCommandEncoder,
                          pipelines: Pipelines, viewport: SIMD2<Float>) {
        var u = Uniforms(c0: colors[0], c1: colors[1], c2: colors[2], viewport: viewport,
                         points: UInt32(bars.count), opacity: config.opacity)
        var levels = bars.isEmpty ? [0] : bars
        enc.setRenderPipelineState(pipelines.bars)
        enc.setDepthStencilState(pipelines.noDepth)
        enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.setVertexBytes(&levels, length: levels.count * MemoryLayout<Float>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: levels.count)
    }

    // MARK: Helpers

    /// Bass in the middle, treble at both edges, tapering to nothing.
    static func mirrored(_ bars: [Float], points: Int) -> [Float] {
        stereo(left: bars, right: bars, points: points)
    }

    /// The left channel from the middle out to the left edge, the right
    /// channel out to the right edge: bass in the middle, treble at the
    /// edges, tapering to nothing.
    static func stereo(left: [Float], right: [Float], points: Int) -> [Float] {
        guard !left.isEmpty, !right.isEmpty, points > 1 else { return [Float](repeating: 0, count: points) }
        return (0..<points).map { i in
            let x = Float(i) / Float(points - 1) * 2 - 1
            let bars = x < 0 ? left : right
            let n = bars.count
            let u = abs(x)
            let f = u * Float(n - 1)
            let a = Int(f), t = f - Float(a)
            // Catmull-Rom through the neighbouring bars: a smooth curve
            // instead of flat shoulders at each bar, which shows once a
            // ridge has many points.
            let p0 = bars[max(a - 1, 0)], p1 = bars[a], p2 = bars[min(n - 1, a + 1)], p3 = bars[min(n - 1, a + 2)]
            let t2 = t * t, t3 = t2 * t
            let c = 0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
            let v = min(max(c, 0), 1)
            return v * pow(1 - u, 0.35) * (0.35 + 0.65 * (1 - u * u * 0.4))
        }
    }

    /// Three gradient stops from one to three colors. One color gets two
    /// neighbours by turning its hue a little each way.
    static func stops(_ hex: [String]) -> [SIMD4<Float>] {
        func v(_ c: RGBA) -> SIMD4<Float> { [Float(c.r), Float(c.g), Float(c.b), 1] }
        let cs = hex.compactMap { RGBA(hex: $0) }
        switch cs.count {
        case 0: return [[0.8, 0.65, 0.97, 1], [0.54, 0.71, 0.98, 1], [0.96, 0.76, 0.91, 1]]
        case 1:
            let c = NSColor(srgbRed: cs[0].r, green: cs[0].g, blue: cs[0].b, alpha: 1)
            func turn(_ dh: CGFloat, _ db: CGFloat) -> SIMD4<Float> {
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                let o = NSColor(hue: (h + dh + 1).truncatingRemainder(dividingBy: 1), saturation: s, brightness: min(1, b + db), alpha: 1)
                    .usingColorSpace(.sRGB) ?? c
                return [Float(o.redComponent), Float(o.greenComponent), Float(o.blueComponent), 1]
            }
            return [v(cs[0]), turn(0.08, 0.1), turn(-0.09, 0.05)]
        case 2:
            let m = RGBA(r: (cs[0].r + cs[1].r) / 2, g: (cs[0].g + cs[1].g) / 2, b: (cs[0].b + cs[1].b) / 2)
            return [v(cs[0]), v(m), v(cs[1])]
        default: return [v(cs[0]), v(cs[1]), v(cs[2])]
        }
    }

    /// The camera for `r`, then scaled and centered on screen so the whole
    /// ridge field at full height fits inside the view, `margin` (in NDC)
    /// from every edge, whatever the view's shape.
    static func fitted(_ r: Ridge, aspect: Float, margin: SIMD2<Float>) -> simd_float4x4 {
        let mvp = perspective(fovY: r.fov * .pi / 180, aspect: aspect, near: 0.1, far: 50)
            * lookAt(eye: r.eye, target: r.target, up: [0, 1, 0])
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for z in [0, -Float(r.rows - 1) * r.gap] {
            for x in [-r.width / 2, r.width / 2] {
                for y in [0, r.height] {
                    let p = mvp * SIMD4(x, y, z, 1)
                    let n = SIMD2(p.x, p.y) / p.w
                    lo = simd_min(lo, n)
                    hi = simd_max(hi, n)
                }
            }
        }
        let room = SIMD2<Float>(repeating: 2) - margin * 2
        let size = simd_max(hi - lo, SIMD2(repeating: 1e-4))
        let s = min(room.x / size.x, room.y / size.y)
        let center = (lo + hi) / 2
        let t = -center * s
        let fit = simd_float4x4(columns: ([s, 0, 0, 0], [0, s, 0, 0], [0, 0, 1, 0], [t.x, t.y, 0, 1]))
        return fit * mvp
    }

    /// The camera for `r`, scaled so the front ridge's base sits on the
    /// bottom edge and the highest peak reaches `top` (in NDC). The field's
    /// width is set so the whole spectrum spans the front edge exactly;
    /// `span` copies of it (mirrored outward) reach past both sides even at
    /// the farthest ridge. Returns the matrix, the field width and the span.
    static func landscape(_ r: Ridge, aspect: Float, top: Float = 0.75) -> (simd_float4x4, Float, Float) {
        let mvp = perspective(fovY: r.fov * .pi / 180, aspect: aspect, near: 0.1, far: 50)
            * lookAt(eye: r.eye, target: r.target, up: [0, 1, 0])
        func ndc(_ p: SIMD3<Float>) -> SIMD2<Float> {
            let q = mvp * SIMD4(p, 1)
            return SIMD2(q.x, q.y) / q.w
        }
        let back = -Float(r.rows - 1) * r.gap
        let base = ndc([0, 0, 0]).y
        let peak = max(ndc([0, r.height, 0]).y, ndc([0, r.height, back]).y)
        let s = (top + 1) / max(peak - base, 1e-4)
        let ty = -1 - base * s
        // On-screen half width per unit of field width, front and back.
        let front = ndc([1, 0, 0]).x * s
        let far = ndc([1, 0, back]).x * s
        let width = 2 / max(front, 1e-4)
        let span = max(1, front / max(far, 1e-4) * 1.04)
        let fit = simd_float4x4(columns: ([s, 0, 0, 0], [0, s, 0, 0], [0, 0, 1, 0], [0, ty, 0, 1]))
        return (fit * mvp, width, span)
    }

    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY / 2), x = y / aspect, z = far / (near - far)
        return simd_float4x4(columns: ([x, 0, 0, 0], [0, y, 0, 0], [0, 0, z, -1], [0, 0, z * near, 0]))
    }

    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let z = normalize(eye - target), x = normalize(cross(up, z)), y = cross(z, x)
        return simd_float4x4(columns: ([x.x, y.x, z.x, 0], [x.y, y.y, z.y, 0], [x.z, y.z, z.z, 0],
                                       [-dot(x, eye), -dot(y, eye), -dot(z, eye), 1]))
    }

    /// Built once per device and sample count.
    private static func pipelines(_ device: MTLDevice, samples: Int) -> Pipelines? {
        if let hit = cache[samples] { return hit }
        do {
            let lib = try device.makeLibrary(source: shaderSource, options: nil)
            func pso(_ vertex: String, _ fragment: String, colorWrite: Bool = true) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: vertex)
                d.fragmentFunction = lib.makeFunction(name: fragment)
                d.depthAttachmentPixelFormat = .depth32Float
                d.rasterSampleCount = samples
                let c = d.colorAttachments[0]!
                c.pixelFormat = .bgra8Unorm
                if colorWrite {
                    c.isBlendingEnabled = true
                    c.sourceRGBBlendFactor = .one
                    c.sourceAlphaBlendFactor = .one
                    c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                } else {
                    c.writeMask = []
                }
                return try device.makeRenderPipelineState(descriptor: d)
            }
            func depth(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState? {
                let d = MTLDepthStencilDescriptor()
                d.depthCompareFunction = compare
                d.isDepthWriteEnabled = write
                return device.makeDepthStencilState(descriptor: d)
            }
            guard let w = depth(.less, write: true), let t = depth(.lessEqual, write: false), let n = depth(.always, write: false) else { return nil }
            let p = Pipelines(fill: try pso("fill_vertex", "fill_fragment", colorWrite: false),
                              glow: try pso("glow_vertex", "glow_fragment"),
                              line: try pso("line_vertex", "line_fragment"),
                              bars: try pso("bars_vertex", "bars_fragment"),
                              writeDepth: w, testDepth: t, noDepth: n)
            cache[samples] = p
            return p
        } catch {
            NSLog("gizmobar: visualizer shaders failed: \(error)")
            return nil
        }
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4x4 mvp;
        float4 c0, c1, c2;
        float2 viewport;
        float width, height, gap, lineWidth;
        uint rows, points, head;
        float opacity;
        float pulse;
        float span;
        uint vpoints;
    };

    static float3 pal(constant Uniforms& u, float t) {
        t = clamp(t, 0.0, 1.0);
        return t < 0.5 ? mix(u.c0.rgb, u.c1.rgb, t * 2.0) : mix(u.c1.rgb, u.c2.rgb, t * 2.0 - 1.0);
    }

    // Where drawn vertex `p` falls in the field, -1 (left edge) to 1 (right
    // edge). Past the edges (span > 1) the field folds back on itself, so
    // copies are mirrored outward and each side keeps its own channel.
    static float fieldPos(constant Uniforms& u, uint p) {
        float c = (float(p) / float(u.vpoints - 1) * 2.0 - 1.0) * u.span;
        float m = fmod(abs(c), 2.0);
        float a = m > 1.0 ? 2.0 - m : m;
        return c < 0.0 ? -a : a;
    }

    // Row 0 is the front. The newest ridge rises at the back and each one
    // travels toward the viewer as it ages, like terrain passing beneath.
    static float3 ridgePoint(constant Uniforms& u, const device float* h, uint row, uint p) {
        uint slot = (u.head + (u.rows - 1u - row)) % u.rows;
        float x = (float(p) / float(u.vpoints - 1) - 0.5) * u.width * u.span;
        float q = (fieldPos(u, p) * 0.5 + 0.5) * float(u.points - 1);
        uint i0 = min(uint(q), u.points - 1);
        uint i1 = min(i0 + 1, u.points - 1);
        float y = mix(h[slot * u.points + i0], h[slot * u.points + i1], q - float(i0));
        return float3(x, y * u.height, -float(row) * u.gap);
    }

    struct Plain { float4 pos [[position]]; };

    vertex Plain fill_vertex(uint vid [[vertex_id]], uint row [[instance_id]],
                             constant Uniforms& u [[buffer(0)]], const device float* h [[buffer(1)]]) {
        float3 w = ridgePoint(u, h, row, vid / 2);
        if (vid % 2 == 0) w.y = -1.0;
        w.z -= 0.004; // just behind its own line
        Plain o; o.pos = u.mvp * float4(w, 1.0); return o;
    }
    fragment float4 fill_fragment(Plain in [[stage_in]]) { return float4(0.0); }

    struct Glow { float4 pos [[position]]; float3 color; float v; };

    vertex Glow glow_vertex(uint vid [[vertex_id]], constant Uniforms& u [[buffer(0)]], const device float* h [[buffer(1)]]) {
        uint p = vid / 2;
        float3 w = ridgePoint(u, h, 0, p);
        bool top = vid % 2 == 1;
        if (!top) w.y = 0.0;
        Glow o;
        o.pos = u.mvp * float4(w, 1.0);
        o.color = pal(u, abs(fieldPos(u, p)) * 0.9);
        o.v = top ? 1.0 : 0.0;
        return o;
    }
    fragment float4 glow_fragment(Glow in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        float a = min(in.v * in.v * 0.38 * (1.0 + u.pulse * 2.5), 1.0) * u.opacity;
        return float4(in.color * a, a * 0.7);
    }

    struct Line { float4 pos [[position]]; float3 color; float edge; float alpha; };

    vertex Line line_vertex(uint vid [[vertex_id]], uint row [[instance_id]],
                            constant Uniforms& u [[buffer(0)]], const device float* h [[buffer(1)]]) {
        uint p = vid / 2;
        float side = (vid % 2 == 0) ? -1.0 : 1.0;
        uint pa = p == 0 ? 0 : p - 1;
        uint pb = min(p + 1, u.vpoints - 1);
        float4 c = u.mvp * float4(ridgePoint(u, h, row, p), 1.0);
        float4 a = u.mvp * float4(ridgePoint(u, h, row, pa), 1.0);
        float4 b = u.mvp * float4(ridgePoint(u, h, row, pb), 1.0);
        float2 half_vp = u.viewport * 0.5;
        float2 d = b.xy / b.w * half_vp - a.xy / a.w * half_vp;
        float2 dir = length(d) > 1e-4 ? normalize(d) : float2(1.0, 0.0);
        float2 n = float2(-dir.y, dir.x);
        float extent = u.lineWidth * 0.5 + 1.0; // +1 px to antialias
        Line o;
        o.pos = c;
        o.pos.xy += n * side * extent / half_vp * c.w;
        float t = float(row) / float(u.rows);
        float uu = abs(fieldPos(u, p));
        o.color = pal(u, uu * 0.9 + t * 0.3);
        o.alpha = min(pow(1.0 - t, 1.6) * (row == 0 ? 1.0 : 0.75) * (1.0 + u.pulse), 1.0) * u.opacity;
        o.color = mix(o.color, float3(1.0), u.pulse * 0.35);
        o.edge = side * extent;
        return o;
    }
    fragment float4 line_fragment(Line in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        float a = clamp(u.lineWidth * 0.5 + 0.5 - abs(in.edge), 0.0, 1.0) * in.alpha;
        return float4(in.color * a, a);
    }

    struct Bar { float4 pos [[position]]; float3 color; };

    vertex Bar bars_vertex(uint vid [[vertex_id]], uint i [[instance_id]],
                           constant Uniforms& u [[buffer(0)]], constant float* levels [[buffer(1)]]) {
        float n = float(u.points);
        float w = 2.0 / n;
        float x0 = -1.0 + w * (float(i) + 0.15), x1 = x0 + w * 0.7;
        float minH = 2.0 / max(u.viewport.y, 1.0) * 2.0;
        float top = -1.0 + max(minH, clamp(levels[i], 0.0, 1.0) * 2.0);
        float2 corner = float2((vid & 1) ? x1 : x0, (vid & 2) ? top : -1.0);
        Bar o;
        o.pos = float4(corner, 0.0, 1.0);
        o.color = pal(u, float(i) / max(n - 1.0, 1.0));
        return o;
    }
    fragment float4 bars_fragment(Bar in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        return float4(in.color * u.opacity, u.opacity);
    }
    """
}
#endif
