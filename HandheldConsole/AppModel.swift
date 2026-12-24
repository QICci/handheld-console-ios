import Foundation
import Observation

@Observable
final class AppModel {
    var host: String
    var port: Int
    /// wifid 的 TCP 行 JSON 端口（v2 会话/输入/HID；默认 8765）
    var wifidPort: Int
    var pairKey: String
    var bound: Bool

    // MARK: 可选 TLS（自签证书指纹固定，按 host 持久化）

    /// 当前 host 已固定的设备证书 DER SHA-256（小写 hex）；nil = 未发现/未固定 TLS 指纹
    private(set) var tlsFingerprint: String?
    /// 设备是否声明 TLS 已启用（wifid `tls` 命令或 /api/status 的 tls 对象）
    private(set) var tlsEnabled: Bool
    /// 明文探测到的、与已固定指纹不一致的新指纹；不自动信任，等用户在设置页确认
    private(set) var tlsCandidateFingerprint: String?
    /// 当前 host 的 TLS 端口（设备声明优先，默认 8766 / 8443）
    private(set) var tlsWifidPort: Int
    private(set) var tlsWebPort: Int

    private static let defaultTLSWifidPort = 8766
    private static let defaultTLSWebPort = 8443

    init() {
        let d = UserDefaults.standard
        let initialHost = d.string(forKey: "deviceHost") ?? "192.168.1.22"
        host = initialHost
        let saved = d.integer(forKey: "devicePort")
        port = saved > 0 ? saved : 8080
        let savedWifid = d.integer(forKey: "deviceWifidPort")
        wifidPort = savedWifid > 0 ? savedWifid : 8765
        pairKey = d.string(forKey: "devicePairKey") ?? ""
        bound = d.bool(forKey: "deviceBound")
        let fp = AppModel.storedFingerprint(initialHost, defaults: d)
        tlsFingerprint = fp
        tlsEnabled = AppModel.storedEnabled(initialHost, hasFingerprint: fp != nil, defaults: d)
        tlsCandidateFingerprint = nil
        tlsWifidPort = AppModel.storedPort(AppModel.wifidPortKey(initialHost), fallback: AppModel.defaultTLSWifidPort, defaults: d)
        tlsWebPort = AppModel.storedPort(AppModel.webPortKey(initialHost), fallback: AppModel.defaultTLSWebPort, defaults: d)
    }

    // MARK: TLS 持久化键（按 host）

    private static func normalizedHost(_ h: String) -> String {
        h.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func fpKey(_ h: String) -> String { "tls.fp.\(normalizedHost(h))" }
    private static func enabledKey(_ h: String) -> String { "tls.enabled.\(normalizedHost(h))" }
    private static func wifidPortKey(_ h: String) -> String { "tls.wifidPort.\(normalizedHost(h))" }
    private static func webPortKey(_ h: String) -> String { "tls.webPort.\(normalizedHost(h))" }

    private static func storedFingerprint(_ h: String, defaults: UserDefaults = .standard) -> String? {
        guard let raw = defaults.string(forKey: fpKey(h)), let fp = TLSPinning.normalizedFingerprint(raw) else { return nil }
        return fp
    }

    private static func storedEnabled(_ h: String, hasFingerprint: Bool, defaults: UserDefaults = .standard) -> Bool {
        guard hasFingerprint else { return false }
        if let v = defaults.object(forKey: enabledKey(h)) as? Bool { return v }
        return true
    }

    private static func storedPort(_ key: String, fallback: Int, defaults: UserDefaults = .standard) -> Int {
        let v = defaults.integer(forKey: key)
        return (v > 0 && v < 65536) ? v : fallback
    }

    private func loadTLSState() {
        let d = UserDefaults.standard
        let fp = AppModel.storedFingerprint(host, defaults: d)
        tlsFingerprint = fp
        tlsEnabled = AppModel.storedEnabled(host, hasFingerprint: fp != nil, defaults: d)
        tlsCandidateFingerprint = nil
        tlsWifidPort = AppModel.storedPort(AppModel.wifidPortKey(host), fallback: AppModel.defaultTLSWifidPort, defaults: d)
        tlsWebPort = AppModel.storedPort(AppModel.webPortKey(host), fallback: AppModel.defaultTLSWebPort, defaults: d)
    }

    // MARK: 地址与客户端

    /// 明文 HTTP 基址（保留 v1/v2 语义）
    var baseURL: URL {
        URL(string: "http://\(host):\(port)") ?? URL(string: "http://192.168.1.22:8080")!
    }

    /// 是否应该优先 TLS：设备声明启用 + 已有固定指纹
    var tlsReady: Bool { tlsEnabled && tlsFingerprint != nil }

    /// 设置页展示的加密状态
    var tlsStatusSummary: String {
        guard tlsFingerprint != nil else { return "明文（未固定证书指纹）" }
        if tlsCandidateFingerprint != nil { return "发现新指纹，待确认" }
        return tlsEnabled ? "TLS 已启用（优先加密，失败回退明文）" : "设备声明 TLS 未启用（当前明文）"
    }

    /// 带配对密钥的客户端（所有接口调用都走它）。已固定指纹时优先 HTTPS 8443，网络失败回退明文 HTTP。
    var client: APIClient { apiClient() }

    /// 构造指定目标（默认当前设备）的 APIClient；Settings 的“测试连接”也可用未保存的 host/port/key。
    func apiClient(host h: String? = nil, port p: Int? = nil, key k: String? = nil) -> APIClient {
        let targetHost = (h ?? host).trimmingCharacters(in: .whitespacesAndNewlines)
        let plainPort = p ?? port
        let targetKey = k ?? pairKey
        let plain = URL(string: "http://\(targetHost):\(plainPort)") ?? URL(string: "http://192.168.1.22:8080")!
        guard let fp = pinnedFingerprint(forHost: targetHost),
              isTLSEnabled(forHost: targetHost),
              let secure = URL(string: "https://\(targetHost):\(secureWebPort(forHost: targetHost))") else {
            return APIClient(baseURL: plain, key: targetKey)
        }
        return APIClient(baseURL: secure, key: targetKey, tlsFingerprint: fp, fallbackBaseURL: plain)
    }

    /// 给 wifid 调用方的客户端：已固定指纹时优先 TLS 8766，失败（非指纹不匹配）回退明文 wifidPort。
    func wifiClient() -> WifiClient {
        if tlsEnabled, let fp = tlsFingerprint {
            return WifiClient(host: host, port: wifidPort, key: pairKey, tls: TLSPinConfig(port: tlsWifidPort, fingerprint: fp))
        }
        return WifiClient(host: host, port: wifidPort, key: pairKey)
    }

    private func pinnedFingerprint(forHost h: String) -> String? {
        if AppModel.normalizedHost(h) == AppModel.normalizedHost(host) { return tlsFingerprint }
        return AppModel.storedFingerprint(h)
    }

    private func isTLSEnabled(forHost h: String) -> Bool {
        if AppModel.normalizedHost(h) == AppModel.normalizedHost(host) { return tlsEnabled }
        return AppModel.storedEnabled(h, hasFingerprint: AppModel.storedFingerprint(h) != nil)
    }

    private func secureWebPort(forHost h: String) -> Int {
        if AppModel.normalizedHost(h) == AppModel.normalizedHost(host) { return tlsWebPort }
        return AppModel.storedPort(AppModel.webPortKey(h), fallback: AppModel.defaultTLSWebPort)
    }

    // MARK: 设备端 TLS 发现（TOFU：首次信任）

    /// 明文探测设备 TLS 能力与证书指纹：优先 wifid `tls` 命令，其次 /api/status 的 tls 对象。
    /// 首次发现 → 固定指纹；与已固定指纹一致 → 刷新端口/状态；不一致 → 仅记录候选，不覆盖旧指纹。
    @MainActor
    func probeTLS() async {
        let h = host
        let wp = wifidPort
        let p = port
        let k = pairKey
        var found: TLSAdvertisement?
        // 1) wifid 明文 `tls` 命令（旧固件返回 ERR 未知命令 → 当作无 TLS，继续尝试 status）
        do {
            let j = try await WifiClient(host: h, port: wp, key: k).call("tls", [:], timeout: 4)
            found = TLSAdvertisement.from(wifidReply: j)
        } catch {
            found = nil
        }
        // 2) 回退：webd /api/status 的 tls 对象（这一步故意走明文，仅用于发现/TOFU）
        if found == nil, let plainURL = URL(string: "http://\(h):\(p)") {
            let plain = APIClient(baseURL: plainURL, key: k)
            if let j = try? await plain.getJSON("/api/status", timeout: 6) {
                found = TLSAdvertisement.from(status: j)
            }
        }
        // 探测期间切换了设备/绑定 → 丢弃结果
        guard AppModel.normalizedHost(host) == AppModel.normalizedHost(h) else { return }
        if let ad = found { applyTLSAdvertisement(ad) }
    }

    private func applyTLSAdvertisement(_ ad: TLSAdvertisement) {
        let d = UserDefaults.standard
        let h = host
        if !ad.enabled {
            tlsEnabled = false
            tlsCandidateFingerprint = nil
            d.set(false, forKey: AppModel.enabledKey(h))
            return
        }
        guard let fp = ad.fingerprint else { return }
        if let wp = ad.wifidPort, wp > 0, wp < 65536 {
            tlsWifidPort = wp
            d.set(wp, forKey: AppModel.wifidPortKey(h))
        }
        if let hp = ad.webPort, hp > 0, hp < 65536 {
            tlsWebPort = hp
            d.set(hp, forKey: AppModel.webPortKey(h))
        }
        if let current = tlsFingerprint {
            if current == fp {
                tlsEnabled = true
                tlsCandidateFingerprint = nil
                d.set(true, forKey: AppModel.enabledKey(h))
            } else {
                // 不静默覆盖已固定指纹：明文通道可能被篡改，交给用户确认
                tlsCandidateFingerprint = fp
            }
        } else {
            tlsFingerprint = fp
            tlsEnabled = true
            tlsCandidateFingerprint = nil
            d.set(fp, forKey: AppModel.fpKey(h))
            d.set(true, forKey: AppModel.enabledKey(h))
        }
    }

    /// 用户确认设备确实重新生成了证书：信任候选指纹并替换旧的固定指纹
    @MainActor
    func trustCandidateFingerprint() {
        guard let fp = tlsCandidateFingerprint else { return }
        let d = UserDefaults.standard
        tlsFingerprint = fp
        tlsEnabled = true
        tlsCandidateFingerprint = nil
        d.set(fp, forKey: AppModel.fpKey(host))
        d.set(true, forKey: AppModel.enabledKey(host))
    }

    /// 清除当前 host 的固定指纹，回到明文模式（之后可手动“重新检测 TLS”重新固定）
    @MainActor
    func clearTLSFingerprint() {
        let d = UserDefaults.standard
        d.removeObject(forKey: AppModel.fpKey(host))
        d.removeObject(forKey: AppModel.enabledKey(host))
        tlsFingerprint = nil
        tlsEnabled = false
        tlsCandidateFingerprint = nil
    }

    // MARK: 绑定

    /// wifidPort 传 0（默认）表示保持当前/默认 8765，仅深链显式给出 wifid 参数时覆盖。
    func bind(host h: String, port p: Int, key k: String, wifidPort wp: Int = 0) {
        host = h
        port = p
        if wp > 0 { wifidPort = wp } else if wifidPort <= 0 { wifidPort = 8765 }
        pairKey = k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        bound = true
        let d = UserDefaults.standard
        d.set(host, forKey: "deviceHost")
        d.set(port, forKey: "devicePort")
        d.set(wifidPort, forKey: "deviceWifidPort")
        d.set(pairKey, forKey: "devicePairKey")
        d.set(true, forKey: "deviceBound")
        loadTLSState()
    }

    func unbind() {
        bound = false
        UserDefaults.standard.set(false, forKey: "deviceBound")
    }

    /// 处理扫码打开的深链：hhctl://bind?host=192.168.1.22&port=8080&key=ABC234
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "hhctl" else { return }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = comps.queryItems ?? []
        guard let h = items.first(where: { $0.name == "host" })?.value, !h.isEmpty else { return }
        let p = Int(items.first(where: { $0.name == "port" })?.value ?? "") ?? 8080
        let k = items.first(where: { $0.name == "key" })?.value ?? ""
        let wp = Int(items.first(where: { $0.name == "wifid" })?.value ?? "") ?? 0
        bind(host: h, port: p, key: k.isEmpty ? pairKey : k, wifidPort: wp)
    }
}

@Observable
final class DeviceStore {
    var status: DeviceStatus?
    var error: String?
    var loading = false

    @MainActor
    func refresh(client: APIClient) async {
        loading = true
        defer { loading = false }
        do {
            let j = try await client.getJSON("/api/status", timeout: 12)
            status = DeviceStatus(j)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
