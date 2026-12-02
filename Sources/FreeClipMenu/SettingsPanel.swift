import SwiftUI
import FreeClipCore

struct SettingsPanel: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel
    let back: () -> Void
    private var section: MenuPage { model.page }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().padding(.horizontal, 16)
            SettingsSegments(
                items: [.sound, .gestures, .device], selection: section, title: sectionTitle,
                label: strings("设置分类"), enabled: true
            ) { model.selectPage($0) }
            .padding(.horizontal, 17)
            .padding(.top, 13)
            .padding(.bottom, 16)

            if section == .gestures {
                SettingsContent(model: model, section: section)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("settings-top").accessibilityHidden(true)
                            SettingsContent(model: model, section: section)
                        }
                    }
                    .onChange(of: section) { _, _ in scroll.scrollTo("settings-top", anchor: .top) }
                }
                .frame(height: 364)
            }
        }
        .background(.regularMaterial)
    }

    private var header: some View {
        ZStack {
            Text(strings("耳机设置"))
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
            HStack {
                Button(action: back) {
                    Label(strings("返回"), systemImage: "chevron.left")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.trailing, 7)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                HStack(spacing: 6) {
                    RefreshButton(model: model)
                    PreferencesMenu()
                }
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 54)
    }

    private func sectionTitle(_ section: MenuPage) -> String {
        switch section {
        case .overview: return strings("概览")
        case .sound: return strings("声音")
        case .gestures: return strings("手势")
        case .device: return strings("设备")
        }
    }
}

private struct SettingsContent: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.colorScheme) private var colorScheme
    let model: MenuModel
    let section: MenuPage

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let error = model.error ?? (model.missingReads > 0 ? "有些设置暂未读取。" : nil) {
                Label(strings(error), systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            switch section {
            case .sound: sound
            case .gestures: GestureSettings(model: model)
            case .device: device
            case .overview: EmptyView()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 1)
        .padding(.bottom, section == .gestures ? 34 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sound: some View {
        VStack(spacing: 7) {
            spatialCard
            VStack(spacing: 0) {
                switchRow(strings("自适应音量"), .adaptive, subtitle: strings("根据环境噪声调整音量"))
                if model.value(for: .adaptive) == 1 {
                    Divider()
                    menuRow(strings("灵敏度"), .adaptiveSensitivity)
                }
                Divider()
                switchRow(strings("嘈杂环境增大音量"), .noisy)
                    .help(strings("提高嘈杂环境中的媒体音量上限。"))
                Divider()
                readOnlyRow(strings("音质偏好"), value: strings.label(for: .quality, value: model.value(for: .quality)))
            }
            .padding(.horizontal, 6)
        }
    }

    private var spatialCard: some View {
        let mode = model.value(for: .spatialMode)
        return VStack(alignment: .leading, spacing: 10) {
            Text(strings("空间音频"))
                .font(.system(size: 16, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            SettingsSegments(
                items: [UInt8(0), 2, 1], selection: mode, title: { strings.label(for: .spatialMode, value: $0) },
                label: strings("空间音频模式"), enabled: model.canControl(.spatialMode)
            ) { model.set(.spatialMode, to: $0) }
            Text(strings("固定增强空间感，头部跟踪会随转头调整声像。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if mode == 1 || mode == 2 {
                Divider()
                menuRow(strings("空间场景"), .spatialScene)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
    }

    private var device: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(strings("智能功能"))
            switchRow(strings("佩戴检测"), .wear)
            Divider()
            switchRow(strings("掉落提醒"), .drop)
            Divider()
            switchRow(strings("头动控制"), .head, subtitle: strings("用点头或摇头处理来电"))
            menuRow(strings("点头"), .nod, enabled: model.value(for: .head) == 1)
            menuRow(strings("摇头"), .shake, enabled: model.value(for: .head) == 1)
            Divider()
            switchRow(strings("双设备连接"), .dual)
            Divider()
            switchRow(strings("充电盒提示音"), .caseSound)
            sectionTitle(strings("设备信息")).padding(.top, 14)
            let unavailable = strings("未读取")
            readOnlyRow(strings("型号"), value: model.identity.model ?? unavailable)
            Divider()
            readOnlyRow(strings("硬件"), value: model.identity.hardware ?? unavailable)
            Divider()
            readOnlyRow(strings("固件"), value: model.identity.firmware ?? unavailable)
            Divider()
            readOnlyRow(strings("提示音语言"), value: model.supportedLanguages.map(strings.promptLanguages) ?? unavailable)
        }
        .padding(.horizontal, 5)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 5)
            .accessibilityAddTraits(.isHeader)
    }

    private func switchRow(_ title: String, _ setting: Setting, subtitle: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let value = model.value(for: setting), value == 0 || value == 1 {
                Toggle(title, isOn: Binding(
                    get: { model.value(for: setting) == 1 },
                    set: { model.set(setting, to: $0 ? 1 : 0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .disabled(!model.canControl(setting))
            } else {
                Text(strings.label(for: setting, value: model.value(for: setting)))
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
        }
        .frame(minHeight: subtitle == nil ? 46 : 59)
    }

    private func menuRow(_ title: String, _ setting: Setting, enabled: Bool = true) -> some View {
        let selected = model.value(for: setting)
        let value = strings.label(for: setting, value: selected)
        return HStack {
            Text(title).font(.system(size: 14, weight: .medium))
            Spacer(minLength: 6)
            if enabled && model.canControl(setting) {
                Menu {
                    ForEach(model.choices(for: setting)) { choice in
                        Button {
                            model.set(setting, to: choice.id)
                        } label: {
                            if choice.id == selected {
                                Label(strings(choice.title), systemImage: "checkmark")
                            } else {
                                Text(strings(choice.title))
                            }
                        }
                    }
                } label: {
                    Text(value)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .padding(.horizontal, 2)
                        .frame(minHeight: 35)
                        .contentShape(Rectangle())
                }
                .tint(Color.freeClipControlLabel(in: colorScheme))
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(title)
                .accessibilityValue(value)
            } else {
                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: 46)
    }

    private func readOnlyRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .fixedSize()
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .frame(minHeight: 46)
    }

}

private struct SettingsSegments<Item: Hashable>: View {
    @Environment(\.colorScheme) private var colorScheme
    let items: [Item]
    let selection: Item?
    let title: (Item) -> String
    let label: String
    let enabled: Bool
    let select: (Item) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                let selected = selection == item
                Button {
                    select(item)
                } label: {
                    Text(title(item))
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                        .background(selected ? Color.freeClipSelection(in: colorScheme) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityAddTraits(selected ? .isSelected : [])
                if item != items.last { Divider().frame(height: 19) }
            }
        }
        .padding(1.5)
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
