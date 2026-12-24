import Foundation
import Observation

@Observable
final class AppModel {
    var host: String
    var port: Int
    var bound: Bool

    init() {
        let d = UserDefaults.standard
        host = d.string(forKey: "deviceHost") ?? "192.168.1.22"
        let saved = d.integer(forKey: "devicePort")
        port = saved > 0 ? saved : 8080
        bound = d.bool(forKey: "deviceBound")
    }

    var baseURL: URL {
        URL(string: "http://\(host):\(port)") ?? URL(string: "http://192.168.1.22:8080")!
    }

    func bind(host h: String, port p: Int) {
        host = h
        port = p
        bound = true
        let d = UserDefaults.standard
        d.set(host, forKey: "deviceHost")
        d.set(port, forKey: "devicePort")
        d.set(true, forKey: "deviceBound")
    }

    func unbind() {
        bound = false
        UserDefaults.standard.set(false, forKey: "deviceBound")
    }

    /// 处理扫码打开的深链：hhctl://bind?host=192.168.1.22&port=8080
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "hhctl" else { return }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = comps.queryItems ?? []
        guard let h = items.first(where: { $0.name == "host" })?.value, !h.isEmpty else { return }
        let p = Int(items.first(where: { $0.name == "port" })?.value ?? "") ?? 8080
        bind(host: h, port: p)
    }
}

@Observable
final class DeviceStore {
    var status: DeviceStatus?
    var error: String?
    var loading = false

    @MainActor
    func refresh(baseURL: URL) async {
        loading = true
        defer { loading = false }
        do {
            let j = try await APIClient(baseURL: baseURL).getJSON("/api/status", timeout: 12)
            status = DeviceStatus(j)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
