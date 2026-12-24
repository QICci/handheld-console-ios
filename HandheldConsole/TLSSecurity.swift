import Foundation
import CryptoKit
import Security

// MARK: - 设备自签证书的指纹固定（Certificate Pinning）
//
// 设备端 TLS 使用自签证书；App 在首次绑定/连接时通过局域网明文通道（TOFU）取得
// 证书 DER 的 SHA-256（小写十六进制），之后每次 TLS 握手都校验收到的叶证书指纹。
// 指纹不匹配时直接拒绝连接，并且**不会**回退明文，避免被诱导降级。

/// wifid 使用 TLS 时的参数：TLS 端口 + 已固定的设备证书指纹
struct TLSPinConfig: Equatable {
    let port: Int
    let fingerprint: String
}

enum TLSPinning {
    /// 把用户/设备给的指纹规整为 64 位小写 hex；非法（长度不对/含非 hex 字符）返回 nil。
    /// 容忍 `AB:CD:...`、`sha256:` 前缀与大小写。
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

    /// 叶证书指纹是否与已固定指纹一致
    static func matches(actual: String?, expected: String) -> Bool {
        guard let actual, let want = normalizedFingerprint(expected) else { return false }
        return normalizedFingerprint(actual) == want
    }
}

// MARK: - URLSession 的证书指纹校验（HTTPS 8443）

/// 每个 HTTPS 请求建一个临时 session 并带上这个 delegate：
/// ServerTrust 挑战里只比对叶证书 DER SHA-256，一致才接受自签证书；不一致取消并记录 pinMismatch。
final class TLSSessionDelegate: NSObject, URLSessionDelegate {
    private let expectedFingerprint: String
    private let lock = NSLock()
    private var rejected = false
    private var presented: String?

    init(expectedFingerprint: String) {
        self.expectedFingerprint = expectedFingerprint
    }

    var pinMismatch: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rejected
    }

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
            // 指纹一致：直接使用该 trust（自签证书不在系统根里也能通过）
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

// MARK: - 设备端 TLS 声明解析（兼容 wifid `tls` 命令与 /api/status 的 tls 对象）

/// 设备端声明的 TLS 信息。字段缺失/未知一律不当作有 TLS。
struct TLSAdvertisement: Equatable {
    var enabled: Bool
    var fingerprint: String?
    var wifidPort: Int?
    var webPort: Int?

    /// 宽松解析：fp / fingerprint / cert_fp / cert_sha256；wifid_port / web_port。
    static func parse(_ raw: [String: Any]) -> TLSAdvertisement? {
        let enabledFlag = jBool(raw["enabled"])
        var fp: String?
        for key in ["fp", "fingerprint", "cert_fp", "cert_sha256", "sha256"] {
            if let s = raw[key] as? String, let norm = TLSPinning.normalizedFingerprint(s) {
                fp = norm
                break
            }
        }
        // 既没有 enabled 也没有合法指纹 → 未知/旧固件，当作无 TLS
        guard enabledFlag != nil || fp != nil else { return nil }
        let enabled = enabledFlag ?? (fp != nil)
        if !enabled { return TLSAdvertisement(enabled: false, fingerprint: fp, wifidPort: jInt(raw["wifid_port"]), webPort: jInt(raw["web_port"])) }
        guard fp != nil else { return nil }
        return TLSAdvertisement(enabled: true, fingerprint: fp, wifidPort: jInt(raw["wifid_port"]), webPort: jInt(raw["web_port"]))
    }

    /// wifid 明文 `tls` 命令回复：{ok:true, reply:"TLS", wifid_port:8766, web_port:8443, fp:"<hex>"}
    /// TLS 未启用时设备实际回 {ok:false, reply:"ERR TLS 未启用", wifid_port, web_port, fp:""}，同样解析为 enabled:false。
    static func from(wifidReply j: [String: Any]) -> TLSAdvertisement? {
        if j.isOK {
            if let nested = jDict(j["tls"]) { return parse(nested) }
            return parse(j)
        }
        // 新固件的“TLS 未启用”回复带端口/fp 字段；旧固件的 ERR 未知命令没有任何 TLS 字段 → nil
        guard jInt(j["wifid_port"]) != nil || jInt(j["web_port"]) != nil || j["fp"] != nil else { return nil }
        if let ad = parse(j) { return ad }
        return TLSAdvertisement(enabled: false, fingerprint: nil,
                                wifidPort: jInt(j["wifid_port"]), webPort: jInt(j["web_port"]))
    }

    /// /api/status 里的 `tls` 对象：{enabled:true, wifid_port:8766, web_port:8443, fp:"<hex>"}
    static func from(status j: [String: Any]) -> TLSAdvertisement? {
        guard let nested = jDict(j["tls"]) else { return nil }
        return parse(nested)
    }
}
