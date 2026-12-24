import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.bound {
                MainView()
            } else {
                OnboardingView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.bound)
    }
}

// MARK: - 首次绑定

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var host: String = ""
    @State private var port: String = "8080"
    @State private var key: String = ""

    private var canBind: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty
            && Int(port) != nil
            && !key.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 92, height: 92)
                            .background(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.52, blue: 0.95),
                                                                   Color(red: 0.22, green: 0.78, blue: 0.72)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                            )
                        Text("设备控制台")
                            .font(.largeTitle.bold())
                        Text("在手机上远程控制 RG40XX-V 掌机")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 36)

                    Card(title: "扫码绑定", systemImage: "qrcode.viewfinder") {
                        Text("在掌机上按 M 键打开菜单，用相机扫描左侧的二维码，即可自动打开本 App 并完成绑定。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("hhctl://bind?host=192.168.1.22&port=8080&key=XXXXXX")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    Card(title: "手动填写", systemImage: "keyboard") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("设备地址").font(.subheadline).frame(width: 76, alignment: .leading)
                                TextField("192.168.1.22", text: $host)
                                    .textFieldStyle(.roundedBorder)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.numbersAndPunctuation)
                            }
                            HStack {
                                Text("端口").font(.subheadline).frame(width: 76, alignment: .leading)
                                TextField("8080", text: $port)
                                    .textFieldStyle(.roundedBorder)
                                    .keyboardType(.numberPad)
                            }
                            HStack {
                                Text("密钥").font(.subheadline).frame(width: 76, alignment: .leading)
                                TextField("二维码下方的 6 位密钥", text: $key)
                                    .textFieldStyle(.roundedBorder)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .font(.system(.body, design: .monospaced))
                            }
                        }
                        ActionButton(title: "绑定设备", systemImage: "link") {
                            bind()
                        }
                        .disabled(!canBind)
                        .opacity(canBind ? 1 : 0.5)
                    }

                    Text("掌机需已联网，并与手机处于同一局域网。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                host = model.host
                port = String(model.port)
                key = model.pairKey
            }
        }
    }

    private func bind() {
        let h = host.trimmingCharacters(in: .whitespaces)
        let p = Int(port) ?? 8080
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !h.isEmpty, !k.isEmpty else { return }
        model.bind(host: h, port: p, key: k)
    }
}

// MARK: - 主界面

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0

    /// 心跳循环的启动键：设备/密钥变化、或前后台切换都会重启它
    private var heartbeatKey: String {
        "\(model.host)|\(model.wifidPort)|\(model.pairKey)|\(model.tlsReady ? 1 : 0)|\(scenePhase == .active ? 1 : 0)"
    }

    var body: some View {
        TabView(selection: $tab) {
            ControlView()
                .tabItem { Label("控制", systemImage: "gamecontroller") }
                .tag(0)
            TerminalView()
                .tabItem { Label("终端", systemImage: "terminal") }
                .tag(1)
            NetworkView()
                .tabItem { Label("网络", systemImage: "wifi") }
                .tag(2)
            SystemView()
                .tabItem { Label("系统", systemImage: "cpu") }
                .tag(3)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .task {
            await store.refresh(client: model.client)
            _ = try? await model.client.postJSON("/api/client/bind", body: ["client": "iphone"], timeout: 6)
        }
        .task {
            // 每 5 秒刷新一次状态，并给设备端发一次“iPhone 已绑定”心跳（设备端显示 已绑定：IPHONE）
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await store.refresh(client: model.client)
                _ = try? await model.client.postJSON("/api/client/bind", body: ["client": "iphone"], timeout: 6)
            }
        }
        // v2 会话心跳：前台每 4.5 秒一次；退后台/断开停止心跳并释放所有按住的 HID 按键；回前台立即心跳+刷新
        .task(id: heartbeatKey) {
            guard scenePhase == .active else {
                await session.handleBackground(model: model)
                return
            }
            await session.runLoop(model: model)
        }
        // v3 TLS 发现：进入主界面或设备/绑定变化时，用明文探测一次设备 TLS 能力并固定证书指纹（TOFU）
        .task(id: "\(model.host)|\(model.port)|\(model.wifidPort)|\(model.pairKey)|\(model.bound ? 1 : 0)") {
            await model.probeTLS()
        }
    }
}
