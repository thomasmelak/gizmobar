import SwiftUI
import GizmoCore

/// `input` in the layout: the keyboard input source's short label ("EN",
/// "AM"), shown only when two or more are enabled. Click to switch to the
/// next one; right-click lists them all.
struct InputSourceWidget: View {
    @Environment(BarStore.self) private var store
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        if let s = store.snapshot.inputSource, s.sources.count > 1 {
            let t = store.theme
            Pill(focused: showing, hovered: hovering) {
                HStack(spacing: 6) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(Color(hex: t.icon))
                    Text(s.selected?.label ?? "--")
                        .font(.custom(t.font, size: t.fontSize).weight(.semibold))
                        .foregroundStyle(Color(hex: t.label))
                        .contentTransition(.numericText())
                        .animation(.easeInOut(duration: 0.2), value: s.current)
                }
            }
            .help(s.selected?.name ?? "Input source")
            .barAction(onHover: { hovering = $0 }) { store.request(BarRequest.nextInputSource) }
            .overlay { RightClickArea { showing.toggle() } }
            .barPopover(id: "input", isPresented: $showing) { InputSourcePopover() }
        }
    }
}

private struct InputSourcePopover: View {
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        if let s = store.snapshot.inputSource {
            VStack(alignment: .leading, spacing: 6) {
                PopupHeader(icon: "keyboard", title: "Input Sources", action: {
                    PopoverController.shared.close()
                    SystemSettings.open("com.apple.Keyboard-Settings.extension")
                })
                ForEach(s.sources) { src in
                    PopupRow(icon: src.id == s.current ? "checkmark" : "circle", text: "\(src.label)  \(src.name)",
                             color: src.id == s.current ? t.accent : nil) {
                        store.request(BarRequest.selectInputSource(src.id))
                    }
                }
            }
            .frame(minWidth: 220)
        }
    }
}
