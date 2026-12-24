import SwiftUI

/// 特殊键面板：F1–F12、方向键、Home/End/PgUp/PgDn/Del/Ins、Enter/Tab/Esc/Backspace/Space。
/// 每个按键通过组合键命令（combo）发送；可先点选 Ctrl/Alt/Shift/Win 修饰键再按目标键。
/// 暂停或观察者时禁用；旧固件不支持 wifid 时仍会尝试经 webd 发 combo（与原 v1.2 一致）。
struct SpecialKeysView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @State private var mods: Set<String> = []
    @State private var busyKey: String?
    @State private var lastNote = ""
    @State private var alert: AlertItem?

    private struct KeyItem: Identifiable {
        let id = UUID()
        let title: String
        let keys: String
    }

    private let functionKeys: [KeyItem] = (1...12).map { KeyItem(title: "F\($0)", keys: "f\($0)") }

    private let navKeys: [KeyItem] = [
        KeyItem(title: "Home", keys: "home"),
        KeyItem(title: "End", keys: "end"),
        KeyItem(title: "PgUp", keys: "pgup"),
        KeyItem(title: "PgDn", keys: "pgdn"),
        KeyItem(title: "Del", keys: "del"),
        KeyItem(title: "Ins", keys: "ins")
    ]

    private let arrowKeys: [KeyItem] = [
        KeyItem(title: "↑", keys: "up"),
        KeyItem(title: "←", keys: "left"),
        KeyItem(title: "↓", keys: "down"),
        KeyItem(title: "→", keys: "right")
    ]

    private let editKeys: [KeyItem] = [
        KeyItem(title: "Enter", keys: "enter"),
        KeyItem(title: "Tab", keys: "tab"),
        KeyItem(title: "Esc", keys: "esc"),
        KeyItem(title: "⌫ 退格", keys: "backspace"),
        KeyItem(title: "Space", keys: "space"),
        KeyItem(title: "PrtSc", keys: "printscreen")
    ]

    private struct ModItem: Identifiable {
        let key: String
        let title: String
        var id: String { key }
    }

    private let modifierItems: [ModItem] = [
        ModItem(key: "ctrl", title: "Ctrl"),
        ModItem(key: "alt", title: "Alt"),
        ModItem(key: "shift", title: "Shift"),
        ModItem(key: "win", title: "Win")
    ]

    private var disabled: Bool { session.inputBlocked || busyKey != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                banners
                Card(title: "修饰键（可选）", systemImage: "option") {
                    HStack(spacing: 8) {
                        ForEach(modifierItems) { item in
                            modButton(title: item.title, key: item.key)
                        }
                    }
                    Text(mods.isEmpty ? "未选修饰键：点击下方按键只发送该键本身。"
                                      : "已选 \(modOrder.map { modTitle($0) }.joined(separator: " + "))：下一次按键会带上这些修饰键（发送后自动清除）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                keyCard(title: "功能键", systemImage: "keyboard", keys: functionKeys, columns: 4)
                keyCard(title: "编辑与导航", systemImage: "arrow.up.and.down.and.arrow.left.and.right", keys: navKeys, columns: 3)
                keyCard(title: "方向键", systemImage: "dpad", keys: arrowKeys, columns: 4)
                keyCard(title: "常用键", systemImage: "return", keys: editKeys, columns: 3)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(AppBackground())
        .navigationTitle("特殊键")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $alert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
        }
    }

    @ViewBuilder
    private var banners: some View {
        if session.inputBlocked, let reason = session.inputBlockedReason {
            NoticeBanner(message: reason, color: .orange, systemImage: "lock.fill")
        }
        if !lastNote.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.footnote)
                Text(lastNote).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private var modOrder: [String] { ["ctrl", "alt", "shift", "win"] }

    private func modTitle(_ key: String) -> String {
        modifierItems.first(where: { $0.key == key })?.title ?? key
    }

    private func modButton(title: String, key: String) -> some View {
        let on = mods.contains(key)
        return Button {
            if on { mods.remove(key) } else { mods.insert(key) }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(on ? Color.accentColor : Color(uiColor: .tertiarySystemBackground))
                )
        }
        .buttonStyle(.plain)
        .disabled(session.inputBlocked || busyKey != nil)
    }

    private func keyCard(title: String, systemImage: String, keys: [KeyItem], columns: Int) -> some View {
        Card(title: title, systemImage: systemImage) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(keys) { item in
                    GhostButton(title: busyKey == item.keys ? "…" : item.title,
                                disabled: disabled) {
                        Task { await tap(item) }
                    }
                }
            }
        }
    }

    @MainActor
    private func tap(_ item: KeyItem) async {
        guard !session.inputBlocked else { return }
        let prefix = modOrder.filter { mods.contains($0) }
        let full = (prefix + [item.keys]).joined(separator: "+")
        busyKey = item.keys
        defer { busyKey = nil }
        do {
            try await session.sendCombo(full, model: model)
            lastNote = "已发送 \(full)"
            mods.removeAll()
        } catch {
            alert = AlertItem(title: "特殊键发送失败", message: error.localizedDescription)
        }
    }
}
