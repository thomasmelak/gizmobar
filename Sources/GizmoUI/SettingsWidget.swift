import AppKit
import SwiftUI
import GizmoCore

/// Gear icon. Click for Settings: the theme, the bar's font (any font
/// installed on this Mac) and its size, and custom or system icons.
/// Every choice saves to config.toml, which reloads the bar.
struct SettingsWidget: View {
    @Environment(BarStore.self) private var store
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        Pill(focused: showing, hovered: hovering) {
            Image(systemName: "gearshape")
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(Color(hex: hovering ? t.accent : t.icon))
                .frame(width: 18)
        }
        .barAction(onHover: { hovering = $0 }) { showing.toggle() }
        .barPopover(id: "settings", isPresented: $showing) { SettingsPopover() }
        .onChange(of: showing) { _, open in
            if open { store.request(BarRequest.refreshThemes) }
        }
    }
}

struct SettingsPopover: View {
    enum Tab: String, CaseIterable { case theme = "Theme", font = "Font" }

    @Environment(BarStore.self) private var store
    @AppStorage("settings.tab") private var tab = Tab.theme.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PopupHeader(icon: "gearshape", title: "Settings")
            SegmentedTabs(options: Tab.allCases.map(\.rawValue), selection: $tab)
                .padding(.bottom, 2)
            Group {
                if tab == Tab.font.rawValue { FontSettingsList() } else { ThemeList() }
            }
            .transition(.opacity)
            PopupDivider()
            PopupRow(icon: "square.grid.2x2", text: "Custom icons") {
                BarSwitch(isOn: store.config.icons.style == .custom) {
                    store.request(BarRequest.toggleIconStyle)
                }
            }
        }
        .frame(width: 260)
        .animation(.easeInOut(duration: 0.2), value: tab)
    }
}

/// Two or more text tabs in a capsule, the selected one filled.
private struct SegmentedTabs: View {
    let options: [String]
    @Binding var selection: String
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Text(option)
                    .font(.custom(t.font, size: t.fontSize - 1).weight(on ? .semibold : .regular))
                    .foregroundStyle(Color(hex: on ? t.popupBackground : t.label).opacity(on ? 1 : 0.8))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color(hex: t.accent).opacity(on ? 1 : 0)))
                    .contentShape(Capsule())
                    .barAction { selection = option }
            }
        }
        .padding(2)
        .background(Capsule().fill(Color(hex: t.itemBorder).opacity(0.5)))
    }
}

private struct ThemeList: View {
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.themes) { entry in
                    let current = entry.id == store.config.theme
                    PopupRow(icon: current ? "checkmark.circle.fill" : "circle", text: entry.name,
                             color: current ? t.accent : nil, iconColor: current ? t.accent : t.label,
                             action: { store.request(BarRequest.setTheme(entry.id)) })
                }
            }
        }
        .scrollIndicators(.never)
        .frame(height: 260)
    }
}

/// The fonts installed on this Mac, each shown in itself, with a size
/// stepper and a way back to the theme's own font.
private struct FontSettingsList: View {
    @Environment(BarStore.self) private var store
    @AppStorage("settings.fonts.monoOnly") private var monoOnly = false

    var body: some View {
        let t = store.theme
        let chosen = store.config.font.family
        let themeFont = Theme.load(named: store.config.theme).font
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Size").foregroundStyle(Color(hex: t.label).opacity(0.7))
                Spacer(minLength: 0)
                StepButton(symbol: "minus") { store.request(BarRequest.setFontSize(t.fontSize - 1)) }
                Text(String(format: "%g", t.fontSize)).monospacedDigit().frame(minWidth: 24)
                StepButton(symbol: "plus") { store.request(BarRequest.setFontSize(t.fontSize + 1)) }
                if store.config.font.size != nil {
                    StepButton(symbol: "arrow.uturn.backward", help: "Theme's size") { store.request(BarRequest.setFontSize(nil)) }
                }
            }
            PopupRow(icon: "line.3.horizontal.decrease", text: "Monospaced only") {
                BarSwitch(isOn: monoOnly) { monoOnly.toggle() }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        FontRow(family: nil, label: "Theme default · \(themeFont)", font: themeFont, current: chosen == nil)
                        ForEach(LocalFonts.families(monoOnly: monoOnly), id: \.self) { family in
                            FontRow(family: family, label: family, font: family, current: chosen == family)
                                .id(family)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onAppear { if let chosen { proxy.scrollTo(chosen, anchor: .center) } }
            }
            .frame(height: 220)
        }
    }
}

private struct FontRow: View {
    let family: String?
    let label: String
    let font: String
    let current: Bool
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        HStack(spacing: 0) {
            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(Color(hex: current ? t.accent : t.label))
                .frame(width: 36, alignment: .leading)
            Text(label)
                .font(.custom(font, size: t.fontSize))
                .foregroundStyle(Color(hex: current || hovering ? t.accent : t.label))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .barAction(onHover: { hovering = $0 }) { store.request(BarRequest.setFont(family)) }
    }
}

private struct StepButton: View {
    let symbol: String
    var help: String = ""
    let action: @MainActor () -> Void
    @Environment(BarStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let t = store.theme
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color(hex: hovering ? t.accent : t.label))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(hex: t.itemBorder).opacity(hovering ? 0.8 : 0.5)))
            .contentShape(Circle())
            .help(help)
            .barAction(onHover: { hovering = $0 }, action)
    }
}

/// Font families installed on this Mac, read once.
@MainActor
enum LocalFonts {
    private static var all: [String]?
    private static var mono: [String]?

    static func families(monoOnly: Bool) -> [String] {
        if all == nil {
            let families = NSFontManager.shared.availableFontFamilies
                .filter { !$0.hasPrefix(".") }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            all = families
            mono = families.filter { NSFont(name: $0, size: 12)?.isFixedPitch ?? isFixedPitchMember($0) }
        }
        return (monoOnly ? mono : all) ?? []
    }

    /// Some families have no face named after the family itself.
    private static func isFixedPitchMember(_ family: String) -> Bool {
        guard let first = NSFontManager.shared.availableMembers(ofFontFamily: family)?.first,
              let name = first.first as? String else { return false }
        return NSFont(name: name, size: 12)?.isFixedPitch ?? false
    }
}
