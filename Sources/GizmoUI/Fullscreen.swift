import AppKit
import SwiftUI
import GizmoCore

/// Shows a popup's 3D content (a model, the dot globe, the visualizer) on
/// its own across the whole screen. Esc, the close button or a click on the
/// backdrop goes back; the popover it came from stays as it was.
@MainActor
final class FullscreenController {
    static let shared = FullscreenController()

    private var panel: FullscreenPanel?
    /// The app that was in front before, given focus back on close.
    private var previousApp: NSRunningApplication?

    var isOpen: Bool { panel != nil }

    /// `content` gets the size it may fill (the screen minus a margin).
    /// `fullBleed`: the content gets the whole screen and draws its own
    /// backdrop (Now Playing); the exit button still sits top right.
    func present<Content: View>(on screen: NSScreen? = nil, store: BarStore, title: String?, fullBleed: Bool = false,
                                @ViewBuilder content: @escaping (CGSize) -> Content) {
        close()
        let screen = screen ?? Self.screenUnderPointer()
        guard let screen else { return }
        let frame = screen.frame
        let root = FullscreenView(title: title, size: frame.size, fullBleed: fullBleed, close: { [weak self] in self?.close() }) { size in
            AnyView(content(size))
        }
        .environment(store)
        .environment(store.plugins)

        let p = FullscreenPanel(frame: frame)
        p.onCancel = { [weak self] in self?.close() }
        p.contentView = NSHostingView(rootView: root)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        // The bar is an accessory app: activate it so Esc reaches the panel.
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            p.animator().alphaValue = 1
        }
        panel = p
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        previousApp?.activate()
        previousApp = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { p.orderOut(nil) }
        })
    }

    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}

/// A borderless panel over everything, the bar and its popovers included,
/// that takes key so Esc closes it.
final class FullscreenPanel: NSPanel {
    var onCancel: (() -> Void)?

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        // Catch clicks on the see-through parts too, instead of letting them
        // fall through to the app behind.
        ignoresMouseEvents = false
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }
}

private struct FullscreenView: View {
    let title: String?
    let size: CGSize
    var fullBleed = false
    let close: () -> Void
    let content: (CGSize) -> AnyView
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let margin: CGFloat = fullBleed ? 0 : 72
        let fill = CGSize(width: max(size.width - margin * 2, 100), height: max(size.height - margin * 2, 100))
        ZStack {
            ZStack {
                GlassBackground(cornerRadius: 0, enabled: store.config.bar.glass)
                Color(hex: t.popupBackground).opacity(0.82)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: close)

            content(fill)
                .frame(width: fill.width, height: fill.height)
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) {
            HStack(spacing: 10) {
                if let title {
                    Text(title).font(.custom(t.font, size: t.fontSize + 2).weight(.semibold))
                }
                Spacer()
                Text("esc").font(.custom(t.font, size: t.fontSize - 1))
                    .foregroundStyle(Color(hex: t.label).opacity(0.5))
                ChromeButton(icon: "arrow.down.right.and.arrow.up.left", help: "Exit full screen (Esc)", size: 30, action: close)
            }
            .foregroundStyle(Color(hex: t.label))
            .padding(.horizontal, 24)
            .padding(.top, 20)
        }
        .font(.custom(t.font, size: t.fontSize))
    }
}

/// A small round button with a solid backing, so it stays easy to see and
/// to hit over a transparent popover or a moving model.
struct ChromeButton: View {
    let icon: String
    /// The album art's color, for buttons under Now Playing; else the theme's.
    var tint: String? = nil
    let help: String
    var size: CGFloat = 22
    var active = false
    let action: () -> Void
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        Image(systemName: icon)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint.map { Color(hex: $0).opacity(active || hovering ? 1 : 0.8) }
                ?? Color(hex: active || hovering ? t.accent : t.label))
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: t.popupBackground).opacity(hovering ? 0.95 : 0.75)))
            .overlay(Circle().strokeBorder(tint.map { Color(hex: $0).opacity(0.45) } ?? Color(hex: t.popupBorder).opacity(0.6), lineWidth: 1))
            .animation(.easeInOut(duration: 0.4), value: tint)
            .contentShape(Circle())
            .help(help)
            .barAction(onHover: { hovering = $0 }) { action() }
    }
}

/// The button in a popup's corner that opens its 3D content full screen.
struct FullscreenButton<Content: View>: View {
    var title: String?
    @ViewBuilder let content: (CGSize) -> Content
    @Environment(BarStore.self) private var store

    var body: some View {
        ChromeButton(icon: "arrow.up.left.and.arrow.down.right", help: "Full screen") {
            FullscreenController.shared.present(store: store, title: title, content: content)
        }
    }
}

extension View {
    /// Adds a full screen button in the top-leading corner (the pin sits in
    /// the top-trailing one) that shows `content` across the screen.
    func fullscreenable<Content: View>(title: String? = nil, @ViewBuilder content: @escaping (CGSize) -> Content) -> some View {
        overlay(alignment: .topLeading) {
            FullscreenButton(title: title, content: content).padding(6)
        }
    }
}
