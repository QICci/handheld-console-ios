import SwiftUI
import Foundation

// MARK: - 模板变量 {{name}}

/// 片段模板：`{{name}}` 占位符在客户端弹窗填值后替换，再把替换结果交给设备发送。
enum SnippetTemplate {
    private static let pattern = "\\{\\{\\s*([^{}]+?)\\s*\\}\\}"

    /// 按出现顺序返回去重后的变量名
    static func variables(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !seen.contains(name) {
                seen.insert(name)
                out.append(name)
            }
        }
        return out
    }

    /// 把 `{{name}}` 替换为填写的值；未出现的变量名保持原文
    static func render(_ text: String, values: [String: String]) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            result += values[name] ?? ""
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: min(last, ns.length))
        return result
    }
}

// MARK: - 发送预览信息

struct SnippetPreviewInfo: View {
    let preview: SnippetPreview?
    var hint: String? = nil

    var body: some View {
        if let p = preview {
            VStack(alignment: .leading, spacing: 4) {
                Text("将发送 \(p.chars) 字 · \(p.lines) 行")
                    .font(.footnote.weight(.semibold))
                Text("行间延时 \(p.delay) ms · 上限 \(p.maxLen) 字 · 粗略预计 \(estimate(p))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(hint ?? "正在校验文本…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func estimate(_ p: SnippetPreview) -> String {
        let typing = Double(p.chars) * 0.012
        let pauses = Double(max(0, p.lines)) * Double(p.delay) / 1000.0
        let secs = max(0.1, typing + pauses)
        if secs >= 60 {
            return "\(Int(secs / 60)) 分 \(Int(secs.truncatingRemainder(dividingBy: 60))) 秒"
        }
        return String(format: "%.1f 秒", secs)
    }
}

// MARK: - 片段库主页面（在 ControlView 的 NavigationStack 内 push）

struct SnippetsView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @Environment(SnippetsStore.self) private var snippets
    @State private var sheet: ActiveSheet?
    @State private var deleting: Snippet?
    @State private var alert: AlertItem?
    @State private var aborting = false

    enum ActiveSheet: Identifiable {
        case editor(Snippet?)
        case send(Snippet)
        case sensitive

        var id: String {
            switch self {
            case .editor(let s): return "editor-" + (s?.id ?? "new")
            case .send(let s): return "send-" + s.id
            case .sensitive: return "sensitive"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                banners
                if !snippets.unsupported {
                    actionsCard
                }
                jobCard
                listSection
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(AppBackground())
        .navigationTitle("片段库")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await snippets.load(model: model) }
        .task { await snippets.load(model: model) }
        .sheet(item: $sheet) { item in
            switch item {
            case .editor(let s):
                SnippetEditorSheet(snippet: s)
            case .send(let s):
                SendSnippetSheet(snippet: s)
            case .sensitive:
                SensitiveSendSheet()
            }
        }
        .confirmationDialog("删除片段？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible,
                            presenting: deleting) { s in
            Button("删除「\(s.displayName)」", role: .destructive) {
                Task { await doDelete(s) }
            }
            Button("取消", role: .cancel) {}
        } message: { s in
            Text("将永久删除设备端保存的片段「\(s.displayName)」（\(s.charCount) 字），无法恢复。")
        }
        .alert(item: $alert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
        }
    }

    // MARK: 提示区

    @ViewBuilder
    private var banners: some View {
        if session.inputBlocked, let reason = session.inputBlockedReason {
            NoticeBanner(message: "\(reason)。片段发送与敏感发送已禁用。", color: .orange, systemImage: "lock.fill")
        }
        if snippets.unsupported {
            NoticeBanner(message: "设备端需升级：当前固件不支持片段库/片段发送（v2）。", color: .blue, systemImage: "arrow.up.circle.fill")
        }
        ErrorBanner(message: snippets.error)
        if snippets.notice.isEmpty == false {
            HStack(spacing: 6) {
                Image(systemName: "info.circle").foregroundStyle(.secondary).font(.footnote)
                Text(snippets.notice).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private var actionsCard: some View {
        Card(title: "片段库", systemImage: "text.book.closed") {
            HStack(spacing: 8) {
                ActionButton(title: "新建片段", systemImage: "plus") {
                    snippets.editorError = nil
                    sheet = .editor(nil)
                }
                GhostButton(title: "敏感发送", systemImage: "lock.shield",
                            disabled: session.inputBlocked) {
                    sheet = .sensitive
                }
            }
            Text("片段保存在掌机设备端；发送时设备逐行键入并在每行末尾回车。支持模板变量 {{name}}，敏感模式不保存、不写日志、发送后清空。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 发送任务进度

    @ViewBuilder
    private var jobCard: some View {
        if let job = snippets.job {
            Card(title: "发送任务", systemImage: "paperplane.circle.fill") {
                HStack(spacing: 6) {
                    Pill(text: job.stateDisplay, color: jobColor(job))
                    if !job.jobId.isEmpty {
                        Pill(text: "任务 #\(job.jobId)", color: .secondary)
                    }
                    if snippets.tracking && !job.done {
                        Pill(text: "轮询进度中", color: .accentColor)
                    }
                }
                if job.total > 0 {
                    ProgressView(value: Double(min(max(job.sent, 0), job.total)), total: Double(job.total))
                        .tint(job.done && job.ok != true ? .red : .accentColor)
                    KeyValueRow(key: "进度", value: "\(job.sent) / \(job.total) 行 · 已键入 \(job.chars) 字")
                } else {
                    KeyValueRow(key: "进度", value: "\(job.sent) 行 · 已键入 \(job.chars) 字")
                }
                KeyValueRow(key: "行间延时", value: "\(job.delay) ms")
                if job.done && job.ok != true && !job.message.isEmpty {
                    ErrorBanner(message: job.message)
                }
                if snippets.tracking && !job.done {
                    GhostButton(title: aborting ? "正在中断…" : "中断发送", systemImage: "stop.fill",
                                tint: .red, disabled: aborting) {
                        Task { await abortJob() }
                    }
                }
                Text("进度来自 wifid 的 snippet_status（只含行数/字数，不含正文）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func jobColor(_ job: SnippetJob) -> Color {
        if !job.done { return job.state.lowercased() == "queued" ? .orange : .accentColor }
        if job.ok == true { return .green }
        return job.isCancelled ? .orange : .red
    }

    // MARK: 列表

    @ViewBuilder
    private var listSection: some View {
        if snippets.unsupported {
            EmptyView()
        } else if snippets.snippets.isEmpty {
            Card(title: "暂无片段", systemImage: "tray") {
                if snippets.loading && !snippets.loaded {
                    SpinnerRow(text: "正在读取片段库…")
                } else {
                    Text("设备端还没有保存的片段。点「新建片段」创建第一个；临时文本可用「敏感发送」直接发送。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            ForEach(snippets.snippets) { s in
                snippetCard(s)
            }
        }
    }

    private func snippetCard(_ s: Snippet) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(s.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Pill(text: "\(s.charCount) 字", color: .accentColor)
                    Pill(text: "\(s.lineCount) 行", color: .secondary)
                }
                if !s.firstLine.isEmpty && s.firstLine != s.displayName {
                    Text(s.firstLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("延时 \(s.delay) ms · 更新 \(dateText(s.updated))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if !SnippetTemplate.variables(in: s.text).isEmpty {
                        Pill(text: "含模板变量", color: .purple)
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: "发送", systemImage: "paperplane.fill",
                                 disabled: session.inputBlocked) {
                        snippets.editorError = nil
                        sheet = .send(s)
                    }
                    GhostButton(title: "编辑", systemImage: "pencil") {
                        snippets.editorError = nil
                        sheet = .editor(s)
                    }
                    GhostButton(title: "删除", systemImage: "trash", tint: .red) {
                        deleting = s
                    }
                }
            }
        }
    }

    private func dateText(_ t: Double) -> String {
        guard t > 0 else { return "—" }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    // MARK: 动作

    @MainActor
    private func abortJob() async {
        aborting = true
        defer { aborting = false }
        let msg = await snippets.abort(model: model)
        if msg.hasPrefix("已发送") == false {
            alert = AlertItem(title: "中断发送", message: msg)
        }
    }

    @MainActor
    private func doDelete(_ s: Snippet) async {
        deleting = nil
        do {
            try await snippets.delete(id: s.id, model: model)
            snippets.notice = "已删除「\(s.displayName)」"
        } catch {
            alert = AlertItem(title: "删除失败", message: error.localizedDescription)
        }
    }
}

// MARK: - 发送确认（含模板变量填写 / 发送前预览）

struct SendSnippetSheet: View {
    let snippet: Snippet
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @Environment(SnippetsStore.self) private var snippets
    @Environment(\.dismiss) private var dismiss
    @AppStorage("inputLayout") private var layout = "us"

    @State private var values: [String: String] = [:]
    @State private var delay: Double
    @State private var preview: SnippetPreview?
    @State private var error: String?
    @State private var sending = false

    private let variables: [String]

    init(snippet: Snippet) {
        self.snippet = snippet
        self.variables = SnippetTemplate.variables(in: snippet.text)
        _delay = State(initialValue: Double(min(200, max(5, snippet.delay > 0 ? snippet.delay : 20))))
    }

    private var hasVars: Bool { !variables.isEmpty }
    private var resolvedText: String { SnippetTemplate.render(snippet.text, values: values) }
    private var textToPreview: String { hasVars ? resolvedText : snippet.text }
    private var previewKey: String { "\(textToPreview)|\(Int(delay))" }

    var body: some View {
        NavigationStack {
            Form {
                if session.inputBlocked {
                    Section {
                        NoticeBanner(message: session.inputBlockedReason ?? "输入已锁定", color: .orange, systemImage: "lock.fill")
                    }
                }
                Section("片段") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(snippet.displayName).font(.headline)
                        Text("\(snippet.charCount) 字 · \(snippet.lineCount) 行")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if hasVars {
                    Section {
                        ForEach(variables, id: \.self) { name in
                            TextField(name, text: Binding(
                                get: { values[name] ?? "" },
                                set: { values[name] = $0 }
                            ))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        }
                    } header: {
                        Text("模板变量（发送前在客户端填值）")
                    } footer: {
                        Text("留空的变量会被替换为空文本；变量值也必须是可打印 ASCII。")
                    }
                }
                Section("发送选项") {
                    Picker("键盘布局", selection: $layout) {
                        Text("US").tag("us")
                        Text("UK").tag("uk")
                        Text("DE").tag("de")
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: $delay, in: 5...200, step: 5) {
                        Text("行间延时 \(Int(delay)) ms（每行后停顿）")
                    }
                }
                Section("发送预览（设备端统计，不含正文）") {
                    SnippetPreviewInfo(preview: preview, hint: textToPreview.isEmpty ? "文本为空" : "正在校验文本…")
                    if let message = error, !message.isEmpty {
                        ErrorBanner(message: message)
                    }
                }
                Section {
                    ActionButton(title: sending ? "提交中…" : (hasVars ? "发送替换后的文本" : "发送片段"),
                                 systemImage: "paperplane.fill",
                                 disabled: session.inputBlocked || sending || preview == nil) {
                        Task { await send() }
                    }
                    Text("提交后在上一页查看进度，可随时「中断发送」。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("发送片段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task(id: previewKey) { await refreshPreview() }
        }
    }

    @MainActor
    private func refreshPreview() async {
        error = nil
        guard !textToPreview.isEmpty else {
            preview = nil
            return
        }
        // 输入防抖：变量值连续输入时避免每个字符都请求一次
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
        } catch {
            return
        }
        let p = await snippets.preview(text: textToPreview, snippetId: nil, delay: Int(delay), model: model)
        preview = p
        if p == nil {
            error = snippets.editorError ?? "无法预览该文本"
        }
    }

    @MainActor
    private func send() async {
        guard !session.inputBlocked else {
            error = session.inputBlockedReason ?? "输入已锁定"
            return
        }
        guard preview != nil else { return }
        sending = true
        defer { sending = false }
        do {
            if hasVars {
                // 模板替换后的文本由客户端提供，不能再按 snippet_id 让设备读原文
                try await snippets.send(snippetId: nil, text: resolvedText, delay: Int(delay),
                                        layout: layout, clientId: session.clientId, model: model)
            } else {
                try await snippets.send(snippetId: snippet.id, text: nil, delay: Int(delay),
                                        layout: layout, clientId: session.clientId, model: model)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 敏感模式（遮挡输入 / 不保存 / 不写日志 / 发送后清空）

struct SensitiveSendSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @Environment(SnippetsStore.self) private var snippets
    @Environment(\.dismiss) private var dismiss
    @AppStorage("inputLayout") private var layout = "us"

    @State private var secret = ""
    @State private var delay: Double = 20
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if session.inputBlocked {
                    Section {
                        NoticeBanner(message: session.inputBlockedReason ?? "输入已锁定", color: .orange, systemImage: "lock.fill")
                    }
                }
                Section {
                    SecureField("敏感文本（输入被遮挡）", text: $secret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                    if !secret.isEmpty {
                        HStack {
                            Text("已输入 \(secret.count) 个字符（仅显示数量）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") { secret = "" }
                                .font(.caption.weight(.semibold))
                        }
                    }
                } header: {
                    Text("敏感模式")
                } footer: {
                    Text("不保存到片段库、不写日志、界面不显示明文；提交成功后立即清空输入框。文本只在发送时经 wifid 交给设备逐字键入。")
                }
                Section("发送选项") {
                    Picker("键盘布局", selection: $layout) {
                        Text("US").tag("us")
                        Text("UK").tag("uk")
                        Text("DE").tag("de")
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: $delay, in: 5...200, step: 5) {
                        Text("行间延时 \(Int(delay)) ms")
                    }
                }
                if let message = error, !message.isEmpty {
                    Section {
                        ErrorBanner(message: message)
                    }
                }
                Section {
                    ActionButton(title: sending ? "提交中…" : "发送并清空",
                                 systemImage: "lock.shield.fill",
                                 disabled: session.inputBlocked || sending || secret.isEmpty) {
                        Task { await send() }
                    }
                    Text("提交后在片段库页查看进度；进度只显示行数/字数，不含正文。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("敏感发送")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        secret = ""
                        dismiss()
                    }
                }
            }
        }
    }

    @MainActor
    private func send() async {
        guard !session.inputBlocked else {
            error = session.inputBlockedReason ?? "输入已锁定"
            return
        }
        let payload = secret
        guard !payload.isEmpty else { return }
        sending = true
        defer { sending = false }
        do {
            try await snippets.send(snippetId: nil, text: payload, delay: Int(delay),
                                    layout: layout, clientId: session.clientId, model: model)
            // 发送成功（已入队）：立刻清空敏感文本，再关闭页面
            secret = ""
            error = nil
            dismiss()
        } catch {
            // 失败提示不含正文
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 新建 / 编辑片段

struct SnippetEditorSheet: View {
    let snippet: Snippet?
    @Environment(AppModel.self) private var model
    @Environment(SnippetsStore.self) private var snippets
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var text: String
    @State private var delay: Double
    @State private var preview: SnippetPreview?
    @State private var error: String?
    @State private var saving = false

    init(snippet: Snippet?) {
        self.snippet = snippet
        _name = State(initialValue: snippet?.name ?? "")
        _text = State(initialValue: snippet?.text ?? "")
        _delay = State(initialValue: Double(min(200, max(5, snippet?.delay ?? 20))))
    }

    private var editing: Bool { snippet != nil }
    private var previewKey: String { "\(text)|\(Int(delay))" }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("可选，例如：部署脚本", text: $name)
                }
                Section {
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("片段正文（仅可打印 ASCII、Tab 和换行）")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $text)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 170)
                            .scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(uiColor: .tertiarySystemBackground))
                    )
                } header: {
                    Text("正文")
                } footer: {
                    Text("支持模板变量 {{name}}：发送时在客户端弹窗填值。非 ASCII 字符（中文等）会被设备拒绝。")
                }
                Section("发送选项") {
                    Stepper(value: $delay, in: 5...200, step: 5) {
                        Text("行间延时 \(Int(delay)) ms（每行发送后停顿）")
                    }
                    SnippetPreviewInfo(preview: preview, hint: text.isEmpty ? "输入正文后显示字数与行数" : "正在校验文本…")
                }
                if let message = error, !message.isEmpty {
                    Section {
                        ErrorBanner(message: message)
                    }
                }
                Section {
                    ActionButton(title: saving ? "保存中…" : (editing ? "保存修改" : "保存到片段库"),
                                 systemImage: "square.and.arrow.down",
                                 disabled: saving || text.isEmpty) {
                        Task { await save() }
                    }
                    Text("片段保存在掌机设备端（不落盘在 iPhone 上）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(editing ? "编辑片段" : "新建片段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task(id: previewKey) { await refreshPreview() }
        }
    }

    @MainActor
    private func refreshPreview() async {
        error = nil
        guard !text.isEmpty else {
            preview = nil
            snippets.editorError = nil
            return
        }
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
        } catch {
            return
        }
        let p = await snippets.preview(text: text, snippetId: nil, delay: Int(delay), model: model)
        preview = p
        if p == nil {
            error = snippets.editorError ?? "文本无法发送"
        }
    }

    @MainActor
    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        error = nil
        do {
            _ = try await snippets.save(snippetId: snippet?.id, name: trimmedName, text: text,
                                        delay: Int(delay), model: model)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
