import Foundation
import Network

/// wifid 行 JSON 协议的独立客户端（默认 TCP 8765）。
/// wifid 一条连接上串行处理命令：长任务（type / wait 模式 snippet_send）会阻塞同一连接上的后续请求，
/// 所以这里每个请求用一条短连接：建立 → 写一行 JSON → 读一行 JSON → 关闭。
/// 这样心跳、HID 鼠标与长文本输入可以并发，互不阻塞。
struct WifiError: LocalizedError {
    let message: String
    var code: String? = nil
    /// true = 连接/发送/读取阶段失败（上层可回退 webd HTTP）；false = 设备已回复（业务/解析错误）
    var transport: Bool = false
    var errorDescription: String? { message }
}

final class WifiClient {
    let host: String
    let port: Int
    let key: String

    init(host: String, port: Int, key: String) {
        self.host = host
        self.port = port
        self.key = key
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
        let line = try await WifiLineRequest(host: host, port: port, payload: payload, timeout: timeout).run()
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw WifiError(message: "设备响应无法解析", transport: false)
        }
        return obj
    }
}

/// 一次请求一行回复的 TCP 短连接。
private final class WifiLineRequest {
    private let host: String
    private let port: Int
    private let payload: Data
    private let timeout: TimeInterval

    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<Data, Error>?
    private var connection: NWConnection?
    private var buffer = Data()

    init(host: String, port: Int, payload: Data, timeout: TimeInterval) {
        self.host = host
        self.port = port
        self.payload = payload
        self.timeout = timeout
    }

    /// self 在整个 await 期间由 async 栈帧持有，闭包里用 [weak self] 即可。
    func run() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            lock.lock()
            continuation = cont
            lock.unlock()

            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
                finish(.failure(WifiError(message: "端口无效：\(port)", transport: true)))
                return
            }
            let c = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            lock.lock()
            connection = c
            lock.unlock()
            c.stateUpdateHandler = { [weak self] state in
                self?.handle(state: state)
            }
            c.start(queue: DispatchQueue.global(qos: .userInitiated))
            let timeoutSeconds: TimeInterval = max(1, timeout)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finish(.failure(WifiError(message: "请求超时（\(Int(timeoutSeconds)) 秒）", transport: true)))
            }
        }
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .ready:
            sendPayload()
        case .failed(let error):
            finish(.failure(WifiError(message: "无法连接 wifid（\(host):\(port)）：\(error.localizedDescription)", transport: true)))
        case .waiting(let error):
            // 端口未监听 / 被拒时系统会一直 waiting 重试；这里快速失败，交给上层提示或回退。
            finish(.failure(WifiError(message: "无法连接 wifid（\(host):\(port)）：\(error.localizedDescription)", transport: true)))
        case .cancelled:
            finish(.failure(WifiError(message: "连接已取消", transport: true)))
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
                self.finish(.failure(WifiError(message: "发送失败：\(error.localizedDescription)", transport: true)))
            } else {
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
                self.finish(.failure(WifiError(message: "读取失败：\(error.localizedDescription)", transport: true)))
                return
            }
            if isComplete {
                self.finish(.failure(WifiError(message: "连接已关闭（未收到完整回复）", transport: true)))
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
