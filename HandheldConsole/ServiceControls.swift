import SwiftUI

/// v1.3.1：掌机服务开关（/api/status 的 services / POST /api/services）。
/// 只通过现有 TLSAuth/APIClient 的 HTTPS 8443 + 固定指纹通道访问，不引入 v2 功能。
enum ServiceKey: String, CaseIterable, Identifiable {
    case vib
    case adb
    case ssh
    case snd
    case wifi
    case bt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vib: return "震动"
        case .adb: return "ADB"
        case .ssh: return "SSH"
        case .snd: return "提示音"
        case .wifi: return "WiFi"
        case .bt: return "蓝牙"
        }
    }

    var icon: String {
        switch self {
        case .vib: return "iphone.radiowaves.left.and.right"
        case .adb: return "wrench.and.screwdriver"
        case .ssh: return "terminal"
        case .snd: return "speaker.wave.2"
        case .wifi: return "wifi"
        case .bt: return "dot.radiowaves.left.and.right"
        }
    }

    var detail: String {
        switch self {
        case .vib: return "掌机震动马达开关"
        case .adb: return "开启后开放 ADB 调试接口"
        case .ssh: return "开启 OpenSSH 服务（端口 22）"
        case .snd: return "按键与音量调节的蜂鸣提示音"
        case .wifi: return "掌机 WiFi 无线网络"
        case .bt: return "掌机蓝牙"
        }
    }

    /// 「设置 → 掌机设置」卡片内的四个开关（WiFi / 蓝牙开关放在网络页对应分区标题行）。
    static let settingsKeys: [ServiceKey] = [.vib, .adb, .ssh, .snd]
}

/// 网络页 WiFi / 蓝牙开关的确认信息（关闭/开启都会影响当前连接）。
struct ServiceConfirmation: Identifiable, Equatable {
    let id = UUID()
    let key: ServiceKey
    let on: Bool

    var title: String {
        switch (key, on) {
        case (.wifi, false): return "关闭掌机 WiFi？"
        case (.wifi, true): return "开启掌机 WiFi？"
        case (.bt, false): return "关闭掌机蓝牙？"
        case (.bt, true): return "开启掌机蓝牙？"
        default: return "\(on ? "开启" : "关闭")掌机\(key.title)？"
        }
    }

    var message: String {
        switch (key, on) {
        case (.wifi, false):
            return "关闭 WiFi 后掌机会自动开热点，当前连接会断开。确认关闭？"
        case (.wifi, true):
            return "开启 WiFi 后掌机会连接已保存的网络并关闭热点，当前连接会断开。确认开启？"
        case (.bt, false):
            return "关闭蓝牙后掌机的蓝牙连接会断开，当前连接可能短暂中断。确认关闭？"
        case (.bt, true):
            return "开启蓝牙后掌机蓝牙服务会重新启动，当前连接可能短暂中断。确认开启？"
        default:
            return "\(on ? "开启" : "关闭")后当前连接可能短暂中断。确认\(on ? "开启" : "关闭")？"
        }
    }

    var confirmTitle: String {
        "\(on ? "开启" : "关闭")\(key.title)"
    }
}

struct ServiceToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

/// 轻量底部提示：显示设备 reply / 请求失败原因，约 3 秒自动消失，不阻塞任何操作。
struct ServiceToastBanner: View {
    let toast: ServiceToast

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(toast.isError ? Color.orange : Color.green)
            Text(toast.message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
    }
}

/// 网络页分区标题行右侧的紧凑开关（WiFi / 蓝牙）。
struct ServiceHeaderToggle: View {
    let title: String
    let isOn: Bool
    let isEnabled: Bool
    let isPending: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 5) {
            if isPending {
                ProgressView().controlSize(.mini)
            }
            Toggle(title, isOn: Binding(
                get: { isOn },
                set: { newValue in onToggle(newValue) }
            ))
            .labelsHidden()
            .tint(.green)
            .disabled(!isEnabled)
            .accessibilityLabel(Text("\(title)服务开关"))
        }
        .opacity(isEnabled || isPending ? 1 : 0.5)
    }
}

/// 设置页「掌机设置」卡片中的单行开关（震动 / ADB / SSH / 提示音）。
struct ServiceSettingRow: View {
    let key: ServiceKey
    let isOn: Bool
    let isEnabled: Bool
    let isPending: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: key.icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(key.title)
                    .font(.subheadline.weight(.medium))
                Text(key.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if isPending {
                ProgressView().controlSize(.mini)
            }
            Toggle(key.title, isOn: Binding(
                get: { isOn },
                set: { newValue in onToggle(newValue) }
            ))
            .labelsHidden()
            .tint(.green)
            .disabled(!isEnabled)
            .accessibilityLabel(Text("\(key.title)开关"))
        }
        .padding(.vertical, 4)
    }
}
