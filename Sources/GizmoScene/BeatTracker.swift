import Foundation

/// Tempo and beats from the bass, for timing the visualizer. Onsets are
/// jumps in bass energy; their envelope is kept at a fixed 60 Hz for the
/// last 6 s and autocorrelated every half second to find the beat period
/// (60 to 180 BPM, leaning toward 120 so it doesn't lock onto half or
/// double time). Cheap: a few thousand multiply-adds twice a second.
public final class BeatTracker {
    public static let rate: Double = 60
    static let span = 360
    static let minBPM: Double = 60
    static let maxBPM: Double = 180

    /// The detected tempo, or nil while there's no steady beat (just
    /// started, silence, ambient music, speech).
    public private(set) var bpm: Double?
    /// 1 on a detected beat, falling to 0 within a quarter second.
    public private(set) var pulse: Float = 0

    private var env = [Float](repeating: 0, count: span)
    private var head = 0
    private var filled = 0
    private var clock: Double = 0
    private var held: Float = 0
    private var lastEnergy: Float = 0
    private var fluxMean: Float = 0
    private var fluxVar: Float = 0
    private var sinceBeat: Double = 10
    private var sinceEstimate: Double = 0
    private var misses = 0

    public init() {}

    /// `energy`: bass energy this frame, any scale. `dt`: seconds since the
    /// last call.
    public func feed(energy: Float, dt: Double) {
        let e = log1p(max(energy, 0) * 1000)
        let flux = max(0, e - lastEnergy)
        lastEnergy = e

        pulse = max(0, pulse - Float(dt * 4))
        sinceBeat += dt
        let minGap = (bpm.map { 60 / $0 } ?? 0.33) * 0.6
        if flux > 0.05, flux > fluxMean + 1.5 * fluxVar.squareRoot(), sinceBeat > minGap {
            pulse = 1
            sinceBeat = 0
        }
        let d = flux - fluxMean
        fluxMean += d * 0.02
        fluxVar += (d * d - fluxVar) * 0.02

        held = max(held, flux)
        clock += dt
        let step = 1 / Self.rate
        while clock >= step {
            clock -= step
            env[head] = held
            held = 0
            head = (head + 1) % Self.span
            filled = min(filled + 1, Self.span)
        }

        sinceEstimate += dt
        if sinceEstimate >= 0.5 {
            sinceEstimate = 0
            estimate()
        }
    }

    private func estimate() {
        let n = filled
        guard n >= Self.span / 2 else { return }
        var x = (0..<n).map { env[(head - n + $0 + Self.span) % Self.span] }
        let mean = x.reduce(0, +) / Float(n)
        for i in x.indices { x[i] -= mean }
        let e0 = x.reduce(0) { $0 + $1 * $1 }
        guard e0 > 1e-6 else { return drop() }

        let minLag = Int((Self.rate * 60 / Self.maxBPM).rounded(.down))
        let maxLag = Int((Self.rate * 60 / Self.minBPM).rounded(.up))
        var ac = [Float](repeating: 0, count: maxLag + 2)
        for lag in (minLag - 1)...(maxLag + 1) where lag > 0 && lag < n {
            var s: Float = 0
            for i in lag..<n { s += x[i] * x[i - lag] }
            ac[lag] = s * Float(n) / Float(n - lag)
        }
        var best = 0
        var bestScore: Float = 0
        for lag in minLag...maxLag {
            let b = Self.rate * 60 / Double(lag)
            let w = Float(exp(-0.5 * pow(log2(b / 120) / 0.9, 2)))
            if ac[lag] * w > bestScore { bestScore = ac[lag] * w; best = lag }
        }
        guard best > 0, ac[best] / e0 > 0.1 else { return drop() }

        var lag = Double(best)
        let a = ac[best - 1], b = ac[best], c = ac[best + 1]
        let curve = a - 2 * b + c
        if curve < 0 { lag += Double(0.5 * (a - c) / curve) }
        let found = min(max(Self.rate * 60 / lag, Self.minBPM), Self.maxBPM)
        misses = 0
        if let bpm, abs(bpm - found) / found < 0.08 {
            self.bpm = bpm + (found - bpm) * 0.3
        } else {
            bpm = found
        }
    }

    /// One unsure estimate doesn't drop a tempo; three in a row do.
    private func drop() {
        misses += 1
        if misses >= 3 { bpm = nil }
    }
}
