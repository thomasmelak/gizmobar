import SwiftUI
import GizmoCore

/// Battery icon and %, colored by state: charging, low, Low Power Mode.
/// Click for the Battery popover with Low Power Mode in the header and a
/// No Sleep switch, like the SketchyBar one.
struct BatteryWidget: View {
    @Environment(BarStore.self) private var store
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        if let b = store.snapshot.battery {
            let t = store.theme
            Pill(focused: showing, hovered: hovering) {
                HStack(spacing: 6) {
                    if b.external {
                        // On the charger: the liquid tank fills with the charge.
                        ChargeTank(level: b.fraction, watts: b.chargingWatts, compact: true)
                            .allowsHitTesting(false)
                            .frame(width: 56, height: 24)
                    } else {
                        Image(systemName: b.symbol)
                            .font(.system(size: 15, weight: .light))
                            .foregroundStyle(Color(hex: toneColor(b.tone, t)))
                    }
                    if b.external {
                        // Percent over the charging power, in the liquid's colour.
                        VStack(alignment: .leading, spacing: -1) {
                            Text(b.percentLabel)
                                .font(.custom(t.font, size: t.fontSize).weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: t.label))
                            Text(b.chargingWatts > 0 ? String(format: "%.0f W", b.chargingWatts) : (b.full ? "Charged" : "On power"))
                                .font(.custom(t.font, size: t.fontSize - 2).monospacedDigit())
                                .foregroundStyle(ChargeTank.color(ChargeTank.rgb(level: b.fraction)))
                        }
                        .frame(minWidth: 46, alignment: .leading)
                    } else {
                        Text(b.percentLabel)
                            .font(.custom(t.font, size: t.fontSize).monospacedDigit())
                            .foregroundStyle(Color(hex: t.label))
                            .frame(minWidth: 46, alignment: .leading)
                    }
                }
            }
            .barAction(onHover: { hovering = $0 }) { showing.toggle() }
            .barPopover(id: "battery", isPresented: $showing) { BatteryPopover() }
            .onChange(of: showing) { _, shown in
                store.request(shown ? BarRequest.batteryDetailsOn : BarRequest.batteryDetailsOff)
            }
        }
    }
}

func toneColor(_ tone: BatteryStatus.Tone, _ t: Theme) -> String {
    switch tone {
    case .charging: return t.good
    case .low: return t.bad
    case .saver: return t.warn
    case .normal: return t.icon
    }
}

struct BatteryPopover: View {
    @Environment(BarStore.self) private var store

    var body: some View {
        let t = store.theme
        if let b = store.snapshot.battery {
            VStack(alignment: .leading, spacing: 6) {
                PopupHeader(icon: "battery.75percent", title: "Battery", action: settings) {
                    HStack(spacing: 6) {
                        Image(systemName: "leaf").font(.system(size: 12, weight: .light))
                        BarSwitch(isOn: b.lowPower) { store.request(BarRequest.toggleLowPower) }
                    }
                }
                if b.external {
                    // The tank, then the percent and power under it, centred.
                    VStack(spacing: 10) {
                        ChargeTank(level: b.fraction, watts: b.chargingWatts)
                            .frame(height: 120)
                            .help("Drag to turn")
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(b.percentLabel).font(.custom(t.font, size: t.fontSize + 8).weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: t.label))
                            if b.chargingWatts > 0 {
                                Text(String(format: "%.0f W", b.chargingWatts))
                                    .font(.custom(t.font, size: t.fontSize + 1).monospacedDigit())
                                    .foregroundStyle(ChargeTank.color(ChargeTank.rgb(level: b.fraction)))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    PopupDivider()
                }
                PopupRow(icon: b.symbol, text: "State     \(b.stateLabel)", iconColor: toneColor(b.tone, t), action: settings)
                PopupDivider()
                PopupRow(icon: "hourglass", text: "Time      \(b.timeLabel)", action: settings)
                PopupDivider()
                PopupRow(icon: "bolt", text: "Draw      \(b.drawLabel)", action: settings)
                PopupDivider()
                PopupRow(icon: "minus.plus.batteryblock", text: "Battery   \(b.rateLabel)", action: settings)
                PopupDivider()
                PopupRow(icon: "heart.text.square", text: "Health    \(b.health.map { "\($0)%" } ?? "?") · \(b.cycles.map(String.init) ?? "?") cycles",
                         color: (b.health ?? 100) < 80 ? t.bad : nil, action: settings)
                PopupDivider()
                PopupRow(icon: "thermometer.medium", text: "Temp      \(b.temperature.map { "\(Int($0.rounded()))°C" } ?? "?")", action: settings)
                PopupDivider()
                PopupRow(icon: "powerplug", text: "Charger   \(b.external ? "\(b.chargerWatts.map(String.init) ?? "?") W" : "-")", action: settings)
                PopupDivider()
                PopupRow(icon: "battery.75percent", text: "Limit     \(b.chargeLimit.map { "\($0)%" } ?? "?")", action: {
                    PopoverController.shared.close()
                    store.request(BarRequest.setChargeLimit)
                })
                PopupDivider()
                PopupRow(icon: "cup.and.saucer", text: "No Sleep") {
                    BarSwitch(isOn: b.noSleep ?? false) { store.request(BarRequest.toggleNoSleep) }
                }
            }
            .frame(minWidth: 270)
        }
    }

    private func settings() {
        PopoverController.shared.close()
        SystemSettings.open("com.apple.Battery-Settings.extension")
    }
}
