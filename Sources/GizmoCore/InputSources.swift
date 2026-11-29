import Foundation

/// The keyboard input sources (layouts and input modes) you can switch to,
/// and the selected one.
public struct InputSourceStatus: Sendable, Equatable, Codable {
    public struct Source: Sendable, Equatable, Codable, Identifiable {
        /// TIS input source id, e.g. com.apple.keylayout.US.
        public var id: String
        public var name: String
        /// Short label for the bar: the language code ("EN", "AM"), or the
        /// start of the name when two sources share a language.
        public var label: String

        public init(id: String, name: String, label: String) {
            self.id = id
            self.name = name
            self.label = label
        }
    }

    public var sources: [Source]
    public var current: String?

    public init(sources: [Source], current: String?) {
        self.sources = sources
        self.current = current
    }

    public var selected: Source? { sources.first { $0.id == current } }

    /// Short labels from each source's first language, made unique.
    public static func labels(_ items: [(id: String, name: String, language: String?)]) -> [Source] {
        let codes = items.map { ($0.language ?? "").split(separator: "-").first.map { String($0).uppercased() } ?? "" }
        return items.enumerated().map { i, item in
            let code = codes[i]
            let shared = code.isEmpty || codes.filter { $0 == code }.count > 1
            let fromName = String(item.name.filter { $0.isLetter || $0.isNumber }.prefix(3)).uppercased()
            return Source(id: item.id, name: item.name, label: shared ? (fromName.isEmpty ? code : fromName) : code)
        }
    }
}
