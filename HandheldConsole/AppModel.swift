import Foundation
import Observation

@Observable
final class AppModel {
    var host: String
    var port: Int
    var pairKey: String
    var bound: Bool

    init() {
        let d = UserDefaults.standard
        host = d.string(forKey: "deviceHost") ?? "192.168.1.22"
        let saved = d.integer(forKey: "devicePort")
        port = saved > 0 ? saved : 8080
        pairKey = d.string(forKey: "devicePairKey") ?? ""
        bound = d.bool(forKey: "deviceBound")
    }

    var baseURL: URL {
        URL(string: "http://\(host):\(port)") ?? URL(string: "http://192.168.1.22:8080")!
    }

    /// 带配对密钥的客户端（所有接口调用都走它）
    var client: APIClient {
        APIClient(baseURL: baseURL, key: pairKey)
    }

    func bind(host h: String, port p: Int, key k: String) {
        host = h
        port = p
        pairKey = k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        bound = true
        let d = UserDefaults.standard
        d.set(host, forKey: "deviceHost")
        d.set(port, forKey: "devicePort")
        d.set(pairKey, forKey: "devicePairKey")
        d.set(true, forKey: "deviceBound")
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
        bind(host: h, port: p, key: k.isEmpty ? pairKey : k)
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
