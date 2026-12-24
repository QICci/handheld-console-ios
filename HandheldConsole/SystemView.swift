import SwiftUI

struct SystemView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var bright: BrightState?
    @State private var brightRaw: Double = 128
    @State private var brightLoaded = false
    @State private var vol: VolumeState?
    @State private var volLevel: Double = 5
    @State private var volLoaded = false
    @State private var editingBright = false
    @State private var editingVol = false
    @State private var storage: StorageInfo?
    @State private var storageError: String?
    @State private var alert: AlertItem?
    @State private var confirmPower: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ErrorBanner(message: store.error)
                    controlsCard
                    storageCard
                    systemCard
                    powerCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationTitle("系统")
            .navigationBarTitleDisplayMode(.inline)
            .task { await loadAll() }
            .task { await syncLoop() }
            .refreshable {
                await loadAll()
                await store.refresh(baseURL: model.baseURL)
            }
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
            .confirmationDialog("确认操作", isPresented: Binding(get: { confirmPower != nil }, set: { if !$0 { confirmPower = nil } }), titleVisibility: .visible) {
                if let p = confirmPower {
                    Button(p == "reboot" ? "重启掌机" : "关闭掌机", role: .destructive) {
                        let action = p
                        confirmPower = nil
                        Task { await doPower(action) }
                    }
                }
                Button("取消", role: .cancel) { confirmPower = nil }
            } message: {
                Text(confirmPower == "reboot" ? "掌机将重启，期间会短暂断网。" : "掌机将关机，需要手动开机。")
            }
        }
    }

    // MARK: - 亮度 / 音量

    private var controlsCard: some View {
        Card(title: "亮度与音量", systemImage: "sun.max") {
            HStack {
                Image(systemName: "sun.min").foregroundStyle(.secondary).font(.footnote)
                Slider(value: $brightRaw, in: Double(bright?.min ?? 13)...Double(bright?.max ?? 255), step: 1) { editing in
                    editingBright = editing
                    if !editing { Task { await applyBright() } }
                }
                Image(systemName: "sun.max.fill").foregroundStyle(.secondary).font(.footnote)
            }
            .disabled(!brightLoaded)
            HStack {
                Text("屏幕亮度").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(brightRaw)) / 255").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary).font(.footnote)
                Slider(value: $volLevel, in: 0...10, step: 1) { editing in
                    editingVol = editing
                    if !editing { Task { await applyVolume() } }
                }
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).font(.footnote)
            }
            .disabled(!volLoaded)
            HStack {
                Text("音量").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text("\(vol?.percent ?? Int(volLevel * 10))%").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !brightLoaded || !volLoaded {
                SpinnerRow(text: "正在读取亮度/音量…")
            }
        }
    }

    // MARK: - 存储

    private var storageCard: some View {
        Card(title: "存储", systemImage: "internaldrive") {
            if let st = storage {
                KeyValueRow(key: "SD 卡总容量", value: st.totalSize)
                ForEach(st.partitions) { p in
                    HStack(alignment: .top, spacing: 8) {
                        Text("p\(p.num)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name.isEmpty ? p.dev : p.name).font(.subheadline.weight(.medium))
                            Text("\(p.size) · \(p.mount.isEmpty ? "未挂载" : p.mount)\(p.fstype.isEmpty ? "" : " (\(p.fstype))")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            } else if let e = storageError {
                Text(e).font(.footnote).foregroundStyle(.secondary)
            } else {
                SpinnerRow(text: "正在读取存储信息…")
            }
        }
    }

    // MARK: - 系统信息

    private var systemCard: some View {
        Card(title: "系统信息", systemImage: "cpu") {
            if let st = store.status {
                if let b = st.battery {
                    KeyValueRow(key: "电池", value: b.summary)
                }
                if let s = st.sys {
                    KeyValueRow(key: "主机名", value: s.hostname.isEmpty ? "—" : s.hostname)
                    KeyValueRow(key: "内核", value: s.kernel.isEmpty ? "—" : s.kernel)
                    KeyValueRow(key: "架构", value: s.machine.isEmpty ? "—" : s.machine)
                    KeyValueRow(key: "运行时间", value: s.uptime.isEmpty ? "—" : s.uptime)
                    KeyValueRow(key: "负载", value: s.load.isEmpty ? "—" : s.load)
                    if let t = s.tempC {
                        KeyValueRow(key: "温度", value: String(format: "%.1f°C", t))
                    }
                    KeyValueRow(key: "内存", value: "\(s.memAvailKB / 1024) / \(s.memTotalKB / 1024) MB 可用")
                    KeyValueRow(key: "根分区", value: "\(s.rootFreeMB) / \(s.rootTotalMB) MB 可用")
                    KeyValueRow(key: "SD 卡", value: "\(s.mmcFreeMB) / \(s.mmcTotalMB) MB 可用")
                    KeyValueRow(key: "型号", value: s.model.isEmpty ? "—" : s.model)
                }
            } else {
                SpinnerRow(text: "正在读取系统信息…")
            }
        }
    }

    // MARK: - 电源

    private var powerCard: some View {
        Card(title: "电源", systemImage: "power") {
            HStack(spacing: 8) {
                GhostButton(title: "重启掌机", systemImage: "arrow.clockwise.circle", tint: .orange) {
                    confirmPower = "reboot"
                }
                GhostButton(title: "关闭掌机", systemImage: "power", tint: .red) {
                    confirmPower = "poweroff"
                }
            }
            Text("重启会短暂断网；关机后需要手动按电源键开机。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 动作

    @MainActor
    private func loadAll() async {
        let api = APIClient(baseURL: model.baseURL)
        if let b = try? await api.brightness() {
            bright = b
            brightRaw = Double(b.raw)
            brightLoaded = true
        }
        if let v = try? await api.volume() {
            vol = v
            volLevel = Double(v.level)
            volLoaded = true
        }
        do {
            storage = try await api.storage()
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }

    @MainActor
    private func applyBright() async {
        do {
            let b = try await APIClient(baseURL: model.baseURL).setBrightness(raw: Int(brightRaw))
            bright = b
            brightRaw = Double(b.raw)
        } catch {
            alert = AlertItem(title: "设置亮度失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func applyVolume() async {
        do {
            let v = try await APIClient(baseURL: model.baseURL).setVolume(level: Int(volLevel))
            vol = v
            volLevel = Double(v.level)
        } catch {
            alert = AlertItem(title: "设置音量失败", message: error.localizedDescription)
        }
    }

    /// 每秒从设备拉一次亮度/音量，设备端（按键/菜单）改了就同步到滑块（双向同步）。
    /// 手指正在拖动滑块时跳过对应项的覆盖，松手后 applyXxx 会写回设备。
    @MainActor
    private func syncLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { break }
            let api = APIClient(baseURL: model.baseURL)
            if !editingBright, let b = try? await api.brightness() {
                bright = b
                brightRaw = Double(b.raw)
                brightLoaded = true
            }
            if !editingVol, let v = try? await api.volume() {
                vol = v
                volLevel = Double(v.level)
                volLoaded = true
            }
        }
    }

    @MainActor
    private func doPower(_ action: String) async {
        do {
            let j = try await APIClient(baseURL: model.baseURL).postJSON("/api/power", body: ["action": action], timeout: 20)
            if !j.isOK {
                alert = AlertItem(title: "操作失败", message: j.replyText.isEmpty ? "设备返回失败" : j.replyText)
            }
        } catch {
            alert = AlertItem(title: "操作失败", message: error.localizedDescription)
        }
    }
}
