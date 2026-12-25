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
    /// 掌机服务开关状态（来自 /api/status 的 services 或 POST /api/services 的返回值）。
    /// nil 表示尚未成功读取到 services（例如旧固件不支持），对应开关禁用。
    var services: ServiceFlags?
    /// 正在请求中的服务 key（原始 key，如 "wifi"）；非空时对应开关显示转圈并禁用，避免并发覆盖。
    var pendingServices: Set<String> = []
    var error: String?
    var loading = false
    /// 服务状态版本：POST 成功返回的 services 优先于更早发出、更晚返回的轮询结果。
    @ObservationIgnored private var serviceRevision = 0

    @MainActor
    func refresh(client: APIClient) async {
        loading = true
        defer { loading = false }
        let revisionAtStart = serviceRevision
        do {
            let j = try await client.getJSON("/api/status", timeout: 12)
            let fresh = DeviceStatus(j)
            // 若请求在途时有 POST /api/services 成功或测试连接更新，丢弃本次旧快照，避免开关回跳。
            if revisionAtStart == serviceRevision {
                status = fresh
                services = fresh.hasServices ? fresh.services : nil
                serviceRevision += 1
                error = nil
            }
        } catch {
            // 较新的服务状态已成功更新时，更早发出的失败结果不再覆盖错误提示。
            if revisionAtStart == serviceRevision {
                self.error = error.localizedDescription
            }
        }
    }

    /// 用一次成功的 /api/status（例如设置页「测试连接」）更新状态与 services。
    @MainActor
    func ingest(_ status: DeviceStatus) {
        self.status = status
        services = status.hasServices ? status.services : nil
        serviceRevision += 1
        error = nil
    }

    /// 调用 POST /api/services 并维护本地状态。始终在返回前移除 pending（超时/失败都不会卡住开关）。
    /// 返回值：成功时 reply + 是否已用响应中的 services 更新（applied=false 表示响应缺 services，调用方应 refresh）；
    /// 失败时 message 已包含设备 reply 或网络/超时/TLS 错误原因。
    @MainActor
    func setService(_ key: ServiceKey, on: Bool, client: APIClient) async -> ServiceUpdateOutcome {
        let raw = key.rawValue
        pendingServices.insert(raw)
        defer { pendingServices.remove(raw) }
        do {
            let j = try await client.setService(key: raw, on: on)
            var applied = false
            if let svc = jDict(j["services"]) {
                services = ServiceFlags(svc)
                serviceRevision += 1
                applied = true
            }
            if j.isOK {
                return .success(reply: j.replyText, applied: applied)
            }
            let reply = j.replyText
            return .failure(message: reply.isEmpty ? "设备拒绝了操作（未返回原因）" : reply)
        } catch let e as APIError {
            return .failure(message: e.message)
        } catch {
            return .failure(message: error.localizedDescription)
        }
    }
}

/// POST /api/services 的本地处理结果。
enum ServiceUpdateOutcome {
    case success(reply: String, applied: Bool)
    case failure(message: String)
}
