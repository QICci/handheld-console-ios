import Foundation
import Observation

// MARK: - 片段模型

struct Snippet: Identifiable, Equatable {
    var id: String
    var name: String
    var text: String
    var delay: Int
    var created: Double
    var updated: Double

    init(_ d: [String: Any]) {
        id = jStr(d["id"])
        name = jStr(d["name"])
        text = jStr(d["text"])
        delay = Int((jDouble(d["delay"]) ?? 0).rounded())
        created = jDouble(d["created"]) ?? 0
        updated = jDouble(d["updated"]) ?? 0
    }

    var displayName: String {
        if !name.isEmpty { return name }
        let first = text.split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty ? "（未命名片段）" : String(first.prefix(24))
    }

    var charCount: Int { text.count }
    var lineCount: Int {
        guard !text.isEmpty else { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    /// 默认展示名用第一行非空内容（列表副标题）
    var firstLine: String {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { return t }
        }
        return ""
    }
}

/// 设备端片段投递任务（snippet_status / snippet_send 的 current / queued / last）
struct SnippetJob: Equatable {
    var jobId: String
    var state: String
    var total: Int
    var sent: Int
    var chars: Int
    var delay: Int
    var done: Bool
    var ok: Bool?
    var message: String

    init(_ d: [String: Any]) {
        jobId = jStr(d["job_id"])
        state = jStr(d["state"])
        total = jInt(d["total"]) ?? 0
        sent = jInt(d["sent"]) ?? 0
        chars = jInt(d["chars"]) ?? 0
        delay = jInt(d["delay"]) ?? 0
        done = jBool(d["done"]) ?? false
        ok = jBool(d["ok"])
        message = cleanReplyText(jStr(d["message"]))
    }

    var isActive: Bool { !done }

    var stateDisplay: String {
        switch state.lowercased() {
        case "queued": return "排队中"
        case "sending", "typing", "running": return "发送中"
        case "done": return ok == true ? "发送完成" : "发送失败"
        case "cancelled", "canceled", "aborted": return "已中断"
        case "failed", "error": return "发送失败"
        default: return done ? "已结束" : "发送中"
        }
    }

    var isCancelled: Bool {
        let s = state.lowercased()
        return s == "cancelled" || s == "canceled" || s == "aborted"
    }
}

struct SnippetPreview: Equatable {
    var chars: Int
    var lines: Int
    var delay: Int
    var maxLen: Int
}

// MARK: - 片段库状态与请求

/// 片段库：列表/新建/编辑/删除 + 逐行发送（异步入队 + 轮询进度 + 中断）。
/// 走 wifid 的 snippets / snippet_send / snippet_status / abort 行 JSON 契约；
/// 发送前预览走 webd POST /api/snippet/preview（失败时本地估算）。
@Observable
final class SnippetsStore {
    var snippets: [Snippet] = []
    var loaded = false
    var loading = false
    /// 设备端不认识 snippets 命令（旧固件）→ 界面显示“设备端需升级”
    var unsupported = false
    var error: String?
    /// 发送前校验/保存错误（用于编辑页内联展示）
    var editorError: String?
    /// 最近一次发送任务（进度展示）
    var job: SnippetJob?
    /// 是否有正在跟踪的发送任务
    var tracking = false
    /// 最近一次操作提示
    var notice = ""

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var activeJobId: String?

    private func client(_ model: AppModel) -> WifiClient {
        WifiClient(host: model.host, port: model.wifidPort, key: model.pairKey)
    }

    private func userMessage(_ j: [String: Any], fallback: String) -> String {
        let r = cleanReplyText(j.replyText)
        return r.isEmpty ? fallback : r
    }

    // MARK: 列表

    @MainActor
    func load(model: AppModel) async {
        loading = true
        defer { loading = false }
        do {
            let j = try await client(model).call("snippets", ["action": "list"], timeout: 12)
            if !j.isOK && isUnknownCommand(j) {
                unsupported = true
                error = nil
                loaded = true
                return
            }
            guard j.isOK else {
                error = userMessage(j, fallback: "读取片段库失败")
                return
            }
            unsupported = false
            let items = jDicts(j["snippets"]).map(Snippet.init)
            snippets = items.sorted { max($0.updated, $0.created) > max($1.updated, $1.created) }
            error = nil
            loaded = true
        } catch {
            self.error = "读取片段库失败：\(error.localizedDescription)"
        }
    }

    // MARK: 保存 / 删除

    @discardableResult
    @MainActor
    func save(snippetId: String?, name: String, text: String, delay: Int, model: AppModel) async throws -> Snippet? {
        var f: [String: Any] = ["action": "save", "name": name, "text": text, "delay": delay]
        if let snippetId, !snippetId.isEmpty { f["snippet_id"] = snippetId }
        do {
            let j = try await client(model).call("snippets", f, timeout: 15)
            if !j.isOK && isUnknownCommand(j) {
                unsupported = true
                throw InputError(message: "设备端需升级：当前固件不支持片段库")
            }
            guard j.isOK else { throw InputError(message: userMessage(j, fallback: "保存失败")) }
            error = nil
            let newId = jStr(j["snippet_id"])
            let meta = jDict(j["snippet"]) ?? j
            let savedDelay = jInt(meta["delay"]) ?? delay
            let savedName = jStr(meta["name"]).isEmpty ? name : jStr(meta["name"])
            let saved = Snippet([
                "id": newId,
                "name": savedName,
                "text": text,
                "delay": savedDelay,
                "created": jDouble(meta["created"]) ?? Date().timeIntervalSince1970,
                "updated": jDouble(meta["updated"]) ?? Date().timeIntervalSince1970
            ])
            await load(model: model)
            if !snippets.contains(where: { $0.id == newId }) {
                snippets.insert(saved, at: 0)
            }
            return saved
        } catch let e as InputError {
            throw e
        } catch {
            throw InputError(message: "保存失败：\(error.localizedDescription)")
        }
    }

    @MainActor
    func delete(id: String, model: AppModel) async throws {
        do {
            let j = try await client(model).call("snippets", ["action": "delete", "snippet_id": id], timeout: 12)
            if !j.isOK && isUnknownCommand(j) {
                unsupported = true
                throw InputError(message: "设备端需升级：当前固件不支持片段库")
            }
            guard j.isOK else { throw InputError(message: userMessage(j, fallback: "删除失败")) }
            snippets.removeAll { $0.id == id }
            error = nil
            await load(model: model)
        } catch let e as InputError {
            throw e
        } catch {
            throw InputError(message: "删除失败：\(error.localizedDescription)")
        }
    }

    // MARK: 发送前预览（字数/行数/规范化后的 delay）

    @MainActor
    func preview(text: String?, snippetId: String?, delay: Int?, model: AppModel) async -> SnippetPreview? {
        var body: [String: Any] = [:]
        if let snippetId, !snippetId.isEmpty { body["id"] = snippetId } else if let text { body["text"] = text }
        if let delay { body["delay"] = delay }
        do {
            let j = try await model.client.postJSON("/api/snippet/preview", body: body, timeout: 8)
            guard j.isOK else {
                editorError = userMessage(j, fallback: "文本无法发送")
                return nil
            }
            editorError = nil
            return SnippetPreview(
                chars: jInt(j["chars"]) ?? jInt(j["len"]) ?? 0,
                lines: jInt(j["lines"]) ?? 0,
                delay: jInt(j["delay"]) ?? (delay ?? 20),
                maxLen: jInt(j["max_len"]) ?? 20000
            )
        } catch {
            // 预览接口不可用：本地按同样规则粗算，真正发送时仍由设备端校验
            return localPreview(text: text, delay: delay)
        }
    }

    private func localPreview(text: String?, delay: Int?) -> SnippetPreview? {
        guard let text else { return nil }
        let norm = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out = ""
        var bad = false
        for u in norm.unicodeScalars {
            if u == "\n" || u == "\t" || (u.value >= 32 && u.value <= 126) {
                out.unicodeScalars.append(u)
            } else if CharacterSet.controlCharacters.contains(u) {
                continue
            } else {
                bad = true
            }
        }
        if bad {
            editorError = "仅支持可打印 ASCII、Tab 和换行"
            return nil
        }
        if out.isEmpty {
            editorError = "文本为空或没有可发送的字符"
            return nil
        }
        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).count
        let d = min(200, max(5, delay ?? 20))
        editorError = nil
        return SnippetPreview(chars: out.count, lines: lines, delay: d, maxLen: 20000)
    }

    // MARK: 发送（异步入队 + 轮询进度）

    /// 发送片段或原始文本。成功入队后立即返回，进度由 `job` 异步更新，直到 done / 被中断 / 超时。
    @MainActor
    func send(snippetId: String?, text: String?, delay: Int?, layout: String, clientId: String, model: AppModel) async throws {
        var f: [String: Any] = ["client": clientId, "layout": layout, "wait": false]
        if let snippetId, !snippetId.isEmpty { f["snippet_id"] = snippetId }
        if let text { f["text"] = text }
        if let delay { f["delay"] = delay }
        do {
            let j = try await client(model).call("snippet_send", f, timeout: 25)
            if !j.isOK && isUnknownCommand(j) {
                unsupported = true
                throw InputError(message: "设备端需升级：当前固件不支持片段发送")
            }
            guard j.isOK else { throw InputError(message: userMessage(j, fallback: "发送失败")) }
            unsupported = false
            let queued = SnippetJob(j)
            job = queued
            activeJobId = queued.jobId
            tracking = true
            error = nil
            notice = ""
            startPolling(model: model)
        } catch let e as InputError {
            throw e
        } catch {
            throw InputError(message: "发送失败：\(error.localizedDescription)")
        }
    }

    @MainActor
    private func startPolling(model: AppModel) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.poll(model: model)
        }
    }

    @MainActor
    private func poll(model: AppModel) async {
        let tracker = activeJobId
        var misses = 0
        var ticks = 0
        let maxTicks = 1000 // 0.35s * 1000 ≈ 350s 上限（设备端单任务最长 300s）
        while !Task.isCancelled {
            do {
                let j = try await client(model).call("snippet_status", [:], timeout: 6)
                if !j.isOK {
                    if isUnknownCommand(j) { unsupported = true }
                    break
                }
                if let latest = matchJob(j, id: tracker) {
                    job = latest
                    misses = 0
                    if latest.done { break }
                } else {
                    misses += 1
                    if misses >= 8 { break }
                }
            } catch {
                misses += 1
                if misses >= 14 {
                    self.error = "无法获取发送进度：\(error.localizedDescription)"
                    break
                }
            }
            ticks += 1
            if ticks > maxTicks { break }
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                break
            }
        }
        tracking = false
        if let j = job, j.jobId == tracker, j.done {
            if j.ok == true {
                notice = "发送完成：\(j.sent)/\(j.total) 行 · \(j.chars) 字"
                error = nil
            } else if j.isCancelled {
                notice = "已中断发送"
                error = nil
            } else {
                error = j.message.isEmpty ? "片段发送失败" : j.message
            }
            await load(model: model)
        }
    }

    /// 在 snippet_status 回复里找目标任务：current → queued → last；都找不到返回 nil。
    private func matchJob(_ j: [String: Any], id: String?) -> SnippetJob? {
        var candidates: [SnippetJob] = []
        if let c = jDict(j["current"]) { candidates.append(SnippetJob(c)) }
        candidates.append(contentsOf: jDicts(j["queued"]).map(SnippetJob.init))
        if let id, let m = candidates.first(where: { $0.jobId == id }) { return m }
        if let last = jDict(j["last"]).map(SnippetJob.init) {
            if let id {
                if last.jobId == id { return last }
            } else if last.done {
                return last
            }
        }
        return nil
    }

    /// 中断当前及排队中的片段发送（同时取消设备端正在进行的输入）。
    @MainActor
    @discardableResult
    func abort(model: AppModel) async -> String {
        do {
            let j = try await client(model).call("abort", [:], timeout: 10)
            if j.isOK {
                notice = "已发送中断请求"
                return notice
            }
            let msg = userMessage(j, fallback: "中断失败")
            error = msg
            return msg
        } catch {
            let msg = "中断失败：\(error.localizedDescription)"
            self.error = msg
            return msg
        }
    }

    /// 停止本地进度轮询（不发送 abort；离开 App 时由系统挂起任务）
    @MainActor
    func stopTracking() {
        pollTask?.cancel()
        pollTask = nil
        tracking = false
    }
}
