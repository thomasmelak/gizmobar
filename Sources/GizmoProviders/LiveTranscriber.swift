import AVFoundation
import Foundation
import GizmoCore
import Speech

/// Transcribes a player's audio on this Mac with Apple's speech
/// recognition, for podcasts whose show publishes no transcript. Lines are
/// timed against the episode's position, so the lyrics view follows them
/// like synced lyrics; only what has been said so far is shown.
final class LiveTranscriber: @unchecked Sendable {
    /// Lines so far, newest last. Called at most a few times a second.
    typealias Update = @Sendable ([LyricLine]) -> Void

    private let source: String
    private let onUpdate: Update
    private let lock = NSLock()
    private var listener: UUID?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var format: AVAudioFormat?
    /// Lines from finished recognition passes.
    private var done: [LyricLine] = []
    /// Lines of the pass in progress.
    private var partial: [LyricLine] = []
    /// Episode position when the pass in progress began.
    private var passStart: Double = 0
    private var passBegan = Date()
    /// Counts passes, so a late result from an earlier one is ignored.
    private var pass = 0
    /// The episode's position as last reported, to time the lines.
    private var elapsed: Double = 0
    private var elapsedAt = Date()
    private var playing = true
    private var lastPublish = Date.distantPast
    private var stopped = false

    /// A pass is restarted after this long, so results stay quick and a
    /// recognizer limit is never hit.
    static let passLength: TimeInterval = 50
    static let maxLines = 300

    init(source: String, onUpdate: @escaping Update) {
        self.source = source
        self.onUpdate = onUpdate
    }

    /// The player's latest position for the episode.
    func update(_ track: MediaTrack, playing: Bool) {
        lock.withLock {
            elapsed = track.elapsed ?? 0
            elapsedAt = track.elapsedAt ?? Date()
            self.playing = playing
        }
    }

    /// Lock held.
    private var position: Double {
        elapsed + (playing ? max(Date().timeIntervalSince(elapsedAt), 0) : 0)
    }

    /// Asks for speech recognition permission (once), then listens.
    func start() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized, let self else { return }
            self.lock.withLock { self.begin() }
        }
    }

    func stop() {
        lock.withLock {
            stopped = true
            if let listener { AudioFrameHub.shared.stopListening(listener) }
            listener = nil
            task?.cancel()
            request?.endAudio()
            task = nil
            request = nil
        }
    }

    /// Called with the lock held.
    private func begin() {
        guard !stopped, let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return }
        self.recognizer = recognizer
        startPass()
        listener = AudioFrameHub.shared.listen(source: source) { [weak self] samples, rate in
            self?.feed(samples, rate)
        }
    }

    /// Called with the lock held.
    private func startPass() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        passStart = position
        passBegan = Date()
        partial = []
        pass += 1
        let start = passStart, id = pass
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            self.lock.withLock {
                guard !self.stopped, self.pass == id else { return }
                if let result {
                    self.partial = Self.lines(result.bestTranscription, offset: start)
                    self.publish(force: result.isFinal)
                }
                if result?.isFinal == true {
                    self.finishPass()
                } else if error != nil {
                    // No speech (paused) or a recognizer hiccup: try again shortly.
                    self.request?.endAudio()
                    self.request = nil
                    self.passBegan = .distantFuture
                    Self.restartSoon(self, pass: id, after: 2)
                }
            }
        }
    }

    /// Keeps the pass's lines and starts the next. Lock held.
    private func finishPass() {
        done.append(contentsOf: partial)
        if done.count > Self.maxLines { done.removeFirst(done.count - Self.maxLines) }
        partial = []
        request?.endAudio()
        task = nil
        request = nil
        if !stopped { startPass() }
    }

    private func feed(_ samples: UnsafeBufferPointer<Float>, _ rate: Double) {
        lock.withLock {
            guard !stopped, let request else { return }
            if format?.sampleRate != rate { format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) }
            guard let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let out = buffer.floatChannelData?[0], let base = samples.baseAddress else { return }
            out.update(from: base, count: samples.count)
            buffer.frameLength = AVAudioFrameCount(samples.count)
            request.append(buffer)
            if Date().timeIntervalSince(passBegan) > Self.passLength {
                // Let the recognizer finish this pass; its final result
                // starts the next one.
                request.endAudio()
                self.request = nil
                passBegan = .distantFuture
                Self.restartSoon(self, pass: pass, after: 3)
            }
        }
    }

    /// If the final result doesn't come, start the next pass anyway.
    private static func restartSoon(_ t: LiveTranscriber, pass: Int, after seconds: Double) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak t] in
            guard let t else { return }
            t.lock.withLock {
                if t.pass == pass, !t.stopped { t.finishPass() }
            }
        }
    }

    /// Lock held.
    private func publish(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastPublish) > 0.4 else { return }
        lastPublish = now
        onUpdate(done + partial)
    }

    /// Words joined into sentence lines, each timed at its first word.
    static func lines(_ t: SFTranscription, offset: Double) -> [LyricLine] {
        var out: [LyricLine] = []
        var text = ""
        var start: Double?
        for s in t.segments {
            if start == nil { start = offset + s.timestamp }
            text += text.isEmpty ? s.substring : " " + s.substring
            if text.count > 90 || [".", "?", "!"].contains(where: { s.substring.hasSuffix($0) }) {
                out.append(LyricLine(time: start, text: text))
                text = ""
                start = nil
            }
        }
        if !text.isEmpty { out.append(LyricLine(time: start, text: text)) }
        return out
    }
}
