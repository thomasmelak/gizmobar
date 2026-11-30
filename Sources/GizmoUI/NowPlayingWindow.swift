import AppKit
import SwiftUI
import GizmoCore

/// Now Playing in its own window, popped out of the popover. Drag it by its
/// header, resize it from any edge (small is a compact card, big is the
/// full layout), pin it to keep it above other windows on every Space.
/// Its frame and pin are remembered.
@MainActor
final class NowPlayingWindowController {
    static let shared = NowPlayingWindowController()

    private var window: NowPlayingPanel?
    private static let pinKey = "nowPlaying.windowPinned"

    var isOpen: Bool { window?.isVisible == true }

    func toggle(store: BarStore) {
        if isOpen { close() } else { show(store: store) }
    }

    func show(store: BarStore) {
        if let window {
            window.orderFrontRegardless()
            return
        }
        let state = NowPlayingWindowState()
        state.pinned = UserDefaults.standard.bool(forKey: Self.pinKey)
        let p = NowPlayingPanel()
        state.onPin = { [weak p] pinned in
            UserDefaults.standard.set(pinned, forKey: Self.pinKey)
            p?.applyPin(pinned)
        }
        state.onClose = { [weak self] in self?.close() }
        state.onFullscreen = { FullscreenController.shared.presentNowPlaying(store: store) }

        let root = NowPlayingWindowView(state: state)
            .environment(store)
            .environment(store.plugins)
        p.contentView = NSHostingView(rootView: root)
        // Remembers where you put it; the first time it opens mid-screen.
        if !p.setFrameUsingName(NowPlayingPanel.autosave) {
            let screen = FullscreenController.screenUnderPointer()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            p.setFrame(NSRect(x: screen.midX - 230, y: screen.midY - 150, width: 460, height: 300), display: false)
        }
        p.setFrameAutosaveName(NowPlayingPanel.autosave)
        p.applyPin(state.pinned)
        p.orderFrontRegardless()
        window = p
        PopoverController.shared.close(id: "now_playing")
    }

    func close() {
        window?.saveFrame(usingName: NowPlayingPanel.autosave)
        window?.orderOut(nil)
        window = nil
    }
}

@MainActor @Observable
final class NowPlayingWindowState {
    var pinned = false
    @ObservationIgnored var onPin: ((Bool) -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onFullscreen: (() -> Void)?
}

final class NowPlayingPanel: NSPanel {
    static let autosave = "GizmobarNowPlayingWindow"

    init() {
        super.init(contentRect: .zero,
                   styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(b)?.isHidden = true }
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        minSize = NSSize(width: 360, height: 230)
    }

    /// Pinned: floats above normal windows on every Space, full screen apps
    /// included. Unpinned: an ordinary window on the current Space.
    func applyPin(_ pinned: Bool) {
        level = pinned ? .floating : .normal
        collectionBehavior = pinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            : [.managed, .participatesInCycle, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct NowPlayingWindowView: View {
    let state: NowPlayingWindowState
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        GeometryReader { geo in
            let header: CGFloat = 40
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "music.note").font(.system(size: 13, weight: .light))
                    Text(store.shownSource.map { "Now Playing · \($0.name)" } ?? "Now Playing")
                        .font(.custom(t.font, size: t.fontSize).weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if geo.size.width >= 620 && geo.size.height >= 400 { NowPlayingLayoutSwitch() }
                    LyricsToggle()
                    ChromeButton(icon: state.pinned ? "pin.fill" : "pin",
                                 help: state.pinned ? "Unpin" : "Keep on top on every Space", active: state.pinned) {
                        state.pinned.toggle()
                        state.onPin?(state.pinned)
                    }
                    ChromeButton(icon: "arrow.up.left.and.arrow.down.right", help: "Full screen") { state.onFullscreen?() }
                    ChromeButton(icon: "xmark", help: "Close") { state.onClose?() }
                }
                .foregroundStyle(Color(hex: t.accent))
                .padding(.horizontal, 12)
                .frame(height: header)
                .background(WindowDragArea())
                NowPlayingStage(size: CGSize(width: geo.size.width, height: max(geo.size.height - header, 100)))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background {
                ZStack {
                    GlassBackground(cornerRadius: 14, enabled: store.config.bar.glass)
                    Color(hex: t.popupBackground).opacity(0.6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(hex: t.popupBorder).opacity(0.6), lineWidth: 1))
        }
        .ignoresSafeArea()
    }
}

/// The header's empty space drags the window.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

extension FullscreenController {
    /// The whole Now Playing view across the screen.
    func presentNowPlaying(store: BarStore) {
        present(store: store, title: nil, fullBleed: true) { size in
            NowPlayingStage(size: size, fullscreen: true)
        }
    }
}
