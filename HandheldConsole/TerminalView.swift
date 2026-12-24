import SwiftUI

struct TerminalEntry: Identifiable {
    let id = UUID()
    let command: String
    let output: String
    let ok: Bool
    let rc: Int?
    let date: Date
}

struct TerminalView: View {
    @Environment(AppModel.self) private var model
    @State private var command = ""
    @State private var timeout = 30.0
    @State private var running = false
    @State private var history: [TerminalEntry] = []
    @State private var alert: AlertItem?

    private let quick: [String] = ["uname -a", "df -h", "free -m", "cat /proc/uptime", "dmesg | tail -20", "ps | head -30"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Card(title: "执行命令", systemImage: "terminal") {
                        TextField("例如：uname -a", text: $command)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
                        HStack {
                            Text("超时").font(.footnote).foregroundStyle(.secondary)
                            Slider(value: $timeout, in: 5...120, step: 5)
                            Text("\(Int(timeout))s").font(.footnote.monospacedDigit()).frame(width: 42, alignment: .trailing)
                        }
                        HStack(spacing: 8) {
                            ActionButton(title: running ? "执行中…" : "执行", systemImage: "play.fill", disabled: running || command.trimmingCharacters(in: .whitespaces).isEmpty) {
                                Task { await run(command) }
                            }
                            GhostButton(title: "清空记录", systemImage: "trash", disabled: history.isEmpty) {
                                history.removeAll()
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quick, id: \.self) { q in
                                    Button(q) {
                                        command = q
                                    }
                                    .font(.system(.caption2, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color(uiColor: .tertiarySystemFill)))
                                    .foregroundStyle(.primary)
                                }
                            }
                        }
                    }

                    if history.isEmpty {
                        Card(title: "输出", systemImage: "text.alignleft") {
                            Text("命令输出会显示在这里")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(history) { entry in
                            Card(title: entry.ok ? "成功" : "失败", systemImage: entry.ok ? "checkmark.circle" : "xmark.octagon") {
                                Text("$ " + entry.command)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if !entry.output.isEmpty {
                                    Text(entry.output)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    Text("（没有输出）").font(.caption2).foregroundStyle(.secondary)
                                }
                                HStack {
                                    if let rc = entry.rc {
                                        Pill(text: "rc=\(rc)", color: entry.ok ? .green : .red)
                                    }
                                    Spacer()
                                    Text(entry.date.formatted(date: .omitted, time: .standard))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("终端")
            .navigationBarTitleDisplayMode(.inline)
            .alert(item: $alert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
        }
    }

    @MainActor
    private func run(_ raw: String) async {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        running = true
        defer { running = false }
        do {
            let api = APIClient(baseURL: model.baseURL)
            let result = try await api.exec(cmd, timeout: Int(timeout))
            history.insert(TerminalEntry(command: cmd, output: result.out, ok: result.ok, rc: result.rc, date: Date()), at: 0)
            if history.count > 20 { history.removeLast(history.count - 20) }
        } catch {
            alert = AlertItem(title: "执行失败", message: error.localizedDescription)
        }
    }
}
