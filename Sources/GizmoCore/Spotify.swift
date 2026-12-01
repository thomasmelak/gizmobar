import Foundation

/// `[spotify]` in config.toml. Signing in adds the up-next queue around the
/// album art and your playlists to the Now Playing popover. Needs a client
/// ID from an app at developer.spotify.com whose redirect URI is
/// `http://127.0.0.1:<port>/callback`.
public struct SpotifySettings: Sendable, Equatable, Decodable {
    public var clientID: String?
    /// Local port for the sign-in redirect.
    public var port: Int
    /// Playlist, album or artist links to show as one-click tiles in the
    /// Now Playing popover. Works without a client ID.
    public var pins: [String]

    public init(clientID: String? = nil, port: Int = 43821, pins: [String] = []) {
        self.clientID = clientID
        self.port = port
        self.pins = pins
    }

    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }
    public var isConfigured: Bool { !(clientID ?? "").isEmpty }

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id", port, pins
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SpotifySettings()
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? d.clientID
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? d.port
        pins = try c.decodeIfPresent([String].self, forKey: .pins) ?? d.pins
    }
}

/// Spotify links and URIs.
public enum SpotifyLink {
    static let kinds: Set<String> = ["track", "album", "playlist", "artist", "show", "episode"]

    /// `spotify:<kind>:<id>` from an open.spotify.com link (with or without
    /// a locale segment or `?si=`) or a Spotify URI. Nil for anything else.
    public static func uri(_ text: String) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String]
        if s.hasPrefix("spotify:") {
            parts = Array(s.split(separator: ":").dropFirst().map(String.init))
        } else if let url = URL(string: s), let host = url.host, host == "open.spotify.com" {
            parts = url.pathComponents.filter { $0 != "/" }
            if let first = parts.first, first.hasPrefix("intl-") { parts.removeFirst() }
        } else {
            return nil
        }
        guard parts.count >= 2, kinds.contains(parts[0]) else { return nil }
        let id = parts[1]
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return "spotify:\(parts[0]):\(id)"
    }

    /// The open.spotify.com link for a Spotify URI.
    public static func web(_ uri: String) -> String? {
        guard let u = self.uri(uri) else { return nil }
        let p = u.split(separator: ":")
        return "https://open.spotify.com/\(p[1])/\(p[2])"
    }
}

/// `[lyrics]` in config.toml: lyrics from LRCLIB (lrclib.net, free, no
/// account), synced to the track when it has timings. Looking them up
/// sends the track's title, artist, album and length to LRCLIB.
public struct LyricsSettings: Sendable, Equatable, Decodable {
    public var enabled: Bool

    public init(enabled: Bool = true) { self.enabled = enabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    enum CodingKeys: String, CodingKey { case enabled }
}

public struct PlaylistRef: Sendable, Equatable, Codable, Identifiable {
    public var name: String
    public var uri: String
    public var artworkPath: String?
    public var tracks: Int?

    public init(name: String, uri: String, artworkPath: String? = nil, tracks: Int? = nil) {
        self.name = name
        self.uri = uri
        self.artworkPath = artworkPath
        self.tracks = tracks
    }

    public var id: String { uri }
}

public struct SpotifyStatus: Sendable, Equatable, Codable {
    /// A client ID is set in `[spotify]`.
    public var configured: Bool
    public var signedIn: Bool
    /// Waiting for the browser sign-in to come back.
    public var signingIn: Bool
    public var user: String?
    public var playlists: [PlaylistRef]
    /// `[spotify] pins`, resolved to names and covers. No sign-in needed.
    public var pinned: [PlaylistRef] = []
    /// What plays next in Spotify (signed in).
    public var queue: [TrackCard] = []
    public var error: String?

    public init(configured: Bool = false, signedIn: Bool = false, signingIn: Bool = false,
                user: String? = nil, playlists: [PlaylistRef] = [], error: String? = nil) {
        self.configured = configured
        self.signedIn = signedIn
        self.signingIn = signingIn
        self.user = user
        self.playlists = playlists
        self.error = error
    }
}

public struct LyricLine: Sendable, Equatable, Codable {
    /// Seconds into the track; nil for unsynced lyrics.
    public var time: Double?
    public var text: String

    public init(time: Double?, text: String) {
        self.time = time
        self.text = text
    }
}

/// Lyrics for one track (`MediaTrack.key`).
public struct Lyrics: Sendable, Equatable, Codable {
    public var key: String
    public var lines: [LyricLine]
    public var instrumental: Bool

    public init(key: String, lines: [LyricLine], instrumental: Bool = false) {
        self.key = key
        self.lines = lines
        self.instrumental = instrumental
    }

    public var isSynced: Bool { lines.first?.time != nil }

    /// The line sung at `position` seconds: the last one that has started.
    public func index(at position: Double) -> Int? {
        guard isSynced else { return nil }
        return lines.lastIndex { ($0.time ?? 0) <= position + 0.15 }
    }

    /// LRC text (`[mm:ss.xx] line`, several stamps allowed per line).
    /// Metadata tags like `[ar:...]` are skipped.
    public static func parseLRC(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1].replacingOccurrences(of: ",", with: ".")) {
                    times.append(m * 60 + s)
                }
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(LyricLine(time: t, text: line)) }
        }
        return out.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
    }

    /// Plain lyrics, one line each (blank lines kept as breaks).
    public static func parsePlain(_ text: String) -> [LyricLine] {
        text.components(separatedBy: .newlines).map { LyricLine(time: nil, text: $0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// Podcast transcripts as lyric lines: WebVTT, SubRip, Podcasting 2.0
/// JSON, or plain text/HTML (unsynced). Short caption cues are joined into
/// sentences so the view reads like lyrics rather than flickering captions.
public enum Transcript {
    public static func parse(_ text: String, type: String) -> [LyricLine] {
        let t = type.lowercased()
        if t.contains("json") { return merge(json(text)) }
        if t.contains("vtt") || t.contains("srt") || t.contains("subrip") || text.contains("-->") { return merge(cues(text)) }
        let plain = t.contains("html") ? stripTags(text) : text
        return plain.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricLine(time: nil, text: $0) }
    }

    /// WebVTT or SubRip cues: a `start --> end` line, then the cue's text.
    static func cues(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let i = lines.firstIndex(where: { $0.contains("-->") }),
                  let start = seconds(String(lines[i].components(separatedBy: "-->")[0])) else { continue }
            let body = lines[(i + 1)...].map(stripTags).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { out.append(LyricLine(time: start, text: body)) }
        }
        return out.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
    }

    /// `{"segments": [{"startTime": 1.2, "body": "..."}]}`.
    static func json(_ text: String) -> [LyricLine] {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let segments = root["segments"] as? [[String: Any]] else { return [] }
        return segments.compactMap { s in
            guard let body = (s["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
            let start = (s["startTime"] as? Double) ?? (s["startTime"] as? String).flatMap(Double.init)
            return LyricLine(time: start ?? 0, text: body)
        }
    }

    /// `hh:mm:ss.mmm`, `mm:ss.mmm` or SubRip's `hh:mm:ss,mmm`.
    static func seconds(_ s: String) -> Double? {
        let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for p in parts {
            guard let v = Double(p) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Joins cues until a sentence ends or the line gets long.
    static func merge(_ lines: [LyricLine]) -> [LyricLine] {
        var out: [LyricLine] = []
        var open: LyricLine?
        for line in lines {
            if var o = open {
                o.text += " " + line.text
                open = o
            } else {
                open = line
            }
            if let o = open, o.text.count > 90 || o.text.hasSuffix(".") || o.text.hasSuffix("?") || o.text.hasSuffix("!") {
                out.append(o)
                open = nil
            }
        }
        if let open { out.append(open) }
        return out
    }

    static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }
}
