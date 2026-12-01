#if canImport(AppKit)
import AppKit
import ImageIO
import GizmoCore

/// Now playing, from up to three kinds of source:
/// - Spotify and Music, read with AppleScript when they announce a change
///   (distributed notifications, so there's no polling);
/// - any other app through mediaremote-adapter, bundled in the app or set
///   with `[media] adapter` (one long-running process streaming changes);
/// - otherwise `nowplaying-cli`, polled every 3 s, when it's installed.
/// Artwork is cached on disk and a color picked from it once per track.
public actor MediaProvider: Provider {
    public nonisolated let id = "media"
    private var bus: EventBus?
    private var settings: MediaSettings
    private var sources: [String: MediaSource] = [:]
    private var picked: String?
    private var observers: [NSObjectProtocol] = []
    private var adapter: Process?
    private var adapterState: [String: JSONValue] = [:]
    private var pollTask: Task<Void, Never>?
    /// Track key plus art identity (Spotify's artwork URL, the adapter's
    /// artwork bytes) of the art last loaded per source.
    private var lastArtKey: [String: String] = [:]
    private var history: [String: TrackHistory] = [:]
    /// The whole known queue per source; the first three are published as
    /// `upNext`, the rest only lend their art to a track picked from deep
    /// in the queue.
    private var upNext: [String: [TrackCard]] = [:]
    /// Palettes of neighbor cards' art, by file path.
    private var cardColors: [String: [String]] = [:]
    private let scripts = ScriptRunner()

    static let spotify = "com.spotify.client"
    static let music = "com.apple.Music"

    public init(settings: MediaSettings) {
        self.settings = settings
    }

    public func start(bus: EventBus) async {
        self.bus = bus
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: nil) { [weak self] _ in
            Task { await self?.refreshPlayer(Self.spotify) }
        })
        observers.append(dnc.addObserver(forName: .init("com.apple.Music.playerInfo"), object: nil, queue: nil) { [weak self] _ in
            Task { await self?.refreshPlayer(Self.music) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
            Task { await self?.remove(id) }
        })
        await refreshPlayer(Self.spotify)
        await refreshPlayer(Self.music)
        startGeneric()
    }

    public func stop() async {
        for o in observers {
            DistributedNotificationCenter.default().removeObserver(o)
            NSWorkspace.shared.notificationCenter.removeObserver(o)
        }
        observers = []
        adapter?.terminate()
        adapter = nil
        pollTask?.cancel()
    }

    public func update(settings: MediaSettings) {
        guard settings.adapter != self.settings.adapter else { self.settings = settings; return }
        self.settings = settings
        adapter?.terminate()
        adapter = nil
        pollTask?.cancel()
        startGeneric()
    }

    // MARK: Commands

    /// `previous` restarts the track first when it's a few seconds in, as
    /// players do; `previousTrack` always goes back a track.
    public enum Action: String, Sendable { case toggle, next, previous, previousTrack, shuffle, `repeat` }

    public func send(_ command: Action) async {
        guard let id = NowPlayingStatus.choose(Array(sources.values), picked: picked), let source = sources[id] else { return }
        switch id {
        case Self.spotify:
            let s: String
            switch command {
            case .toggle: s = "playpause"
            case .next: s = "next track"
            case .previous: s = "previous track"
            case .previousTrack: s = "set player position to 0\nprevious track"
            case .shuffle: s = "set shuffling to not shuffling"
            case .repeat: s = "set repeating to not repeating"
            }
            _ = await scripts.run("tell application \"Spotify\"\n\(s)\nend tell") { _ in true }
        case Self.music:
            let s: String
            switch command {
            case .toggle: s = "playpause"
            case .next: s = "next track"
            case .previous: s = "back track"
            case .previousTrack: s = "previous track"
            case .shuffle: s = "set shuffle enabled to not shuffle enabled"
            case .repeat:
                let next: String = switch source.repeatMode ?? .off { case .off: "all"; case .all: "one"; case .one: "off" }
                s = "set song repeat to \(next)"
            }
            _ = await scripts.run("tell application \"Music\" to \(s)") { _ in true }
        default:
            switch command {
            case .toggle: await generic(adapterArgs: ["send", "2"], cli: ["togglePlayPause"])
            case .next: await generic(adapterArgs: ["send", "4"], cli: ["next"])
            case .previous, .previousTrack: await generic(adapterArgs: ["send", "5"], cli: ["previous"])
            case .shuffle, .repeat: return
            }
            await pollOnce()
        }
        if id == Self.spotify || id == Self.music { await refreshPlayer(id) }
    }

    public func seek(_ seconds: Double) async {
        guard let id = NowPlayingStatus.choose(Array(sources.values), picked: picked) else { return }
        // Show the new position now; the player confirms it a moment later.
        if var s = sources[id], s.track != nil {
            s.track?.elapsed = seconds
            s.track?.elapsedAt = Date()
            sources[id] = s
            await publish()
        }
        switch id {
        case Self.spotify:
            _ = await scripts.run("tell application \"Spotify\" to set player position to \(seconds)") { _ in true }
            await refreshPlayer(id)
        case Self.music:
            _ = await scripts.run("tell application \"Music\" to set player position to \(seconds)") { _ in true }
            await refreshPlayer(id)
        default:
            await generic(adapterArgs: ["seek", String(Int(seconds * 1_000_000))], cli: ["seek", String(seconds)])
        }
    }

    /// Sets the player's own volume (Spotify or Music), 0...100.
    public func setAppVolume(_ volume: Int) async {
        guard let id = NowPlayingStatus.choose(Array(sources.values), picked: picked),
              id == Self.spotify || id == Self.music else { return }
        let v = min(max(volume, 0), 100)
        if var s = sources[id] {
            s.volume = v
            sources[id] = s
            await publish()
        }
        let app = id == Self.spotify ? "Spotify" : "Music"
        _ = await scripts.run("tell application \"\(app)\" to set sound volume to \(v)") { _ in true }
    }

    public func select(_ id: String) async {
        picked = id
        await publish()
    }

    // MARK: Spotify and Music

    private func refreshPlayer(_ id: String) async {
        let running = await MainActor.run { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
        guard running else { return await remove(id) }
        let app = id == Self.spotify ? "Spotify" : "Music"
        let script = id == Self.spotify ? """
            tell application "Spotify"
              if player state is stopped then return {}
              set t to current track
              return {name of t, artist of t, album of t, player state as string, (duration of t) / 1000, player position, shuffling, repeating, artwork url of t, id of t, sound volume}
            end tell
            """ : """
            tell application "Music"
              if player state is stopped then return {}
              set t to current track
              return {name of t, artist of t, album of t, player state as string, duration of t, player position, shuffle enabled, song repeat as string, "", "", sound volume}
            end tell
            """
        let fields: [String]? = await scripts.run(script) { d in
            guard d.numberOfItems >= 11 else { return [] }
            // stringValue coerces booleans to "true"/"false" and numbers to text.
            return (1...d.numberOfItems).map { d.atIndex($0)?.stringValue ?? "" }
        }
        guard let f = fields, f.count >= 11 else { return await remove(id) }
        let state: MediaSource.State = f[3] == "playing" ? .playing : (f[3] == "paused" ? .paused : .stopped)
        let repeatMode: MediaSource.Repeat = id == Self.spotify ? (f[7] == "true" ? .all : .off) : (MediaSource.Repeat(rawValue: f[7]) ?? .off)
        var track = MediaTrack(title: f[0], artist: f[1], album: f[2], duration: Double(f[4].replacingOccurrences(of: ",", with: ".")),
                               elapsed: Double(f[5].replacingOccurrences(of: ",", with: ".")), elapsedAt: Date())
        track.uri = f[9].isEmpty ? nil : f[9]
        // Spotify can announce a new track before its artwork URL catches
        // up, so the art is tied to the URL, not just the track.
        let artID = id == Self.spotify ? f[8] : ""
        let changed = sources[id]?.track?.key != track.key
        keepArt(&track, from: sources[id]?.track, artID: artID, id: id)
        var source = MediaSource(id: id, name: app, state: state, track: track, shuffle: f[6] == "true", repeatMode: repeatMode)
        source.volume = Int(f[10])
        record(source)
        await publish()
        if changed, id == Self.spotify {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                await self?.refreshPlayer(id)
            }
        }
        if track.artworkPath == nil {
            if id == Self.spotify, let url = URL(string: f[8]), !f[8].isEmpty {
                await loadArt(for: id, key: track.key, artID: artID) { try? await URLSession.shared.data(from: url).0 }
            } else if id == Self.music {
                let scripts = self.scripts
                await loadArt(for: id, key: track.key, artID: "") {
                    await scripts.run("tell application \"Music\" to get raw data of artwork 1 of current track") { $0.data }
                }
            }
        }
    }

    // MARK: Other apps

    /// The configured adapter folder, else the one bundled with the app.
    private var adapterDir: URL? {
        let dir = settings.adapter.map(GizmoPaths.expand)
            ?? Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter", isDirectory: true)
        guard let dir, FileManager.default.fileExists(atPath: dir.appendingPathComponent("mediaremote-adapter.pl").path) else { return nil }
        return dir
    }

    private func startGeneric() {
        if let dir = adapterDir {
            startAdapter(dir)
        } else if Self.cli != nil {
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.pollOnce()
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }

    private static var cli: String? {
        Command.which("nowplaying-cli", candidates: ["/opt/homebrew/bin", "/usr/local/bin"])
    }

    private func adapterPaths() -> (script: String, framework: String)? {
        guard let dir = adapterDir else { return nil }
        return (dir.appendingPathComponent("mediaremote-adapter.pl").path, dir.appendingPathComponent("MediaRemoteAdapter.framework").path)
    }

    private func startAdapter(_ dir: URL) {
        guard let paths = adapterPaths() else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "stream", "--micros"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let reader = LineReader()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            for line in reader.feed(data) {
                Task { await self?.adapterLine(line) }
            }
        }
        ChildProcesses.reapOrphans(matching: "mediaremote-adapter.pl \(paths.framework)")
        p.terminationHandler = { ChildProcesses.shared.remove($0.processIdentifier) }
        do {
            try p.run()
            ChildProcesses.shared.add(p.processIdentifier)
            adapter = p
        } catch {
            NSLog("gizmobar: mediaremote-adapter: \(error)")
        }
    }

    private func adapterLine(_ line: Data) async {
        guard let msg = try? JSONValue(parsing: line), msg["type"]?.string == "data",
              case .object(let payload)? = msg["payload"] else { return }
        let diff: Bool = { if case .bool(let b)? = msg["diff"] { return b }; return false }()
        if diff {
            // A new track whose art hasn't come yet must not keep the last one's.
            let newTrack = ["title", "artist", "album"].contains { k in payload[k] != nil && payload[k] != adapterState[k] }
            if newTrack, payload["artworkData"] == nil { adapterState["artworkData"] = nil }
            adapterState.merge(payload) { $1 }
        } else {
            adapterState = payload
        }
        // --micros: exact times, with the moment the elapsed time was taken
        // (whole seconds without it, which puts the seek bar up to 1 s off).
        var s = adapterState
        func micros(_ k: String) -> Double? { if case .number(let n)? = s[k] { return n / 1_000_000 }; return nil }
        if let d = micros("durationMicros") { s["duration"] = .number(d) }
        if let e = micros("elapsedTimeMicros") { s["elapsedTime"] = .number(e) }
        if let t = micros("timestampEpochMicros") { s["elapsedAtEpoch"] = .number(t) }
        await applyGeneric(s, art: { s in
            guard let b64 = s["artworkData"]?.string else { return nil }
            return Data(base64Encoded: b64)
        })
    }

    private func pollOnce() async {
        guard adapter == nil, let cli = Self.cli else { return }
        let keys = ["clientBundleIdentifier", "playbackRate", "title", "artist", "album", "duration", "elapsedTime"]
        guard let data = try? await Command.run(cli, ["get"] + keys),
              let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var s: [String: JSONValue] = [:]
        for (k, v) in zip(keys, lines) where v != "null" && !v.isEmpty {
            s[k] = Double(v).map(JSONValue.number) ?? .string(v)
        }
        if let id = s["clientBundleIdentifier"]?.string { s["bundleIdentifier"] = .string(id) }
        // Without a playback rate the player isn't sharing live state (as on
        // macOS 26), and the elapsed time it reports is a stale 0.
        if case .number(let rate)? = s["playbackRate"] { s["playing"] = .bool(rate > 0) } else { s["elapsedTime"] = nil }
        await applyGeneric(s, art: { _ in
            guard let d = try? await Command.run(cli, ["get", "artworkData"]),
                  let b64 = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            return Data(base64Encoded: b64)
        })
    }

    private func applyGeneric(_ s: [String: JSONValue], art: @escaping @Sendable ([String: JSONValue]) async -> Data?) async {
        let previous = sources.values.first { $0.id != Self.spotify && $0.id != Self.music }
        guard let id = s["bundleIdentifier"]?.string ?? s["parentApplicationBundleIdentifier"]?.string,
              id != Self.spotify, id != Self.music, let title = s["title"]?.string, !title.isEmpty else {
            if let previous { await remove(previous.id) }
            return
        }
        if let previous, previous.id != id { sources[previous.id] = nil }
        func num(_ k: String) -> Double? { if case .number(let n)? = s[k] { return n }; return nil }
        let playing: Bool = { if case .bool(let b)? = s["playing"] { return b }; return false }()
        var track = MediaTrack(title: title, artist: s["artist"]?.string ?? "", album: s["album"]?.string ?? "",
                               duration: num("duration"), elapsed: num("elapsedTime"),
                               elapsedAt: num("elapsedAtEpoch").map(Date.init(timeIntervalSince1970:)) ?? Date())
        let artID = Self.artID(s["artworkData"]?.string)
        keepArt(&track, from: sources[id]?.track, artID: artID, id: id)
        let name = await MainActor.run { Self.appName(id) }
        record(MediaSource(id: id, name: name, state: playing ? .playing : .paused, track: track))
        await publish()
        if track.artworkPath == nil {
            await loadArt(for: id, key: track.key, artID: artID) { await art(s) }
        }
    }

    @MainActor private static func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func generic(adapterArgs: [String], cli: [String]) async {
        if let paths = adapterPaths(), adapter != nil {
            _ = try? await Command.run("/usr/bin/perl", [paths.script, paths.framework] + adapterArgs)
        } else if let c = Self.cli {
            _ = try? await Command.run(c, cli)
        }
    }

    // MARK: Artwork

    /// A short identity for base64 artwork, to notice when it changes.
    static func artID(_ b64: String?) -> String {
        guard let b64, !b64.isEmpty else { return "" }
        return "\(b64.count):\(fnv1a(String(b64.prefix(4096))))"
    }

    /// Keeps the art of the same track across refreshes, unless the art
    /// itself changed (it arrived late or was wrong).
    private func keepArt(_ track: inout MediaTrack, from old: MediaTrack?, artID: String, id: String) {
        guard let old, old.key == track.key, lastArtKey[id] == Self.artKey(track.key, artID) || artID.isEmpty else { return }
        track.artworkPath = old.artworkPath
        track.artColor = old.artColor
        track.artGradient = old.artGradient
    }

    static func artKey(_ key: String, _ artID: String) -> String { artID.isEmpty ? key : key + "\u{1F}" + artID }

    private func loadArt(for id: String, key: String, artID: String, _ fetch: @Sendable () async -> Data?) async {
        let full = Self.artKey(key, artID)
        guard lastArtKey[id] != full else { return }
        lastArtKey[id] = full
        let file = Self.artDir.appendingPathComponent(String(format: "%016llx", fnv1a(full)))
        if !FileManager.default.fileExists(atPath: file.path) {
            guard let data = await fetch(), !data.isEmpty else { return }
            try? FileManager.default.createDirectory(at: Self.artDir, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        let colors = Self.colors(of: file)
        // The track may already be history (skipped before its art came).
        history[id]?.setArt(key: key, path: file.path, color: colors.first)
        guard var s = sources[id], s.track?.key == key else { return await publish() }
        s.track?.artworkPath = file.path
        s.track?.artColor = colors.first
        s.track?.artGradient = colors.count > 1 ? colors : nil
        sources[id] = s
        await publish()
    }

    private static var artDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gizmobar/art", isDirectory: true)
    }

    /// The art's main colors (main one first), from a 32 px thumbnail.
    static func colors(of file: URL) -> [String] {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32,
              ] as CFDictionary) else { return [] }
        let w = thumb.width, h = thumb.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return [] }
        return ArtColor.palette(rgba: pixels, count: 3).map { ArtColor.hex(ArtColor.readable($0)) }
    }

    // MARK: State

    /// Stores a refreshed source, noting the track it replaced in history.
    private func record(_ source: MediaSource) {
        var source = source
        let id = source.id
        borrowArt(&source)
        if let old = sources[id]?.track, let new = source.track, old.key != new.key {
            if history[id]?.cards.first?.id == TrackCard(new).id {
                history[id]?.returned(to: new)
                // Back a track: the one we left is next again.
                if var q = upNext[id] {
                    q.insert(TrackCard(old), at: 0)
                    upNext[id] = q
                }
            } else {
                // Forward, by a skip or a pick from the queue: drop what
                // was passed over until the player's own queue arrives.
                if let q = upNext[id], let i = q.firstIndex(where: { $0.title == new.title }) {
                    upNext[id] = Array(q.dropFirst(i + 1))
                }
                var h = history[id] ?? TrackHistory()
                h.push(old)
                history[id] = h
            }
        }
        sources[id] = source
    }

    /// A new track's art takes a moment to load. Until it does, show the
    /// art of the card that already had it (anywhere in the queue, or
    /// played before) and take the UI colors from it, so neither the
    /// placeholder nor the theme's colors flash in between.
    private func borrowArt(_ source: inout MediaSource) {
        guard let track = source.track, track.artworkPath == nil else { return }
        let cards = (upNext[source.id] ?? []) + (history[source.id]?.cards ?? [])
        guard let path = cards.first(where: { $0.title == track.title && $0.artworkPath != nil })?.artworkPath else { return }
        source.track?.standInArt = path
        guard track.artColor == nil else { return }
        let colors: [String]
        if let hit = cardColors[path] {
            colors = hit
        } else {
            colors = Self.colors(of: URL(fileURLWithPath: path))
            if cardColors.count > 32 { cardColors.removeAll() }
            cardColors[path] = colors
        }
        guard let first = colors.first else { return }
        source.track?.artColor = first
        source.track?.artGradient = colors.count > 1 ? colors : nil
    }

    /// Sets what plays next on a source (from the Spotify queue).
    public func setUpNext(_ id: String, _ cards: [TrackCard]?) async {
        guard upNext[id] != cards else { return }
        upNext[id] = cards
        await publish()
    }

    private func remove(_ id: String) async {
        guard sources[id] != nil else { return }
        sources[id] = nil
        lastArtKey[id] = nil
        history[id] = nil
        upNext[id] = nil
        await publish()
    }

    private func publish() async {
        let order = [Self.spotify, Self.music]
        let list = sources.values.map { s -> MediaSource in
            var s = s
            s.previous = history[s.id]?.cards
            s.upNext = upNext[s.id].map { Array($0.prefix(3)) }
            return s
        }.sorted { a, b in
            let ia = order.firstIndex(of: a.id) ?? 2, ib = order.firstIndex(of: b.id) ?? 2
            return ia != ib ? ia < ib : a.name < b.name
        }
        let status = NowPlayingStatus(sources: list, selected: NowPlayingStatus.choose(list, picked: picked))
        await bus?.publish(topic: Topic.media, payload: JSONValue(encoding: status))
    }
}

private func fnv1a(_ s: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return h
}

/// Runs AppleScript on one serial queue (NSAppleScript isn't thread safe)
/// and caches compiled scripts.
final class ScriptRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "gizmobar.applescript")
    private var cache: [String: NSAppleScript] = [:]

    func run<T: Sendable>(_ source: String, _ transform: @escaping @Sendable (NSAppleEventDescriptor) -> T?) async -> T? {
        await withCheckedContinuation { cont in
            queue.async {
                let script = self.cache[source] ?? NSAppleScript(source: source)
                self.cache[source] = script
                var error: NSDictionary?
                guard let result = script?.executeAndReturnError(&error), error == nil else { return cont.resume(returning: nil) }
                cont.resume(returning: transform(result))
            }
        }
    }
}

/// Splits a byte stream into lines.
final class LineReader: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()

    func feed(_ data: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        var lines: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            if !line.isEmpty { lines.append(Data(line)) }
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        return lines
    }
}
#endif
