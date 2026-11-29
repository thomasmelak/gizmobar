#if canImport(Carbon)
import AppKit
import Carbon
import GizmoCore

/// Keyboard input sources from Text Input Sources (TIS). Push: the system's
/// distributed notifications when the selected source or the enabled list
/// changes; nothing is polled.
public actor InputSourceProvider: Provider {
    public nonisolated let id = "input"
    private var bus: EventBus?
    private var tokens: [NSObjectProtocol] = []

    public init() {}

    public func start(bus: EventBus) async {
        self.bus = bus
        await publish()
        let center = DistributedNotificationCenter.default()
        let names: [CFString?] = [kTISNotifySelectedKeyboardInputSourceChanged, kTISNotifyEnabledKeyboardInputSourcesChanged]
        for case let name? in names {
            tokens.append(center.addObserver(forName: Notification.Name(name as String), object: nil, queue: nil) { [weak self] _ in
                Task { await self?.publish() }
            })
        }
    }

    public func stop() async {
        for t in tokens { DistributedNotificationCenter.default().removeObserver(t) }
        tokens = []
    }

    public func select(_ sourceID: String) async {
        await MainActor.run { Self.select(sourceID) }
        await publish()
    }

    /// Switches to the next source, like Control-Space.
    public func next() async {
        let status = await MainActor.run { Self.read() }
        guard status.sources.count > 1 else { return }
        let i = status.sources.firstIndex { $0.id == status.current } ?? -1
        await select(status.sources[(i + 1) % status.sources.count].id)
    }

    private func publish() async {
        let status = await MainActor.run { Self.read() }
        await bus?.publish(topic: Topic.inputSource, payload: JSONValue(encoding: status))
    }

    // MARK: TIS

    @MainActor
    static func read() -> InputSourceStatus {
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let items = selectable().map { src in
            (id: string(src, kTISPropertyInputSourceID) ?? "",
             name: string(src, kTISPropertyLocalizedName) ?? "",
             language: languages(src).first)
        }
        return InputSourceStatus(sources: InputSourceStatus.labels(items),
                                 current: current.flatMap { string($0, kTISPropertyInputSourceID) })
    }

    @MainActor
    private static func select(_ sourceID: String) {
        guard let src = selectable().first(where: { string($0, kTISPropertyInputSourceID) == sourceID }) else { return }
        TISSelectInputSource(src)
    }

    /// Enabled keyboard layouts and input modes you can switch to (not the
    /// emoji palette, dictation or an input method's parent entry).
    @MainActor
    private static func selectable() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        let types: Set<String> = [kTISTypeKeyboardLayout as String, kTISTypeKeyboardInputMode as String]
        return list.filter { string($0, kTISPropertyInputSourceType).map(types.contains) ?? false }
    }

    private static func string(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private static func languages(_ src: TISInputSource) -> [String] {
        guard let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages) else { return [] }
        return (Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String]) ?? []
    }
}
#endif
