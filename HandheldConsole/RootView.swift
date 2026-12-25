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
    @State private var key: String = ""

    private var canBind: Bool {
        TLSAuth.isValidHost(host)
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
                        Text("旧二维码里的 port 字段会被忽略，v1.3 固定使用 HTTPS 8443 并校验设备证书指纹。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                                Text("8443 · HTTPS（固定）")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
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

                    Text("掌机需已联网，并与手机处于同一局域网。App 只通过 HTTPS 8443 连接，并固定校验设备证书指纹。")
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
                key = model.pairKey
            }
        }
    }

    private func bind() {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard TLSAuth.isValidHost(h), !k.isEmpty else { return }
        model.bind(host: h, key: k)
    }
}

// MARK: - 主界面

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var tab = 0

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
    }
}
