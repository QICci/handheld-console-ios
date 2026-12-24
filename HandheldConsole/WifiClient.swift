import Foundation
import Network
import Security

/// wifid 行 JSON 协议的独立客户端（默认 TCP 8765；配置 TLSPinConfig 时优先 TLS 8766）。
/// wifid 一条连接上串行处理命令：长任务（type / wait 模式 snippet_send）会阻塞同一连接上的后续请求，
/// 所以这里每个请求用一条短连接：建立 → 写一行 JSON → 读一行 JSON → 关闭。
/// 这样心跳、HID 鼠标与长文本输入可以并发，互不阻塞。
struct WifiError: LocalizedError {
    let message: String
    var code: String? = nil
    /// true = 连接/发送/读取阶段失败（上层可回退 webd HTTP）；false = 设备已回复（业务/解析错误）
    var transport: Bool = false
    /// true = TLS 证书指纹不匹配：拒绝连接，且绝不回退明文
    var pinMismatch: Bool = false
    /// true = 失败发生在请求正文发给设备之前（此时回退明文重试是安全的）
    var beforeSend: Bool = false
    var errorDescription: String? { message }
}

final class WifiClient {
    let host: String
    let port: Int
    let key: String
    /// 有值时优先连 TLS 端口并固定证书指纹；连接/握手失败（非指纹不匹配）时回退明文 port
    let tls: TLSPinConfig?

    init(host: String, port: Int, key: String, tls: TLSPinConfig? = nil) {
        self.host = host
        self.port = port
        self.key = key
        self.tls = tls
    }

    /// 发送一条命令（自动补 cmd / key），返回设备回复的原始字典。
    func call(_ cmd: String, _ fields: [String: Any] = [:], timeout: TimeInterval = 12) async throws -> [String: Any] {
        var req = fields
        req["cmd"] = cmd
        if !key.isEmpty { req["key"] = key }
        let payload: Data
        do {
            payload = try JSONSerialization.data(withJSONObject: req, options: [])
        } catch {
            throw WifiError(message: "请求编码失败", transport: false)
        }

        if let tls {
            do {
                let line = try await WifiLineRequest(host: host, port: tls.port, payload: payload, timeout: timeout, tlsExpectedFingerprint: tls.fingerprint).run()
                return try decode(line)
            } catch let e as WifiError where e.pinMismatch {
                // 证书指纹不匹配：拒绝连接且不回退明文（防降级）
                throw e
            } catch let e as WifiError where e.transport && e.beforeSend {
                // TLS 端口未监听 / 握手失败 / 连接超时：回退明文端口（旧固件或关闭 TLS 时仍可用）
                _ = e
            } catch {
                throw error
            }
        }

        let line = try await WifiLineRequest(host: host, port: port, payload: payload, timeout: timeout, tlsExpectedFingerprint: nil).run()
        return try decode(line)
    }

    private func decode(_ line: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw WifiError(message: "设备响应无法解析", transport: false)
        }
        return obj
    }
}

/// 一次请求一行回复的 TCP（或 TLS）短连接。
private final class WifiLineRequest {
    private let host: String
    private let port: Int
    private let payload: Data
    private let timeout: TimeInterval
    /// nil = 明文 TCP；非 nil = 在该端口上做 TLS 并固定设备证书 DER SHA-256
    private let tlsExpectedFingerprint: String?

    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<Data, Error>?
    private var connection: NWConnection?
    private var buffer = Data()
    /// 请求正文已成功交给传输层（在这之前失败回退明文不会重复执行命令）
    private var payloadSent = false
    /// TLS 校验块报告了指纹不匹配
    private var tlsRejected = false
    private var tlsPresentedFingerprint: String?

    init(host: String, port: Int, payload: Data, timeout: TimeInterval, tlsExpectedFingerprint: String?) {
        self.host = host
        self.port = port
        self.payload = payload
        self.timeout = timeout
        self.tlsExpectedFingerprint = tlsExpectedFingerprint
    }

    /// self 在整个 await 期间由 async 栈帧持有，闭包里用 [weak self] 即可。
    func run() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            lock.lock()
            continuation = cont
            lock.unlock()

            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
                finish(.failure(WifiError(message: "端口无效：\(port)", transport: true, beforeSend: true)))
                return
            }

            let params: NWParameters
            if let expected = tlsExpectedFingerprint {
                let tlsOptions = NWProtocolTLS.Options()
                sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
                sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { [weak self] _, secTrust, complete in
                    // 自签证书：不走系统根证书校验，改为比对叶证书 DER 的 SHA-256
                    let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
                    let actual = TLSPinning.leafFingerprint(of: trust)
                    let ok = TLSPinning.matches(actual: actual, expected: expected)
                    self?.noteTLSVerification(accepted: ok, actual: actual)
                    complete(ok)
                }, DispatchQueue.global(qos: .userInitiated))
                params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
            } else {
                params = .tcp
            }

            let c = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
            lock.lock()
            connection = c
            lock.unlock()
            c.stateUpdateHandler = { [weak self] state in
                self?.handle(state: state)
            }
            c.start(queue: DispatchQueue.global(qos: .userInitiated))
            let timeoutSeconds: TimeInterval = max(1, timeout)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                guard let self else { return }
                self.finish(.failure(self.transportError("请求超时（\(Int(timeoutSeconds)) 秒）")))
            }
        }
    }

    // MARK: TLS 校验结果（验证块在 Network 的队列上执行）

    private func noteTLSVerification(accepted: Bool, actual: String?) {
        guard !accepted else { return }
        lock.lock()
        tlsRejected = true
        tlsPresentedFingerprint = actual
        lock.unlock()
    }

    // MARK: 错误构造

    /// 传输层错误：自动带上“是否在请求发出前失败”的标记，供 WifiClient 判断能否安全回退明文
    private func transportError(_ message: String) -> WifiError {
        lock.lock()
        let sent = payloadSent
        lock.unlock()
        return WifiError(message: message, transport: true, beforeSend: !sent)
    }

    private func pinMismatchError() -> WifiError {
        lock.lock()
        let sent = payloadSent
        let presented = tlsPresentedFingerprint
        let rejected = tlsRejected
        lock.unlock()
        guard rejected else { return transportError("无法连接 wifid（TLS \(host):\(port)）") }
        var message = "TLS 证书指纹不匹配（\(host):\(port)）：设备证书与已固定指纹不一致，已拒绝连接且未回退明文。"
        if let presented, !presented.isEmpty {
            message += "设备出示的指纹：\(presented)。"
        }
        message += "若设备确实重新生成过证书，请在「设置 → 传输加密」里确认新指纹。"
        return WifiError(message: message, transport: true, pinMismatch: true, beforeSend: !sent)
    }

    private func connectionError(_ error: NWError) -> WifiError {
        lock.lock()
        let rejected = tlsRejected
        lock.unlock()
        if rejected { return pinMismatchError() }
        let tlsHint = tlsExpectedFingerprint != nil ? "TLS 握手失败：" : ""
        return transportError("无法连接 wifid（\(host):\(port)）：\(tlsHint)\(error.localizedDescription)")
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .ready:
            // TLS 时 .ready 表示握手与证书指纹校验均已通过
            sendPayload()
        case .failed(let error):
            finish(.failure(connectionError(error)))
        case .waiting(let error):
            // 端口未监听 / 被拒时系统会一直 waiting 重试；这里快速失败，交给上层提示或回退。
            finish(.failure(connectionError(error)))
        case .cancelled:
            finish(.failure(transportError("连接已取消")))
        default:
            break
        }
    }

    private func sendPayload() {
        lock.lock()
        let c = connection
        lock.unlock()
        var data = payload
        data.append(0x0A)
        c?.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if let error {
                self.finish(.failure(self.transportError("发送失败：\(error.localizedDescription)")))
            } else {
                self.lock.lock()
                self.payloadSent = true
                self.lock.unlock()
                self.receiveMore()
            }
        })
    }

    private func receiveMore() {
        lock.lock()
        let c = connection
        lock.unlock()
        c?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lock.lock()
                self.buffer.append(data)
                let line = self.takeLineLocked()
                self.lock.unlock()
                if let line {
                    self.finish(.success(line))
                    return
                }
            }
            if let error {
                self.finish(.failure(self.transportError("读取失败：\(error.localizedDescription)")))
                return
            }
            if isComplete {
                self.finish(.failure(self.transportError("连接已关闭（未收到完整回复）")))
                return
            }
            self.receiveMore()
        }
    }

    private func takeLineLocked() -> Data? {
        guard let idx = buffer.firstIndex(of: 0x0A) else { return nil }
        let line = buffer.subdata(in: buffer.startIndex..<idx)
        buffer.removeSubrange(buffer.startIndex...idx)
        return line
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let c = connection
        connection = nil
        lock.unlock()

        c?.stateUpdateHandler = nil
        c?.cancel()
        switch result {
        case .success(let data):
            cont?.resume(returning: data)
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }
}
