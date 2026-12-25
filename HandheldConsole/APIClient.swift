import Foundation

struct APIError: LocalizedError {
    enum Kind {
        case fingerprintMismatch
        case connection
        case invalidKey
        case http
        case server
        case protocolError
        case invalidAddress
    }

    let message: String
    let kind: Kind

    init(message: String, kind: Kind = .server) {
        self.message = message
        self.kind = kind
    }

    var errorDescription: String? { message }

    /// 供弹窗标题使用的简短分类：指纹不匹配 / 连接失败 / 密钥错误 / …
    var title: String {
        switch kind {
        case .fingerprintMismatch: return "指纹不匹配"
        case .connection: return "连接失败"
        case .invalidKey: return "密钥错误"
        case .http: return "请求失败"
        case .server: return "设备返回错误"
        case .protocolError: return "响应格式错误"
        case .invalidAddress: return "地址无效"
        }
    }
}

struct APIClient {
    let baseURL: URL
    let key: String

    /// v1.3：只能以「https://host:8443」构造；HTTPS 与端口 8443 不是可选项。
    init(host: String, key: String = "") {
        let h = TLSAuth.normalizedHost(host)
        let safeHost = TLSAuth.isValidHost(h) ? h : TLSAuth.defaultHost
        self.baseURL = TLSAuth.baseURL(host: safeHost)
        self.key = key
    }

    private func makeURL(_ path: String, query: [URLQueryItem]) throws -> URL {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError(message: "地址无效：设备地址无法解析。", kind: .invalidAddress)
        }
        comps.path = path
        if !query.isEmpty { comps.queryItems = query }
        guard let u = comps.url else {
            throw APIError(message: "地址无效：设备地址无法解析。", kind: .invalidAddress)
        }
        return u
    }

    private func send(path: String,
                      method: String,
                      body: [String: Any]?,
                      query: [URLQueryItem],
                      timeout: TimeInterval) async throws -> Data {
        // 防御性检查：v1.3 绝不发出 HTTP 明文请求
        guard baseURL.scheme?.lowercased() == "https" else {
            throw APIError(message: "地址无效：v1.3 只允许 HTTPS 连接，已拒绝明文请求。", kind: .invalidAddress)
        }

        var req = URLRequest(url: try makeURL(path, query: query))
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(key, forHTTPHeaderField: "X-Pair-Key")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        // 每个请求独立校验叶证书 DER SHA-256；没有关闭 TLS 校验、没有任何明文回退分支
        let pinDelegate = PinnedURLSessionDelegate(expectedFingerprint: TLSAuth.pinnedFingerprint)
        let session = URLSession(configuration: cfg, delegate: pinDelegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw APIError(message: "响应格式错误：没有收到 HTTP 响应。", kind: .protocolError)
            }
            if !(200..<300).contains(http.statusCode) {
                let errObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let reply = errObj?["reply"] as? String
                if http.statusCode == 401 || http.statusCode == 403 || APIClient.isKeyFailure(reply) {
                    throw APIError(message: "密钥错误：设备拒绝了配对密钥（HTTP \(http.statusCode)）。请核对掌机二维码下方的 6 位密钥，或在设置里重新填写。", kind: .invalidKey)
                }
                if let reply, !reply.isEmpty {
                    throw APIError(message: reply, kind: .server)
                }
                throw APIError(message: "请求失败：设备返回 HTTP \(http.statusCode)。", kind: .http)
            }
            return data
        } catch let e as APIError {
            throw e
        } catch {
            if pinDelegate.pinMismatch {
                let hostText = baseURL.host ?? ""
                let portText = baseURL.port.map { ":\($0)" } ?? ""
                var msg = "指纹不匹配：设备证书的 SHA-256 与 App 内置指纹不一致，已拒绝连接，且不会回退到 HTTP 明文（\(hostText)\(portText)）。"
                if let presented = pinDelegate.presentedFingerprint {
                    msg += "设备出示的指纹：\(presented)。"
                } else {
                    msg += "未能读取设备证书指纹。"
                }
                msg += "请在「设置 → 安全连接」核对固定指纹。"
                throw APIError(message: msg, kind: .fingerprintMismatch)
            }
            let detail = APIClient.describeTransportError(error)
            let hostText = baseURL.host ?? ""
            throw APIError(message: "连接失败：\(detail)。请确认设备在线，且 HTTPS 服务可访问（https://\(hostText):\(TLSAuth.webPort)）。", kind: .connection)
        }
    }

    private static func isKeyFailure(_ reply: String?) -> Bool {
        guard let reply else { return false }
        let lower = reply.lowercased()
        return reply.contains("密钥") || reply.contains("配对")
            || lower.contains("unauthorized") || lower.contains("pair key")
            || lower.contains("pair_key") || lower.contains("invalid key")
    }

    private static func describeTransportError(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .timedOut:
                return "请求超时"
            case .cannotFindHost, .dnsLookupFailed:
                return "找不到设备主机"
            case .cannotConnectToHost:
                return "无法连接设备（端口未监听或被拒绝）"
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "网络不可用或连接中断"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRequired,
                 .clientCertificateRejected:
                return "TLS 握手失败（设备证书或 HTTPS 服务异常）"
            case .appTransportSecurityRequiresSecureConnection:
                return "系统安全策略拒绝连接"
            case .cancelled:
                return "连接被取消或 TLS 握手未完成"
            default:
                return "网络错误（URLError \(u.code.rawValue)）"
            }
        }
        return error.localizedDescription
    }

    private func decodeJSON(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError(message: "响应格式错误：设备返回的不是 JSON 对象。", kind: .protocolError)
        }
        // 兼容设备以 200 + {ok:false, reply:"密钥错误…"} 返回鉴权失败的情况
        if let ok = obj["ok"] as? Bool, !ok, let reply = obj["reply"] as? String, APIClient.isKeyFailure(reply) {
            throw APIError(message: "密钥错误：设备拒绝了配对密钥。请核对掌机二维码下方的 6 位密钥，或在设置里重新填写。", kind: .invalidKey)
        }
        return obj
    }

    func getJSON(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 15) async throws -> [String: Any] {
        let data = try await send(path: path, method: "GET", body: nil, query: query, timeout: timeout)
        return try decodeJSON(data)
    }

    func postJSON(_ path: String, body: [String: Any] = [:], timeout: TimeInterval = 30) async throws -> [String: Any] {
        let data = try await send(path: path, method: "POST", body: body, query: [], timeout: timeout)
        return try decodeJSON(data)
    }

    func getData(_ path: String, timeout: TimeInterval = 25) async throws -> Data {
        try await send(path: path, method: "GET", body: nil, query: [], timeout: timeout)
    }

    // MARK: - 常用接口

    func volume() async throws -> VolumeState {
        VolumeState(try await getJSON("/api/volume"))
    }

    func setVolume(level: Int) async throws -> VolumeState {
        VolumeState(try await postJSON("/api/volume", body: ["action": "set", "level": level], timeout: 15))
    }

    func brightness() async throws -> BrightState {
        BrightState(try await getJSON("/api/brightness"))
    }

    func setBrightness(raw: Int) async throws -> BrightState {
        BrightState(try await postJSON("/api/brightness", body: ["value": raw], timeout: 15))
    }

    func storage() async throws -> StorageInfo {
        StorageInfo(try await getJSON("/api/storage", timeout: 15))
    }

    func exec(_ command: String, timeout: Int) async throws -> ExecResult {
        let j = try await postJSON("/api/exec",
                                   body: ["command": command, "timeout": timeout],
                                   timeout: TimeInterval(timeout + 20))
        return ExecResult(j)
    }

    func wifiStatus() async throws -> WifiStatus {
        let j = try await getJSON("/api/wifi/status", timeout: 15)
        guard j.isOK else {
            throw APIError(message: j.replyText.isEmpty ? "读取 WiFi 状态失败" : j.replyText)
        }
        return WifiStatus(jDict(j["wifi"]))
    }

    func wifiScan() async throws -> [WifiNetwork] {
        let j = try await getJSON("/api/wifi/scan",
                                  query: [URLQueryItem(name: "timeout", value: "20")],
                                  timeout: 42)
        guard j.isOK else {
            throw APIError(message: j.replyText.isEmpty ? "WiFi 扫描失败" : j.replyText)
        }
        return jDicts(j["networks"]).map { WifiNetwork($0) }
    }

    func btStatus() async throws -> BtStatus {
        let j = try await getJSON("/api/bt/status", timeout: 15)
        guard j.isOK else {
            throw APIError(message: j.replyText.isEmpty ? "读取蓝牙状态失败" : j.replyText)
        }
        return BtStatus(jDict(j["bt"]))
    }

    func btScan() async throws -> [BtDevice] {
        let j = try await getJSON("/api/bt/scan",
                                  query: [URLQueryItem(name: "seconds", value: "8")],
                                  timeout: 30)
        guard j.isOK else {
            throw APIError(message: j.replyText.isEmpty ? "蓝牙扫描失败" : j.replyText)
        }
        return jDicts(j["devices"]).map { BtDevice($0) }
    }

    // MARK: - 掌机服务开关（v1.3.1）

    /// POST /api/services，body `{"key": <ServiceKey.rawValue>, "on": Bool}`；仍走 HTTPS 8443 + 固定证书指纹。
    /// 返回设备原始 JSON（含 ok / reply / services）；业务失败由调用方按 ok 处理并 toast reply。
    func setService(key: String, on: Bool) async throws -> [String: Any] {
        try await postJSON("/api/services", body: ["key": key, "on": on], timeout: 12)
    }
}
