import Foundation
import Testing
@testable import GizmoCore

@Suite struct ConfigTests {
    @Test func emptyCustomPackDisablesIt() throws {
        let c = try GizmoConfig.parse("[icons]\ncustom_pack = \"\"")
        #expect(c.icons.customPack == nil)
        #expect(c.icons.packOrder == ["tefer-line", "sketchybar-app-font"])
    }

    @Test func emptyConfigUsesDefaults() throws {
        let c = try GizmoConfig.parse("")
        #expect(c == GizmoConfig())
        #expect(c.theme == "gruvbox-dark")
        #expect(c.layout.right.contains("status-pet"))
        #expect(c.media.bands == 48)
        #expect(c.layout.left == ["logo", "workspaces"])
        #expect(c.logo.image == nil)
        #expect(c.logo.size == 24)
        #expect(c.bar.position == .bottom)
        #expect(c.bar.height == 40)
    }

    @Test func fontOverridesTheTheme() throws {
        let c = try GizmoConfig.parse("[font]\nfamily = \"Menlo\"\nsize = 14")
        #expect(c.font == FontSettings(family: "Menlo", size: 14))
        let t = Theme.gizmo.with(font: c.font)
        #expect(t.font == "Menlo")
        #expect(t.fontSize == 14)
        // Unset keys keep the theme's.
        let kept = Theme.gizmo.with(font: FontSettings())
        #expect(kept.font == Theme.gizmo.font)
        #expect(kept.fontSize == Theme.gizmo.fontSize)
        #expect(try GizmoConfig.parse("").font == FontSettings())
    }

    @Test func parsesExample() throws {
        let c = try GizmoConfig.parse("""
        theme = "gizmo"
        launch_at_login = true

        [bar]
        position = "bottom"
        height = 40

        [layout]
        left = ["workspaces"]
        right = ["clock"]

        [icons]
        style = "system"
        custom_pack = "my-icons"
        fallback = "monogram"

        [icons.apps]
        "com.spotify.client" = { style = "system" }
        "dev.zed.Zed" = { file = "~/icons/zed.svg" }

        [logo]
        image = "~/logo.svg"
        text = "tefer"
        tint = "accent"

        [aerospace]
        mode = "callback"
        max_app_icons = 5
        """)
        #expect(c.launchAtLogin)
        #expect(c.layout.center == ["front_app"])
        #expect(c.icons.style == .system)
        #expect(c.icons.packOrder == ["my-icons", "tefer-line", "sketchybar-app-font"])
        #expect(c.icons.fallback == .monogram)
        #expect(c.icons.apps["dev.zed.Zed"]?.file == "~/icons/zed.svg")
        #expect(c.logo == LogoSettings(image: "~/logo.svg", text: "tefer", tint: "accent"))
        #expect(c.aerospace.mode == .callback)
        #expect(c.aerospace.maxAppIcons == 5)
    }
}

@Suite struct ClockTests {
    let posix = Locale(identifier: "en_US_POSIX")
    // 2026-11-26 21:11:31 UTC = Fri 27 Nov 00:11:31 in Addis Ababa, 16:11 EST
    let now = Date(timeIntervalSince1970: 1_795_727_491)
    let addis = TimeZone(identifier: "Africa/Addis_Ababa")!

    @Test func defaultMatchesSketchyBar() {
        let text = ClockText.bar(now, ClockSettings(), locale: posix, local: addis)
        #expect(text == "Fri 27 Nov 00:11:31 | 16:11 EST")
    }

    @Test func labelsAndMultipleInlineClocks() {
        let s = ClockSettings(format: "HH:mm", world: [
            WorldClock(zone: "Europe/London", label: "LDN", inline: true),
            WorldClock(zone: "Asia/Tokyo", inline: false),
        ])
        #expect(ClockText.bar(now, s, locale: posix, local: addis) == "00:11 | 21:11 LDN")
    }

    @Test func zoneAbbreviationsLikeDate() {
        #expect(WorldClock(zone: "America/New_York").abbreviation(at: now) == "EST")
        #expect(WorldClock(zone: "UTC").abbreviation(at: now) == "UTC")
        #expect(WorldClock(zone: "Etc/UTC").abbreviation(at: now) == "UTC")
        #expect(ClockText.inline(now, WorldClock(zone: "UTC"), locale: posix) == "21:11 UTC")
    }

    @Test func dayOffset() {
        #expect(ClockText.dayOffset(now, WorldClock(zone: "America/New_York"), local: addis) == -1)
        #expect(ClockText.dayOffset(now, WorldClock(zone: "Europe/Moscow"), local: addis) == 0)
    }

    @Test func parsesWorldClocks() throws {
        let c = try GizmoConfig.parse("""
        [clock]
        format = "HH:mm"
        [[clock.world]]
        zone = "Asia/Tokyo"
        label = "TYO"
        inline = true
        """)
        #expect(c.clock.format == "HH:mm")
        #expect(c.clock.world == [WorldClock(zone: "Asia/Tokyo", label: "TYO", inline: true)])
        #expect(try GizmoConfig.parse("").clock.world == ClockSettings.defaultWorld)
    }

    @Test func monthGridStartsMonday() {
        let g = MonthGrid(for: now, zone: addis, locale: posix)
        #expect(g.title == "November 2026")
        #expect(g.today == 27)
        // 1 Nov 2026 is a Sunday: six blanks first.
        #expect(g.weeks[0] == [nil, nil, nil, nil, nil, nil, 1])
        #expect(g.weeks.count == 6)
    }
}

@Suite struct ThemeTests {
    @Test func hexParsing() {
        #expect(RGBA(hex: "#ff0000") == RGBA(r: 1, g: 0, b: 0, a: 1))
        #expect(RGBA(hex: "#00000000")?.a == 0)
        // SketchyBar order: 0xAARRGGBB
        let c = RGBA(hex: "0x80ff0000")
        #expect(c?.r == 1)
        #expect(abs((c?.a ?? 0) - 128.0 / 255) < 0.001)
        #expect(RGBA(hex: "nope") == nil)
    }
}

@Suite struct EventBusTests {
    @Test func coalescesLatestPerTopicAndKey() async {
        let bus = EventBus(flushWindow: .seconds(60))
        let stream = await bus.subscribe(prefixes: ["aerospace"])
        await bus.publish(topic: "aerospace.focus-changed", payload: ["workspace": "1"])
        await bus.publish(topic: "aerospace.focus-changed", payload: ["workspace": "2"])
        await bus.publish(topic: "aerospace.focus-changed", payload: ["workspace": "3"])
        await bus.publish(topic: "clock.tick", payload: ["epoch": 1])
        await bus.flush()

        var it = stream.makeAsyncIterator()
        let first = await it.next()
        #expect(first?.payload["workspace"]?.string == "3")
        await bus.publish(topic: "aerospace.done")
        await bus.flush()
        let second = await it.next()
        #expect(second?.topic == "aerospace.done")
    }
}

@Suite struct SnapshotTests {
    @Test func buildsWorkspacesFromAeroSpace() {
        var s = BarSnapshot()
        s.apply(BarEvent(topic: Topic.aerospaceSnapshot, payload: [
            "workspaces": ["1", "2", "3"],
            "focused": "2",
            "windows": [
                ["window-id": 1, "workspace": "2", "app-bundle-id": "dev.zed.Zed", "app-name": "Zed"],
                ["window-id": 2, "workspace": "2", "app-bundle-id": "dev.zed.Zed", "app-name": "Zed"],
                ["window-id": 3, "workspace": "3", "app-bundle-id": "com.spotify.client", "app-name": "Spotify"],
            ],
        ]))
        #expect(s.workspaces.map(\.id) == ["1", "2", "3"])
        #expect(s.workspaces[1].isFocused)
        #expect(s.workspaces[1].apps.count == 1)
        #expect(s.workspaces[2].apps.first?.name == "Spotify")

        s.apply(BarEvent(topic: Topic.aerospaceFocusedWorkspace, payload: ["workspace": "3"]))
        #expect(s.focusedWorkspace == "3")
        #expect(s.workspaces[2].isFocused)
        #expect(!s.workspaces[1].isFocused)
    }

    @Test func hidesEmptyWorkspacesExceptFocused() {
        var s = BarSnapshot()
        s.apply(BarEvent(topic: Topic.aerospaceSnapshot, payload: [
            "workspaces": ["1", "2", "3"],
            "focused": "1",
            "windows": [["window-id": 1, "workspace": "3", "app-bundle-id": "dev.zed.Zed", "app-name": "Zed"]],
        ]))
        #expect(s.visibleWorkspaces(AeroSpaceSettings()).map(\.id) == ["1", "3"])
        #expect(s.visibleWorkspaces(AeroSpaceSettings(showFocusedWhenEmpty: false)).map(\.id) == ["3"])
        #expect(s.visibleWorkspaces(AeroSpaceSettings(hideEmpty: false)).map(\.id) == ["1", "2", "3"])
    }

    @Test func showsEachMonitorsWorkspaces() {
        var s = BarSnapshot()
        s.apply(BarEvent(topic: Topic.aerospaceSnapshot, payload: [
            "workspaces": [
                ["workspace": "1", "monitor-appkit-nsscreen-screens-id": 1, "workspace-is-visible": true],
                ["workspace": "2", "monitor-appkit-nsscreen-screens-id": 1, "workspace-is-visible": false],
                ["workspace": "3", "monitor-appkit-nsscreen-screens-id": 2, "workspace-is-visible": true],
                ["workspace": "4", "monitor-appkit-nsscreen-screens-id": 2, "workspace-is-visible": false],
            ],
            "focused": "1",
            "windows": [
                ["window-id": 1, "workspace": "2", "app-bundle-id": "dev.zed.Zed", "app-name": "Zed"],
                ["window-id": 2, "workspace": "4", "app-bundle-id": "com.spotify.client", "app-name": "Spotify"],
            ],
        ]))
        let settings = AeroSpaceSettings()
        // The empty workspace each monitor shows stays; others hide when empty.
        #expect(s.visibleWorkspaces(settings, monitor: 1).map(\.id) == ["1", "2"])
        #expect(s.visibleWorkspaces(settings, monitor: 2).map(\.id) == ["3", "4"])
        #expect(s.visibleWorkspaces(settings).map(\.id) == ["1", "2", "4"])
        #expect(s.visibleWorkspaces(AeroSpaceSettings(perMonitor: false), monitor: 2).map(\.id) == ["1", "2", "4"])

        // Focusing 4 makes it the one monitor 2 shows; 3 is now an empty, hidden workspace.
        s.apply(BarEvent(topic: Topic.aerospaceFocusedWorkspace, payload: ["workspace": "4"]))
        #expect(s.visibleWorkspaces(settings, monitor: 2).map(\.id) == ["4"])
        #expect(s.visibleWorkspaces(settings, monitor: 1).map(\.id) == ["1", "2"])
        #expect(s.workspaces.first { $0.id == "1" }?.isVisible == true)
    }

    @Test func parsesPerMonitorSetting() throws {
        #expect(try GizmoConfig.parse("").aerospace.perMonitor)
        #expect(try !GizmoConfig.parse("[aerospace]\nper_monitor = false\n").aerospace.perMonitor)
    }

    @Test func storesExternalTriggers() {
        var s = BarSnapshot()
        s.apply(BarEvent(topic: "vpn.status", payload: ["up": true]))
        #expect(s.triggers["vpn.status"]?["up"] == .bool(true))
    }
}

@Suite struct IconResolverTests {
    let tefer = IconPack(
        manifest: .init(id: "tefer-line", name: "Tefer Line", kind: .svg),
        root: URL(fileURLWithPath: "/packs/tefer-line"),
        colors: ["com.spotify.client": "#1db954"],
        aliases: ["Spotify": "com.spotify.client"],
        svgBundleIDs: ["com.spotify.client"]
    )
    let font = IconPack(
        manifest: .init(id: "sketchybar-app-font", name: "sketchybar-app-font", kind: .font, font: "sketchybar-app-font"),
        root: URL(fileURLWithPath: "/packs/sbaf"),
        glyphs: ["dev.zed.Zed": ":zed:"]
    )

    func resolver(_ s: IconSettings = IconSettings()) -> IconResolver {
        IconResolver(settings: s, packs: ["tefer-line": tefer, "sketchybar-app-font": font])
    }

    @Test func customPackFirst() {
        let r = resolver().resolve(bundleID: "com.spotify.client", appName: "Spotify")
        #expect(r.source == "tefer-line")
        #expect(r.choice == .svg(URL(fileURLWithPath: "/packs/tefer-line/icons/com.spotify.client.svg"), tint: "#1db954"))
    }

    @Test func fallsThroughToNextPack() {
        let r = resolver().resolve(bundleID: "dev.zed.Zed", appName: "Zed")
        #expect(r.source == "sketchybar-app-font")
    }

    @Test func fallbackWhenNoPackCoversApp() {
        let r = resolver().resolve(bundleID: "com.example.New", appName: "New")
        #expect(r.isFallback)
        #expect(r.choice == .system(bundleID: "com.example.New", mono: true))

        var s = IconSettings(); s.fallback = .monogram
        #expect(resolver(s).resolve(bundleID: "com.example.New", appName: "new").choice == .monogram("N", color: nil))
    }

    @Test func systemStyleSkipsPacks() {
        var s = IconSettings(); s.style = .system
        let r = resolver(s).resolve(bundleID: "com.spotify.client", appName: "Spotify")
        #expect(r.choice == .system(bundleID: "com.spotify.client", mono: false))
    }

    @Test func overrideWins() {
        var s = IconSettings()
        s.apps["com.spotify.client"] = AppIconOverride(style: .system)
        s.apps["dev.zed.Zed"] = AppIconOverride(file: "/tmp/zed.svg", color: "#ffffff")
        #expect(resolver(s).resolve(bundleID: "com.spotify.client", appName: "Spotify").source == "override")
        #expect(resolver(s).resolve(bundleID: "dev.zed.Zed", appName: "Zed").choice
            == .svg(URL(fileURLWithPath: "/tmp/zed.svg"), tint: "#ffffff"))
    }

    @Test func anyPackCanBeTheCustomOne() {
        var s = IconSettings()
        s.customPack = "sketchybar-app-font"
        s.packs = ["tefer-line"]
        // Zed is only in the font pack; Spotify only in tefer-line.
        #expect(resolver(s).resolve(bundleID: "dev.zed.Zed", appName: "Zed").source == "sketchybar-app-font")
        #expect(resolver(s).resolve(bundleID: "com.spotify.client", appName: "Spotify").source == "tefer-line")

        s.customPack = nil
        s.packs = []
        #expect(resolver(s).resolve(bundleID: "com.spotify.client", appName: "Spotify").isFallback)
    }

    @Test func aliasMapsNameToBundleID() {
        let r = resolver().resolve(bundleID: nil, appName: "Spotify")
        #expect(r.source == "tefer-line")
    }
}

@Suite struct PluginManifestTests {
    @Test func permissions() {
        let m = PluginManifest(id: "x", version: "1", entry: "dist/index.js", permissions: ["provider:*", "net:api.example.com"])
        #expect(m.allows("provider:cpu"))
        #expect(m.allows("net:api.example.com"))
        #expect(!m.allows("exec"))
    }
}

@Suite struct MetricsTests {
    @Test func speedLabelsMatchNetworkSh() {
        #expect(Units.speed(512) == "512 B/s")
        #expect(Units.speed(8_000) == "8.0 KB/s")
        #expect(Units.speed(1_234_567) == "1.2 MB/s")
        #expect(Units.speed(-5) == "0 B/s")
    }

    @Test func sizes() {
        #expect(Units.size(512 * 1_048_576) == "512 MB")
        #expect(Units.size(1536 * 1_048_576) == "1.5 GB")
        #expect(Units.usedOfTotal(12 * 1_073_741_824, 16 * 1_073_741_824) == "12.0 / 16 GB")
        #expect(Units.percent(0.256) == "26%")
    }

    @Test func historyFillsThenPushesOnlyChanges() {
        var h = History(capacity: 4)
        h.push(0.5)
        #expect(h.values == [0.5, 0.5, 0.5, 0.5])
        h.push(0.5)
        #expect(h.values == [0.5, 0.5, 0.5, 0.5])
        h.push(0.7)
        h.push(0.9)
        #expect(h.values == [0.5, 0.5, 0.7, 0.9])
    }

    @Test func signalQualityAndConnectionLabel() {
        var c = Connectivity(kind: .wifi, wifiPower: true, rssi: -60, channel: 36, band: "5 GHz")
        #expect(c.signal == .good)
        #expect(c.connectionLabel == "5 GHz · channel 36")
        c.rssi = -80
        #expect(c.signal == .weak)
        c.wifiPower = false
        #expect(c.signal == nil)
        #expect(c.connectionLabel == "Off")
        #expect(Connectivity(kind: .ethernet).connectionLabel == "Ethernet")
        #expect(Connectivity(wifiPower: true).connectionLabel == "Not connected")
    }

    @Test func bluetoothKinds() {
        #expect(BluetoothDevice.kind(minorType: "Headphones") == .headphones)
        #expect(BluetoothDevice.kind(minorType: "Mouse") == .mouse)
        #expect(BluetoothDevice.kind(minorType: nil) == .other)
    }

    @Test func snapshotKeepsChartHistory() {
        var s = BarSnapshot()
        let stats = SystemStats(cpu: 0.25, gpu: 0.1, temperature: 50, ramUsed: 8, ramTotal: 16, swapUsed: 0, swapTotal: 0)
        s.apply(BarEvent(topic: Topic.systemStats, payload: JSONValue(encoding: stats)))
        #expect(s.system == stats)
        #expect(s.cpuHistory.values.count == 56)
        #expect(s.temperatureHistory.values.last == 0.5)
        #expect(s.system?.ramFraction == 0.5)
        #expect(s.system?.swapInUse == false)

        s.apply(BarEvent(topic: Topic.networkSpeed, payload: JSONValue(encoding: NetworkSpeed(download: 100, upload: 5, interface: "en0"))))
        #expect(s.network.interface == "en0")
    }
}

@Suite struct PowerAudioTests {
    @Test func batteryLabelsMatchBatteryInfoSh() {
        var b = BatteryStatus(percent: 64, minutesToEmpty: 185, rateMilliwatts: -7400)
        #expect(b.stateLabel == "On battery")
        #expect(b.timeLabel == "3:05 left")
        #expect(b.drawLabel == "7.4 W")
        #expect(b.rateLabel == "-7.4 W")
        #expect(b.tone == .normal)
        #expect(b.symbol == "battery.75percent")

        b.minutesToEmpty = 65535
        #expect(b.timeLabel == "estimating")

        b = BatteryStatus(percent: 80, external: true, charging: true, minutesToFull: 42, rateMilliwatts: 25000, loadMilliwatts: 9000)
        #expect(b.stateLabel == "Charging")
        #expect(b.timeLabel == "0:42 to full")
        #expect(b.drawLabel == "9.0 W")
        #expect(b.rateLabel == "+25.0 W")
        #expect(b.tone == .charging)

        #expect(BatteryStatus(percent: 100, external: true, full: true).stateLabel == "Charged")
        #expect(BatteryStatus(percent: 100, external: true, full: true).timeLabel == "-")
        #expect(BatteryStatus(percent: 15).tone == .low)
        #expect(BatteryStatus(percent: 50, lowPower: true).tone == .saver)
    }

    @Test func audioSymbolsAndDeviceKinds() {
        #expect(AudioStatus(volume: 70, muted: false).symbol == "speaker.wave.3")
        #expect(AudioStatus(volume: 40, muted: false).symbol == "speaker.wave.2")
        #expect(AudioStatus(volume: 10, muted: false).symbol == "speaker.wave.1")
        #expect(AudioStatus(volume: 70, muted: true).symbol == "speaker.slash")
        #expect(AudioDevice(id: 1, name: "AirPods Pro", isCurrent: false).kind == .headphones)
        #expect(AudioDevice(id: 2, name: "DELL U2723QE", isCurrent: false).kind == .display)
        #expect(AudioDevice(id: 3, name: "MacBook Pro Speakers", isCurrent: true).kind == .speaker)
    }
}

@Suite("Displays")
struct DisplaysTests {
    @Test func ddcPackets() {
        #expect(DDC.getPacket(DDC.luminance) == [0x82, 0x01, 0x10, 0xFD])
        #expect(DDC.setPacket(DDC.luminance, 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
    }

    @Test func ddcReply() {
        var r: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x2A]
        r.append(r.reduce(0x50, ^))
        let parsed = DDC.parseReply(r, vcp: DDC.luminance)
        #expect(parsed?.current == 42)
        #expect(parsed?.max == 100)
        #expect(DDC.parseReply(r, vcp: DDC.contrast) == nil)
        r[10] ^= 0xFF
        #expect(DDC.parseReply(r, vcp: DDC.luminance) == nil)
    }

    @Test func mainDisplay() {
        let s = DisplaysStatus(displays: [
            DisplayState(id: 1, name: "Built-in", isBuiltIn: true, isMain: false, control: .builtin, brightness: 70),
            DisplayState(id: 2, name: "LG", isBuiltIn: false, isMain: true, control: .ddc, brightness: 40, contrast: 75),
        ], nightShift: false, warmth: 50)
        #expect(s.main?.id == 2)
        var snap = BarSnapshot()
        snap.apply(BarEvent(topic: Topic.displays, payload: JSONValue(encoding: s)))
        #expect(snap.displays == s)
    }
}

@Suite("ConfigEditor")
struct ConfigEditorTests {
    let sample = """
    # Gizmobar config
    theme = "gizmo"   # see themes/

    [icons]
    custom_pack = "tefer-line"

    [bar]
    height = 32

    """

    @Test func replacesTopLevelKeepingComment() throws {
        let out = ConfigEditor.set("theme", ConfigEditor.string("nord"), in: sample)
        #expect(out.contains("theme = \"nord\"  # see themes/"))
        #expect(try GizmoConfig.parse(out).theme == "nord")
    }

    @Test func insertsTopLevelAfterLeadingComments() throws {
        let out = ConfigEditor.set("theme", ConfigEditor.string("nord"), in: "# hi\n\n[bar]\nheight = 30\n")
        #expect(out.hasPrefix("# hi\n\ntheme = \"nord\"\n[bar]"))
        #expect(try GizmoConfig.parse(out).bar.height == 30)
    }

    @Test func setsInTable() throws {
        let out = ConfigEditor.set("style", ConfigEditor.string("system"), table: "icons", in: sample)
        let c = try GizmoConfig.parse(out)
        #expect(c.icons.style == .system)
        #expect(c.icons.customPack == "tefer-line")
        #expect(c.bar.height == 32)
    }

    @Test func addsMissingTable() throws {
        let out = ConfigEditor.set("style", ConfigEditor.string("system"), table: "icons", in: "theme = \"nord\"\n")
        #expect(try GizmoConfig.parse(out).icons.style == .system)
    }

    @Test func updateKeepsSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("real.toml"), link = dir.appendingPathComponent("config.toml")
        try "theme = \"gizmo\"\n".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try ConfigEditor.update("theme", ConfigEditor.string("nord"), file: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(try String(contentsOf: real, encoding: .utf8).contains("theme = \"nord\""))
    }
}

@Suite("Bundled icon packs")
struct BundledIconPackTests {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("icon-packs")

    @Test func customIconsIsTheDefaultAndConsistent() throws {
        #expect(IconSettings().customPack == "custom-icons")
        let pack = try #require(IconPack.loadAll(from: [dir])["custom-icons"])
        #expect(pack.manifest.kind == .svg)
        #expect(pack.svgBundleIDs.count == 89)
        #expect(Set(pack.colors.keys) == pack.svgBundleIDs)
        #expect(Set(pack.aliases.values).isSubset(of: pack.svgBundleIDs))
        let r = IconResolver(settings: IconSettings(), packs: IconPack.loadAll(from: [dir]))
        #expect(r.resolve(bundleID: "com.mitchellh.ghostty", appName: "Ghostty").source == "custom-icons")
        #expect(r.resolve(bundleID: "com.microsoft.VSCode", appName: "Code").source == "custom-icons")
    }
}

@Suite("Themes")
struct ThemeCatalogTests {
    @Test func bundledThemesParse() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")
        let entries = Theme.catalog(in: [dir])
        #expect(entries.first?.id == "gizmo")
        #expect(entries.count == 12)
        #expect(Theme.load(named: "nord", in: dir).accent == "#88c0d0")
        #expect(Theme.load(named: "missing", in: dir) == .gizmo)
    }
}

@Suite("IconMenu")
struct IconMenuTests {
    @Test func perAppOverrideRoundTrip() throws {
        var text = "[icons]\nstyle = \"custom\"\n"
        text = ConfigEditor.set("com.spotify.client", "{ style = \"system\" }", table: "icons.apps", in: text)
        #expect(text.contains("\"com.spotify.client\" = { style = \"system\" }"))
        #expect(try GizmoConfig.parse(text).icons.apps["com.spotify.client"]?.style == .system)
        text = ConfigEditor.set("com.spotify.client", "{ file = \"~/s.svg\" }", table: "icons.apps", in: text)
        #expect(try GizmoConfig.parse(text).icons.apps["com.spotify.client"]?.file == "~/s.svg")
        text = ConfigEditor.remove("com.spotify.client", table: "icons.apps", in: text)
        #expect(try GizmoConfig.parse(text).icons.apps.isEmpty)
    }

    @Test func customOverrideBeatsSystemStyle() {
        let pack = IconPack(manifest: .init(id: "p", name: "p", kind: .svg), root: URL(fileURLWithPath: "/p"), svgBundleIDs: ["a.b"])
        var s = IconSettings(style: .system, customPack: "p", packs: [])
        #expect(IconResolver(settings: s, packs: ["p": pack]).resolve(bundleID: "a.b", appName: "A").source == "system-style")
        s.apps["a.b"] = AppIconOverride(style: .custom)
        #expect(IconResolver(settings: s, packs: ["p": pack]).resolve(bundleID: "a.b", appName: "A").source == "p")
    }
}

@Suite("AppUsage")
struct AppUsageTests {
    @Test func creditsTimeAndRanks() {
        var u = AppUsage()
        let t0 = Date(timeIntervalSince1970: 1000)
        u.activate("a", name: "A", at: t0)
        u.activate("b", name: "B", at: t0.addingTimeInterval(300))
        u.activate("a", name: "A", at: t0.addingTimeInterval(360))
        u.credit(until: t0.addingTimeInterval(10_000))
        #expect(u.apps["a"]?.activations == 2)
        #expect(u.apps["b"]?.seconds.rounded() == 60)
        #expect(u.apps["a"]?.seconds.rounded() == 3900)
        #expect(u.ranked.map(\.bundleID) == ["a", "b"])
    }
}

@Suite("Media")
struct MediaTests {
    let spotify = MediaSource(id: "com.spotify.client", name: "Spotify", state: .paused, track: MediaTrack(title: "A"))
    let chrome = MediaSource(id: "com.google.Chrome", name: "Chrome", state: .playing, track: MediaTrack(title: "B"))

    @Test func choosesPlayingThenPicked() {
        #expect(NowPlayingStatus.choose([spotify, chrome], picked: nil) == chrome.id)
        #expect(NowPlayingStatus.choose([spotify, chrome], picked: spotify.id) == spotify.id)
        #expect(NowPlayingStatus.choose([spotify], picked: "gone") == spotify.id)
        #expect(NowPlayingStatus.choose([], picked: nil) == nil)
    }

    @Test func positionMovesOnWhilePlaying() {
        let t0 = Date(timeIntervalSince1970: 0)
        var s = MediaSource(id: "x", name: "X", state: .playing,
                            track: MediaTrack(title: "T", duration: 100, elapsed: 10, elapsedAt: t0))
        #expect(s.position(at: t0.addingTimeInterval(5)) == 15)
        #expect(s.position(at: t0.addingTimeInterval(500)) == 100)
        s.state = .paused
        #expect(s.position(at: t0.addingTimeInterval(5)) == 10)
    }

    @Test func snapshotAppliesNowPlaying() {
        var snap = BarSnapshot()
        let status = NowPlayingStatus(sources: [chrome], selected: chrome.id)
        snap.apply(BarEvent(topic: Topic.media, payload: JSONValue(encoding: status)))
        #expect(snap.nowPlaying.current?.track?.title == "B")
        let zoom = AudioSource(id: "us.zoom.xos", name: "zoom.us", isActive: true, lastHeard: Date())
        snap.apply(BarEvent(topic: Topic.audioSources, payload: JSONValue(encoding: AudioSourcesStatus(sources: [zoom]))))
        #expect(snap.audioSources == [zoom])
    }

    @Test func trackHistoryRecordsSkipsAndGoingBack() {
        var h = TrackHistory(limit: 2)
        let a = MediaTrack(title: "A"), b = MediaTrack(title: "B"), c = MediaTrack(title: "C")
        h.push(a); h.push(b); h.push(a); h.push(c)
        #expect(h.cards.map(\.title) == ["C", "A"])
        h.returned(to: c)
        #expect(h.cards.map(\.title) == ["A"])
        h.setArt(key: a.key, path: "/tmp/a.jpg", color: "#ff0000")
        #expect(h.cards.first?.artworkPath == "/tmp/a.jpg")
    }

    @Test func lyricsParseLRCAndFollowPosition() throws {
        let lrc = "[ar:Someone]\n[00:01.50]First\n[00:04.00][00:20.00]Chorus\n[00:10.25] Second \n"
        let lines = Lyrics.parseLRC(lrc)
        #expect(lines.map(\.text) == ["First", "Chorus", "Second", "Chorus"])
        #expect(lines.map(\.time) == [1.5, 4, 10.25, 20])
        let l = Lyrics(key: "k", lines: lines)
        #expect(l.isSynced)
        #expect(l.index(at: 0) == nil)
        #expect(l.index(at: 5) == 1)
        #expect(l.index(at: 30) == 3)
        #expect(Lyrics(key: "k", lines: Lyrics.parsePlain("a\nb")).index(at: 5) == nil)
    }

    @Test func spotifyConfigDecodes() throws {
        let c = try GizmoConfig.parse("[spotify]\nclient_id = \"abc\"\n[lyrics]\nenabled = false\n")
        #expect(c.spotify.isConfigured && c.spotify.redirectURI == "http://127.0.0.1:43821/callback")
        #expect(!c.lyrics.enabled)
        #expect(!(try GizmoConfig.parse("")).spotify.isConfigured)
    }

    @Test func audioSourcesOrderActiveThenRecent() {
        let now = Date()
        let a = AudioSource(id: "a", name: "A", isActive: false, lastHeard: now.addingTimeInterval(-60))
        let b = AudioSource(id: "b", name: "B", isActive: true, lastHeard: now)
        let c = AudioSource(id: "c", name: "C", isActive: false, lastHeard: now.addingTimeInterval(-10))
        let old = AudioSource(id: "d", name: "D", isActive: false, lastHeard: now.addingTimeInterval(-3600))
        #expect(AudioSourcesStatus.ordered([a, b, c, old], now: now).map(\.id) == ["b", "c", "a"])
    }

    @Test func shownSourcePrefersPlayingMediaThenOtherSound() {
        let now = Date()
        var spotify = MediaSource(id: "com.spotify.client", name: "Spotify", state: .paused, track: MediaTrack(title: "T"))
        let zoom = AudioSource(id: "us.zoom.xos", name: "zoom.us", isActive: true, lastHeard: now)
        let spotifySound = AudioSource(id: spotify.id, name: "Spotify", isActive: true, lastHeard: now)
        var media = NowPlayingStatus(sources: [spotify], selected: spotify.id)
        // Paused player, a call making sound: the call.
        #expect(ShownSource.choose(media: media, audio: [spotifySound, zoom], picked: nil) == .audio(zoom))
        // Playing player wins.
        spotify.state = .playing
        media = NowPlayingStatus(sources: [spotify], selected: spotify.id)
        #expect(ShownSource.choose(media: media, audio: [zoom], picked: nil) == .media(spotify))
        // A pick wins; a player is never listed as an audio-only source.
        #expect(ShownSource.choose(media: media, audio: [zoom], picked: zoom.id) == .audio(zoom))
        #expect(ShownSource.choose(media: media, audio: [spotifySound], picked: spotify.id) == .media(spotify))
        // Nothing playing: the paused player, else nothing.
        spotify.state = .paused
        media = NowPlayingStatus(sources: [spotify], selected: spotify.id)
        #expect(ShownSource.choose(media: media, audio: [], picked: nil) == .media(spotify))
        #expect(ShownSource.choose(media: NowPlayingStatus(), audio: [], picked: nil) == nil)
    }

    @Test func artColorPicksSaturatedMajority() throws {
        // 3 red pixels, 1 black, 1 white, 1 grey: red wins.
        let px: [UInt8] = [220, 30, 40, 255, 220, 30, 40, 255, 210, 35, 45, 255,
                           0, 0, 0, 255, 255, 255, 255, 255, 128, 128, 128, 255]
        let c = try #require(ArtColor.dominant(rgba: px))
        #expect(c.r > 0.7 && c.g < 0.3)
        #expect(ArtColor.dominant(rgba: [0, 0, 0, 255]) == nil)
        let light = ArtColor.readable(RGBA(r: 0.3, g: 0.05, b: 0.05))
        #expect(light.r > 0.6)
        #expect(ArtColor.hex(RGBA(r: 1, g: 0, b: 0.5)) == "#ff0080")
    }

    @Test func artPaletteKeepsDistinctHues() {
        // 3 red, 2 near-red, 2 blue, 1 green: red, blue, green; near-red folds away.
        let red: [UInt8] = [220, 30, 40, 255], nearRed: [UInt8] = [230, 50, 30, 255]
        let blue: [UInt8] = [30, 60, 220, 255], green: [UInt8] = [40, 200, 60, 255]
        let px = red + red + red + nearRed + nearRed + blue + blue + green
        let p = ArtColor.palette(rgba: px, count: 3)
        #expect(p.count == 3)
        #expect(p[0].r > 0.7 && p[1].b > 0.7 && p[2].g > 0.7)
    }

    @Test func mediaSettings() throws {
        let c = try GizmoConfig.parse("[media]\nspectrum = false\nbands = 200")
        #expect(c.media.spectrum == false)
        #expect(c.media.visualizer == .ridgeline)
        #expect(try GizmoConfig.parse("[media]\nvisualizer = \"Bars\"").media.visualizer == .bars)
        #expect(try GizmoConfig.parse("[media]\nvisualizer = \"nope\"").media.visualizer == .ridgeline)
        #expect(c.media.bands == 64)
        #expect(try GizmoConfig.parse("").layout.right.first == "now_playing")
    }
}

@Suite("PluginProviders")
struct PluginProvidersTests {
    func populated() -> BarSnapshot {
        var s = BarSnapshot()
        s.system = SystemStats(cpu: 0.5, gpu: 0.1, temperature: 50, ramUsed: 1, ramTotal: 2, swapUsed: 0, swapTotal: 0, diskUsed: 1, diskTotal: 2, lidAngle: nil)
        s.battery = BatteryStatus(percent: 80, external: false, charging: false, full: false, lowPower: false, minutesToEmpty: 90, minutesToFull: nil, rateMilliwatts: -5000)
        s.audio = AudioStatus(volume: 40, muted: false, devices: [])
        s.displays = DisplaysStatus(displays: [DisplayState(id: 1, name: "Built-in", isBuiltIn: true, isMain: true, control: .builtin, brightness: 50)])
        return s
    }

    /// Every provider emits exactly the keys its spec (and so the TS types) declares.
    @Test func valuesMatchSpecs() throws {
        let s = populated()
        for spec in PluginProviders.specs {
            let v = try #require(PluginProviders.value(spec.name, from: s), "\(spec.name)")
            let obj: JSONValue = spec.isList ? try #require(v.array?.first) : v
            guard case .object(let o) = obj else { Issue.record("\(spec.name) is not an object"); continue }
            #expect(Set(o.keys) == Set(spec.fields.map(\.name)), "\(spec.name)")
        }
    }

    @Test func typescriptAndTopics() {
        let ts = PluginProviders.typescript
        #expect(ts.contains("export interface Providers {"))
        #expect(ts.contains("  displays: {"))
        #expect(ts.contains("}[];"))
        #expect(PluginProviders.providers(for: Topic.systemStats) == ["cpu", "memory"])
        #expect(PluginProviders.providers(for: "aerospace.snapshot") == ["workspaces"])
    }
}

@Suite("PluginNode")
struct PluginNodeTests {
    @Test func parsesTreeWithCallbacks() throws {
        let json = #"{"kind":"pill","onClick":{"$fn":3},"child":{"kind":"row","gap":6,"children":[{"kind":"icon","name":"cpu","color":"theme.accent"},{"kind":"text","text":"42%"}]}}"#
        let node = PluginNode.parse(try JSONValue(parsing: Data(json.utf8)))
        guard case .pill(let child, false, .some(3), nil) = node, case .row(let kids, .some(6)) = child else {
            Issue.record("unexpected \(node)"); return
        }
        #expect(kids == [.icon("cpu", color: "theme.accent", size: nil), .text("42%", color: nil, size: nil, marquee: false, mono: false)])
        #expect(PluginNode.color("theme.accent", theme: ["accent": "#b77cff"]) == "#b77cff")
        #expect(PluginNode.parse(.string("x")) == .error("not a node"))
        #expect(PluginNode.parse(["kind": "nope"]) == .error("unknown node nope"))
    }

    @Test func budgetPausesAfterOverruns() {
        var s = RenderStats()
        for _ in 0..<4 { s.record(3) }
        s.record(1)
        #expect(!s.paused)
        for _ in 0..<5 { s.record(3) }
        #expect(s.paused)
        #expect(s.overruns == 9)
        #expect(s.renders == 10)
    }
}

@Suite("SDKTypes")
struct SDKTypesTests {
    /// sdk/src/providers.ts must be regenerated when providers change:
    /// `gizmo types --sdk > sdk/src/providers.ts`.
    @Test func sdkProvidersAreGenerated() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("sdk/src/providers.ts")
        #expect(try String(contentsOf: file, encoding: .utf8) == PluginProviders.typescriptModule)
    }

    @Test func declarationWrapsModule() {
        let d = SDKTypes.declaration
        #expect(d.hasPrefix("declare module \"@gizmobar/sdk\" {\n"))
        #expect(d.contains("  export interface Providers {"))
        #expect(!d.contains("export declare"))
    }
}

@Suite("AutoHide")
struct AutoHideTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func detectsFullscreenWindows() {
        #expect(AutoHideRules.isFullscreen(windows: [CGRect(x: 0, y: 0, width: 1512, height: 982)], display: screen))
        #expect(!AutoHideRules.isFullscreen(windows: [CGRect(x: 0, y: 38, width: 1512, height: 944)], display: screen))
        #expect(!AutoHideRules.isFullscreen(windows: [], display: screen))
        // Notched display: fullscreen windows start below the notch.
        #expect(AutoHideRules.isFullscreen(windows: [CGRect(x: 0, y: 38, width: 1512, height: 944)], display: screen, topInset: 38))
        #expect(AutoHideRules.isFullscreen(windows: [CGRect(x: 0, y: 39, width: 1512, height: 943)], display: screen, topInset: 38))
        #expect(!AutoHideRules.isFullscreen(windows: [CGRect(x: 10, y: 38, width: 1492, height: 934)], display: screen, topInset: 38))
        #expect(!AutoHideRules.isFullscreen(windows: [CGRect(x: 0, y: 60, width: 1512, height: 922)], display: screen, topInset: 38))
    }

    @Test func zones() {
        let t = AutoHideRules.triggerZone(screen: screen, bottom: true)
        #expect(t.contains(CGPoint(x: 700, y: 1)))
        #expect(!t.contains(CGPoint(x: 700, y: 5)))
        let k = AutoHideRules.keepZone(screen: screen, bottom: true, height: 40)
        #expect(k.contains(CGPoint(x: 700, y: 45)))
        #expect(!k.contains(CGPoint(x: 700, y: 60)))
        #expect(AutoHideRules.triggerZone(screen: screen, bottom: false).contains(CGPoint(x: 10, y: 981)))
    }

    @Test func configDefault() throws {
        #expect(try GizmoConfig.parse("").bar.autohide == .fullscreen)
        #expect(try GizmoConfig.parse("[bar]\nautohide = \"never\"").bar.autohide == .never)
    }
}

@Suite struct AudioFrameHubTests {
    @Test func keepsLeftRightAndTheirMix() {
        let hub = AudioFrameHub()
        hub.write(source: "a", left: [1, 1, 1, 1], right: [0, 0, 0, 0], sampleRate: 48_000)
        var l = [Float](repeating: 9, count: 4), r = l, m = l
        hub.read(source: "a", channel: .left, into: &l)
        hub.read(source: "a", channel: .right, into: &r)
        hub.read(source: "a", into: &m)
        #expect(l == [1, 1, 1, 1] && r == [0, 0, 0, 0] && m == [0.5, 0.5, 0.5, 0.5])
    }

    @Test func monoWritesFillBothChannels() {
        let hub = AudioFrameHub()
        hub.write(source: "a", samples: [0.25, 0.5], sampleRate: 48_000)
        var l = [Float](repeating: 0, count: 2), r = l
        hub.read(source: "a", channel: .left, into: &l)
        hub.read(source: "a", channel: .right, into: &r)
        #expect(l == [0.25, 0.5] && r == [0.25, 0.5])
    }

    @Test func faintAudioIsHeardButNotAudible() {
        let hub = AudioFrameHub()
        hub.write(source: "a", samples: [Float](repeating: 5e-4, count: 256), sampleRate: 48_000)
        #expect(hub.source("a")?.isActive() == true)
        #expect(hub.source("a")?.isAudible() == false)
        hub.write(source: "a", samples: [Float](repeating: 0.05, count: 256), sampleRate: 48_000)
        #expect(hub.source("a")?.isAudible() == true)
    }

    @Test func readsLatestSamplesOldestFirst() {
        let hub = AudioFrameHub()
        hub.write(source: "a", samples: (0..<10).map(Float.init), sampleRate: 48_000)
        var out = [Float](repeating: -1, count: 4)
        let w = hub.read(source: "a", into: &out)
        #expect(out == [6, 7, 8, 9])
        #expect(w?.written == 10)
        #expect(w?.sampleRate == 48_000)
        #expect(hub.read(source: "b", into: &out) == nil)
    }

    @Test func wrapsAroundTheRing() {
        let hub = AudioFrameHub()
        let cap = AudioFrameHub.capacity
        hub.write(source: "a", samples: [Float](repeating: 1, count: cap - 2), sampleRate: 44_100)
        hub.write(source: "a", samples: [2, 3, 4, 5], sampleRate: 44_100)
        var out = [Float](repeating: 0, count: 5)
        let w = hub.read(source: "a", into: &out)
        #expect(out == [1, 2, 3, 4, 5])
        #expect(w?.written == UInt64(cap + 2))
    }

    @Test func oversizedChunkKeepsNewest() {
        let hub = AudioFrameHub()
        let cap = AudioFrameHub.capacity
        hub.write(source: "a", samples: (0..<(cap + 3)).map(Float.init), sampleRate: 48_000)
        var out = [Float](repeating: 0, count: 2)
        hub.read(source: "a", into: &out)
        #expect(out == [Float(cap + 1), Float(cap + 2)])
    }

    @Test func tracksLevelsAndRecentSources() {
        let hub = AudioFrameHub()
        let t0 = Date(timeIntervalSince1970: 1_000)
        hub.write(source: "loud", samples: [0.5, -0.5], sampleRate: 48_000, at: t0)
        hub.write(source: "quiet", samples: [0, 0], sampleRate: 48_000, at: t0.addingTimeInterval(1))
        let loud = hub.source("loud")
        #expect(loud?.level == 0.5)
        #expect(loud?.peak == 0.5)
        #expect(loud?.lastHeard == t0)
        #expect(hub.source("quiet")?.lastHeard == .distantPast)
        #expect(loud?.isActive(at: t0.addingTimeInterval(0.2)) == true)
        #expect(loud?.isActive(at: t0.addingTimeInterval(2)) == false)
        // Most recently heard first; quiet sources stay listed.
        #expect(hub.sources(within: 300, at: t0.addingTimeInterval(2)).map(\.id) == ["loud", "quiet"])
        #expect(hub.sources(within: 300, at: t0.addingTimeInterval(400)).isEmpty)
        hub.remove(source: "loud")
        #expect(hub.source("loud") == nil)
    }
}

@Suite("ConfigSeeder")
struct ConfigSeederTests {
    func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-seed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func seedsFreshInstallOnce() throws {
        let src = try tempDir(), dest = try tempDir().appendingPathComponent("gizmobar")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("plugins/status-pet"), withIntermediateDirectories: true)
        try "theme = \"gruvbox-dark\"\n".write(to: src.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        try "{}".write(to: src.appendingPathComponent("plugins/status-pet/plugin.json"), atomically: true, encoding: .utf8)

        let first = ConfigSeeder.seedIfNeeded(from: src, configFile: dest.appendingPathComponent("config.toml"))
        #expect(first?.copied == 2)
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("plugins/status-pet/plugin.json").path))

        // A config is there now: never seeds again, never overwrites.
        try "theme = \"nord\"\n".write(to: dest.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        #expect(ConfigSeeder.seedIfNeeded(from: src, configFile: dest.appendingPathComponent("config.toml")) == nil)
        #expect(try String(contentsOf: dest.appendingPathComponent("config.toml"), encoding: .utf8).contains("nord"))
    }

    @Test func shippedExampleParses() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("examples/gizmobar/config.toml")
        let c = try GizmoConfig.parse(String(contentsOf: url, encoding: .utf8))
        #expect(c.theme == "gruvbox-dark")
        #expect(c.layout.right.contains("status-pet"))
    }
}

@Suite("InputSources")
struct InputSourceTests {
    @Test func labelsUseLanguageAndStayUnique() {
        let s = InputSourceStatus.labels([
            (id: "com.apple.keylayout.US", name: "U.S.", language: "en"),
            (id: "com.apple.keylayout.Amharic", name: "Amharic", language: "am"),
        ])
        #expect(s.map(\.label) == ["EN", "AM"])
        let dup = InputSourceStatus.labels([
            (id: "a", name: "U.S.", language: "en"),
            (id: "b", name: "British", language: "en-GB"),
        ])
        #expect(dup.map(\.label) == ["US", "BRI"])
    }

    @Test func snapshotAppliesInputSource() {
        var snap = BarSnapshot()
        let s = InputSourceStatus(sources: [.init(id: "a", name: "U.S.", label: "EN")], current: "a")
        snap.apply(BarEvent(topic: Topic.inputSource, payload: JSONValue(encoding: s)))
        #expect(snap.inputSource == s)
        #expect(snap.inputSource?.selected?.label == "EN")
    }
}

@Suite struct SpotifyLinkTests {
    @Test func parsesLinksAndURIs() {
        #expect(SpotifyLink.uri("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc123") == "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")
        #expect(SpotifyLink.uri("https://open.spotify.com/intl-de/album/4aawyAB9vmqN3uQ7FjRGTy") == "spotify:album:4aawyAB9vmqN3uQ7FjRGTy")
        #expect(SpotifyLink.uri("  spotify:track:6rqhFgbbKwnb9MLmUQDhG6\n") == "spotify:track:6rqhFgbbKwnb9MLmUQDhG6")
        #expect(SpotifyLink.uri("https://open.spotify.com/user/someone") == nil)
        #expect(SpotifyLink.uri("https://example.com/playlist/abc") == nil)
        #expect(SpotifyLink.uri("spotify:playlist:bad\"id") == nil)
        #expect(SpotifyLink.uri("hello") == nil)
    }

    @Test func webLinkFromURI() {
        #expect(SpotifyLink.web("spotify:track:6rqhFgbbKwnb9MLmUQDhG6") == "https://open.spotify.com/track/6rqhFgbbKwnb9MLmUQDhG6")
        #expect(SpotifyLink.web("nope") == nil)
    }

    @Test func pinsComeFromConfig() throws {
        let c = try GizmoConfig.parse("""
        [spotify]
        pins = ["https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"]
        """)
        #expect(c.spotify.pins.count == 1)
        #expect(c.spotify.clientID == nil)
        #expect(try GizmoConfig.parse("").spotify.pins.isEmpty)
    }
}

@Suite struct TranscriptTests {
    @Test func webVTTCuesJoinIntoSentences() {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:02.500
        <v Host>Welcome back to

        00:00:02.500 --> 00:00:04.000
        the show.

        01:02.250 --> 01:04.000
        Next question?
        """
        let lines = Transcript.parse(vtt, type: "text/vtt")
        #expect(lines.map(\.text) == ["Welcome back to the show.", "Next question?"])
        #expect(lines.map(\.time) == [1.0, 62.25])
    }

    @Test func subRipTimesUseCommas() {
        let srt = "1\n00:01:05,500 --> 00:01:07,000\nHello there.\n"
        #expect(Transcript.parse(srt, type: "application/x-subrip") == [LyricLine(time: 65.5, text: "Hello there.")])
    }

    @Test func podcastJSONSegments() {
        let json = #"{"version":"1.0","segments":[{"startTime":0.5,"endTime":1,"body":"Hi."},{"startTime":2,"body":"Bye."}]}"#
        #expect(Transcript.parse(json, type: "application/json").map(\.time) == [0.5, 2])
    }

    @Test func plainAndHTMLAreUnsynced() {
        let lines = Transcript.parse("<p>One</p>\n<p>Two &amp; three</p>", type: "text/html")
        #expect(lines.map(\.text) == ["One", "Two & three"])
        #expect(lines.allSatisfy { $0.time == nil })
    }
}

@Suite struct PercentTenthsTests {
    func status(_ p: Int, raw: Int, charging: Bool = true) -> BatteryStatus {
        BatteryStatus(percent: p, rawCapacity: raw, rawMaxCapacity: 5000, external: charging, charging: charging,
                      rateMilliwatts: charging ? 30_000 : -8_000)
    }

    @Test func countsTenthsWhileCharging() {
        var t = PercentTenths()
        #expect(t.update(status(62, raw: 3000)) == 62.0)
        #expect(t.update(status(62, raw: 3020)) == 62.4) // 50 mAh per percent
        #expect(t.update(status(62, raw: 3100)) == 62.9) // stays inside 62
        #expect(t.update(status(63, raw: 3101)) == 63.0) // macOS stepped
    }

    @Test func countsCurrentWhenTheRawReadingLags() {
        var t = PercentTenths()
        let start = Date(timeIntervalSince1970: 1_000_000)
        func s(_ p: Int) -> BatteryStatus {
            BatteryStatus(percent: p, rawCapacity: 3000, rawMaxCapacity: 5000, milliamps: 6000, external: true,
                          charging: true, rateMilliwatts: 70_000)
        }
        #expect(t.update(s(62), at: start) == 62.0)
        // 6 A for 12 s = 20 mAh = 0.4 % of 5000 mAh, though raw hasn't moved.
        #expect(t.update(s(62), at: start.addingTimeInterval(12)) == 62.4)
    }

    @Test func countsDownWhileDischarging() {
        var t = PercentTenths()
        #expect(t.update(status(40, raw: 2000, charging: false)) == 40.9)
        #expect(t.update(status(40, raw: 1980, charging: false)) == 40.5)
    }

    @Test func noRawCapacityMeansNoDecimal() {
        var t = PercentTenths()
        let s = BatteryStatus(percent: 50)
        #expect(t.update(s) == nil)
        #expect(s.percentLabel == "50%")
    }
}
