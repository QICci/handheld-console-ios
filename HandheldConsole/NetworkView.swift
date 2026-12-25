import SwiftUI

struct NetworkView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var wifi: WifiStatus?
    @State private var wifiError: String?
    @State private var networks: [WifiNetwork] = []
    @State private var scanning = false
    @State private var scanError: String?
    @State private var connecting = false
    @State private var connectNote = ""
    @State private var passwordFor: WifiNetwork?
    @State private var password = ""

    @State private var bt: BtStatus?
    @State private var btDevices: [BtDevice] = []
    @State private var btScanning = false
    @State private var btNote = ""
    @State private var alert: AlertItem?
    @State private var serviceToast: ServiceToast?
    @State private var pendingConfirmation: ServiceConfirmation?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ErrorBanner(message: store.error)
                    wifiCard
                    scanCard
                    btCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationTitle("网络")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await loadWifi()
                await loadBT()
            }
            .refreshable {
                await loadWifi()
                await loadBT()
            }
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
            .sheet(item: $passwordFor) { net in
                NavigationStack {
                    Form {
                        Section("连接到 \(net.ssid)") {
                            SecureField("WiFi 密码", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text("安全类型：\(net.security) · 信号：\(net.signal)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Section {
                            Button("连接") {
                                Task { await connect(net, password: password) }
                            }
                            .disabled(password.count < 8)
                            Button("取消", role: .cancel) { passwordFor = nil }
                        }
                        Section {
                            Text("提示：WPA 密码至少 8 位。连接过程中掌机可能短暂断网，请稍候。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .navigationTitle("WiFi 连接")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium])
            }
            .confirmationDialog(
                pendingConfirmation?.title ?? "确认操作",
                isPresented: Binding(
                    get: { pendingConfirmation != nil },
                    set: { shown in if !shown { pendingConfirmation = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingConfirmation
            ) { item in
                if item.on {
                    Button(item.confirmTitle) {
                        pendingConfirmation = nil
                        Task { await performToggle(item) }
                    }
                } else {
                    Button(item.confirmTitle, role: .destructive) {
                        pendingConfirmation = nil
                        Task { await performToggle(item) }
                    }
                }
                Button("取消", role: .cancel) {
                    pendingConfirmation = nil
                }
            } message: { item in
                Text(item.message)
            }
            .overlay(alignment: .bottom) {
                if let serviceToast {
                    ServiceToastBanner(toast: serviceToast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task(id: serviceToast?.id) {
                guard serviceToast != nil else { return }
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    serviceToast = nil
                }
            }
        }
    }

    // MARK: - WiFi 状态

    private var wifiCard: some View {
        Card(title: "掌机 WiFi", systemImage: "wifi", headerAccessory: wifiServiceAccessory) {
            if let w = wifi {
                HStack(spacing: 6) {
                    Circle().fill(w.connected ? Color.green : Color.gray).frame(width: 9, height: 9)
                    Text(w.connected ? "已连接 \(w.ssid)" : "未连接")
                        .font(.subheadline.weight(.semibold))
                }
                if w.connected {
                    KeyValueRow(key: "IP", value: w.ip)
                    KeyValueRow(key: "信号", value: w.signal.isEmpty ? "—" : w.signal)
                    KeyValueRow(key: "网关", value: w.gateway.isEmpty ? "—" : w.gateway)
                    KeyValueRow(key: "MAC", value: w.mac.isEmpty ? "—" : w.mac)
                }
                HStack(spacing: 8) {
                    GhostButton(title: "刷新", systemImage: "arrow.clockwise") { Task { await loadWifi() } }
                    GhostButton(title: "断开连接", systemImage: "wifi.slash", tint: .red, disabled: !w.connected || connecting) {
                        Task { await disconnectWifi() }
                    }
                }
            } else if let e = wifiError {
                Text(e).font(.footnote).foregroundStyle(.secondary)
            } else {
                SpinnerRow(text: "正在读取 WiFi 状态…")
            }
            if connecting {
                SpinnerRow(text: "正在连接，请稍候…")
            }
            if !connectNote.isEmpty {
                Text(connectNote).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var scanCard: some View {
        Card(title: "附近的 WiFi", systemImage: "antenna.radiowaves.left.and.right") {
            GhostButton(title: scanning ? "扫描中…" : "扫描附近 WiFi", systemImage: "magnifyingglass", disabled: scanning) {
                Task { await scanWifi() }
            }
            ErrorBanner(message: scanError)
            if networks.isEmpty && !scanning && scanError == nil {
                Text("点击上方按钮扫描周围 WiFi。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(networks) { net in
                Button {
                    if net.security.uppercased() == "OPEN" || net.security.uppercased() == "NONE" {
                        Task { await connect(net, password: "") }
                    } else {
                        password = ""
                        passwordFor = net
                    }
                } label: {
                    HStack(spacing: 8) {
                        SignalBars(signal: net.signal)
                            .frame(width: 20, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(net.ssid.isEmpty ? "(隐藏网络)" : net.ssid)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("\(net.signal) · \(net.security) · \(net.freq)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(connecting)
            }
        }
    }

    // MARK: - 蓝牙

    private var btCard: some View {
        Card(title: "蓝牙", systemImage: "dot.radiowaves.left.and.right", headerAccessory: btServiceAccessory) {
            if let b = bt {
                HStack(spacing: 6) {
                    Circle().fill(b.up ? Color.green : Color.gray).frame(width: 9, height: 9)
                    Text(b.up ? "已开启" : (b.present ? "未开启" : "无蓝牙硬件"))
                        .font(.subheadline.weight(.semibold))
                }
                KeyValueRow(key: "名称", value: b.name.isEmpty ? "—" : b.name)
                KeyValueRow(key: "MAC", value: b.mac.isEmpty ? "—" : b.mac)
                if !b.connections.isEmpty {
                    ForEach(b.connections) { c in
                        HStack {
                            Text("已连接 \(c.addr)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("断开") { Task { await btDisconnect(c.addr) } }
                                .font(.caption)
                        }
                    }
                }
                GhostButton(title: btScanning ? "扫描中…" : "扫描蓝牙设备", systemImage: "magnifyingglass", disabled: btScanning) {
                    Task { await scanBT() }
                }
                if !btNote.isEmpty {
                    Text(btNote).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(btDevices) { d in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name.isEmpty ? "(未知设备)" : d.name).font(.subheadline)
                            Text(d.addr).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("连接") { Task { await btConnect(d.addr) } }
                            .font(.caption)
                    }
                    .padding(.vertical, 4)
                }
                Text("设备端没有 BlueZ 配对能力：仅支持扫描与尝试连接（配对可能不可用）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                SpinnerRow(text: "正在读取蓝牙状态…")
            }
        }
    }

    // MARK: - 服务开关（v1.3.1）

    private var wifiServiceAccessory: AnyView {
        let raw = ServiceKey.wifi.rawValue
        let flags = store.services
        let pending = store.pendingServices
        return AnyView(
            ServiceHeaderToggle(
                title: "WiFi",
                isOn: flags?.value(for: raw) ?? false,
                isEnabled: flags != nil && pending.isEmpty,
                isPending: pending.contains(raw)
            ) { newValue in
                pendingConfirmation = ServiceConfirmation(key: .wifi, on: newValue)
            }
        )
    }

    private var btServiceAccessory: AnyView {
        let raw = ServiceKey.bt.rawValue
        let flags = store.services
        let pending = store.pendingServices
        let hasHardware = store.status?.btHW ?? false
        return AnyView(
            ServiceHeaderToggle(
                title: "蓝牙",
                isOn: flags?.value(for: raw) ?? false,
                isEnabled: flags != nil && hasHardware && pending.isEmpty,
                isPending: pending.contains(raw)
            ) { newValue in
                pendingConfirmation = ServiceConfirmation(key: .bt, on: newValue)
            }
        )
    }

    @MainActor
    private func showServiceToast(_ message: String, error: Bool = false) {
        withAnimation(.easeInOut(duration: 0.2)) {
            serviceToast = ServiceToast(message: message, isError: error)
        }
    }

    /// 确认后调用 POST /api/services：成功只用返回的 services 更新本地；失败 toast reply/错误并重新拉 /api/status。
    @MainActor
    private func performToggle(_ item: ServiceConfirmation) async {
        let outcome = await store.setService(item.key, on: item.on, client: model.client)
        switch outcome {
        case .success(let reply, let applied):
            let fallback = "\(item.key.title)已\(item.on ? "开启" : "关闭")"
            showServiceToast(reply.isEmpty ? fallback : "\(item.key.title)：\(reply)")
            if !applied {
                await store.refresh(client: model.client)
            }
        case .failure(let message):
            showServiceToast("\(item.key.title)\(item.on ? "开启" : "关闭")失败：\(message)", error: true)
            await store.refresh(client: model.client)
        }
    }

    // MARK: - 动作

    @MainActor
    private func loadWifi() async {
        wifiError = nil
        do {
            wifi = try await model.client.wifiStatus()
        } catch {
            wifiError = error.localizedDescription
        }
    }

    @MainActor
    private func scanWifi() async {
        scanning = true
        scanError = nil
        defer { scanning = false }
        do {
            networks = try await model.client.wifiScan()
        } catch {
            scanError = error.localizedDescription
        }
    }

    @MainActor
    private func connect(_ net: WifiNetwork, password pw: String) async {
        passwordFor = nil
        connecting = true
        connectNote = "正在连接 \(net.ssid)…"
        defer { connecting = false }
        do {
            let api = model.client
            let j = try await api.postJSON("/api/wifi/connect", body: ["ssid": net.ssid, "password": pw], timeout: 30)
            if !j.isOK {
                connectNote = ""
                alert = AlertItem(title: "连接失败", message: j.replyText.isEmpty ? "设备返回失败" : j.replyText)
                return
            }
            var ok = false
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let s = try? await api.wifiStatus(), s.connected, s.ssid == net.ssid {
                    wifi = s
                    ok = true
                    break
                }
            }
            connectNote = ok ? "已连接 \(net.ssid)" : "已发起连接，请稍后点「刷新」查看状态"
            await store.refresh(client: model.client)
        } catch {
            connectNote = ""
            alert = AlertItem(title: "连接失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func disconnectWifi() async {
        do {
            _ = try await model.client.postJSON("/api/wifi/disconnect", timeout: 20)
            connectNote = "已发起断开"
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await loadWifi()
        } catch {
            alert = AlertItem(title: "断开失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func loadBT() async {
        do {
            bt = try await model.client.btStatus()
        } catch {
            btNote = error.localizedDescription
        }
    }

    @MainActor
    private func scanBT() async {
        btScanning = true
        btNote = "正在扫描蓝牙设备（约 8 秒）…"
        defer { btScanning = false }
        do {
            btDevices = try await model.client.btScan()
            btNote = btDevices.isEmpty ? "未发现蓝牙设备" : "发现 \(btDevices.count) 个蓝牙设备"
        } catch {
            btNote = ""
            alert = AlertItem(title: "蓝牙扫描失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func btConnect(_ addr: String) async {
        btNote = "正在尝试连接 \(addr)…"
        do {
            let j = try await model.client.postJSON("/api/bt/connect", body: ["addr": addr], timeout: 30)
            if j.isOK {
                btNote = j.replyText.isEmpty ? "已发起连接" : j.replyText
            } else {
                alert = AlertItem(title: "蓝牙连接失败", message: j.replyText.isEmpty ? "设备返回失败" : j.replyText)
            }
            await loadBT()
        } catch {
            alert = AlertItem(title: "蓝牙连接失败", message: error.localizedDescription)
        }
    }

    @MainActor
    private func btDisconnect(_ addr: String) async {
        do {
            _ = try await model.client.postJSON("/api/bt/disconnect", body: ["addr": addr], timeout: 20)
            await loadBT()
        } catch {
            alert = AlertItem(title: "蓝牙断开失败", message: error.localizedDescription)
        }
    }
}
