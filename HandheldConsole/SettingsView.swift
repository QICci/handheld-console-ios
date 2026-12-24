import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(DeviceStore.self) private var store
    @State private var host = ""
    @State private var port = ""
    @State private var wifidPort = ""
    @State private var key = ""
    @State private var alert: AlertItem?
    @State private var testing = false
    @State private var probingTLS = false
    @State private var confirmTrust = false
    @State private var confirmClear = false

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
                            TextField("8080", text: $port)
                                .textFieldStyle(.roundedBorder)
                                .keyboardType(.numberPad)
                        }
                        HStack {
                            Text("wifid 端口").font(.subheadline).frame(width: 76, alignment: .leading)
                            TextField("8765", text: $wifidPort)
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
                        HStack(spacing: 8) {
                            ActionButton(title: "保存并重连", systemImage: "checkmark") { apply() }
                            GhostButton(title: testing ? "测试中…" : "测试连接", systemImage: "antenna.radiowaves.left.and.right", disabled: testing) {
                                Task { await test() }
                            }
                        }
                        GhostButton(title: "解除绑定", systemImage: "link.badge.plus", tint: .red) {
                            model.unbind()
                        }
                        Text("也可以再次扫描掌机菜单里的二维码重新绑定。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    tlsCard

                    Card(title: "关于", systemImage: "info.circle") {
                        KeyValueRow(key: "应用", value: "设备控制台")
                        KeyValueRow(key: "版本", value: version)
                        KeyValueRow(key: "平台", value: "iOS 17+ · SwiftUI")
                        KeyValueRow(key: "当前设备", value: "\(model.host):\(model.port)")
                        KeyValueRow(key: "wifid（v2）", value: "\(model.host):\(model.wifidPort)")
                        KeyValueRow(key: "传输", value: model.tlsStatusSummary)
                        KeyValueRow(key: "配对密钥", value: model.pairKey.isEmpty ? "未设置" : model.pairKey)
                        Text("本 App 通过局域网 HTTP 接口连接掌机上的控制服务（webd，默认端口 8080）；v2 的会话/片段/HID 走 wifid 的 TCP 行 JSON 端口（默认 8765）。构建产物为未签名 ipa，可使用 Sideloadly / AltStore 自签安装。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Card(title: "扫码绑定说明", systemImage: "qrcode.viewfinder") {
                        Text("在掌机上按 M 键打开菜单，用相机扫描左侧二维码：\n1. 二维码内容是 hhctl://bind?host=<设备IP>&port=8080&key=<密钥>\n2. 系统会打开本 App 并自动完成绑定（地址、端口、密钥都会带上）\n3. 绑定后进入主界面，可随时在「设置」里解绑或改地址")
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
                port = String(model.port)
                wifidPort = String(model.wifidPort)
                key = model.pairKey
            }
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private func apply() {
        let h = host.trimmingCharacters(in: .whitespaces)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !h.isEmpty, let p = Int(port), p > 0, p < 65536 else {
            alert = AlertItem(title: "地址无效", message: "请检查设备地址和端口。")
            return
        }
        let w = Int(wifidPort.trimmingCharacters(in: .whitespaces)) ?? 8765
        guard w > 0, w < 65536 else {
            alert = AlertItem(title: "地址无效", message: "请检查 wifid 端口（默认 8765）。")
            return
        }
        guard !k.isEmpty else {
            alert = AlertItem(title: "密钥为空", message: "请填写掌机屏幕二维码下方的 6 位配对密钥。")
            return
        }
        model.bind(host: h, port: p, key: k, wifidPort: w)
        alert = AlertItem(title: "已保存", message: "已绑定 \(h):\(p)（wifid \(h):\(w)）")
    }

    // MARK: 传输加密（TLS）

    private var tlsCard: some View {
        Card(title: "传输加密（TLS）", systemImage: "lock.shield") {
            KeyValueRow(key: "状态", value: model.tlsStatusSummary,
                        valueColor: model.tlsReady ? Color.green : (model.tlsCandidateFingerprint != nil ? Color.orange : Color.gray))
            if let fp = model.tlsFingerprint {
                VStack(alignment: .leading, spacing: 3) {
                    Text("已固定证书指纹（SHA-256）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(SettingsView.groupedHex(fp))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                KeyValueRow(key: "TLS 端口", value: "wifid \(model.tlsWifidPort) · web \(model.tlsWebPort)")
            } else {
                Text("尚未固定证书指纹：当前全部走明文。检测到设备支持 TLS 后会自动固定指纹并优先加密（首次信任）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let cand = model.tlsCandidateFingerprint {
                VStack(alignment: .leading, spacing: 3) {
                    Text("发现与已固定指纹不一致的新证书（未信任，不会覆盖旧指纹）")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(SettingsView.groupedHex(cand))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ActionButton(title: "信任新指纹…", systemImage: "checkmark.shield.fill", tint: .orange) {
                    confirmTrust = true
                }
                .confirmationDialog("信任新的证书指纹？", isPresented: $confirmTrust, titleVisibility: .visible) {
                    Button("信任并覆盖已固定指纹", role: .destructive) {
                        model.trustCandidateFingerprint()
                    }
                    Button("取消", role: .cancel) { }
                } message: {
                    Text("仅在确认这是你的设备重新生成证书后才继续。明文通道可能被篡改，信任错误指纹会让中间人攻击得逞。")
                }
            }
            HStack(spacing: 8) {
                GhostButton(title: probingTLS ? "检测中…" : "重新检测 TLS", systemImage: "arrow.clockwise", disabled: probingTLS) {
                    Task { await probe() }
                }
                if model.tlsFingerprint != nil {
                    GhostButton(title: "清除固定指纹", systemImage: "trash", tint: .red) {
                        confirmClear = true
                    }
                    .confirmationDialog("清除已固定的证书指纹？", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("清除并回到明文", role: .destructive) {
                            model.clearTLSFingerprint()
                        }
                        Button("取消", role: .cancel) { }
                    } message: {
                        Text("清除后将回到明文连接；下次检测到 TLS 时会重新固定设备当前证书指纹。")
                    }
                }
            }
            Text("检测时先用明文向 wifid 发送 `tls` 命令，失败再读取 /api/status 的 tls 对象。首次发现自动固定设备证书的 SHA-256（TOFU）；已启用时优先 HTTPS 8443 / TLS 8766，网络不通会回退明文一次；证书指纹不匹配则拒绝连接且不回退。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @MainActor
    private func probe() async {
        guard !probingTLS else { return }
        probingTLS = true
        defer { probingTLS = false }
        await model.probeTLS()
        if model.tlsCandidateFingerprint != nil {
            alert = AlertItem(title: "发现新指纹", message: "设备证书与已固定指纹不一致。请在「传输加密（TLS）」里核对后再决定是否信任。")
        } else if model.tlsEnabled, model.tlsFingerprint != nil {
            alert = AlertItem(title: "TLS 已启用", message: "已固定设备证书指纹，优先使用加密连接。")
        } else if model.tlsFingerprint != nil {
            alert = AlertItem(title: "设备未声明 TLS", message: "设备当前声明 TLS 未启用，继续使用明文（已固定的指纹保留）。")
        } else {
            alert = AlertItem(title: "未检测到 TLS", message: "设备未提供 TLS 信息（或设备不可达），将继续使用明文。")
        }
    }

    private static func groupedHex(_ hex: String) -> String {
        var chunks: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let end = hex.index(idx, offsetBy: 16, limitedBy: hex.endIndex) ?? hex.endIndex
            chunks.append(String(hex[idx..<end]))
            idx = end
        }
        return chunks.joined(separator: " ")
    }

    @MainActor
    private func test() async {
        testing = true
        defer { testing = false }
        let h = host.trimmingCharacters(in: .whitespaces)
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !h.isEmpty, let p = Int(port) else { return }
        let api = model.apiClient(host: h, port: p, key: k)
        await store.refresh(client: api)
        if store.status != nil {
            alert = AlertItem(title: "连接成功", message: "设备 \(h):\(p) 可访问。")
        } else {
            alert = AlertItem(title: "连接失败", message: store.error ?? "无法访问设备")
        }
    }
}
