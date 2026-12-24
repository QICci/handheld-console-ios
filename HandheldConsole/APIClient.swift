import Foundation

struct APIError: LocalizedError {
    let message: String
    /// true = 网络层失败（连不上 / 超时 / TLS 握手失败等），HTTPS 时可回退明文重试
    var transport: Bool = false
    /// true = TLS 证书指纹不匹配（拒绝连接，不回退明文）
    var pinMismatch: Bool = false
    var errorDescription: String? { message }
}

struct APIClient {
    let baseURL: URL
    let key: String
    /// HTTPS 时固定设备自签证书 DER SHA-256（小写 hex）
    let tlsFingerprint: String?
    /// HTTPS 失败（非指纹不匹配）时回退的明文 HTTP base URL
    let fallbackBaseURL: URL?

    init(baseURL: URL, key: String = "", tlsFingerprint: String? = nil, fallbackBaseURL: URL? = nil) {
        self.baseURL = baseURL
        self.key = key
        self.tlsFingerprint = tlsFingerprint
        self.fallbackBaseURL = fallbackBaseURL
    }

    private func makeURL(base: URL, path: String, query: [URLQueryItem]) throws -> URL {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError(message: "设备地址无效")
        }
        comps.path = path
        if !query.isEmpty { comps.queryItems = query }
        guard let u = comps.url else { throw APIError(message: "设备地址无效") }
        return u
    }

    /// 优先 TLS（带证书指纹固定）；网络层失败且不是指纹不匹配时回退一次明文 HTTP。
    private func send(path: String,
                      method: String,
                      body: [String: Any]?,
                      query: [URLQueryItem],
                      timeout: TimeInterval) async throws -> Data {
        let isHTTPS = baseURL.scheme?.lowercased() == "https"
        do {
            return try await sendOnce(base: baseURL, path: path, method: method, body: body, query: query, timeout: timeout)
        } catch let e as APIError where e.transport && isHTTPS {
            guard let fallback = fallbackBaseURL else { throw e }
            return try await sendOnce(base: fallback, path: path, method: method, body: body, query: query, timeout: timeout)
        }
    }

    private func sendOnce(base: URL,
                          path: String,
                          method: String,
                          body: [String: Any]?,
                          query: [URLQueryItem],
                          timeout: TimeInterval) async throws -> Data {
        var req = URLRequest(url: try makeURL(base: base, path: path, query: query))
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
        // 只有 HTTPS 且已固定指纹时才挂证书校验 delegate；明文请求保持原样
        let pinDelegate: TLSSessionDelegate? = (base.scheme?.lowercased() == "https" && tlsFingerprint != nil)
            ? TLSSessionDelegate(expectedFingerprint: tlsFingerprint ?? "")
            : nil
        let session: URLSession
        if let pinDelegate {
            session = URLSession(configuration: cfg, delegate: pinDelegate, delegateQueue: nil)
        } else {
            session = URLSession(configuration: cfg)
        }
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw APIError(message: "没有收到响应", transport: true)
            }
            if !(200..<300).contains(http.statusCode) {
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msg = obj["reply"] as? String, !msg.isEmpty {
                    throw APIError(message: msg)
                }
                if http.statusCode == 401 {
                    throw APIError(message: "配对密钥错误：请重新扫描掌机菜单里的二维码")
                }
                throw APIError(message: "HTTP \(http.statusCode)")
            }
            return data
        } catch let e as APIError {
            throw e
        } catch {
            if let pinDelegate, pinDelegate.pinMismatch {
                let hostText = base.host ?? ""
                let portText = base.port.map { ":\($0)" } ?? ""
                var message = "TLS 证书指纹不匹配（\(hostText)\(portText)）：设备证书与已固定指纹不一致，已拒绝连接且未回退明文。"
                if let presented = pinDelegate.presentedFingerprint { message += "设备出示的指纹：\(presented)。" }
                message += "若设备确实重新生成过证书，请在「设置 → 传输加密」里确认新指纹。"
                throw APIError(message: message, transport: false, pinMismatch: true)
            }
            throw APIError(message: error.localizedDescription, transport: true)
        }
    }

    func getJSON(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 15) async throws -> [String: Any] {
        let data = try await send(path: path, method: "GET", body: nil, query: query, timeout: timeout)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError(message: "响应格式错误")
        }
        return obj
    }

    func postJSON(_ path: String, body: [String: Any] = [:], timeout: TimeInterval = 30) async throws -> [String: Any] {
        let data = try await send(path: path, method: "POST", body: body, query: [], timeout: timeout)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError(message: "响应格式错误")
        }
        return obj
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
}
