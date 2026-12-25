import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var host = ""
    @State private var key = ""
    @State private var alert: AlertItem?
    @State private var testing = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Card(title: "设备连接", systemImage: "link") {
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
                        HStack(spacing: 8) {
                            ActionButton(title: "保存并重连", systemImage: "checkmark") { apply() }
                            GhostButton(title: testing ? "测试中…" : "测试连接", systemImage: "antenna.radiowaves.left.and.right", disabled: testing) {
                                Task { await test() }
                            }
                        }
                        GhostButton(title: "解除绑定", systemImage: "link.badge.plus", tint: .red) {
                            model.unbind()
                        }
                        Text("也可以再次扫描掌机菜单里的二维码重新绑定。v1.3 起只通过 HTTPS 8443 连接；二维码或旧设置里的 8080 端口会被忽略，不会使用 HTTP 明文。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Card(title: "安全连接（TLS 固定指纹）", systemImage: "lock.shield") {
                        KeyValueRow(key: "传输", value: "HTTPS · 端口 8443（强制）")
                        KeyValueRow(key: "证书校验", value: "叶证书 DER 的 SHA-256 必须匹配")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("设备证书指纹（SHA-256）")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(TLSPinning.pinnedFingerprint)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Text("App 只信任这张设备自签证书。每次 HTTPS 握手都会校验指纹；指纹不一致或握手失败会直接报错并拒绝连接，绝不回退到 HTTP 明文。若提示「指纹不匹配」，可与设备端证书（自签证书）的 SHA-256 指纹核对上方固定值。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Card(title: "关于", systemImage: "info.circle") {
                        KeyValueRow(key: "应用", value: "设备控制台")
                        KeyValueRow(key: "版本", value: version)
                        KeyValueRow(key: "平台", value: "iOS 17+ · SwiftUI")
                        KeyValueRow(key: "当前设备", value: "\(model.host):\(model.port)")
                        KeyValueRow(key: "连接方式", value: "HTTPS 8443 · 固定证书指纹")
                        KeyValueRow(key: "配对密钥", value: model.pairKey.isEmpty ? "未设置" : model.pairKey)
                        Text("本 App 通过局域网 HTTPS 接口连接掌机上的控制服务（webd，端口 8443），并强制校验设备证书 SHA-256 指纹。构建产物为未签名 ipa，可使用 Sideloadly / AltStore 自签安装。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Card(title: "扫码绑定说明", systemImage: "qrcode.viewfinder") {
                        Text("在掌机上按 M 键打开菜单，用相机扫描左侧二维码：\n1. 二维码内容形如 hhctl://bind?host=<设备IP>&port=8080&key=<密钥>（旧版二维码可能仍带 8080，v1.3 客户端会忽略这个 port 字段）\n2. 系统会打开本 App 并自动完成绑定（只取地址与密钥；端口固定为 HTTPS 8443）\n3. 绑定后进入主界面，可随时在「设置」里解绑或改地址")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                host = model.host
                key = model.pairKey
            }
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private func apply() {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard TLSAuth.isValidHost(h) else {
            alert = AlertItem(title: "地址无效", message: "请检查设备地址（IP 或主机名）。端口固定为 HTTPS 8443，无需填写。")
            return
        }
        guard !k.isEmpty else {
            alert = AlertItem(title: "密钥为空", message: "请填写掌机屏幕二维码下方的 6 位配对密钥。")
            return
        }
        model.bind(host: h, key: k)
        alert = AlertItem(title: "已保存", message: "已绑定 \(TLSAuth.normalizedHost(h)):\(TLSAuth.webPort)（HTTPS，强制校验设备证书指纹）")
    }

    @MainActor
    private func test() async {
        testing = true
        defer { testing = false }
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard TLSAuth.isValidHost(h) else {
            alert = AlertItem(title: "地址无效", message: "请检查设备地址（IP 或主机名）。端口固定为 HTTPS 8443，无需填写。")
            return
        }
        guard !k.isEmpty else {
            alert = AlertItem(title: "密钥为空", message: "请填写掌机屏幕二维码下方的 6 位配对密钥。")
            return
        }
        let api = APIClient(host: h, key: k)
        do {
            let j = try await api.getJSON("/api/status", timeout: 12)
            store.status = DeviceStatus(j)
            store.error = nil
            alert = AlertItem(title: "连接成功", message: "已通过 HTTPS 8443 连接 \(TLSAuth.normalizedHost(h))，设备证书指纹校验通过。")
        } catch let e as APIError {
            alert = AlertItem(title: e.title, message: e.message)
        } catch {
            alert = AlertItem(title: "连接失败", message: "连接失败：\(error.localizedDescription)")
        }
    }
}
