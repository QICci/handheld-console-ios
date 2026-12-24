import SwiftUI

struct ComboItem: Identifiable {
    let id = UUID()
    let title: String
    let keys: String
}

struct ControlView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var text = ""
    @State private var sending = false
    @State private var note = ""
    @State private var comboBusy: String?
    @State private var comboNote = ""
    @State private var alert: AlertItem?
    @FocusState private var editorFocused: Bool

    private let combos: [ComboItem] = [
        ComboItem(title: "显示桌面", keys: "win+d"),
        ComboItem(title: "回车", keys: "enter"),
        ComboItem(title: "Esc", keys: "esc"),
        ComboItem(title: "Ctrl+C", keys: "ctrl+c"),
        ComboItem(title: "Alt+Tab", keys: "alt+tab"),
        ComboItem(title: "Win+E", keys: "win+e")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ErrorBanner(message: store.error)
                    statusCard
                    ScreenPreview()
                    inputCard
                    comboCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationTitle("控制")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.refresh(baseURL: model.baseURL) }
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private var statusCard: some View {
        Card(title: "连接状态", systemImage: "link") {
            if let st = store.status {
                Text(st.handshakeText.isEmpty ? "已连接设备" : st.handshakeText)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !st.protocols.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(st.protocols, id: \.self) { p in
                            Pill(text: p, color: .accentColor)
                        }
                    }
                }
                if let b = st.battery {
                    KeyValueRow(key: "电池", value: b.summary)
                }
                KeyValueRow(key: "WiFi", value: st.wifiIP.isEmpty ? "未连接" : st.wifiIP)
            } else {
                SpinnerRow(text: "正在读取设备状态…")
            }
        }
    }

    private var inputCard: some View {
        Card(title: "文字输入", systemImage: "keyboard") {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("输入要发送到掌机的内容…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.subheadline)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemBackground))
            )
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ActionButton(title: sending ? "发送中…" : "发送并键入", systemImage: "paperplane.fill", disabled: sending || text.isEmpty) {
                    Task { await sendText() }
                }
                GhostButton(title: "中断", systemImage: "stop.fill", tint: .red, disabled: !sending) {
                    Task { await abort() }
                }
            }
            Text("文字会以 USB 键盘方式逐字键入到掌机当前连接的设备；长文本请用「中断」停止。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var comboCard: some View {
        Card(title: "快捷组合键", systemImage: "command") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(combos) { item in
                    GhostButton(title: comboBusy == item.keys ? "发送中…" : item.title, disabled: comboBusy != nil) {
                        Task { await sendCombo(item.keys) }
                    }
                }
            }
            if comboBusy != nil {
                SpinnerRow(text: "正在发送组合键…")
            } else if !comboNote.isEmpty {
                Text(comboNote).font(.caption).foregroundStyle(.secondary)
            }
            Text("每个按钮按下后会把对应按键发送到掌机当前连接的设备，发送期间按钮会显示「发送中…」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @MainActor
    private func sendText() async {
        let payload = text
        guard !payload.isEmpty else { return }
        sending = true
        note = ""
        defer { sending = false }
        do {
            let j = try await APIClient(baseURL: model.baseURL).postJSON("/api/type", body: ["text": payload], timeout: 220)
            if j.isOK {
                note = "已发送 \(payload.count) 个字符"
            } else {
                alert = AlertItem(title: "发送失败", message: j.replyText.isEmpty ? "设备返回失败" : j.replyText)
            }
        } catch {
            alert = AlertItem(title: "发送失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func abort() async {
        do {
            let j = try await APIClient(baseURL: model.baseURL).postJSON("/api/abort", timeout: 10)
            note = j.isOK ? "已发送中断请求" : (j.replyText.isEmpty ? "中断失败" : j.replyText)
        } catch {
            alert = AlertItem(title: "中断失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func sendCombo(_ keys: String) async {
        comboBusy = keys
        comboNote = ""
        defer { comboBusy = nil }
        do {
            let j = try await APIClient(baseURL: model.baseURL).postJSON("/api/combo", body: ["keys": keys], timeout: 40)
            if j.isOK {
                let title = combos.first(where: { $0.keys == keys })?.title ?? keys
                comboNote = "已发送 \(title)"
            } else {
                alert = AlertItem(title: "组合键失败", message: j.replyText.isEmpty ? "设备返回失败" : j.replyText)
            }
        } catch {
            alert = AlertItem(title: "组合键失败", message: error.localizedDescription)
        }
    }
}
