import Foundation
import GizmoCore

/// Lyrics for the selected track from LRCLIB (lrclib.net): synced when it
/// has timings, plain otherwise. Spotify podcast episodes get the
/// transcript their show publishes instead (`PodcastTranscripts`). Looked up once per track and kept for the
/// session; nothing is published when none are found.
public actor LyricsProvider: Provider {
    public nonisolated let id = "lyrics"
    private var bus: EventBus?
    private var settings: LyricsSettings
    private var cache: [String: Lyrics?] = [:]
    private var current: String?
    private var watch: Task<Void, Never>?
    /// Live transcription of the episode playing, when its show publishes
    /// no transcript.
    private var live: LiveTranscriber?

    public init(settings: LyricsSettings) {
        self.settings = settings
    }

    public func start(bus: EventBus) async {
        self.bus = bus
        watch = Task { [weak self] in
            for await event in await bus.subscribe(prefixes: [Topic.media]) {
                guard let status = event.payload.decode(NowPlayingStatus.self) else { continue }
                await self?.mediaChanged(status.current)
            }
        }
    }

    public func stop() async {
        watch?.cancel()
        stopLive()
    }

    public func update(settings: LyricsSettings) async {
        self.settings = settings
        if !settings.enabled {
            stopLive()
            await publish(nil)
        }
    }

    private func mediaChanged(_ source: MediaSource?) async {
        guard settings.enabled else { return }
        guard let source, let track = source.track else {
            stopLive()
            if current != nil { current = nil; await publish(nil) }
            return
        }
        live?.update(track, playing: source.isPlaying)
        guard track.key != current else { return }
        current = track.key
        stopLive()
        await publish(nil)
        let lyrics: Lyrics?
        if let cached = cache[track.key] {
            lyrics = cached
        } else {
            // Podcast episodes: the show's published transcript.
            lyrics = PodcastTranscripts.isEpisode(track) ? await PodcastTranscripts.fetch(track) : await Self.fetch(track)
            cache[track.key] = lyrics
        }
        guard current == track.key else { return }
        if lyrics == nil, PodcastTranscripts.isEpisode(track) {
            startLive(source, track)
        } else {
            await publish(lyrics)
        }
    }

    // MARK: Live transcription

    private func startLive(_ source: MediaSource, _ track: MediaTrack) {
        let key = track.key
        let t = LiveTranscriber(source: source.id) { [weak self] lines in
            Task { await self?.liveLines(lines, key: key) }
        }
        t.update(track, playing: source.isPlaying)
        t.start()
        live = t
    }

    private func liveLines(_ lines: [LyricLine], key: String) async {
        guard current == key, live != nil else { return }
        await publish(Lyrics(key: key, lines: lines))
    }

    private func stopLive() {
        live?.stop()
        live = nil
    }

    private func publish(_ lyrics: Lyrics?) async {
        await bus?.publish(topic: Topic.lyrics, payload: lyrics.map { JSONValue(encoding: $0) } ?? .null)
    }

    static let base = "https://lrclib.net/api"

    /// Exact match on title, artist, album and length, then a search.
    static func fetch(_ t: MediaTrack) async -> Lyrics? {
        var get = URLComponents(string: base + "/get")!
        get.queryItems = [.init(name: "track_name", value: t.title), .init(name: "artist_name", value: t.artist)]
        if !t.album.isEmpty { get.queryItems?.append(.init(name: "album_name", value: t.album)) }
        if let d = t.duration { get.queryItems?.append(.init(name: "duration", value: String(Int(d.rounded())))) }
        if let json = await request(get.url) as? [String: Any], let l = lyrics(json, key: t.key) { return l }

        var search = URLComponents(string: base + "/search")!
        search.queryItems = [.init(name: "track_name", value: t.title), .init(name: "artist_name", value: t.artist)]
        guard let results = await request(search.url) as? [[String: Any]] else { return nil }
        // Prefer synced results with a close length.
        let ranked = results.sorted { a, b in
            func score(_ r: [String: Any]) -> Double {
                let synced = (r["syncedLyrics"] as? String).map { $0.isEmpty ? 0.0 : 1.0 } ?? 0
                let dd = abs((r["duration"] as? Double ?? 0) - (t.duration ?? 0))
                return synced * 10 - min(dd, 30) / 3
            }
            return score(a) > score(b)
        }
        for r in ranked.prefix(3) { if let l = lyrics(r, key: t.key) { return l } }
        return nil
    }

    static func lyrics(_ r: [String: Any], key: String) -> Lyrics? {
        if r["instrumental"] as? Bool == true { return Lyrics(key: key, lines: [], instrumental: true) }
        if let synced = r["syncedLyrics"] as? String, !synced.isEmpty {
            let lines = Lyrics.parseLRC(synced)
            if !lines.isEmpty { return Lyrics(key: key, lines: lines) }
        }
        if let plain = r["plainLyrics"] as? String, !plain.isEmpty {
            return Lyrics(key: key, lines: Lyrics.parsePlain(plain))
        }
        return nil
    }

    static func request(_ url: URL?) async -> Any? {
        guard let url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks clients to identify themselves.
        req.setValue("Gizmobar (https://github.com/thomasmelak/gizmobar)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
