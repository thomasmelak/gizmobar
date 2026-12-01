import AppKit
import SwiftUI
import GizmoCore
import GizmoScene

/// Previous, play/pause and next, then the track over a dimmed visualizer, in
/// one pill (hidden when nothing is loaded). Click the track for the Now
/// Playing popover; right-click play/pause skips to the next track. Apps
/// that make sound without being players (calls, videos, games) show their
/// icon and name over their own visualizer, with no controls.
struct NowPlayingWidget: View {
    @Environment(BarStore.self) private var store
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        switch store.shownSource {
        case .media(let source)?:
            if let track = source.track {
                let tint = track.artColor ?? t.accent
                Pill(focused: showing, hovered: hovering) {
                    HStack(spacing: 2) {
                        HStack(spacing: 2) {
                            MediaButton(symbol: "backward.fill", size: 10) { store.request(BarRequest.mediaPrevious) }
                            MediaButton(symbol: source.isPlaying ? "pause.fill" : "play.fill", size: 13,
                                        onRightClick: { store.request(BarRequest.mediaNext) }) {
                                store.request(BarRequest.mediaToggle)
                            }
                            MediaButton(symbol: "forward.fill", size: 10) { store.request(BarRequest.mediaNext) }
                        }
                        .frame(width: Self.controlsWidth)
                        label(track.line, key: track.key, source: source.id, playing: source.isPlaying, tint: tint)
                            .padding(.leading, 6)
                    }
                    .animation(.easeInOut(duration: 0.35), value: track.key)
                }
                .barPopover(id: "now_playing", isPresented: $showing) { NowPlayingPopover() }
            }
        case .audio(let source)?:
            Pill(focused: showing, hovered: hovering) {
                HStack(spacing: 2) {
                    AppIconView(app: AppRef(bundleID: source.id, name: source.name), size: 16)
                    label(source.name, key: source.id, source: source.id, playing: source.isActive, tint: t.accent)
                        .padding(.leading, 6)
                }
            }
            .barPopover(id: "now_playing", isPresented: $showing) { NowPlayingPopover() }
        case nil:
            EmptyView()
        }
    }

    /// Three 20 pt buttons with 2 pt between them.
    static let controlsWidth: CGFloat = 64

    private func label(_ text: String, key: String, source: String, playing: Bool, tint: String) -> some View {
        let t = store.theme
        // Only the visualizer shows; hovering swaps it for the title, scrolling.
        return ZStack {
            // Inset from the pill's border so the ridges never touch it.
            AudioVisualizer(source: source, playing: playing, colors: [tint], placement: .bar, opacity: 0.9, cornerRadius: 4)
                .padding(.vertical, 3)
                .opacity(hovering ? 0 : 1)
            Marquee(text: text, scrolling: hovering)
                .font(.custom(t.font, size: t.fontSize))
                .foregroundStyle(Color(hex: t.label))
                .opacity(hovering ? 1 : 0)
                .id(key)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.2), value: hovering)
        .frame(width: store.config.media.width)
        .barAction(onHover: { hovering = $0 }) { showing.toggle() }
    }
}

private struct MediaButton: View {
    let symbol: String
    var size: CGFloat
    var onRightClick: (@MainActor () -> Void)?
    let action: @MainActor () -> Void
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        Image(systemName: symbol)
            .font(.system(size: size))
            .foregroundStyle(Color(hex: hovering ? t.accent : t.icon))
            .frame(width: 20, height: 20)
            .contentTransition(.symbolEffect(.replace))
            .barAction(onHover: { hovering = $0 }, action)
            .overlay { if let onRightClick { RightClickArea(action: onRightClick) } }
    }
}

/// Text that scrolls when it doesn't fit, only while hovered (no work
/// otherwise); truncated with a fade at rest.
struct Marquee: View {
    let text: String
    var scrolling: Bool
    @State private var textWidth: CGFloat = 0
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let overflow = textWidth - geo.size.width
            Group {
                if scrolling && overflow > 0 {
                    TimelineView(.animation) { tl in
                        let gap: CGFloat = 40
                        let cycle = textWidth + gap
                        let x = CGFloat(tl.date.timeIntervalSince(start) * 30).truncatingRemainder(dividingBy: cycle)
                        HStack(spacing: gap) { label; label }
                            .offset(x: -x)
                    }
                    .onAppear { start = Date() }
                } else {
                    label.frame(maxWidth: .infinity, alignment: overflow > 0 ? .leading : .center)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipped()
            .mask(fade(overflow > 0))
        }
    }

    private var label: some View {
        Text(text).lineLimit(1).fixedSize()
            .background(GeometryReader { g in Color.clear.onAppear { textWidth = g.size.width }.onChange(of: text) { textWidth = g.size.width } })
    }

    private func fade(_ on: Bool) -> some View {
        LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: on ? 0.88 : 1),
            .init(color: .black.opacity(on ? 0 : 1), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }
}

/// Catches right clicks only; left clicks and hover pass through.
struct RightClickArea: NSViewRepresentable {
    let action: @MainActor () -> Void

    final class View: NSView {
        var action: (@MainActor () -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .rightMouseDown ? super.hitTest(point) : nil
        }
        override func rightMouseDown(with event: NSEvent) { MainActor.assumeIsolated { action?() } }
    }

    func makeNSView(context: Context) -> View { let v = View(); v.action = action; return v }
    func updateNSView(_ v: View, context: Context) { v.action = action }
}

struct NowPlayingPopover: View {
    /// Set when shown in the detached window: the header gets the window's
    /// pin and close buttons instead of "open in a window". Everything else
    /// is the same view as the popover.
    var window: NowPlayingWindowState? = nil
    @Environment(BarStore.self) private var store

    /// Art and controls on the left, lyrics and the visualizer on the right.
    static let left: CGFloat = 220
    static let right: CGFloat = 270
    static let gap: CGFloat = 16

    var body: some View {
        let t = store.theme
        if let shown = store.shownSource {
            VStack(alignment: .leading, spacing: 10) {
                PopupHeader(icon: "music.note", title: "Now Playing", action: {
                    if window == nil { PopoverController.shared.close() }
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: shown.id) {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }, accessories: accessories) {
                    // The app that's playing; click the header to open it.
                    HStack(spacing: 6) {
                        Text(shown.name).font(.system(size: 11)).foregroundStyle(Color(hex: t.label).opacity(0.7))
                        AppIconView(app: AppRef(bundleID: shown.id, name: shown.name), size: 18)
                    }
                }
                SourceList(shown: shown.id)
                switch shown {
                case .media(let source):
                    if let track = source.track {
                        MediaPane(source: source, track: track)
                    }
                case .audio(let source):
                    HStack(alignment: .center, spacing: Self.gap) {
                        VStack(spacing: 10) {
                            AppIconView(app: AppRef(bundleID: source.id, name: source.name), size: 96)
                            Text(source.name).font(.custom(t.font, size: t.fontSize + 2).bold()).lineLimit(1)
                            Text(source.isActive ? "Playing sound" : "Quiet")
                                .foregroundStyle(Color(hex: t.label).opacity(0.7))
                        }
                        .frame(width: Self.left)
                        AudioVisualizer(source: source.id, playing: source.isActive, colors: [t.accent], cornerRadius: 10)
                            .frame(width: Self.right, height: 180)
                    }
                }
            }
            .frame(width: Self.left + Self.gap + Self.right)
            .animation(.easeInOut(duration: 0.35), value: shown.id)
        } else if window != nil {
            // The window stays open between tracks.
            VStack(alignment: .leading, spacing: 10) {
                PopupHeader(icon: "music.note", title: "Now Playing", action: nil, accessories: accessories) { EmptyView() }
                Text("Nothing playing").foregroundStyle(Color(hex: t.label).opacity(0.7))
            }
            .frame(width: Self.left + Self.gap + Self.right, alignment: .leading)
        }
    }

    private var accessories: AnyView {
        AnyView(HStack(spacing: 6) {
            if let window {
                ChromeButton(icon: window.pinned ? "pin.fill" : "pin",
                             help: window.pinned ? "Unpin" : "Keep on top on every Space", active: window.pinned) {
                    window.pinned.toggle()
                    window.onPin?(window.pinned)
                }
                ChromeButton(icon: "arrow.up.left.and.arrow.down.right", help: "Full screen") { window.onFullscreen?() }
                ChromeButton(icon: "xmark", help: "Close") { window.onClose?() }
            } else {
                ChromeButton(icon: "macwindow.on.rectangle", help: "Open in a window") {
                    NowPlayingWindowController.shared.show(store: store)
                }
                ChromeButton(icon: "arrow.up.left.and.arrow.down.right", help: "Full screen") {
                    FullscreenController.shared.presentNowPlaying(store: store)
                }
            }
        })
    }
}

/// A player's track: art, title, seek bar and controls on the left; lyrics
/// (or Spotify playlists) above the visualizer on the right.
private struct MediaPane: View {
    let source: MediaSource
    let track: MediaTrack
    @Environment(BarStore.self) private var store
    @State private var tab: Tab = .lyrics
    @AppStorage(LyricsToggle.key) private var showLyrics = true

    enum Tab { case lyrics, playlists, queue }

    var body: some View {
        let t = store.theme
        let tint = track.artColor ?? t.accent
        let lyrics = store.snapshot.lyrics.flatMap { $0.key == track.key ? $0 : nil }
        let sp = store.snapshot.spotify
        let isSpotify = source.id == "com.spotify.client"
        // Playlists: yours once signed in, plus `[spotify] pins` without.
        let hasPlaylists = isSpotify && (sp.signedIn || !sp.pinned.isEmpty)
        // What plays next, once signed in.
        let hasQueue = isSpotify && sp.signedIn
        // A tab that isn't there opens the first one that is.
        let open: Tab = {
            switch tab {
            case .lyrics where showLyrics: return .lyrics
            case .playlists where hasPlaylists: return .playlists
            case .queue where hasQueue: return .queue
            default: return showLyrics ? .lyrics : hasPlaylists ? .playlists : .queue
            }
        }()
        let showPlaylists = hasPlaylists && open == .playlists
        let showQueue = hasQueue && open == .queue
        HStack(alignment: .top, spacing: NowPlayingPopover.gap) {
            VStack(alignment: .leading, spacing: 10) {
                // Neighbors only when the player shares its real queue;
                // otherwise just the current art.
                if let next = source.upNext, !next.isEmpty {
                    ArtCarousel(source: source, track: track, tint: tint)
                } else {
                    ArtView(path: track.artworkPath, key: track.key, tint: tint, size: ArtCarousel.defaultSize) {
                        store.request(BarRequest.mediaToggle)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: ArtCarousel.defaultSize + 20)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.custom(t.font, size: t.fontSize + 2).bold()).lineLimit(2)
                    if !track.artist.isEmpty { Text(track.artist).foregroundStyle(Color(hex: tint)).lineLimit(1) }
                    if !track.album.isEmpty { Text(track.album).foregroundStyle(Color(hex: t.label).opacity(0.7)).lineLimit(1) }
                }
                .id(track.key)
                .transition(.opacity)
                Scrubber(source: source, tint: tint)
                Controls(source: source, tint: tint)
                TrackExtras(source: source, track: track, tint: tint)
            }
            .frame(width: NowPlayingPopover.left)

            VStack(alignment: .leading, spacing: 10) {
                if hasPlaylists || hasQueue {
                    PaneTabs(tab: $tab, open: open, tint: tint, user: sp.user, playlists: hasPlaylists, queue: hasQueue)
                }
                if showPlaylists {
                    PlaylistList(tint: tint)
                } else if showQueue {
                    QueueList(tint: tint)
                } else if !showLyrics {
                    EmptyView()
                } else if let lyrics, lyrics.instrumental {
                    Label("Instrumental", systemImage: "music.quarternote.3")
                        .foregroundStyle(Color(hex: t.label).opacity(0.7))
                } else if let lyrics, !lyrics.lines.isEmpty {
                    LyricsView(lyrics: lyrics, source: source, tint: tint)
                }
                AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], cornerRadius: 10)
                    .frame(minHeight: 88, maxHeight: .infinity)
                if isSpotify && sp.configured && !sp.signedIn {
                    SpotifySignIn()
                } else if isSpotify && !sp.configured {
                    SpotifyConnect(tint: tint)
                }
            }
            .frame(width: NowPlayingPopover.right)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        // Both columns take the taller one's height; the visualizer fills
        // what the right one has left.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lyrics or playlists, for a signed-in Spotify.
private struct PaneTabs: View {
    @Binding var tab: MediaPane.Tab
    /// The tab showing (the chosen one, or the first available).
    let open: MediaPane.Tab
    let tint: String
    let user: String?
    var playlists = true
    var queue = false
    @Environment(BarStore.self) private var store
    @AppStorage(LyricsToggle.key) private var showLyrics = true

    var body: some View {
        let t = store.theme
        HStack(spacing: 6) {
            // Lyrics off: no Lyrics tab.
            if showLyrics { button("Lyrics", .lyrics, t) }
            if playlists { button("Playlists", .playlists, t) }
            if queue { button("Queue", .queue, t) }
            Spacer(minLength: 6)
            if let user {
                Text(user).font(.system(size: 10)).foregroundStyle(Color(hex: t.label).opacity(0.6)).lineLimit(1)
            }
        }
    }

    private func button(_ title: String, _ value: MediaPane.Tab, _ t: Theme) -> some View {
        let on = open == value
        return Text(title)
            .font(.system(size: 11, weight: on ? .semibold : .regular))
            .foregroundStyle(Color(hex: on ? tint : t.label).opacity(on ? 1 : 0.7))
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(Capsule().fill(Color(hex: tint).opacity(on ? 0.18 : 0)))
            .barAction {
                withAnimation(.easeInOut(duration: 0.2)) { tab = value }
                if value == .queue { store.request(BarRequest.spotifyQueue) }
            }
    }
}

/// All the lyrics, following the track when synced. Click a synced line
/// to jump there.
private struct LyricsView: View {
    let lyrics: Lyrics
    let source: MediaSource
    let tint: String
    var fontSize: CGFloat = 14
    /// nil fills the height it's given.
    var height: CGFloat? = 200
    var centered = false
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let align: Alignment = centered ? .center : .leading
        TimelineView(.periodic(from: .now, by: source.isPlaying && lyrics.isSynced ? 0.25 : 3600)) { tl in
            let current = lyrics.index(at: source.position(at: tl.date) ?? 0)
            GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: centered ? .center : .leading, spacing: fontSize * 0.6) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { i, line in
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: i == current && fontSize > 14 ? fontSize * 1.25 : fontSize,
                                              weight: i == current ? .bold : .medium))
                                .foregroundStyle(Color(hex: i == current ? tint : t.label).opacity(current == nil || i == current ? 1 : 0.45))
                                .multilineTextAlignment(centered ? .center : .leading)
                                .frame(maxWidth: .infinity, alignment: align)
                                .id(i)
                                .onTapGesture {
                                    if let time = line.time { store.request(BarRequest.mediaSeek(time)) }
                                }
                        }
                    }
                    // Room above and below so the first and last lines can sit in the middle.
                    .padding(.vertical, geo.size.height * 0.4)
                }
                .onChange(of: current) { _, i in
                    if let i { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(i, anchor: .center) } }
                }
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
            }
        }
        .frame(height: height)
        .frame(maxHeight: height == nil ? .infinity : nil)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                     .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}

/// Connecting Spotify without editing config: Spotify only lets apps use
/// its Web API with a client ID of their own, so this walks through making
/// one (two minutes, free), then signs in with it.
private struct SpotifyConnect: View {
    let tint: String
    @Environment(BarStore.self) private var store
    @State private var open = false
    @State private var copied = false
    @State private var problem: String?

    static let redirect = "http://127.0.0.1:43821/callback"

    var body: some View {
        let t = store.theme
        VStack(alignment: .leading, spacing: 6) {
            PopupRow(icon: "link.badge.plus", text: "Connect Spotify",
                     action: { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }) {
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10))
                    .foregroundStyle(Color(hex: t.label).opacity(0.5))
            }
            if open {
                Text("Adds your playlists, the queue and likes. Spotify needs a free app of your own for that:")
                    .font(.system(size: 10)).foregroundStyle(Color(hex: t.label).opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                step(1, "Create an app (any name, tick Web API)", button: "Open", icon: "arrow.up.right.square") {
                    if let url = URL(string: "https://developer.spotify.com/dashboard/create") { NSWorkspace.shared.open(url) }
                }
                step(2, "Set its Redirect URI to " + Self.redirect, button: copied ? "Copied" : "Copy", icon: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.redirect, forType: .string)
                    copied = true
                }
                step(3, "Copy its Client ID, then", button: "Paste & connect", icon: "doc.on.clipboard") {
                    let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard text.count == 32, text.allSatisfy(\.isHexDigit) else {
                        problem = "The clipboard doesn't hold a Client ID (32 letters and digits)."
                        return
                    }
                    problem = nil
                    store.request(BarRequest.spotifyConnect(text))
                }
                if let problem {
                    Text(problem).font(.system(size: 10)).foregroundStyle(Color(hex: t.label).opacity(0.6))
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String, button: String, icon: String, action: @escaping @MainActor () -> Void) -> some View {
        let t = store.theme
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n)").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: tint))
            Text(text).font(.system(size: 10)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Label(button, systemImage: icon).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(hex: tint))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color(hex: tint).opacity(0.15)))
                .fixedSize()
                .barAction(action)
        }
        .foregroundStyle(Color(hex: t.label))
    }
}

/// The Spotify sign-in row, shown until you're signed in.
private struct SpotifySignIn: View {
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let sp = store.snapshot.spotify
        let login: (@MainActor () -> Void)? = sp.signingIn ? nil : { @MainActor in store.request(BarRequest.spotifyLogin) }
        PopupRow(icon: "person.crop.circle.badge.plus",
                 text: sp.signingIn ? "Finish signing in in your browser…" : "Sign in to Spotify",
                 color: sp.signingIn ? t.workspaceIcon : nil,
                 action: login)
        if let e = sp.error {
            Text(e).font(.system(size: 10)).foregroundStyle(Color(hex: t.label).opacity(0.6)).lineLimit(2)
        }
    }
}

/// Your Spotify playlists (click one to play it), then sign out.
private struct PlaylistList: View {
    let tint: String
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let sp = store.snapshot.spotify
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                if !sp.pinned.isEmpty, !sp.playlists.isEmpty { heading("Pinned", t) }
                ForEach(sp.pinned) { p in
                    PlaylistRow(playlist: p, tint: tint)
                }
                if !sp.pinned.isEmpty, !sp.playlists.isEmpty { heading("Your playlists", t) }
                ForEach(sp.playlists) { p in
                    PlaylistRow(playlist: p, tint: tint)
                }
                if sp.signedIn {
                    PopupRow(icon: "rectangle.portrait.and.arrow.right", text: "Sign out of Spotify", color: t.workspaceIcon,
                             action: { store.request(BarRequest.spotifyLogout) })
                }
            }
        }
        .frame(height: 200)
    }
}

extension PlaylistList {
    fileprivate func heading(_ text: String, _ t: Theme) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color(hex: t.label).opacity(0.5))
            .padding(.top, 2)
    }
}

/// Spotify's queue: what plays next. Click a track to skip ahead to it;
/// the playlist or album carries on after it.
private struct QueueList: View {
    let tint: String
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let queue = store.snapshot.spotify.queue
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                if queue.isEmpty {
                    Text("Nothing queued").foregroundStyle(Color(hex: t.label).opacity(0.6))
                }
                ForEach(Array(queue.enumerated()), id: \.offset) { i, card in
                    QueueRow(card: card, tint: tint) { store.request(BarRequest.spotifySkip(to: i)) }
                }
            }
        }
        .frame(height: 200)
    }
}

private struct QueueRow: View {
    let card: TrackCard
    let tint: String
    /// 1 in the popover; full screen draws rows larger.
    var scale: CGFloat = 1
    let action: @MainActor () -> Void
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        HStack(spacing: 8) {
            Group {
                if let path = card.artworkPath, let image = ArtImages.image(path) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(Color(hex: tint))
                }
            }
            .frame(width: 24 * scale, height: 24 * scale)
            .clipShape(RoundedRectangle(cornerRadius: 4 * scale))
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title).lineLimit(1).foregroundStyle(Color(hex: hovering ? tint : t.label))
                    .font(scale == 1 ? nil : .custom(t.font, size: t.fontSize * scale).weight(.medium))
                if !card.artist.isEmpty {
                    Text(card.artist).font(.system(size: 10 * scale)).lineLimit(1)
                        .foregroundStyle(Color(hex: t.label).opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, scale == 1 ? 0 : 8)
        .frame(height: 30 * scale)
        .background(RoundedRectangle(cornerRadius: 6 * scale).fill(Color(hex: tint).opacity(scale != 1 && hovering ? 0.14 : 0)))
        .contentShape(Rectangle())
        .barAction(onHover: { hovering = $0 }, action)
    }
}

/// The player's volume as a button; click it for a vertical slider that
/// opens above it and closes when the pointer leaves.
private struct VolumeButton: View {
    let volume: Int
    let app: String
    let tint: String
    @Environment(BarStore.self) private var store
    @State private var open = false
    @State private var overButton = false
    @State private var overPanel = false

    var body: some View {
        let t = store.theme
        ControlButton(symbol: volume == 0 ? "speaker.slash.fill" : volume < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill",
                      size: 14, color: open ? tint : t.icon) {
            withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
        }
        .help("\(app) volume: \(volume)")
        .overlay(alignment: .bottom) {
            if open {
                VStack(spacing: 6) {
                    Text("\(volume)").font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Color(hex: t.label).opacity(0.7))
                    BarSlider(value: Double(volume) / 100, tint: tint, vertical: true) { v in
                        store.request(BarRequest.mediaVolume(Int((v * 100).rounded())))
                    }
                    .frame(height: 110)
                }
                .padding(.vertical, 10).padding(.horizontal, 6)
                .background(Capsule().fill(Color(hex: t.popupBackground).opacity(0.95)))
                .overlay(Capsule().strokeBorder(Color(hex: t.popupBorder).opacity(0.6), lineWidth: 1))
                .fixedSize()
                .onHover { overPanel = $0; closeSoon() }
                .offset(y: -34)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
        }
        .zIndex(open ? 10 : 0)
        .onHover { overButton = $0; closeSoon() }
    }

    /// Closes a moment after the pointer has left both the button and the
    /// slider.
    private func closeSoon() {
        guard open, !overButton, !overPanel else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            if !overButton && !overPanel { withAnimation(.easeOut(duration: 0.15)) { open = false } }
        }
    }
}

/// Full screen: Spotify's queue down the right side, the same list as the
/// popover's Queue tab with bigger rows. Click a track to skip ahead to it.
private struct FullscreenQueue: View {
    let tint: String
    let width: CGFloat
    let height: CGFloat
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        let sp = store.snapshot.spotify
        let scale = min(max(height / 700, 1.2), 1.6)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Up next").font(.custom(t.font, size: t.fontSize + 4).weight(.semibold))
                Spacer(minLength: 6)
                if let user = sp.user {
                    Text(user).font(.system(size: 11)).foregroundStyle(Color(hex: t.label).opacity(0.6)).lineLimit(1)
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if sp.queue.isEmpty {
                        Text("Nothing queued").foregroundStyle(Color(hex: t.label).opacity(0.6))
                    }
                    ForEach(Array(sp.queue.enumerated()), id: \.offset) { i, card in
                        QueueRow(card: card, tint: tint, scale: scale) { store.request(BarRequest.spotifySkip(to: i)) }
                    }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .padding(18)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: t.popupBackground).opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(hex: t.popupBorder).opacity(0.35), lineWidth: 1))
        .onAppear { store.request(BarRequest.spotifyQueue) }
    }
}

/// Shows or hides the queue column in full screen Now Playing.
struct QueueToggle: View {
    static let key = "nowPlaying.fullscreenQueue"
    @AppStorage(QueueToggle.key) private var show = true

    var body: some View {
        ChromeButton(icon: "list.bullet", help: show ? "Hide queue" : "Show queue", size: 26, active: show) {
            withAnimation(.easeInOut(duration: 0.3)) { show.toggle() }
        }
    }
}

/// Under the controls: the player's own volume (Spotify and Music), and for
/// Spotify, copy the song's link, find its artist or album in Spotify, and
/// play a Spotify link you copied. None of it needs signing in.
private struct TrackExtras: View {
    let source: MediaSource
    let track: MediaTrack
    let tint: String
    @Environment(BarStore.self) private var store
    @State private var copied = false
    @State private var clipboardLink: String?

    var body: some View {
        let isSpotify = source.id == "com.spotify.client"
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                if isSpotify {
                    if let web = track.uri.flatMap(SpotifyLink.web) {
                        ChromeButton(icon: copied ? "checkmark" : "link", help: "Copy song link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(web, forType: .string)
                            copied = true
                            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                        }
                    }
                    if !track.artist.isEmpty {
                        ChromeButton(icon: "person", help: "Find \(track.artist) in Spotify") {
                            open(search: track.artist)
                        }
                    }
                    if !track.album.isEmpty {
                        ChromeButton(icon: "square.stack", help: "Find the album in Spotify") {
                            open(search: "\(track.album) \(track.artist)")
                        }
                    }
                }
                Spacer(minLength: 4)
                if isSpotify, let link = clipboardLink {
                    ChromeButton(icon: "play.square", help: "Play the Spotify link you copied") {
                        store.request(BarRequest.spotifyPlay(link))
                        clipboardLink = nil
                    }
                }
            }
            .onAppear { if isSpotify { readClipboard() } }
            .onChange(of: track.key) { if isSpotify { readClipboard() } }
        }
    }

    private func open(search: String) {
        let q = search.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ":"))) ?? search
        if let url = URL(string: "spotify:search:\(q)") { NSWorkspace.shared.open(url) }
    }

    /// A Spotify link on the clipboard, other than the song playing now.
    private func readClipboard() {
        let uri = NSPasteboard.general.string(forType: .string).flatMap(SpotifyLink.uri)
        clipboardLink = uri == track.uri ? nil : uri
    }
}

private struct PlaylistRow: View {
    let playlist: PlaylistRef
    let tint: String
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        HStack(spacing: 8) {
            Group {
                if let path = playlist.artworkPath, let image = ArtImages.image(path) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note.list").foregroundStyle(Color(hex: tint))
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(playlist.name).lineLimit(1)
                .foregroundStyle(Color(hex: hovering ? tint : t.label))
            Spacer(minLength: 6)
            if let n = playlist.tracks {
                Text("\(n)").font(.system(size: 10).monospacedDigit()).foregroundStyle(Color(hex: t.label).opacity(0.5))
            }
        }
        .frame(height: 26)
        .barAction(onHover: { hovering = $0 }) { store.request(BarRequest.spotifyPlay(playlist.uri)) }
    }
}

/// Every player with a track and every app heard in the last 10 minutes,
/// playing ones first, each with a small live visualizer. Click to show it.
/// Folds into one line with the apps' icons.
private struct SourceList: View {
    let shown: String
    @Environment(BarStore.self) private var store
    /// Collapsed to one line until opened; remembered between popovers.
    @AppStorage("nowPlaying.sourcesOpen") private var open = false
    @State private var hovering = false

    struct Row: Identifiable {
        let id: String
        let name: String
        let detail: String?
        let playing: Bool
        let isMedia: Bool
    }

    var rows: [Row] {
        let np = store.snapshot.nowPlaying
        let media = np.sources.filter { $0.track != nil }
        let mediaIDs = Set(media.map(\.id))
        let audio = store.snapshot.audioSources
        let active = Set(audio.filter(\.isActive).map(\.id))
        var out = media.map { m in
            Row(id: m.id, name: m.name, detail: m.track?.line, playing: m.isPlaying || active.contains(m.id), isMedia: true)
        }
        out += audio.filter { !mediaIDs.contains($0.id) }.map { a in
            Row(id: a.id, name: a.name, detail: a.isActive ? nil : Self.ago(a.lastHeard), playing: a.isActive, isMedia: false)
        }
        return out.sorted { $0.playing && !$1.playing }
    }

    var body: some View {
        let t = store.theme
        let rows = self.rows
        let playing = rows.filter(\.playing).count
        if rows.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    HStack(spacing: -5) {
                        ForEach(rows.prefix(4)) { r in
                            AppIconView(app: AppRef(bundleID: r.id, name: r.name), size: 16)
                        }
                    }
                    Text("\(rows.count) sources")
                        .foregroundStyle(Color(hex: t.label).opacity(hovering ? 1 : 0.75))
                    if playing > 0 {
                        Text("· \(playing) playing").foregroundStyle(Color(hex: t.label).opacity(0.5))
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .foregroundStyle(Color(hex: t.label).opacity(0.6))
                }
                .font(.system(size: 11))
                .frame(height: 20)
                .barAction(onHover: { hovering = $0 }) {
                    withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
                }
                if open {
                    ForEach(rows) { r in
                        SourceRow(row: r, selected: r.id == shown) {
                            store.pickedSource = r.id
                            if r.isMedia { store.request(BarRequest.mediaSelect(r.id)) }
                        }
                    }
                    .transition(.opacity)
                }
            }
            PopupDivider()
        }
    }

    static func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : "\(m) min ago"
    }
}

private struct SourceRow: View {
    let row: SourceList.Row
    let selected: Bool
    let action: @MainActor () -> Void
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        HStack(spacing: 8) {
            AppIconView(app: AppRef(bundleID: row.id, name: row.name), size: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name)
                    .foregroundStyle(Color(hex: selected || hovering ? t.accent : t.label))
                if let d = row.detail {
                    Text(d).font(.system(size: 10)).foregroundStyle(Color(hex: t.label).opacity(0.6))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            AudioVisualizer(source: row.id, playing: row.playing, colors: [selected ? t.accent : t.icon], placement: .row)
                .frame(width: 44, height: 14)
                .opacity(row.playing ? 1 : 0.3)
        }
        .frame(minHeight: 24)
        .barAction(onHover: { hovering = $0 }, action)
    }
}

/// The current art with the previous track peeking on the left and the
/// next one on the right (when the player shares its queue). Drag left for
/// the next track, right for the previous one; click to play or pause.
private struct ArtCarousel: View {
    let source: MediaSource
    let track: MediaTrack
    let tint: String
    /// The current art's side; the popover's is `defaultSize`, full screen
    /// passes its own and everything else scales with it.
    var size: CGFloat = ArtCarousel.defaultSize
    /// How far a neighbor sits from the center, as a share of `size`.
    var spread: CGFloat = 0.66
    /// Clip to the frame (the popover, where the column is tight). Full
    /// screen leaves room instead, so the covers and their glow show whole.
    var clip = true
    @Environment(BarStore.self) private var store
    @State private var drag: CGFloat = 0
    /// Set while a swipe waits for the player to change tracks.
    @State private var swiped: CGFloat?

    static let defaultSize: CGFloat = 200
    /// How far a neighbor sits from the center.
    private var side: CGFloat { size * spread }
    private var threshold: CGFloat { size * 0.3 }
    private var scale: CGFloat { size / Self.defaultSize }

    var body: some View {
        let x = swiped ?? drag
        let progress = min(abs(x) / side, 1)
        ZStack {
            neighbor(source.previous?.first, symbol: "backward.fill", at: -1, x: x)
            neighbor(source.upNext?.first, symbol: "forward.fill", at: 1, x: x)
            ArtView(path: track.artworkPath, key: track.key, tint: tint, size: size, fallback: fallbackPath) {
                store.request(BarRequest.mediaToggle)
            }
            .offset(x: x)
            .scaleEffect(1 - 0.18 * progress)
            .rotation3DEffect(.degrees(Double(-x / side) * 35), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .zIndex(1)
        }
        .frame(height: size + 20 * scale)
        .frame(maxWidth: .infinity)
        .modifier(ClipIf(on: clip))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { g in
                    guard swiped == nil else { return }
                    drag = g.translation.width
                }
                .onEnded { g in
                    let dx = g.predictedEndTranslation.width
                    if dx < -threshold {
                        commit(to: -side, BarRequest.mediaNext)
                    } else if dx > threshold {
                        commit(to: side, BarRequest.mediaPreviousTrack)
                    } else {
                        withAnimation(.spring(duration: 0.35)) { drag = 0 }
                    }
                }
        )
        .onChange(of: track.key) {
            // The new track arrived: show it centered.
            swiped = nil
            drag = 0
        }
    }

    /// The neighbor card's art for the track now playing, while the track's
    /// own art is still loading: after a swipe (or skip) the player reports
    /// the new track before its artwork, and the card already has it.
    private var fallbackPath: String? {
        let cards = (source.upNext ?? []) + (source.previous ?? [])
        return cards.first { $0.title == track.title && $0.artworkPath != nil }?.artworkPath
    }

    private func commit(to x: CGFloat, _ request: String) {
        withAnimation(.spring(duration: 0.3)) { swiped = x }
        drag = 0
        store.request(request)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if swiped == x { withAnimation(.spring(duration: 0.35)) { swiped = nil } }
        }
    }

    /// A neighbor card: the track's art when known, else an empty tile
    /// that only shows while dragging toward it.
    @ViewBuilder
    private func neighbor(_ card: TrackCard?, symbol: String, at slot: CGFloat, x: CGFloat) -> some View {
        let toward = slot < 0 ? max(x, 0) : max(-x, 0)
        let progress = min(toward / side, 1)
        let color = card?.artColor ?? tint
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color(hex: color).opacity(0.22))
            if let path = card?.artworkPath, let image = ArtImages.image(path) {
                // Queue art is small; soften it so it doesn't look pixelated.
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    .blur(radius: ArtView.softBlur(size), opaque: true)
            } else {
                Image(systemName: symbol).font(.system(size: 28 * scale, weight: .light)).foregroundStyle(Color(hex: color))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10 * scale))
        .overlay(alignment: .bottom) {
            if let card, progress > 0.4 {
                Text(card.title).font(.system(size: 11 * max(scale * 0.8, 1), weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 8 * scale).padding(.vertical, 4 * scale)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8 * scale)
                    .transition(.opacity)
            }
        }
        .scaleEffect(0.82 + 0.18 * progress)
        .rotation3DEffect(.degrees(Double(slot) * -35 * (1 - progress)), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .offset(x: slot * side + x)
        .opacity(card == nil ? Double(progress) : 0.55 + 0.45 * progress)
    }
}

/// Clips to the frame only when `on`.
private struct ClipIf: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.clipped() } else { content }
    }
}

/// Decoded artwork by file path, so redraws don't read and decode the file
/// again (art files are written once per track and never change).
@MainActor
enum ArtImages {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 64
        return c
    }()

    static func image(_ path: String) -> NSImage? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}

/// Album art that crossfades between tracks and tilts toward the pointer.
private struct ArtView: View {
    let path: String?
    let key: String
    let tint: String
    var size: CGFloat = 220
    /// Shown while `path` has no image yet (the art is still loading).
    var fallback: String? = nil
    let onTap: @MainActor () -> Void
    @State private var tilt: CGSize = .zero

    /// The blur that hides low-resolution queue art at `size`.
    static func softBlur(_ size: CGFloat) -> CGFloat { max(1.5, size / 110) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(hex: tint).opacity(0.25))
            if let image = path.flatMap({ ArtImages.image($0) }) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    .id(key)
                    .transition(.opacity)
            } else if let image = fallback.flatMap({ ArtImages.image($0) }) {
                // The neighbor's small art, softened like the neighbor was,
                // until the track's own art arrives.
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    .blur(radius: Self.softBlur(size), opaque: true)
                    .id(key + "\u{1F}low")
                    .transition(.opacity)
            } else {
                Image(systemName: "music.note").font(.system(size: 54, weight: .ultraLight)).foregroundStyle(Color(hex: tint))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color(hex: tint).opacity(0.45), radius: 18, y: 6)
        .rotation3DEffect(.degrees(Double(tilt.height) * 10), axis: (x: 1, y: 0, z: 0))
        .rotation3DEffect(.degrees(Double(-tilt.width) * 10), axis: (x: 0, y: 1, z: 0))
        .animation(.easeOut(duration: 0.2), value: tilt)
        .animation(.easeInOut(duration: 0.4), value: key)
        // The sharp art fades in over the blurred stand-in when it loads.
        .animation(.easeInOut(duration: 0.4), value: path)
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): tilt = CGSize(width: (p.x - size / 2) / (size / 2), height: (p.y - size / 2) / (size / 2))
            case .ended: tilt = .zero
            }
        }
        .barAction(onTap)
    }
}

private struct Scrubber: View {
    let source: MediaSource
    let tint: String
    @Environment(BarStore.self) private var store

    var body: some View {
        // Without a reported position (nowplaying-cli on macOS 26) a seek bar
        // would sit at 0:00 and do nothing.
        if let duration = source.track?.duration, duration > 0, source.track?.elapsed != nil {
            TimelineView(.periodic(from: .now, by: source.isPlaying ? 1 : 3600)) { tl in
                let pos = source.position(at: tl.date) ?? 0
                VStack(spacing: 2) {
                    BarSlider(value: pos / duration, tint: tint, gradient: source.track?.artGradient,
                              commitOnRelease: true) { v in
                        store.request(BarRequest.mediaSeek(v * duration))
                    }
                    HStack {
                        Text(Self.time(pos))
                        Spacer()
                        Text("-" + Self.time(duration - pos))
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Color(hex: store.theme.label).opacity(0.7))
                }
            }
        }
    }

    static func time(_ s: Double) -> String {
        let t = Int(max(s, 0).rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

private struct Controls: View {
    let source: MediaSource
    let tint: String
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        // Lyrics and shuffle on the left, repeat and volume on the right,
        // balancing the transport in the middle.
        HStack(spacing: 2) {
            LyricsToggle(tint: tint)
            if let shuffle = source.shuffle {
                ControlButton(symbol: "shuffle", size: 13, color: shuffle ? tint : t.icon) { store.request(BarRequest.mediaShuffle) }
            } else { Spacer().frame(width: 28) }
            Spacer()
            ControlButton(symbol: "backward.end.fill", size: 16, color: t.label) { store.request(BarRequest.mediaPrevious) }
            ControlButton(symbol: source.isPlaying ? "pause.circle.fill" : "play.circle.fill", size: 34, color: tint) {
                store.request(BarRequest.mediaToggle)
            }
            ControlButton(symbol: "forward.end.fill", size: 16, color: t.label) { store.request(BarRequest.mediaNext) }
            Spacer()
            if let r = source.repeatMode {
                ControlButton(symbol: r == .one ? "repeat.1" : "repeat", size: 13, color: r == .off ? t.icon : tint) {
                    store.request(BarRequest.mediaRepeat)
                }
            } else { Spacer().frame(width: 28) }
            if let volume = source.volume {
                VolumeButton(volume: volume, app: source.name, tint: tint)
            } else { Spacer().frame(width: 28) }
        }
    }
}

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let color: String
    let action: @MainActor () -> Void
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size))
            .foregroundStyle(Color(hex: color))
            .scaleEffect(hovering ? 1.12 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .frame(width: max(28, size + 6), height: max(28, size + 6))
            .contentTransition(.symbolEffect(.replace))
            .barAction(onHover: { hovering = $0 }, action)
    }
}

// MARK: - Full screen and detached window

/// How the big Now Playing view lays out: side by side (art and controls
/// left, lyrics right, visualizer below them) or a centered stage (art in
/// the middle, a few lyric lines under it, the visualizer behind).
enum NowPlayingLayout: String, CaseIterable {
    case sideBySide, stage

    var icon: String { self == .sideBySide ? "rectangle.split.2x1" : "rectangle.center.inset.filled" }
    var help: String { self == .sideBySide ? "Side by side" : "Centered" }
}

/// Shows or hides lyrics everywhere Now Playing appears (popover, window,
/// full screen). Hidden, the visualizer takes their space.
private struct LyricsToggle: View {
    static let key = "nowPlaying.showLyrics"
    let tint: String
    @Environment(BarStore.self) private var store
    @AppStorage(LyricsToggle.key) private var show = true

    var body: some View {
        ControlButton(symbol: "music.mic", size: 14, color: show ? tint : store.theme.icon) {
            withAnimation(.easeInOut(duration: 0.3)) { show.toggle() }
        }
        .help(show ? "Hide lyrics" : "Show lyrics")
    }
}

/// Picks the layout; remembered for full screen and the window alike.
struct NowPlayingLayoutSwitch: View {
    @AppStorage("nowPlaying.layout") private var layout = NowPlayingLayout.sideBySide.rawValue

    var body: some View {
        HStack(spacing: 6) {
            ForEach(NowPlayingLayout.allCases, id: \.self) { l in
                ChromeButton(icon: l.icon, help: l.help, size: 26, active: layout == l.rawValue) {
                    withAnimation(.easeInOut(duration: 0.3)) { layout = l.rawValue }
                }
            }
        }
    }
}

/// Now Playing at any size: the full screen view.
/// Small windows get a compact card; bigger ones the chosen layout.
struct NowPlayingStage: View {
    var size: CGSize
    /// Full screen: draws its own header on the left (exit is top right).
    var fullscreen = false
    @Environment(BarStore.self) private var store
    @AppStorage("nowPlaying.layout") private var layoutRaw = NowPlayingLayout.sideBySide.rawValue
    @AppStorage(LyricsToggle.key) private var showLyrics = true
    @AppStorage(QueueToggle.key) private var showQueue = true

    private var layout: NowPlayingLayout { NowPlayingLayout(rawValue: layoutRaw) ?? .sideBySide }

    /// Full screen draws the denser, higher frame rate visualizer.
    private var placement: VisualizerPlacement { fullscreen ? .fullscreen : .popup }

    /// Spotify signed in: there's a queue to show.
    private var hasQueue: Bool {
        guard case .media(let source)? = store.shownSource else { return false }
        return source.id == "com.spotify.client" && store.snapshot.spotify.signedIn
    }

    var body: some View {
        let t = store.theme
        let header: CGFloat = fullscreen ? 70 : 0
        let area = CGSize(width: size.width, height: max(size.height - header, 120))
        ZStack(alignment: .top) {
            backdrop
            VStack(spacing: 0) {
                if fullscreen {
                    HStack(spacing: 12) {
                        Image(systemName: "music.note").font(.system(size: 16, weight: .light))
                        Text(title).font(.custom(t.font, size: t.fontSize + 2).weight(.semibold))
                        NowPlayingLayoutSwitch().padding(.leading, 8)
                        if hasQueue { QueueToggle() }
                        Spacer()
                    }
                    .foregroundStyle(Color(hex: t.accent))
                    .padding(.leading, 28).padding(.trailing, 140)
                    .frame(height: header)
                }
                content(area)
                    .frame(width: area.width, height: area.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .font(.custom(t.font, size: t.fontSize))
        .foregroundStyle(Color(hex: t.label))
        .animation(.easeInOut(duration: 0.35), value: layoutRaw)
    }

    private var title: String {
        guard let shown = store.shownSource else { return "Now Playing" }
        return "Now Playing · \(shown.name)"
    }

    /// The album art blurred into a wash of its colors.
    @ViewBuilder
    private var backdrop: some View {
        let t = store.theme
        ZStack {
            Color(hex: t.popupBackground).opacity(0.85)
            if case .media(let source)? = store.shownSource, let track = source.track,
               let path = track.artworkPath ?? Self.cardArt(source, track),
               let image = ArtImages.image(path) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: min(size.width, size.height) / 8)
                    .opacity(0.5)
                    .id(path)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
    }

    /// A neighbor card's art for `track` while its own is loading.
    static func cardArt(_ source: MediaSource, _ track: MediaTrack) -> String? {
        let cards = (source.upNext ?? []) + (source.previous ?? [])
        return cards.first { $0.title == track.title && $0.artworkPath != nil }?.artworkPath
    }

    @ViewBuilder
    private func content(_ area: CGSize) -> some View {
        let t = store.theme
        switch store.shownSource {
        case .media(let source)?:
            if let track = source.track {
                let tint = track.artColor ?? t.accent
                if area.width < 620 || area.height < 360 {
                    compact(source, track, tint, area)
                } else if hasQueue && showQueue && area.width >= 1000 {
                    // The queue takes a column on the right; the layout
                    // gets the rest.
                    let pad = max(min(area.width, area.height) * 0.04, 20)
                    let queue = min(max(area.width * 0.22, 280), 380)
                    let rest = CGSize(width: area.width - queue - pad, height: area.height)
                    HStack(spacing: 0) {
                        chosenLayout(source, track, tint, rest)
                            .frame(width: rest.width, height: rest.height)
                        FullscreenQueue(tint: tint, width: queue, height: area.height - pad * 1.2)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .frame(width: area.width, height: area.height, alignment: .leading)
                } else {
                    chosenLayout(source, track, tint, area)
                }
            }
        case .audio(let source)?:
            let s = min(area.width, area.height)
            VStack(spacing: s * 0.04) {
                AppIconView(app: AppRef(bundleID: source.id, name: source.name), size: s * 0.28)
                Text(source.name).font(.custom(t.font, size: t.fontSize + 6).bold())
                Text(source.isActive ? "Playing sound" : "Quiet").foregroundStyle(Color(hex: t.label).opacity(0.7))
                AudioVisualizer(source: source.id, playing: source.isActive, colors: [t.accent], placement: placement, cornerRadius: 14)
                    .frame(width: area.width * 0.7, height: area.height * 0.3)
            }
            .frame(width: area.width, height: area.height)
        case nil:
            Text("Nothing playing").foregroundStyle(Color(hex: t.label).opacity(0.6))
                .frame(width: area.width, height: area.height)
        }
    }

    // MARK: Layouts

    @ViewBuilder
    private func chosenLayout(_ source: MediaSource, _ track: MediaTrack, _ tint: String, _ area: CGSize) -> some View {
        if layout == .stage {
            stage(source, track, tint, area)
        } else {
            sideBySide(source, track, tint, area)
        }
    }

    /// The carousel's width as a multiple of the art's side.
    static let carouselWidth: CGFloat = 2.3

    private func hasCarousel(_ source: MediaSource) -> Bool {
        if let next = source.upNext, !next.isEmpty { return true }
        return false
    }

    /// The album art; with the previous and next tracks beside it to swipe
    /// to, as in the popover, when the player shares its queue.
    @ViewBuilder
    private func artwork(_ source: MediaSource, _ track: MediaTrack, _ tint: String, size: CGFloat) -> some View {
        if hasCarousel(source) {
            // Not clipped: the covers and their glow show whole. The frame
            // is wide enough that the neighbors don't run into the text.
            ArtCarousel(source: source, track: track, tint: tint, size: size, spread: 0.8, clip: false)
                .frame(width: size * Self.carouselWidth)
        } else {
            ArtView(path: track.artworkPath, key: track.key, tint: tint, size: size) {
                store.request(BarRequest.mediaToggle)
            }
        }
    }

    private func sideBySide(_ source: MediaSource, _ track: MediaTrack, _ tint: String, _ area: CGSize) -> some View {
        let pad = max(min(area.width, area.height) * 0.07, 24)
        let carousel = hasCarousel(source)
        // The carousel is wider than the art; keep the column about as wide
        // as before by shrinking the art a little.
        let art = min(area.height * 0.55, area.width * (carousel ? 0.2 : 0.32))
        let lyricSize = max(min(area.height / 30, 26), 15)
        return HStack(alignment: .center, spacing: pad) {
            VStack(alignment: .leading, spacing: 14) {
                artwork(source, track, tint, size: art)
                trackText(track, tint, size: lyricSize * 0.9)
                Scrubber(source: source, tint: tint)
                Controls(source: source, tint: tint)
                TrackExtras(source: source, track: track, tint: tint)
            }
            .frame(width: carousel ? art * Self.carouselWidth : art)
            VStack(alignment: .leading, spacing: pad * 0.5) {
                if showLyrics {
                    lyrics(source, track, tint, fontSize: lyricSize, height: nil, centered: false)
                    AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], placement: placement, cornerRadius: 14)
                        .frame(height: area.height * 0.22)
                } else {
                    // No lyrics: the terrain takes the whole column.
                    AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], placement: placement, cornerRadius: 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, pad)
        .padding(.vertical, pad * 0.6)
    }

    private func stage(_ source: MediaSource, _ track: MediaTrack, _ tint: String, _ area: CGSize) -> some View {
        let lyricSize = max(min(area.height / 32, 24), 14)
        if !showLyrics {
            return AnyView(stageWide(source, track, tint, area, textSize: lyricSize))
        }
        // Content stacks above the visualizer rather than over it; the art
        // shrinks so lyrics, scrubber, controls and extras always fit.
        let vizHeight = area.height * 0.25
        let fixed = lyricSize * 5.2 + lyricSize * 2.6 + 190
        let art = max(min(area.height - vizHeight - fixed - 40, area.width * 0.4, area.height * 0.4), 64)
        let column = min(max(art * 1.6, 360), area.width * 0.8)
        return AnyView(VStack(spacing: 0) {
            VStack(spacing: 12) {
                artwork(source, track, tint, size: art)
                trackText(track, tint, size: lyricSize, centered: true)
                lyrics(source, track, tint, fontSize: lyricSize, height: lyricSize * 5.2, centered: true)
                    .frame(width: column)
                Scrubber(source: source, tint: tint).frame(width: min(column, 420))
                Controls(source: source, tint: tint).frame(width: min(column, 320))
                TrackExtras(source: source, track: track, tint: tint).frame(width: min(column, 320))
            }
            .frame(width: area.width, height: max(area.height - vizHeight, 0))
            AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], placement: placement,
                            opacity: 0.6)
                .frame(width: area.width, height: vizHeight)
        }
        .frame(width: area.width, height: area.height))
    }

    /// Stage layout with lyrics hidden: art and controls sit side by side in the
    /// top band, and the visualizer gets the rest of the window below them, so
    /// nothing is drawn over the terrain.
    private func stageWide(_ source: MediaSource, _ track: MediaTrack, _ tint: String, _ area: CGSize,
                           textSize: CGFloat) -> some View {
        let pad = max(min(area.width, area.height) * 0.05, 20)
        let band = max(min(area.height * 0.4, 300), 200)
        let art = max(min(band - pad, area.width * 0.3), 90)
        let artWidth = hasCarousel(source) ? art * Self.carouselWidth : art
        let column = min(max(area.width - artWidth - pad * 3, 240), 420)
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: pad) {
                artwork(source, track, tint, size: art)
                VStack(alignment: .leading, spacing: 10) {
                    trackText(track, tint, size: textSize, centered: false)
                    Scrubber(source: source, tint: tint)
                    Controls(source: source, tint: tint).frame(maxWidth: 320)
                    TrackExtras(source: source, track: track, tint: tint).frame(maxWidth: 320)
                }
                .frame(width: column, alignment: .leading)
            }
            .padding(.horizontal, pad)
            .frame(width: area.width, height: band)
            AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], placement: placement,
                            opacity: 0.8)
                .frame(width: area.width, height: max(area.height - band, 0))
        }
        .frame(width: area.width, height: area.height)
    }

    private func compact(_ source: MediaSource, _ track: MediaTrack, _ tint: String, _ area: CGSize) -> some View {
        let art = min(area.height * 0.42, area.width * 0.32)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                artwork(source, track, tint, size: art)
                VStack(alignment: .leading, spacing: 6) {
                    trackText(track, tint, size: 14)
                    if showLyrics {
                        lyrics(source, track, tint, fontSize: 13, height: nil, centered: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: art, alignment: .topLeading)
            }
            Scrubber(source: source, tint: tint)
            Controls(source: source, tint: tint)
            TrackExtras(source: source, track: track, tint: tint)
            AudioVisualizer(source: source.id, playing: source.isPlaying, colors: track.artGradient ?? [tint], placement: placement, cornerRadius: 8)
                .frame(maxHeight: .infinity)
        }
        .padding(14)
    }

    // MARK: Pieces

    private func trackText(_ track: MediaTrack, _ tint: String, size: CGFloat, centered: Bool = false) -> some View {
        let t = store.theme
        return VStack(alignment: centered ? .center : .leading, spacing: 2) {
            Text(track.title).font(.custom(t.font, size: size + 2).bold()).lineLimit(2)
            if !track.artist.isEmpty {
                Text(track.artist).font(.custom(t.font, size: size)).foregroundStyle(Color(hex: tint)).lineLimit(1)
            }
            if !centered, !track.album.isEmpty {
                Text(track.album).font(.custom(t.font, size: size - 2)).foregroundStyle(Color(hex: t.label).opacity(0.7)).lineLimit(1)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .id(track.key)
        .transition(.opacity)
    }

    @ViewBuilder
    private func lyrics(_ source: MediaSource, _ track: MediaTrack, _ tint: String, fontSize: CGFloat, height: CGFloat?, centered: Bool) -> some View {
        let t = store.theme
        let lyrics = store.snapshot.lyrics.flatMap { $0.key == track.key ? $0 : nil }
        if let lyrics, lyrics.instrumental {
            Label("Instrumental", systemImage: "music.quarternote.3")
                .font(.system(size: fontSize))
                .foregroundStyle(Color(hex: t.label).opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: height ?? .infinity, alignment: centered ? .center : .leading)
        } else if let lyrics, !lyrics.lines.isEmpty {
            LyricsView(lyrics: lyrics, source: source, tint: tint, fontSize: fontSize, height: height, centered: centered)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: height ?? .infinity)
        }
    }
}

