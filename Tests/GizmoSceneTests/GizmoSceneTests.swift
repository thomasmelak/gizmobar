import Foundation
import Testing
import simd
@testable import GizmoScene
import GizmoCore

/// Builds a GLB in memory: one triangle, a material, and a 1 s clip that
/// moves the node from x=0 to x=2.
func triangleGLB() -> Data {
    var bin = Data()
    func f(_ v: Float) { withUnsafeBytes(of: v.bitPattern.littleEndian) { bin.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { bin.append(contentsOf: $0) } }
    for p: [Float] in [[0, 0, 0], [1, 0, 0], [0, 1, 0]] { p.forEach(f) }      // 0..<36 positions
    u16(0); u16(1); u16(2); u16(0)                                           // 36..<44 indices (+pad)
    f(0); f(1)                                                               // 44..<52 times
    for p: [Float] in [[0, 0, 0], [2, 0, 0]] { p.forEach(f) }                // 52..<76 translations
    let json = """
    {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],
     "nodes":[{"name":"Body","mesh":0,"translation":[0,0,0]}],
     "meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1,"material":0}]}],
     "materials":[{"name":"Paint","pbrMetallicRoughness":{"baseColorFactor":[1,0,0,1],"metallicFactor":0}}],
     "buffers":[{"byteLength":\(bin.count)}],
     "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":6},
                    {"buffer":0,"byteOffset":44,"byteLength":8},{"buffer":0,"byteOffset":52,"byteLength":24}],
     "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
                  {"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"},
                  {"bufferView":2,"componentType":5126,"count":2,"type":"SCALAR"},
                  {"bufferView":3,"componentType":5126,"count":2,"type":"VEC3"}],
     "animations":[{"name":"slide","samplers":[{"input":2,"output":3}],"channels":[{"sampler":0,"target":{"node":0,"path":"translation"}}]}]}
    """
    var j = Data(json.utf8)
    while j.count % 4 != 0 { j.append(0x20) }
    while bin.count % 4 != 0 { bin.append(0) }
    var out = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    u32(0x46546C67); u32(2); u32(UInt32(12 + 8 + j.count + 8 + bin.count))
    u32(UInt32(j.count)); u32(0x4E4F534A); out.append(j)
    u32(UInt32(bin.count)); u32(0x004E4942); out.append(bin)
    return out
}

@Suite("GLTF")
struct GLTFTests {
    @Test func parsesGLB() throws {
        let doc = try GLTFDocument.parse(glb: triangleGLB())
        #expect(doc.roots == [0])
        #expect(doc.nodes[0].name == "Body")
        #expect(doc.meshes[0].primitives[0].positions == [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)])
        #expect(doc.meshes[0].primitives[0].indices == [0, 1, 2])
        #expect(doc.materials[0].baseColor == SIMD4(1, 0, 0, 1))
        #expect(doc.materials[0].metallic == 0)
        #expect(doc.triangleCount == 1)
        #expect(doc.animations.map(\.name) == ["slide"])
        #expect(doc.animations[0].duration == 1)
    }

    @Test func samplesAnimation() throws {
        let c = try GLTFDocument.parse(glb: triangleGLB()).animations[0].channels[0]
        #expect(GLTFSampler.sample(c, at: 0.5).x == 1)
        #expect(GLTFSampler.sample(c, at: -1).x == 0)
        #expect(GLTFSampler.sample(c, at: 5).x == 2)
        let q0 = simd_quatf(angle: 0, axis: [0, 1, 0]).vector, q1 = simd_quatf(angle: .pi / 2, axis: [0, 1, 0]).vector
        let mid = simd_quatf(vector: GLTFSampler.blend(q0, q1, 0.5, rotation: true))
        #expect(abs(mid.angle - .pi / 4) < 1e-4)
    }

    /// The status-pet example model, as make_usb.py writes it.
    @Test func loadsExampleBot() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/gizmobar/plugins/status-pet/models/usb.glb")
        let doc = try GLTFDocument.load(url)
        #expect(Set(doc.animations.map(\.name)) == ["idle", "dance", "run", "sleep", "wave", "charge", "dance-charging", "happy"])
        #expect(doc.nodes.compactMap(\.name).contains("Antenna"))
        #expect(doc.nodes.compactMap(\.name).contains("Cable"))
        #expect(doc.triangleCount == 23 * 12)
    }

    @Test func rejectsGarbage() {
        #expect(throws: GLTFDocument.LoadError.notGLB) { try GLTFDocument.parse(glb: Data("nope nope nope nope nope".utf8)) }
    }
}

@Suite("Globe")
struct GlobeTests {
    @Test func landDots() {
        let all = GlobeMath.landDots(step: 1)
        #expect(all.count > 300)
        #expect(GlobeMath.landDots(step: 2).count < all.count)
        // Somewhere in Africa is land; the middle of the Pacific isn't.
        #expect(all.contains { abs($0.x - 4) <= 2 && abs($0.y - 22) <= 4 })
        #expect(!all.contains { abs($0.x - 0) <= 2 && abs($0.y - -150) <= 2 })
    }

    @Test func projection() {
        let front = GlobeMath.project(lat: 0, lon: 30, centerLon: 30, tilt: 0)
        #expect(abs(front.x) < 1e-9 && abs(front.y) < 1e-9 && abs(front.z - 1) < 1e-9)
        #expect(GlobeMath.project(lat: 0, lon: 210, centerLon: 30, tilt: 0).z < 0)
        #expect(GlobeMath.project(lat: 90, lon: 0, centerLon: 0, tilt: 0).y > 0.99)
    }

    @Test func sun() {
        // June solstice, noon UTC: overhead near the Tropic of Cancer at lon ~0.
        let june = Date(timeIntervalSince1970: 1_782_043_200)  // 2026-06-21 12:00 UTC
        let s = GlobeMath.subsolarPoint(at: june)
        #expect(abs(s.lat - 23.44) < 0.5)
        #expect(abs(s.lon) < 3)
        #expect(GlobeMath.daylight(lat: 0, lon: 0, sun: s) == 1)
        #expect(GlobeMath.daylight(lat: 0, lon: 180, sun: s) == 0)
    }
}

@Suite("SceneOptions")
struct SceneOptionsTests {
    @Test func parsesShorthands() throws {
        let json = ##"{"model":"models/pet.glb","size":28,"animation":{"clip":"dance","loop":false,"blend":0.3},"camera":{"yaw":-20},"look":"pbr","popover":{"size":240,"orbit":true},"parts":{"Head":{"color":"#ff0000","visible":false}},"spin":"slow"}"##
        let o = SceneOptions.parse(try JSONValue(parsing: Data(json.utf8)))
        #expect(o.model == "models/pet.glb")
        #expect(o.clip == "dance" && o.loop == false && o.blend == 0.3)
        #expect(o.yaw == -20 && o.look == .pbr && o.size == 28 && o.spin == 6)
        #expect(o.popoverSize == 240 && o.orbit)
        #expect(o.parts["Head"] == PartOverride(visible: false, color: "#ff0000"))
        let g = SceneOptions.parse(["builtin": "globe", "animation": "idle", "markers": [["lat": 1, "lon": 2, "pulse": true]]])
        #expect(g.builtin == "globe" && g.clip == "idle" && g.markers == [GlobeMarker(lat: 1, lon: 2, pulse: true)])
        // A popover function (a callback id) isn't a popover size.
        #expect(SceneOptions.parse(["popover": ["$fn": 3]]).popoverSize == nil)
    }

    @Test func parsesSpeedZoomAndPartScale() {
        let o = SceneOptions.parse(["model": "m.glb", "speed": 2, "zoom": .number(1.5),
                                    "parts": ["liquid": ["scale": [.number(0.4), 1, 1], "position": [1, 0, 0]]]])
        #expect(o.speed == 2 && o.zoom == 1.5)
        #expect(o.parts["liquid"]?.scale == [0.4, 1, 1] && o.parts["liquid"]?.position == [1, 0, 0])
        let d = SceneOptions.parse(["model": "m.glb"])
        #expect(d.speed == 1 && d.zoom == 1 && d.pitch == nil)
        #expect(SceneOptions.parse(["camera": ["pitch": 18]]).pitch == 18)
        #expect(d.glow == nil)
        #expect(SceneOptions.parse(["glow": ["part": "liquid", "color": "#ff0000", "strength": 3]]).glow
                == .init(part: "liquid", color: "#ff0000", strength: 1))
    }
}

@Suite struct CavaTests {
    func sine(_ hz: Double, count: Int = 8192, rate: Double = 48_000, amp: Float = 0.5) -> [Float] {
        (0..<count).map { amp * Float(sin(2 * .pi * hz * Double($0) / rate)) }
    }

    @Test func toneLightsItsOwnBar() {
        let s = CavaAnalyzer.Settings(bars: 24)
        for hz in [80.0, 1_000, 6_000] {
            let cava = CavaAnalyzer(settings: s)
            for _ in 0..<90 { cava.process(samples: sine(hz), sampleRate: 48_000, fps: 60) }
            let loudest = cava.bars.indices.max { cava.bars[$0] < cava.bars[$1] }!
            // The bar whose log-spaced range holds the tone.
            let expected = Int(log(hz / s.lowHz) / log(s.highHz / s.lowHz) * Double(s.bars))
            #expect(abs(loudest - expected) <= 1, "\(hz) Hz lit bar \(loudest), expected \(expected)")
            #expect(cava.bars.allSatisfy { $0 >= 0 && $0 <= 1 })
        }
    }

    @Test func autoSensitivityKeepsBarsInRange() {
        let quiet = CavaAnalyzer(bars: 16), loud = CavaAnalyzer(bars: 16)
        for _ in 0..<240 {
            quiet.process(samples: sine(440, amp: 0.01), sampleRate: 48_000, fps: 60)
            loud.process(samples: sine(440, amp: 0.9), sampleRate: 48_000, fps: 60)
        }
        // Both end up near the top regardless of volume.
        #expect((quiet.bars.max() ?? 0) > 0.7)
        #expect((loud.bars.max() ?? 0) > 0.7)
        #expect(quiet.sensitivity > loud.sensitivity)
    }

    @Test func fallsToRestInSilence() {
        let cava = CavaAnalyzer(bars: 16)
        for _ in 0..<60 { cava.process(samples: sine(200), sampleRate: 48_000, fps: 60) }
        #expect(!cava.isSettled)
        let hub = AudioFrameHub()
        for _ in 0..<120 { cava.update(source: "x", playing: false, dt: 1.0 / 60, hub: hub) }
        #expect(cava.isSettled)
    }

    @Test func readsFromTheHub() {
        let hub = AudioFrameHub()
        let cava = CavaAnalyzer(bars: 16)
        let tone = sine(1_000)
        for _ in 0..<60 {
            hub.write(source: "app", samples: Array(tone.prefix(800)), sampleRate: 48_000)
            cava.update(source: "app", playing: true, dt: 1.0 / 60, hub: hub)
        }
        #expect((cava.bars.max() ?? 0) > 0.5)
        // The source stops sending: bars fall instead of freezing.
        for _ in 0..<180 { cava.update(source: "app", playing: true, dt: 1.0 / 60, hub: hub) }
        #expect(cava.isSettled)
    }

    @Test func beatTrackerFindsTheTempo() {
        for target in [96.0, 128.0, 170.0] {
            let t = BeatTracker()
            let dt = 1.0 / 60
            var time = 0.0
            var beats = 0
            for _ in 0..<(60 * 8) {
                let phase = (time * target / 60).truncatingRemainder(dividingBy: 1)
                // A kick: loud for the first ~50 ms of each beat.
                let kick: Float = phase * 60 / target < 0.05 ? 1 : 0.02
                t.feed(energy: kick, dt: dt)
                if t.pulse == 1 { beats += 1 }
                time += dt
            }
            let bpm = t.bpm ?? 0
            #expect(abs(bpm - target) / target < 0.05, "expected \(target), got \(bpm)")
            #expect(beats > Int(8 * target / 60 * 0.6))
        }
    }

    @Test func beatTrackerHasNoTempoInSilence() {
        let t = BeatTracker()
        for _ in 0..<(60 * 8) { t.feed(energy: 0, dt: 1.0 / 60) }
        #expect(t.bpm == nil)
        #expect(t.pulse == 0)
    }

    @MainActor @Test func ridgeTravelFollowsTheBeat() {
        #expect(VisualizerRenderer.travel(bpm: nil) == VisualizerRenderer.travel)
        #expect(abs(VisualizerRenderer.travel(bpm: 120) - 0.5) < 1e-9)
        #expect(VisualizerRenderer.travel(bpm: 300) == 0.25)
        #expect(VisualizerRenderer.travel(bpm: 60) == 0.6)
    }

    @Test func faintAudioDrawsNothing() {
        // An app holding its output open writes near-silence (Zoom between
        // speakers). Auto-sensitivity must not blow it up into bars.
        let hub = AudioFrameHub()
        let cava = CavaAnalyzer(bars: 16)
        let faint = sine(1_000).prefix(800).map { $0 * 1e-3 }
        for _ in 0..<240 {
            hub.write(source: "zoom", samples: Array(faint), sampleRate: 48_000)
            cava.update(source: "zoom", playing: true, dt: 1.0 / 60, hub: hub, fakeWhenMissing: true)
        }
        #expect((cava.bars.max() ?? 1) < 0.01)
    }

    @Test func binPlanIsOrderedAndInRange() {
        let s = CavaAnalyzer.Settings(bars: 32)
        let plan = CavaAnalyzer.plan(settings: s, sampleRate: 48_000, bassSize: 4096, trebleSize: 1024)
        #expect(plan.count == 32)
        for (i, p) in plan.enumerated() {
            #expect(p.lo >= 1 && p.lo <= p.hi)
            #expect(p.hi < (p.useBass ? 2048 : 512))
            if i > 0, plan[i - 1].useBass == p.useBass { #expect(p.lo > plan[i - 1].hi) }
        }
    }

    @Test func monstercatSpreadsPeaks() {
        let out = Monstercat.apply([0, 0, 1, 0, 0])
        #expect(out[2] == 1)
        #expect(abs(out[1] - 1 / 1.5) < 1e-5 && abs(out[3] - 1 / 1.5) < 1e-5)
        #expect(out[0] < out[1])
    }
}

@Suite struct VisualizerTests {
    /// Every ridge, at full height, lands inside the view with a margin, so
    /// nothing is cut off at the pill's or popover's edge.
    @Test @MainActor func ridgesStayInsideTheView() {
        for (placement, aspect) in [(VisualizerPlacement.bar, Float(156) / 22), (.popup, Float(260) / 88), (.popup, Float(260) / 110)] {
            let r = VisualizerRenderer.Ridge.for(placement)
            let mvp = VisualizerRenderer.fitted(r, aspect: aspect, margin: [0.04, 0.04])
            for row in [0, r.rows - 1] {
                for x in [-r.width / 2, 0, r.width / 2] {
                    for y in [0, r.height] {
                        let p = mvp * SIMD4<Float>(x, y, -Float(row) * r.gap, 1)
                        let ndc = SIMD2(p.x, p.y) / p.w
                        #expect(abs(ndc.x) <= 0.961 && abs(ndc.y) <= 0.961, "\(placement) row \(row) x \(x) y \(y) → \(ndc)")
                    }
                }
            }
        }
    }

    /// Full screen: the front ridge's base is on the bottom edge, the whole
    /// spectrum spans the front edge exactly, its mirrored copies run past
    /// both sides at the farthest ridge, and peaks stay below the top.
    @Test @MainActor func fullscreenLandscapeFillsTheView() {
        let r = VisualizerRenderer.Ridge.for(.fullscreen)
        for aspect in [Float(3400) / 1264, Float(16) / 10, Float(1)] {
            let (mvp, width, span) = VisualizerRenderer.landscape(r, aspect: aspect)
            func ndc(_ p: SIMD3<Float>) -> SIMD2<Float> { let q = mvp * SIMD4(p, 1); return SIMD2(q.x, q.y) / q.w }
            let back = -Float(r.rows - 1) * r.gap
            #expect(abs(ndc([0, 0, 0]).y + 1) < 1e-3, "aspect \(aspect)")
            #expect(abs(ndc([width / 2, 0, 0]).x - 1) < 1e-3, "aspect \(aspect)")
            let total = width * span
            #expect(ndc([-total / 2, 0, back]).x <= -1 && ndc([total / 2, 0, back]).x >= 1, "aspect \(aspect)")
            #expect(ndc([0, r.height, 0]).y <= 0.76 && ndc([0, r.height, back]).y <= 0.76, "aspect \(aspect)")
        }
    }

    @Test @MainActor func mirroredRidgeTapersToTheEdges() {
        let ridge = VisualizerRenderer.mirrored([Float](repeating: 1, count: 24), points: 64)
        #expect(ridge.first == 0 && ridge.last == 0)
        #expect(ridge[31] > 0.9 && ridge.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    /// Many points between few bars still make a curve that stays in range
    /// and passes through the bars, not flat steps.
    @Test @MainActor func mirroredRidgeIsSmoothWithManyPoints() {
        let ridge = VisualizerRenderer.mirrored([1, 0, 1, 0, 1, 0], points: 256)
        #expect(ridge.allSatisfy { $0 >= 0 && $0 <= 1 })
        let steps = zip(ridge, ridge.dropFirst()).map { abs($1 - $0) }
        #expect(steps.max()! < 0.1)
    }

    /// Full screen's 128 bands with the doubled FFT: every bar gets its own
    /// bins, and the bass bars end about where the treble ones begin.
    @Test func fullscreenPlanGivesEachBandItsOwnBins() {
        let s = CavaAnalyzer.Settings(bars: 128, fftScale: 2)
        let plan = CavaAnalyzer.plan(settings: s, sampleRate: 48_000, bassSize: 8192, trebleSize: 2048)
        #expect(plan.count == 128)
        for (a, b) in zip(plan, plan.dropFirst()) where a.useBass == b.useBass {
            #expect(b.lo > a.hi)
        }
        let bassTop = Double(plan.filter { $0.useBass }.map { $0.hi }.max()! + 1) * 48_000 / 8192
        #expect(bassTop < 550)
    }

    /// Stereo ridges: the left channel draws the left half only, the right
    /// channel the right half.
    @Test @MainActor func stereoRidgeKeepsChannelsOnTheirSides() {
        let ridge = VisualizerRenderer.stereo(left: [Float](repeating: 1, count: 16), right: [Float](repeating: 0, count: 16), points: 64)
        #expect(ridge[..<32].contains { $0 > 0.5 })
        #expect(ridge[32...].allSatisfy { $0 == 0 })
    }

    /// A stereo analyzer keeps a bar set per channel, left first.
    @Test func stereoAnalyzerHoldsBothChannels() {
        let cava = CavaAnalyzer(settings: .init(bars: 16, stereo: true))
        #expect(cava.bars.count == 32)
    }

    @Test @MainActor func colorStopsFromOneToThreeColors() {
        #expect(VisualizerRenderer.stops([]).count == 3)
        let one = VisualizerRenderer.stops(["#ff0000"])
        #expect(one[0] == SIMD4<Float>(1, 0, 0, 1) && one[1] != one[0])
        let two = VisualizerRenderer.stops(["#000000", "#ffffff"])
        #expect(two[1].x == 0.5)
    }
}

import Metal

@MainActor
@Suite struct VisualizerRenderTests {
    /// Draws `placement` offscreen and returns how many pixels have color.
    func litPixels(_ placement: VisualizerPlacement, size: (Int, Int), bars: Float) throws -> Int {
        guard let device = VisualizerRenderer.device, let r = VisualizerRenderer(device: device) else { return -1 }
        let (w, h) = size
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        cd.usage = [.renderTarget]; cd.storageMode = .shared
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        dd.usage = [.renderTarget]; dd.storageMode = .private
        let color = try #require(device.makeTexture(descriptor: cd))
        let depth = try #require(device.makeTexture(descriptor: dd))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        r.setColors(["#cba6f7"])
        let config = VisualizerConfig(source: nil, playing: true, style: .ridgeline, placement: placement,
                                      colors: ["#cba6f7"], opacity: 1, bars: 24)
        var cmd: MTLCommandBuffer?
        for _ in 0..<40 {
            #expect(r.beginFrame())
            cmd = r.draw([Float](repeating: bars, count: 24), dt: 1 / 60.0, travel: 0.35, pulse: 0, config: config, pass: pass,
                         drawable: nil, viewport: SIMD2(Float(w), Float(h)), scale: 2)
            cmd?.waitUntilCompleted()
        }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        color.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return stride(from: 3, to: px.count, by: 4).filter { px[$0] > 8 }.count
    }

    @Test func popupDrawsAtTheSideBySideSize() throws {
        let n = try litPixels(.popup, size: (540, 338), bars: 0.6)
        #expect(n > 540 * 338 / 50)
    }

    @Test func popupDrawsFlatLinesWhenSilent() throws {
        let n = try litPixels(.popup, size: (540, 338), bars: 0)
        #expect(n > 540 * 4)
    }

    @Test func fullscreenDrawsAtScreenSize() throws {
        let n = try litPixels(.fullscreen, size: (1600, 400), bars: 0.6)
        #expect(n > 1600 * 400 / 50)
    }

    @Test func barDraws() throws {
        let n = try litPixels(.bar, size: (300, 40), bars: 0.6)
        #expect(n > 300 * 4)
    }
}

import AppKit

@MainActor
@Test func visualizerKeepsItsScaleInAWindowThatStartsEmpty() {
    // Popovers attach their content while the window is still zero-sized,
    // which left the Metal layer at contentsScale 0 and nothing on screen.
    let p = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    let v = VisualizerView(config: VisualizerConfig(source: nil, playing: false, style: .ridgeline, placement: .popup,
                                                   colors: [], opacity: 1, bars: 8))
    p.contentView = v
    p.setFrame(NSRect(x: 0, y: 0, width: 270, height: 169), display: false)
    #expect((v.layer?.contentsScale ?? 0) > 0)
    p.close()
}

/// Every limb the dance animates moves in the loaded scene, not just one arm.
@MainActor @Suite struct BotPose {
    @Test func danceMovesBothArmsAndLegs() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/gizmobar/plugins/status-pet/models/usb.glb")
        let scene = try ModelScene.load(url, look: .toon)
        func pose(_ t: Float) -> [String: simd_quatf] {
            scene.pose(clip: "dance", time: t)
            var out: [String: simd_quatf] = [:]
            for name in ["ArmL", "ArmR", "LegL", "LegR"] {
                if let e = scene.root.findEntity(named: name) { out[name] = e.orientation }
            }
            return out
        }
        let a = pose(0.225), b = pose(0.675)
        for name in ["ArmL", "ArmR", "LegL", "LegR"] {
            let qa = try #require(a[name]), qb = try #require(b[name])
            #expect(abs(simd_dot(qa.vector, qb.vector)) < 0.99, "\(name) should move between beats")
        }
    }
}
