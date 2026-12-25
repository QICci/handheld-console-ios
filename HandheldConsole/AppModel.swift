import Foundation
import Observation

@Observable
final class AppModel {
    var host: String
    /// v1.3：webd 只通过 HTTPS 8443 访问，端口固定；不再使用旧版保存的 8080。
    let port: Int = TLSAuth.webPort
    var pairKey: String
    var bound: Bool

    init() {
        let d = UserDefaults.standard
        let savedHost = d.string(forKey: "deviceHost") ?? TLSAuth.defaultHost
        let cleaned = TLSAuth.normalizedHost(savedHost)
        host = TLSAuth.isValidHost(cleaned) ? cleaned : TLSAuth.defaultHost
        pairKey = d.string(forKey: "devicePairKey") ?? ""
        bound = d.bool(forKey: "deviceBound")
        // 从 v1.2 升级时可能残留 devicePort=8080；v1.3 一律迁移为 8443，旧值不再生效。
        d.set(TLSAuth.webPort, forKey: "devicePort")
    }

    /// 固定为 https://host:8443（设备自签证书，由 APIClient 在每次握手时校验证书 SHA-256 指纹）
    var baseURL: URL {
        TLSAuth.baseURL(host: host)
    }

    /// 带配对密钥的客户端（所有接口调用都走它；强制 HTTPS + 固定指纹）
    var client: APIClient {
        APIClient(host: host, key: pairKey)
    }

    /// 绑定/手输 host 时一律规范化为纯主机名；端口固定 HTTPS 8443（忽略调用方旧的 8080）。
    func bind(host h: String, key k: String) {
        let cleaned = TLSAuth.normalizedHost(h)
        host = TLSAuth.isValidHost(cleaned) ? cleaned : TLSAuth.defaultHost
        pairKey = k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        bound = true
        let d = UserDefaults.standard
        d.set(host, forKey: "deviceHost")
        d.set(TLSAuth.webPort, forKey: "devicePort")
        d.set(pairKey, forKey: "devicePairKey")
        d.set(true, forKey: "deviceBound")
    }

    func unbind() {
        bound = false
        UserDefaults.standard.set(false, forKey: "deviceBound")
    }

    /// 处理扫码打开的深链：hhctl://bind?host=192.168.1.22&port=8080&key=ABC234
    /// v1.3：无论二维码里带的是 8080 还是 8443，都忽略 port，只取 host/key 并固定使用 HTTPS 8443。
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "hhctl" else { return }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = comps.queryItems ?? []
        guard let h = items.first(where: { $0.name == "host" })?.value, !h.isEmpty else { return }
        guard TLSAuth.isValidHost(h) else { return }
        let k = items.first(where: { $0.name == "key" })?.value ?? ""
        bind(host: h, key: k.isEmpty ? pairKey : k)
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
