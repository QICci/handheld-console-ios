import Foundation
import Observation

// MARK: - 会话（控制权）数据模型

struct SessionPeer: Equatable {
    var role: String
    var client: String
    var ip: String
    var last: Double

    init(_ d: [String: Any]) {
        role = jStr(d["role"])
        client = jStr(d["client"])
        ip = jStr(d["ip"])
        last = jDouble(d["last"]) ?? 0
    }
}

struct SessionYou: Equatable {
    var client: String
    var slot: String
    var role: String
    var allowedInput: Bool

    init(_ d: [String: Any]) {
        client = jStr(d["client"])
        slot = jStr(d["slot"])
        role = jStr(d["role"])
        allowedInput = jBool(d["allowed_input"]) ?? false
    }

    var isOperator: Bool { role == "operator" }
}

struct SessionSnapshot: Equatable {
    var operatorSlot: String?
    var ownerName: String
    var policy: String
    var paused: Bool
    var sessions: [String: SessionPeer]
    var you: SessionYou?
    var ttl: Double
    var updated: Double

    init(_ d: [String: Any]) {
        let op = jStr(d["operator"])
        operatorSlot = op.isEmpty ? nil : op
        ownerName = jStr(d["owner_name"])
        let p = jStr(d["policy"])
        policy = p.isEmpty ? "owner" : p
        paused = jBool(d["paused"]) ?? false
        var s: [String: SessionPeer] = [:]
        if let raw = jDict(d["sessions"]) {
            for (k, v) in raw {
                if let peer = jDict(v) { s[k] = SessionPeer(peer) }
            }
        }
        sessions = s
        you = jDict(d["you"]).map { SessionYou($0) }
        ttl = jDouble(d["ttl"]) ?? 0
        updated = jDouble(d["updated"]) ?? 0
    }

    /// 当前控制者展示名
    var operatorDisplay: String {
        if !ownerName.isEmpty { return ownerName }
        switch operatorSlot {
        case "pc": return "PC"
        case "iphone": return "iPhone"
        default: return "无（待认领）"
        }
    }

    var iAmOperator: Bool { you?.isOperator ?? false }

    var myRoleDisplay: String {
        guard let you else { return "未注册" }
        return you.isOperator ? "操作者（可发送输入）" : "观察者（不可发送）"
    }

    var policyDisplay: String {
        policy == "open" ? "开放（任意客户端可发送）" : "仅控制者"
    }
}

// MARK: - HID 状态

struct HidStatus: Equatable {
    var enabled: Bool
    var protocolName: String
    var capsLock: Bool
    var numLock: Bool
    var scrollLock: Bool
    var layout: String
    var mouseButtons: Int
    var touch: Bool
    var mode: String

    init(_ d: [String: Any]) {
        enabled = (jInt(d["enabled"]) ?? 0) != 0
        protocolName = jStr(d["protocol"])
        capsLock = (jInt(d["caps_lock"]) ?? 0) != 0
        numLock = (jInt(d["num_lock"]) ?? 0) != 0
        scrollLock = (jInt(d["scroll_lock"]) ?? 0) != 0
        let l = jStr(d["layout"]).lowercased()
        layout = l.isEmpty ? "us" : l
        mouseButtons = jInt(d["mouse_buttons"]) ?? 0
        touch = (jInt(d["touch"]) ?? 0) != 0
        mode = jStr(d["mode"])
    }

    /// 纯键盘模式（mode == "keyboard"）：没有指针/触控板能力
    var isKeyboardOnly: Bool { mode.lowercased() == "keyboard" }

    var layoutDisplay: String {
        switch layout {
        case "uk": return "UK"
        case "de": return "DE"
        default: return "US"
        }
    }

    var modeDisplay: String {
        if isKeyboardOnly { return "纯键盘" }
        switch mode.lowercased() {
        case "", "combo", "keyboard_mouse", "full": return "键盘 + 鼠标"
        default: return mode
        }
    }
}

/// 业务错误（给界面展示的中文说明）
struct InputError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// 设备回复 "ERR xxx" 去掉前缀，便于展示
func cleanReplyText(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("ERR ") { t = String(t.dropFirst(4)) }
    return t
}

/// 旧设备不认识命令：wifid 回 "ERR 未知命令 'session'"（webd 类似）
func isUnknownCommand(_ j: [String: Any]) -> Bool {
    if j.isOK { return false }
    let r = j.replyText.lowercased()
    if r.contains("未知命令") || r.contains("unknown command") || r.contains("unknown cmd") { return true }
    let code = jStr(j["code"]).lowercased()
    return code == "unknown_command" || code == "unsupported_command"
}

// MARK: - 会话 / 控制权 / 输入 / HID 发送

/// v2 客户端状态：
/// - 会话心跳（每 4.5 秒）：同步控制者/角色/策略/暂停；
/// - 控制操作：claim / takeover / release / set_policy / pause / resume / estop；
/// - 输入：type / combo / abort（wifid 优先，连不上时回退 webd HTTP；都带 client，type 带 layout）；
/// - HID：hid status / mouse / mbutton / touch / touchup / releaseall。
@Observable
final class SessionStore {
    var snapshot: SessionSnapshot?
    /// 设备端不认识 session 命令（旧固件）：UI 降级为 v1.2 行为
    var sessionUnsupported = false
    /// 设备端不认识 hid 命令
    var hidUnsupported = false
    var hidStatus: HidStatus?
    /// 最近一次控制操作/输入失败原因（成功或下一次成功操作时清空）
    var error: String?
    /// 最近一次操作结果提示
    var notice = ""
    var busy = false
    /// 最近一次心跳是否成功连上 wifid
    var reachable = true

    /// 本机客户端标识（iphone:<8位>），首次生成后持久化
    let clientId: String

    init() {
        let d = UserDefaults.standard
        if let saved = d.string(forKey: "wifidClientId"), saved.hasPrefix("iphone:"), saved.count > 7 {
            clientId = saved
        } else {
            let newId = "iphone:" + String(UUID().uuidString.prefix(8)).lowercased()
            d.set(newId, forKey: "wifidClientId")
            clientId = newId
        }
    }

    private func makeClient(_ model: AppModel) -> WifiClient {
        model.wifiClient()
    }

    // MARK: 派生状态

    var isOperator: Bool { snapshot?.iAmOperator ?? false }
    var isPaused: Bool { snapshot?.paused ?? false }
    var policy: String { snapshot?.policy ?? "owner" }
    var operatorSlot: String? { snapshot?.operatorSlot }

    /// 当前会话是否禁止本机发送输入（暂停，或本机只是观察者）
    var inputBlocked: Bool {
        guard !sessionUnsupported, let st = snapshot else { return false }
        if st.paused { return true }
        if let y = st.you, !y.allowedInput { return true }
        return false
    }

    var inputBlockedReason: String? {
        guard !sessionUnsupported, let st = snapshot else { return nil }
        if st.paused { return "已暂停，输入被锁定" }
        if let y = st.you, !y.allowedInput {
            return "当前为观察者，输入已锁定：请先申请或接管控制"
        }
        return nil
    }

    // MARK: 心跳循环（由 MainView 的 .task(id:) 驱动：退后台/离开即取消）

    @MainActor
    func runLoop(model: AppModel) async {
        while !Task.isCancelled {
            await heartbeat(model: model)
            if Task.isCancelled { break }
            if !sessionUnsupported {
                await refreshHID(model: model)
            }
            if Task.isCancelled { break }
            let nanos: UInt64 = sessionUnsupported ? 20_000_000_000 : 4_500_000_000
            do {
                try await Task.sleep(nanoseconds: nanos)
            } catch {
                break
            }
        }
    }

    @MainActor
    func heartbeat(model: AppModel) async {
        do {
            let j = try await makeClient(model).call("session", [
                "action": "heartbeat",
                "client": clientId,
                "kind": "iphone",
                "name": "iPhone"
            ], timeout: 6)
            reachable = true
            applySession(j)
        } catch {
            reachable = false
        }
    }

    /// 退后台 / 离开前台：停止心跳（由 .task(id:) 取消），并尽力释放所有保持中的按键/触控。
    @MainActor
    func handleBackground(model: AppModel) async {
        guard !hidUnsupported else { return }
        _ = await hidCall(["action": "releaseall"], model: model, timeout: 3)
    }

    @MainActor
    private func refreshHID(model: AppModel) async {
        guard !hidUnsupported else { return }
        let j = await hidCall(["action": "status"], model: model, timeout: 6)
        if j.isOK {
            hidStatus = HidStatus(j)
        }
    }

    // MARK: 会话回复处理

    @MainActor
    private func applySession(_ j: [String: Any]) {
        if isUnknownCommand(j) {
            sessionUnsupported = true
            snapshot = nil
            error = nil
            notice = ""
            return
        }
        sessionUnsupported = false
        if j["sessions"] != nil || (j["you"] != nil && j["policy"] != nil) {
            // 心跳 / 状态 / 控制操作的完整快照
            snapshot = SessionSnapshot(j)
        } else if let cur = snapshot,
                  j.keys.contains("operator") || j["paused"] != nil || j["policy"] != nil || j["you"] != nil {
            // 输入被拒时附带的局部状态：合并到现有快照
            var merged = cur
            if j.keys.contains("operator") {
                let op = jStr(j["operator"])
                merged.operatorSlot = op.isEmpty ? nil : op
            }
            if let p = j["policy"] {
                let ps = jStr(p)
                merged.policy = ps.isEmpty ? "owner" : ps
            }
            if let p = j["paused"] { merged.paused = jBool(p) ?? false }
            if let n = j["owner_name"] { merged.ownerName = jStr(n) }
            if let t = j["ttl"] { merged.ttl = jDouble(t) ?? merged.ttl }
            if let y = jDict(j["you"]) { merged.you = SessionYou(y) }
            snapshot = merged
        }
        if j.isOK { error = nil }
    }

    // MARK: 控制权操作

    @MainActor
    func perform(_ action: String, model: AppModel, extra: [String: Any] = [:]) async {
        busy = true
        defer { busy = false }
        var fields = extra
        fields["action"] = action
        fields["client"] = clientId
        do {
            let j = try await makeClient(model).call("session", fields, timeout: 8)
            reachable = true
            applySession(j)
            if j.isOK {
                notice = successNotice(action)
                return
            }
            if sessionUnsupported { return }
            let r = cleanReplyText(j.replyText)
            error = r.isEmpty ? "会话操作失败" : r
        } catch {
            reachable = false
            let reason = error.localizedDescription
            self.error = "无法连接 wifid（\(model.host):\(model.wifidPort)）：\(reason)"
        }
    }

    private func successNotice(_ action: String) -> String {
        switch action {
        case "claim": return "已申请控制"
        case "takeover": return "已接管控制"
        case "release": return "已释放控制"
        case "set_policy": return "已切换策略"
        case "pause": return "已暂停：输入已锁定"
        case "resume": return "已恢复输入"
        case "estop": return "已紧急停止：输入已锁定并释放所有按键"
        default: return "完成"
        }
    }

    // MARK: HID 原始调用

    /// 发送一条 hid 命令（自动补 client）。传输失败也以 ["ok": false, "reply": "ERR ..."] 返回。
    @MainActor
    @discardableResult
    func hidCall(_ fields: [String: Any], model: AppModel, timeout: TimeInterval = 8) async -> [String: Any] {
        var f = fields
        if f["client"] == nil { f["client"] = clientId }
        do {
            let j = try await makeClient(model).call("hid", f, timeout: timeout)
            if !j.isOK && isUnknownCommand(j) {
                hidUnsupported = true
                hidStatus = nil
            }
            return j
        } catch {
            return ["ok": false, "reply": "ERR \(error.localizedDescription)"]
        }
    }

    // MARK: 输入（type / combo / abort）

    /// 通过 wifid type 发送文字（带 client + layout）；wifid 连不上时回退 webd HTTP。
    @MainActor
    func sendType(_ text: String, layout: String, model: AppModel) async throws {
        let fields: [String: Any] = ["text": text, "client": clientId, "layout": layout]
        do {
            let j = try await makeClient(model).call("type", fields, timeout: 220)
            try checkInputReply(j, model: model)
        } catch let e as WifiError where e.transport && e.beforeSend && !e.pinMismatch {
            try await httpInput("/api/type", fields: fields, model: model, timeout: 220)
        }
    }

    /// 组合键 / 特殊键（keys 如 "f1"、"win+d"）；带 client，policy=open 或 operator 才放行。
    @MainActor
    func sendCombo(_ keys: String, model: AppModel) async throws {
        let fields: [String: Any] = ["keys": keys, "client": clientId]
        do {
            let j = try await makeClient(model).call("combo", fields, timeout: 40)
            try checkInputReply(j, model: model)
        } catch let e as WifiError where e.transport && e.beforeSend && !e.pinMismatch {
            try await httpInput("/api/combo", fields: fields, model: model, timeout: 40)
        }
    }

    /// 中断正在进行的 type / combo / 片段发送。返回给界面展示的提示文字。
    @MainActor
    func abortInput(model: AppModel) async throws -> String {
        do {
            let j = try await makeClient(model).call("abort", [:], timeout: 10)
            if j.isOK { return "已发送中断请求" }
            let r = cleanReplyText(j.replyText)
            return r.isEmpty ? "中断失败" : r
        } catch let e as WifiError where e.transport && !e.pinMismatch {
            do {
                let j = try await model.client.postJSON("/api/abort", timeout: 10)
                if j.isOK { return "已发送中断请求" }
                let r = cleanReplyText(j.replyText)
                return r.isEmpty ? "中断失败" : r
            } catch {
                throw InputError(message: "中断失败：\(error.localizedDescription)")
            }
        }
    }

    @MainActor
    private func checkInputReply(_ j: [String: Any], model: AppModel) throws {
        if j.isOK { return }
        if isUnknownCommand(j) {
            throw InputError(message: "设备端需升级：当前固件不支持该命令")
        }
        // 被拒（not_owner / paused 等）：用回复里的局部状态同步显示，并尽快拉一次完整会话
        applySession(j)
        let r = cleanReplyText(j.replyText)
        let msg = r.isEmpty ? "设备返回失败" : r
        Task { @MainActor in
            await self.heartbeat(model: model)
        }
        throw InputError(message: msg)
    }

    @MainActor
    private func httpInput(_ path: String, fields: [String: Any], model: AppModel, timeout: TimeInterval) async throws {
        do {
            let j = try await model.client.postJSON(path, body: fields, timeout: timeout)
            if !j.isOK {
                let r = cleanReplyText(j.replyText)
                throw InputError(message: r.isEmpty ? "设备返回失败" : r)
            }
        } catch let e as InputError {
            throw e
        } catch {
            throw InputError(message: "发送失败：\(error.localizedDescription)")
        }
    }
}
