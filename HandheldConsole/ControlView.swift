import SwiftUI

struct ComboItem: Identifiable {
    let id = UUID()
    let title: String
    let keys: String
}

struct ControlView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @Environment(SessionStore.self) private var session
    @State private var text = ""
    @State private var sending = false
    @State private var note = ""
    @State private var comboBusy: String?
    @State private var comboNote = ""
    @State private var alert: AlertItem?
    @FocusState private var editorFocused: Bool
    // v2：键盘布局（随 type 发送；也用于 HID 文本相关提示）
    @AppStorage("inputLayout") private var inputLayout = "us"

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
                    SessionCard()
                    ScreenPreview()
                    v2ToolsCard
                    layoutCard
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
            .refreshable { await store.refresh(client: model.client) }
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

    // MARK: - v2 入口

    private var v2ToolsCard: some View {
        Card(title: "v2 控制工具", systemImage: "square.grid.2x2") {
            LinkRow(title: "虚拟触控板", systemImage: "hand.tap",
                    subtitle: touchpadSubtitle) {
                TouchpadView()
            }
            LinkRow(title: "特殊键面板", systemImage: "keyboard",
                    subtitle: "F1–F12 · 方向键 · Home/End/PgUp/PgDn/Del/Esc/Tab/Enter/Backspace · 组合修饰键") {
                SpecialKeysView()
            }
            LinkRow(title: "片段库", systemImage: "list.bullet.rectangle",
                    subtitle: snippetsSubtitle) {
                SnippetsView()
            }
            if let tip = session.inputBlockedReason {
                NoticeBanner(message: "\(tip)。发送类控件已禁用。", color: .orange, systemImage: "lock.fill")
            }
        }
    }

    private var touchpadSubtitle: String {
        if session.hidUnsupported { return "设备端需升级：固件不支持 HID 鼠标/触控板" }
        if let st = session.hidStatus {
            if st.isKeyboardOnly { return "纯键盘模式：触控板已禁用（仅键盘输入）" }
            if !st.enabled { return "HID 鼠标当前未启用" }
            return "拖动移动 · 左/中/右键按住 · 滚轮 · 状态：\(st.modeDisplay)"
        }
        return "鼠标移动/按键/滚轮/拖拽 · 触控"
    }

    private var snippetsSubtitle: String {
        "列表/新建/编辑/删除 · 延时与字数预览 · 发送进度/中断 · 模板变量 · 敏感模式"
    }

    private var layoutCard: some View {
        Card(title: "键盘布局", systemImage: "globe") {
            Picker("键盘布局", selection: $inputLayout) {
                Text("US").tag("us")
                Text("UK").tag("uk")
                Text("DE").tag("de")
            }
            .pickerStyle(.segmented)
            Text("文字输入、组合键与片段发送都会携带所选布局（layout）。设备端按该布局映射键位；实体/虚拟 HID 键盘的当前布局见触控板页状态。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var inputCard: some View {
        Card(title: "文字输入", systemImage: "keyboard") {
            if let reason = session.inputBlockedReason {
                NoticeBanner(message: reason, color: .orange, systemImage: "lock.fill")
            }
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
                    .disabled(session.inputBlocked)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemBackground))
            )
            .opacity(session.inputBlocked ? 0.6 : 1)
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ActionButton(title: sending ? "发送中…" : "发送并键入", systemImage: "paperplane.fill",
                             disabled: sending || text.isEmpty || session.inputBlocked) {
                    Task { await sendText() }
                }
                GhostButton(title: "中断", systemImage: "stop.fill", tint: .red, disabled: !sending) {
                    Task { await abort() }
                }
            }
            Text("文字经 wifid（回退 webd）以 USB 键盘方式逐字键入到掌机当前连接的设备，布局 \(inputLayout.uppercased())；长文本请用「中断」停止。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var comboCard: some View {
        Card(title: "快捷组合键", systemImage: "command") {
            if let reason = session.inputBlockedReason {
                NoticeBanner(message: reason, color: .orange, systemImage: "lock.fill")
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(combos) { item in
                    GhostButton(title: comboBusy == item.keys ? "发送中…" : item.title,
                                disabled: comboBusy != nil || session.inputBlocked) {
                        Task { await sendCombo(item.keys) }
                    }
                }
            }
            if comboBusy != nil {
                SpinnerRow(text: "正在发送组合键…")
            } else if !comboNote.isEmpty {
                Text(comboNote).font(.caption).foregroundStyle(.secondary)
            }
            Text("每个按钮按下后会把对应按键发送到掌机当前连接的设备，发送期间按钮会显示「发送中…」。更多特殊键见上方「特殊键面板」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @MainActor
    private func sendText() async {
        let payload = text
        guard !payload.isEmpty else { return }
        guard !session.inputBlocked else {
            alert = AlertItem(title: "发送失败", message: session.inputBlockedReason ?? "输入已锁定")
            return
        }
        sending = true
        note = ""
        defer { sending = false }
        do {
            try await session.sendType(payload, layout: inputLayout, model: model)
            note = "已发送 \(payload.count) 个字符"
        } catch {
            alert = AlertItem(title: "发送失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func abort() async {
        do {
            note = try await session.abortInput(model: model)
        } catch {
            alert = AlertItem(title: "中断失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func sendCombo(_ keys: String) async {
        guard !session.inputBlocked else {
            alert = AlertItem(title: "组合键失败", message: session.inputBlockedReason ?? "输入已锁定")
            return
        }
        comboBusy = keys
        comboNote = ""
        defer { comboBusy = nil }
        do {
            try await session.sendCombo(keys, model: model)
            let title = combos.first(where: { $0.keys == keys })?.title ?? keys
            comboNote = "已发送 \(title)"
        } catch {
            alert = AlertItem(title: "组合键失败", message: error.localizedDescription)
        }
    }
}
