import AppKit
import SwiftUI

struct ConnectionPanel: View {
    @Environment(\.appStrings) private var strings
    let model: MenuModel

    var body: some View {
        VStack(spacing: 0) {
            FreeClipArtwork(cornerRadius: nil, inset: 12)
                .frame(width: 114, height: 78)

            Text(strings("FreeClip 2 典藏版"))
                .font(.system(size: 21, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 7)

            connectionStatus
                .padding(.top, 7)

            Text(connectionMessage)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Button(action: openBluetoothSettings) {
                HStack(spacing: 7) {
                    Text(strings("打开蓝牙设置"))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 17)

            Button(action: model.refresh) {
                Label(strings("重新检测"), systemImage: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .padding(.top, 3)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            RadialGradient(colors: [.blue.opacity(0.18), .clear],
                           center: .init(x: 0.5, y: 0.16), startRadius: 6, endRadius: 128)
                .frame(height: 154)
                .accessibilityHidden(true)
        }
        .background(.regularMaterial)
        .overlay(alignment: .topTrailing) {
            PreferencesMenu()
                .padding(14)
        }
    }

    private var connectionStatus: some View {
        HStack(spacing: 5) {
            Group {
                if model.busy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Circle()
                        .fill(.secondary)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(width: 12, height: 12)
            .accessibilityHidden(true)

            Text(strings(model.busy ? "正在连接…" : "未连接"))
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 6)
        .padding(.trailing, 9)
        .frame(height: 22)
        .background(.primary.opacity(0.06), in: Capsule())
    }

    private var connectionMessage: String {
        if model.waitingForReconnect {
            return strings("检测到开盖，正在等待耳机连接。")
        }
        if model.busy {
            return strings("正在检测 FreeClip 2 的蓝牙连接。")
        }
        return strings(model.error ?? BluetoothFailure.noDevice.localizedDescription)
    }

    private func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else { return }
        NSWorkspace.shared.open(url)
    }
}
