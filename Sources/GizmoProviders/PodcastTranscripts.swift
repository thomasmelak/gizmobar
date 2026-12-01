import Foundation
import GizmoCore

/// Transcripts that podcasts publish in their RSS feed
/// (`<podcast:transcript>`, Podcasting 2.0). Spotify's public API has no
/// transcripts, so the show's feed is found through the iTunes podcast
/// directory, the episode matched by title, and its transcript fetched.
enum PodcastTranscripts {
    static func isEpisode(_ t: MediaTrack) -> Bool {
        t.uri?.hasPrefix("spotify:episode:") ?? false
    }

    static func fetch(_ t: MediaTrack) async -> Lyrics? {
        let show = t.album.isEmpty ? t.artist : t.album
        guard !show.isEmpty else { return nil }
        for feed in await feeds(show: show) {
            guard let data = await get(feed) else { continue }
            let items = FeedParser.items(data)
            guard let item = items.first(where: { matches($0.title, t.title) }) else { continue }
            // Timed formats first.
            let ranked = item.transcripts.sorted { rank($0.type) < rank($1.type) }
            for tr in ranked {
                guard let url = URL(string: tr.url), let body = await get(url),
                      let text = String(data: body, encoding: .utf8) else { continue }
                let lines = Transcript.parse(text, type: tr.type)
                if !lines.isEmpty { return Lyrics(key: t.key, lines: lines) }
            }
            return nil
        }
        return nil
    }

    static func rank(_ type: String) -> Int {
        let t = type.lowercased()
        if t.contains("json") { return 0 }
        if t.contains("vtt") { return 1 }
        if t.contains("srt") || t.contains("subrip") { return 2 }
        return 3
    }

    /// Titles equal once case and punctuation are dropped, or one holds the other.
    static func matches(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let x = norm(a), y = norm(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || (min(x.count, y.count) >= 12 && (x.contains(y) || y.contains(x)))
    }

    /// Feed URLs of shows named `show` in the iTunes podcast directory.
    static func feeds(show: String) async -> [URL] {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "media", value: "podcast"), .init(name: "entity", value: "podcast"),
                        .init(name: "term", value: show), .init(name: "limit", value: "5")]
        guard let url = c.url, let data = await get(url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        // Shows whose name matches first, then the directory's order.
        let named = results.filter { matches($0["collectionName"] as? String ?? "", show) }
            + results.filter { !matches($0["collectionName"] as? String ?? "", show) }
        return named.prefix(3).compactMap { ($0["feedUrl"] as? String).flatMap(URL.init(string:)) }
    }

    static func get(_ url: URL) async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Gizmobar", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// Episode titles and their transcript links from an RSS feed.
final class FeedParser: NSObject, XMLParserDelegate {
    struct Item { var title = ""; var transcripts: [(url: String, type: String)] = [] }

    private var items: [Item] = []
    private var item: Item?
    private var text = ""

    static func items(_ data: Data) -> [Item] {
        let p = FeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        if name == "item" { item = Item() }
        if name == "podcast:transcript", let url = attributes["url"] {
            item?.transcripts.append((url, attributes["type"] ?? ""))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(data: block, encoding: .utf8) ?? "" }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title", item != nil, item?.title.isEmpty == true {
            item?.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if name == "item", let i = item {
            items.append(i)
            item = nil
        }
    }
}
