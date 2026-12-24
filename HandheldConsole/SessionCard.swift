import SwiftUI

/// v2 会话卡片：当前控制者 / 我的角色 / 策略 / 暂停 / 急停 / 申请·接管·释放。
/// 旧固件不认识 session 命令时优雅降级为一条“设备端需升级”提示，不影响 v1.2 功能。
struct SessionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @State private var showTakeoverConfirm = false

    var body: some View {
        Card(title: "会话与控制权", systemImage: "person.2.fill") {
            if session.sessionUnsupported {
                NoticeBanner(message: "设备端需升级：当前固件不支持会话控制（v2），已按旧版方式运行。",
                             color: .blue, systemImage: "arrow.up.circle.fill")
            } else if let st = session.snapshot {
                content(st)
            } else if session.reachable {
                SpinnerRow(text: "正在同步会话状态…")
            } else {
                NoticeBanner(message: "无法连接 wifid（\(model.host):\(model.wifidPort)）读取会话状态；文字输入仍会尝试经 webd 发送。",
                             color: .orange, systemImage: "wifi.exclamationmark")
            }
        }
        .alert("接管控制？", isPresented: $showTakeoverConfirm) {
            Button("取消", role: .cancel) {}
            Button("接管", role: .destructive) {
                Task { await session.perform("takeover", model: model) }
            }
        } message: {
            Text("接管会把当前控制者（\(session.snapshot?.operatorDisplay ?? "无")）替换为本机 iPhone，对方将不能再发送输入。")
        }
    }

    @ViewBuilder
    private func content(_ st: SessionSnapshot) -> some View {
        KeyValueRow(key: "当前控制者", value: st.operatorDisplay,
                    valueColor: st.operatorSlot == nil ? .secondary : .primary)
        KeyValueRow(key: "我的角色",
                    value: st.you == nil ? "尚未注册（等待心跳）" : (st.iAmOperator ? "操作者（可发送输入）" : "观察者（不可发送）"),
                    valueColor: st.iAmOperator ? .green : .secondary)
        KeyValueRow(key: "控制策略",
                    value: st.policy == "open" ? "开放：任意客户端可发送" : "仅控制者：观察者需先申请或接管")

        if st.paused {
            NoticeBanner(message: "已暂停，输入被锁定", color: .red, systemImage: "pause.circle.fill")
        }

        policyPicker(st)
        actionButtons(st)

        if session.busy {
            SpinnerRow(text: "正在同步会话…")
        }
        if let e = session.error, !e.isEmpty {
            ErrorBanner(message: e)
        } else if !session.notice.isEmpty {
            Text(session.notice).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func policyPicker(_ st: SessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("控制策略（仅操作者可切换）")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("控制策略", selection: Binding(
                get: { st.policy },
                set: { newValue in
                    if newValue != st.policy {
                        Task { await session.perform("set_policy", model: model, extra: ["policy": newValue]) }
                    }
                }
            )) {
                Text("仅控制者").tag("owner")
                Text("开放").tag("open")
            }
            .pickerStyle(.segmented)
            .disabled(!st.iAmOperator || session.busy)
        }
    }

    private func actionButtons(_ st: SessionSnapshot) -> some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                if st.iAmOperator {
                    GhostButton(title: "释放控制", systemImage: "hand.raised.slash", disabled: session.busy) {
                        Task { await session.perform("release", model: model) }
                    }
                    if st.paused {
                        ActionButton(title: "恢复", systemImage: "play.fill", tint: .green, disabled: session.busy) {
                            Task { await session.perform("resume", model: model) }
                        }
                    } else {
                        GhostButton(title: "暂停输入", systemImage: "pause.fill", tint: .orange, disabled: session.busy) {
                            Task { await session.perform("pause", model: model) }
                        }
                    }
                } else {
                    ActionButton(title: "申请控制", systemImage: "hand.raised.fill", disabled: session.busy) {
                        Task { await session.perform("claim", model: model) }
                    }
                    GhostButton(title: "接管控制", systemImage: "arrow.left.arrow.right", disabled: session.busy) {
                        showTakeoverConfirm = true
                    }
                }
            }
            ActionButton(title: "紧急停止（暂停并释放所有按键）", systemImage: "exclamationmark.octagon.fill", tint: .red, disabled: session.busy) {
                Task { await session.perform("estop", model: model) }
            }
            if st.paused && !st.iAmOperator {
                Text("当前已暂停：只有操作者可以恢复或切换策略；任何在线客户端都可按下紧急停止。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
