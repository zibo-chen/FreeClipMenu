import SwiftUI
import FreeClipCore

struct Panel: View {
    private let compactScale = 0.88
    let model: MenuModel
    let preferences: AppPreferences

    var body: some View {
        let strings = preferences.strings
        CompactPanelLayout(factor: compactScale) {
            Group {
                if !model.connected {
                    ConnectionPanel(model: model)
                } else if model.page != .overview {
                    SettingsPanel(model: model) { model.selectPage(.overview) }
                } else {
                    Overview(model: model)
                }
            }
            .frame(width: 350)
            .tint(.blue)
            .scaleEffect(compactScale, anchor: .topLeading)
        }
        .environment(preferences)
        .environment(\.appStrings, strings)
        .environment(\.locale, strings.locale)
    }
}

private struct Overview: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        VStack(spacing: 0) {
            OverviewHeader(model: model)
            Divider()
            OverviewBattery(model: model)
                .padding(.vertical, 18)
            Divider()
            OverviewPresets(model: model)
                .padding(.vertical, 19)
            Divider()
            OverviewSwitch(model: model, title: strings("空间音频"), setting: .spatialMode)
            Divider()
            OverviewSwitch(model: model, title: strings("低时延"), setting: .lowLatency)
            Divider()
            Button {
                model.selectPage(.sound)
            } label: {
                HStack {
                    Text(strings("耳机设置"))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .frame(height: 47)
            }
            .buttonStyle(.plain)
            OverviewMessage(model: model)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .background(.regularMaterial)
    }
}

private struct OverviewHeader: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        HStack(spacing: 10) {
            FreeClipArtwork(cornerRadius: 11, inset: 4)
                .frame(width: 47, height: 45)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.identity.model?.hasSuffix("000167") == true ? "FreeClip 2" : strings("FreeClip 2 典藏版"))
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(2)
                Text(strings(model.readOnly && model.connected ? "已连接 · 只读测试" : model.status))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                RefreshButton(model: model)
                PreferencesMenu()
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 84)
    }
}

struct RefreshButton: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        Button(action: model.refresh) {
            PanelHeaderActionLabel(symbol: "arrow.clockwise", isBusy: model.busy)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(strings("刷新耳机状态"))
        .help(strings("刷新耳机状态"))
        .disabled(model.busy)
    }
}

struct PanelHeaderActionLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    let symbol: String
    var isBusy = false

    var body: some View {
        Group {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 17, height: 17)
                    .fontWeight(.medium)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 32, height: 32)
        .background(.primary.opacity(hovered && isEnabled ? 0.11 : 0.055),
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private struct OverviewBattery: View {
    let model: MenuModel

    var body: some View { BatteryStrip(levels: model.batteryLevels) }
}

private struct OverviewPresets: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings("音效"))
                .font(.system(size: 16, weight: .semibold))
            PresetStrip(choices: model.choices(for: .eq), selected: model.value(for: .eq),
                        enabled: model.canControl(.eq)) { model.set(.eq, to: $0) }
        }
    }
}

private struct OverviewSwitch: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel
    let title: String
    let setting: Setting

    var body: some View {
        let selected = model.value(for: setting)
        return HStack {
            Text(title)
            Spacer()
            if let selected, setting.choices.contains(where: { $0.id == selected }) {
                Toggle(title, isOn: Binding(
                    get: { (model.value(for: setting) ?? 0) != 0 },
                    set: { model.set(setting, to: $0 ? 1 : 0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!model.canControl(setting))
            } else {
                Text(strings.label(for: setting, value: selected))
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
        }
        .frame(minHeight: 47)
    }
}

private struct OverviewMessage: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        if let message = model.error ?? (model.missingReads > 0 ? "有些设置暂未读取。" : nil) {
            Divider()
            Label(strings(message), systemImage: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9)
        }
    }
}

private struct CompactPanelLayout: Layout {
    let factor: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let panel = subviews.first else { return .zero }
        let size = panel.sizeThatFits(.unspecified)
        return CGSize(width: ceil(size.width * factor), height: ceil(size.height * factor))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }
}

private struct BatteryStrip: View {
    @Environment(\.appStrings) private var strings
    let levels: [BatteryLevel?]
    private let names = ["左耳", "右耳", "充电盒"]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { index in
                if index != 0 {
                    Divider().frame(height: 68)
                }
                tile(name: strings(names[index]), battery: levels[index])
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func tile(name: String, battery: BatteryLevel?) -> some View {
        let percent = battery?.percent
        let value = percent.map { (Double($0) / 100).formatted(.percent.locale(strings.locale)) }
        let isCharging = battery?.charging == true
        let status: String? = if isCharging {
            strings("充电中")
        } else if battery?.inCase == true {
            strings("在盒内")
        } else {
            nil
        }
        let caption = if let status, value != nil { strings("%@ · %@", name, status) } else { name }
        let accessibilityLabel = [name, value ?? strings("电量暂未上报"), status]
            .compactMap { $0 }.joined(separator: strings("，"))
        let tint: Color = if isCharging {
            .green
        } else if let percent {
            percent < 20 ? .orange : .green
        } else {
            .secondary
        }
        return VStack(spacing: 3) {
            Image(systemName: isCharging ? "bolt.fill" : symbol(for: percent))
                .font(.system(size: 23, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(tint, Color.primary)
                .frame(height: 23)
                .accessibilityHidden(true)
            Text(value ?? status ?? "—")
                .font(.system(size: value == nil && status != nil ? 16 : 23, weight: .semibold))
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
                .monospacedDigit()
                .frame(height: 28)
            Text(caption)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private func symbol(for percent: Int?) -> String {
        guard let percent else { return "battery.0percent" }
        if percent >= 90 { return "battery.100percent" }
        if percent >= 65 { return "battery.75percent" }
        if percent >= 40 { return "battery.50percent" }
        if percent > 0 { return "battery.25percent" }
        return "battery.0percent"
    }
}

private struct PresetStrip: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.colorScheme) private var colorScheme
    let choices: [Choice]
    let selected: UInt8?
    let enabled: Bool
    let select: (UInt8) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices) { choice in
                let active = selected == choice.id
                Button {
                    select(choice.id)
                } label: {
                    Text(strings(choice.title))
                        .font(.system(size: 14, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 35)
                        .contentShape(Rectangle())
                        .background(active ? Color.freeClipSelection(in: colorScheme) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityAddTraits(active ? .isSelected : [])
                if choice.id != choices.last?.id {
                    Divider().frame(height: 32)
                }
            }
        }
        .background(.primary.opacity(0.024), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.18), lineWidth: 0.6))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings("音效预设"))
    }
}

extension Color {
    static func freeClipSelection(in scheme: ColorScheme) -> Color {
        if scheme == .dark { return Color(red: 0.15, green: 0.40, blue: 0.76) }
        return Color(red: 0.00, green: 0.37, blue: 0.79)
    }

    static func freeClipControlLabel(in scheme: ColorScheme) -> Color {
        if scheme == .dark { return Color(red: 0.35, green: 0.68, blue: 1.00) }
        return freeClipSelection(in: scheme)
    }
}
