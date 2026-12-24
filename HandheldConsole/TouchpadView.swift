import SwiftUI

/// 触控板拖动累积/发送的本地状态（只在主线程访问；不参与界面观察，界面用 @State 镜像）
final class TouchpadEngine {
    var accumDX: Double = 0
    var accumDY: Double = 0
    var lastTranslation: CGSize = .zero
    var active = false
    var pumpTask: Task<Void, Never>?
    var pumpGen = 0
    var maskTail: Task<Void, Never>?
}

/// 虚拟触控板：拖动 → hid mouse 相对位移（约 40ms 一拍）；左/中/右键保持式；滚轮；拖拽（按住左键再拖）。
/// 需要操作者权限（或策略=开放）且未暂停；纯键盘模式（mode == "keyboard"）或旧固件时禁用并提示。
struct TouchpadView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionStore.self) private var session
    @State private var engine = TouchpadEngine()
    /// 本地按键保持掩码：bit0 左键、bit1 右键、bit2 中键
    @State private var heldMask = 0
    @State private var dragging = false
    @State private var reports = 0
    @State private var lastError: String?
    @State private var wheelBusy = false

    private let gain: Double = 1.5

    private var status: HidStatus? { session.hidStatus }

    private var modeBlocked: Bool {
        if let st = status { return st.isKeyboardOnly || !st.enabled }
        return true
    }

    private var canUse: Bool {
        !session.hidUnsupported && status != nil && !modeBlocked && !session.inputBlocked
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                banners
                statusCard
                padCard
                buttonCard
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(AppBackground())
        .navigationTitle("虚拟触控板")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: session.inputBlocked) { _, blocked in
            if blocked { resetLocal() }
        }
        .onChange(of: session.hidUnsupported) { _, bad in
            if bad { resetLocal() }
        }
        .onDisappear {
            releaseHeldIfNeeded()
        }
    }

    // MARK: 提示区

    @ViewBuilder
    private var banners: some View {
        if session.inputBlocked, let reason = session.inputBlockedReason {
            NoticeBanner(message: reason, color: .orange, systemImage: "lock.fill")
        }
        if session.hidUnsupported {
            NoticeBanner(message: "设备端需升级：当前固件不支持 HID 鼠标/触控板（v2）。", color: .blue, systemImage: "arrow.up.circle.fill")
        } else if let st = status {
            if st.isKeyboardOnly {
                NoticeBanner(message: "设备处于纯键盘模式（mode = keyboard）：触控板已禁用，仅可使用文字输入与组合键。",
                             color: .orange, systemImage: "keyboard")
            } else if !st.enabled {
                NoticeBanner(message: "设备输入服务未启用（HID disabled）：触控板已禁用。", color: .orange, systemImage: "exclamationmark.triangle.fill")
            }
        } else if !session.reachable {
            NoticeBanner(message: "尚未连上 wifid（\(model.host):\(model.wifidPort)），无法读取 HID 状态。", color: .orange, systemImage: "wifi.exclamationmark")
        } else {
            SpinnerRow(text: "正在读取 HID 状态…")
        }
        if let lastError, !lastError.isEmpty {
            ErrorBanner(message: lastError)
        }
    }

    // MARK: 状态卡

    private var statusCard: some View {
        Card(title: "HID 状态", systemImage: "computermouse") {
            if let st = status {
                HStack(spacing: 6) {
                    Pill(text: st.modeDisplay, color: st.isKeyboardOnly ? .orange : .accentColor)
                    Pill(text: "布局 \(st.layoutDisplay)", color: .accentColor)
                    Pill(text: st.protocolName.isEmpty ? "协议 —" : "协议 \(st.protocolName)", color: .secondary)
                }
                HStack(spacing: 6) {
                    Pill(text: "Caps \(st.capsLock ? "开" : "关")", color: st.capsLock ? .orange : .secondary)
                    Pill(text: "Num \(st.numLock ? "开" : "关")", color: st.numLock ? .orange : .secondary)
                    Pill(text: "Scroll \(st.scrollLock ? "开" : "关")", color: st.scrollLock ? .orange : .secondary)
                }
                KeyValueRow(key: "鼠标按键", value: "\(st.mouseButtons)（设备当前保持的掩码）")
                KeyValueRow(key: "累计报告", value: "\(reports) 个（本次会话）")
            } else {
                Text("暂无 HID 状态").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 触控面板

    private var padCard: some View {
        Card(title: "触控板", systemImage: "hand.draw") {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemBackground))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(dragging ? 0.25 : 0.08), lineWidth: 1)
                VStack(spacing: 8) {
                    Image(systemName: "hand.draw.fill")
                        .font(.title2)
                        .foregroundStyle(canUse ? Color.accentColor : Color.secondary)
                    Text(canUse ? (dragging ? "滑动中…" : "在此拖动移动指针") : "触控板不可用")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("单指滑动移动鼠标；先按住下方「左键」再在这里拖动即可拖拽。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
            }
            .frame(height: 230)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard canUse else { return }
                        let dx = Double(value.translation.width - engine.lastTranslation.width)
                        let dy = Double(value.translation.height - engine.lastTranslation.height)
                        engine.lastTranslation = value.translation
                        engine.active = true
                        if !dragging { dragging = true }
                        engine.accumDX += dx * gain
                        engine.accumDY += dy * gain
                        pump(engine)
                    }
                    .onEnded { _ in
                        engine.active = false
                        engine.lastTranslation = .zero
                        dragging = false
                    }
            )
            .opacity(canUse ? 1 : 0.65)
        }
    }

    // MARK: 按键卡

    private var buttonCard: some View {
        Card(title: "鼠标按键与滚轮", systemImage: "computermouse.fill") {
            HStack(spacing: 8) {
                padButton(title: "左键", bit: 1, color: .accentColor)
                padButton(title: "中键", bit: 4, color: .purple)
                padButton(title: "右键", bit: 2, color: .teal)
            }
            Text("点一下切换 保持 / 松开。按住左键时设备会持续保持左键按下（可配合拖动实现拖拽），用完请松开或「全部释放」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                GhostButton(title: "滚轮 ↑", systemImage: "arrow.up", disabled: !canUse || wheelBusy) {
                    Task { await sendWheel(1) }
                }
                GhostButton(title: "滚轮 ↓", systemImage: "arrow.down", disabled: !canUse || wheelBusy) {
                    Task { await sendWheel(-1) }
                }
            }
            GhostButton(title: "全部释放（松开所有按键）", systemImage: "hand.raised.slash", tint: .orange) {
                Task { await releaseAll() }
            }
            if (heldMask != 0) && canUse {
                Text("当前保持：\(heldDescription)")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var heldDescription: String {
        var parts: [String] = []
        if heldMask & 1 != 0 { parts.append("左键") }
        if heldMask & 2 != 0 { parts.append("右键") }
        if heldMask & 4 != 0 { parts.append("中键") }
        return parts.isEmpty ? "无" : parts.joined(separator: " + ")
    }

    private func padButton(title: String, bit: Int, color: Color) -> some View {
        let held = (heldMask & bit) != 0 && canUse
        return Button {
            toggleButton(bit)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: held ? "circle.fill" : "circle")
                    .font(.caption)
                Text(held ? "\(title) · 按住中" : title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .foregroundStyle(held ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(held ? color : Color(uiColor: .tertiarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: held ? 0 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canUse)
        .opacity(canUse ? 1 : 0.55)
    }

    // MARK: 拖动位移泵（约 40ms 拍）

    @MainActor
    private func pump(_ e: TouchpadEngine) {
        guard e.pumpTask == nil else { return }
        e.pumpGen += 1
        let gen = e.pumpGen
        e.pumpTask = Task { @MainActor in
            var idleTicks = 0
            while !Task.isCancelled {
                let dx = e.accumDX
                let dy = e.accumDY
                let ix = Int(max(-32767.0, min(32767.0, dx.rounded())))
                let iy = Int(max(-32767.0, min(32767.0, dy.rounded())))
                if ix != 0 || iy != 0 {
                    e.accumDX -= Double(ix)
                    e.accumDY -= Double(iy)
                    idleTicks = 0
                    let j = await session.hidCall(["action": "mouse", "dx": ix, "dy": iy], model: model, timeout: 4)
                    if j.isOK {
                        lastError = nil
                        reports += jInt(j["reports"]) ?? 0
                    } else {
                        lastError = cleanReplyText(j.replyText)
                    }
                } else {
                    idleTicks += 1
                    if idleTicks >= 3 { break }
                }
                do {
                    try await Task.sleep(nanoseconds: 40_000_000)
                } catch {
                    break
                }
            }
            e.accumDX = 0
            e.accumDY = 0
            if e.pumpGen == gen { e.pumpTask = nil }
        }
    }

    // MARK: 按键保持（串行发送，保证掩码顺序）

    private func toggleButton(_ bit: Int) {
        guard canUse else { return }
        let old = heldMask
        let new = (old & bit) != 0 ? (old & ~bit) : (old | bit)
        heldMask = new
        sendMask(new)
    }

    @MainActor
    private func sendMask(_ mask: Int) {
        let prev = engine.maskTail
        engine.maskTail = Task { @MainActor in
            _ = await prev?.value
            guard !Task.isCancelled else { return }
            let j = await session.hidCall(["action": "mbutton", "mask": mask], model: model, timeout: 5)
            if j.isOK {
                lastError = nil
            } else {
                let msg = cleanReplyText(j.replyText)
                lastError = msg.isEmpty ? "按键发送失败" : msg
                // 掩码发送失败：本地状态清零并尽力全部释放，避免“看起来按住/实际没按住”的不一致
                heldMask = 0
                _ = await session.hidCall(["action": "releaseall"], model: model, timeout: 5)
            }
        }
    }

    // MARK: 滚轮 / 全部释放 / 清理

    @MainActor
    private func sendWheel(_ delta: Int) async {
        wheelBusy = true
        defer { wheelBusy = false }
        let j = await session.hidCall(["action": "mouse", "dx": 0, "dy": 0, "wheel": delta], model: model, timeout: 5)
        if j.isOK {
            lastError = nil
            reports += jInt(j["reports"]) ?? 0
        } else {
            let msg = cleanReplyText(j.replyText)
            lastError = msg.isEmpty ? "滚轮发送失败" : msg
        }
    }

    @MainActor
    private func releaseAll() async {
        cancelPump()
        heldMask = 0
        let j = await session.hidCall(["action": "releaseall"], model: model, timeout: 5)
        if j.isOK {
            lastError = nil
        } else {
            let msg = cleanReplyText(j.replyText)
            lastError = msg.isEmpty ? "释放失败" : msg
        }
    }

    private func cancelPump() {
        engine.active = false
        engine.accumDX = 0
        engine.accumDY = 0
        engine.pumpGen += 1
        engine.pumpTask?.cancel()
        engine.pumpTask = nil
        dragging = false
    }

    @MainActor
    private func resetLocal() {
        cancelPump()
        heldMask = 0
    }

    /// 离开页面时：若本地仍认为有键按住（且未处于锁定），补发 releaseall 防粘键
    private func releaseHeldIfNeeded() {
        cancelPump()
        guard heldMask != 0 else { return }
        heldMask = 0
        guard !session.inputBlocked else { return }
        let m = model
        let s = session
        Task { @MainActor in
            _ = await s.hidCall(["action": "releaseall"], model: m, timeout: 4)
        }
    }
}
