import AppKit
import SwiftUI
import FreeClipCore

struct GestureSettings: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    private var gestureColumnWidth: CGFloat { strings.locale.identifier == "en" ? 72 : 48 }
    private let columnGap: CGFloat = 8
    private let headingHeight: CGFloat = 34
    private let rowHeight: CGFloat = 39
    private let ruleHeight: CGFloat = 0.5

    var body: some View {
        GeometryReader { geometry in
            let width = (geometry.size.width - gestureColumnWidth - 2 * columnGap) / 2
            VStack(spacing: 0) {
                HStack(spacing: columnGap) {
                    Color.clear.frame(width: gestureColumnWidth).accessibilityHidden(true)
                    heading(strings("左耳"), width: width)
                    heading(strings("右耳"), width: width)
                }
                .frame(height: headingHeight)
                rule(Color.accentColor.opacity(0.42))

                ForEach(Gesture.all) { gesture in
                    let title = strings(gesture.title)
                    HStack(spacing: columnGap) {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.leading, 3)
                            .frame(width: gestureColumnWidth, alignment: .leading)
                        GestureActionMenu(model: model, setting: gesture.left, label: strings("左耳%@", title))
                            .frame(width: width)
                        GestureActionMenu(model: model, setting: gesture.right, label: strings("右耳%@", title))
                            .frame(width: width)
                    }
                    .frame(height: rowHeight)
                    rule(Color.primary.opacity(0.19))
                }
            }
        }
        .frame(height: headingHeight + CGFloat(Gesture.all.count) * (rowHeight + ruleHeight) + ruleHeight)
    }

    private func heading(_ name: String, width: CGFloat) -> some View {
        Text(name)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: width, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func rule(_ color: Color) -> some View {
        Rectangle().fill(color).frame(height: ruleHeight)
            .accessibilityHidden(true)
    }

    private struct Gesture: Identifiable {
        let title: String
        let left: Setting
        let right: Setting
        var id: Setting { left }

        static let all: [Self] = [
            .init(title: "双击", left: .doubleLeft, right: .doubleRight),
            .init(title: "三击", left: .tripleLeft, right: .tripleRight),
            .init(title: "滑动", left: .swipeLeft, right: .swipeRight),
            .init(title: "长按", left: .longLeft, right: .longRight)
        ]
    }
}

private struct GestureActionMenu: View {
    @Environment(\.appStrings) private var strings
    @State private var presenter = GestureMenuPresenter()
    @State private var hovered = false
    let model: MenuModel
    let setting: Setting
    let label: String

    var body: some View {
        let selected = model.value(for: setting)
        let value = strings.label(for: setting, value: selected)
        let canEdit = model.canControl(setting)
        Button {
            presenter.show(model.choices(for: setting), selected: selected, strings: strings) { model.set(setting, to: $0) }
        } label: {
            HStack(spacing: 5) {
                Text(value.replacingOccurrences(of: "／", with: " / "))
                    .font(.system(size: 13))
                    .foregroundStyle(canEdit ? Color.primary : Color.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.86)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(canEdit ? 1 : 0.42)
                    .accessibilityHidden(true)
            }
            .padding(.trailing, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canEdit && hovered ? Color.primary.opacity(0.055) : .clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .background(GestureMenuAnchor(presenter: presenter).accessibilityHidden(true))
        .disabled(!canEdit)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct GestureMenuAnchor: NSViewRepresentable {
    let presenter: GestureMenuPresenter

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        presenter.anchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        presenter.anchor = view
    }
}

@MainActor
private final class GestureMenuPresenter: NSObject {
    weak var anchor: NSView?
    private var selection: ((UInt8) -> Void)?

    func show(_ options: [Choice], selected: UInt8?, strings: AppStrings, onSelect: @escaping (UInt8) -> Void) {
        guard let anchor, anchor.window != nil else { return }
        selection = onSelect
        defer { selection = nil }

        let menu = NSMenu()
        menu.appearance = anchor.effectiveAppearance
        for option in options {
            let item = NSMenuItem(title: strings(option.title), action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(option.id)
            item.state = option.id == selected ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: anchor)
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let value = UInt8(exactly: item.tag) { selection?(value) }
    }
}
