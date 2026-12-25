import Foundation
import CryptoKit
import Security

// MARK: - 设备 HTTPS 固定指纹（Certificate Pinning）

/// v1.3 传输安全策略：只允许 HTTPS 8443，并且只信任固定 SHA-256 指纹的那张设备自签证书。
/// 指纹不一致或握手失败都直接报错，绝不回退到 HTTP 明文。
enum TLSAuth {
    /// 设备端 webd HTTPS（8443）叶证书 DER 的 SHA-256（小写 hex）。
    static let pinnedFingerprint = "fbba41e8665a2b90c9b8515beb628872eef7e681b46520420cebbd7096d725e4"
    /// v1.3 固定的 HTTPS 端口（设备端 webd HTTPS，同一套 /api 路由与 X-Pair-Key 鉴权）。
    static let webPort = 8443
    static let defaultHost = "192.168.1.22"

    static var defaultBaseURL: URL {
        URL(string: "https://\(defaultHost):\(webPort)")!
    }

    /// 容忍用户粘贴 `https://192.168.1.22:8443/`、`192.168.1.22:8080` 或 IPv6：
    /// 只保留主机部分（IPv6 保留方括号），端口一律由 App 固定为 8443。
    static func normalizedHost(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") {
            s = String(s[r.upperBound...])
        }
        if let cut = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<cut])
        }
        if let at = s.lastIndex(of: "@") {
            s = String(s[s.index(after: at)...])
        }
        if s.hasPrefix("[") {
            if let close = s.firstIndex(of: "]") {
                s = String(s[...close])
            }
        } else {
            let colons = s.filter { $0 == ":" }.count
            if colons == 1, let c = s.lastIndex(of: ":") {
                let tail = s[s.index(after: c)...]
                if Int(tail) != nil { s = String(s[..<c]) }
            } else if colons > 1 {
                s = "[\(s)]"
            }
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static func isValidHost(_ raw: String) -> Bool {
        let h = normalizedHost(raw)
        guard !h.isEmpty else { return false }
        guard !h.contains(where: { $0.isWhitespace || "/\\?#@".contains($0) }) else { return false }
        guard let url = URL(string: "https://\(h):\(webPort)"), let host = url.host, !host.isEmpty else { return false }
        return true
    }

    static func baseURL(host: String) -> URL {
        let h = normalizedHost(host)
        guard isValidHost(h), let url = URL(string: "https://\(h):\(webPort)") else { return defaultBaseURL }
        return url
    }
}

enum TLSPinning {
    /// 规整为 64 位小写 hex；非法返回 nil。
    static func normalizedFingerprint(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["sha256:", "sha-256:", "sha256="] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        let separators: Set<Character> = [":", " ", "-", "\t", "\n", "\r"]
        var hex = ""
        for ch in s {
            if separators.contains(ch) { continue }
            guard ch.isHexDigit else { return nil }
            hex.append(ch)
        }
        guard hex.count == 64 else { return nil }
        return hex
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 单张证书 DER 的 SHA-256（小写 hex）
    static func certificateFingerprint(_ certificate: SecCertificate) -> String {
        sha256Hex(SecCertificateCopyData(certificate) as Data)
    }

    /// 服务器证书链中叶证书的 SHA-256；取不到证书返回 nil
    static func leafFingerprint(of trust: SecTrust) -> String? {
        if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
            return certificateFingerprint(leaf)
        }
        return nil
    }

    /// 叶证书指纹是否与固定指纹一致
    static func matches(actual: String?, expected: String = TLSAuth.pinnedFingerprint) -> Bool {
        guard let actual, let want = normalizedFingerprint(expected) else { return false }
        return normalizedFingerprint(actual) == want
    }
}

// MARK: - URLSession 的 ServerTrust 校验（HTTPS 8443）

/// 每个 HTTPS 请求都建一个临时 session 并挂上本 delegate：
/// ServerTrust 挑战里只比对叶证书 DER SHA-256，一致才接受自签证书；
/// 不一致立即取消挑战并记录 pinMismatch，URLSession 不会发出 HTTP 请求。
final class PinnedURLSessionDelegate: NSObject, URLSessionDelegate {
    private let expectedFingerprint: String
    private let lock = NSLock()
    private var rejected = false
    private var presented: String?

    init(expectedFingerprint: String = TLSAuth.pinnedFingerprint) {
        self.expectedFingerprint = expectedFingerprint
    }

    /// 本次请求是否因证书指纹不符被拒绝
    var pinMismatch: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rejected
    }

    /// 设备实际出示的叶证书指纹（仅用于错误提示，方便核对）
    var presentedFingerprint: String? {
        lock.lock()
        defer { lock.unlock() }
        return presented
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let actual = TLSPinning.leafFingerprint(of: trust)
        if TLSPinning.matches(actual: actual, expected: expectedFingerprint) {
            // 指纹一致：接受这张自签证书（不依赖系统根证书，也不是关闭校验）
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            lock.lock()
            rejected = true
            presented = actual
            lock.unlock()
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
