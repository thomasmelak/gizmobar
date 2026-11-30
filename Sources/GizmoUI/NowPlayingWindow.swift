import AppKit
import SwiftUI
import GizmoCore

/// Now Playing in its own window, popped out of the popover. It shows the
/// popover's own view (same layout, same Spotify features) and sizes to it.
/// Drag it by any empty space; pin it to keep it above other windows on
/// every Space. Its position and pin are remembered.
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

        let host = NSHostingController(rootView: NowPlayingWindowView(state: state)
            .environment(store)
            .environment(store.plugins))
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        // Remembers where you put it; the first time it opens mid-screen.
        let size = host.view.fittingSize
        if !p.setFrameUsingName(NowPlayingPanel.autosave) {
            let screen = FullscreenController.screenUnderPointer()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            p.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                              width: size.width, height: size.height), display: false)
        } else {
            // Keep the saved top left corner; the size is the content's.
            let top = p.frame.maxY
            p.setFrame(NSRect(x: p.frame.minX, y: top - size.height, width: size.width, height: size.height), display: false)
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
                   styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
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

/// The popover's view with the popover's chrome, in a window.
private struct NowPlayingWindowView: View {
    let state: NowPlayingWindowState
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let shape = RoundedRectangle(cornerRadius: t.cornerRadius + 4, style: .continuous)
        NowPlayingPopover(window: state)
            .padding(12)
            .background {
                ZStack {
                    WindowDragArea()
                    GlassBackground(cornerRadius: t.cornerRadius + 4, enabled: store.config.bar.glass)
                        .allowsHitTesting(false)
                    shape.fill(Color(hex: t.popupBackground)).allowsHitTesting(false)
                }
                .clipShape(shape)
            }
            .overlay { shape.strokeBorder(Color(hex: t.popupBorder).opacity(0.6), lineWidth: 1).allowsHitTesting(false) }
            .font(.custom(t.font, size: t.fontSize))
            .foregroundStyle(Color(hex: t.label))
            .fixedSize()
            .ignoresSafeArea()
    }
}

/// Empty space in the window drags it.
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
