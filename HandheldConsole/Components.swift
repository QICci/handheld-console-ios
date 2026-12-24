import SwiftUI

// MARK: - 液态玻璃（iOS 26）兼容层

/// 全局背景：低版本是分组背景色；iOS 26 上额外铺一层柔和色块给液态玻璃折射。
struct AppBackground: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            Circle()
                .fill(Color(red: 0.16, green: 0.52, blue: 0.95).opacity(0.20))
                .frame(width: 320, height: 320)
                .blur(radius: 70)
                .offset(x: -130, y: -260)
            Circle()
                .fill(Color(red: 0.22, green: 0.78, blue: 0.72).opacity(0.16))
                .frame(width: 300, height: 300)
                .blur(radius: 80)
                .offset(x: 150, y: 300)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 卡片表面：iOS 26 用原生 Liquid Glass（受系统外观里的液态度调节）；低版本用实心卡片 + 描边。
    @ViewBuilder
    func glassSurface(cornerRadius: CGFloat = 20) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground)))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
        }
    }
}

/// 按钮液态玻璃样式：iOS 26 用系统 .glass / .glassProminent，低版本回退 .bordered / .borderedProminent。
struct GlassButtonStyleModifier: ViewModifier {
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

// MARK: - 通用组件

struct Card<Content: View>: View {
    var title: String? = nil
    var systemImage: String? = nil
    @ViewBuilder var content: () -> Content

    init(title: String? = nil, systemImage: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 6) {
                    Image(systemName: systemImage ?? "circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.headline)
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 20)
    }
}

struct ActionButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .accentColor
    var disabled: Bool = false
    var progress: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if progress {
                    ProgressView().controlSize(.mini)
                } else if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 6)
        }
        .modifier(GlassButtonStyleModifier(prominent: true))
        .tint(tint)
        .disabled(disabled)
    }
}

struct GhostButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .accentColor
    var disabled: Bool = false
    var progress: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if progress {
                    ProgressView().controlSize(.mini)
                } else if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, 6)
        }
        .modifier(GlassButtonStyleModifier(prominent: false))
        .tint(tint)
        .disabled(disabled)
    }
}

/// WiFi 信号格数：按 "−55 dBm" 这类信号值显示 1~4 格（越强格数越多）
struct SignalBars: View {
    let signal: String

    private var level: Int {
        let cleaned = signal.replacingOccurrences(of: "−", with: "-")
        let token = cleaned.split(separator: " ").first.map(String.init) ?? cleaned
        guard let dbm = Int(token) else { return 0 }
        if dbm >= -60 { return 4 }
        if dbm >= -70 { return 3 }
        if dbm >= -80 { return 2 }
        if dbm >= -90 { return 1 }
        return 0
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: CGFloat(5 + i * 4))
            }
        }
        .accessibilityLabel(level > 0 ? "信号 \(level) 格" : "信号未知")
    }
}

struct Pill: View {
    let text: String
    var color: Color = .accentColor

    var body: some View {
        if #available(iOS 26.0, *) {
            Text(text)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(color)
                .glassEffect(.regular.tint(color.opacity(0.30)), in: Capsule())
        } else {
            Text(text)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.16)))
                .foregroundStyle(color)
        }
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(valueColor)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ErrorBanner: View {
    let message: String?

    var body: some View {
        if let message, !message.isEmpty {
            if #available(iOS 26.0, *) {
                banner(message)
                    .glassEffect(.regular.tint(.orange.opacity(0.35)),
                                 in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                banner(message)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.12)))
            }
        }
    }

    private func banner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.footnote)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
    }
}

/// 通用提示条：暂停锁定 / 纯键盘模式 / 旧固件降级等（非错误，但需要用户注意）
struct NoticeBanner: View {
    let message: String
    var color: Color = .orange
    var systemImage: String = "exclamationmark.triangle.fill"

    var body: some View {
        if #available(iOS 26.0, *) {
            row
                .glassEffect(.regular.tint(color.opacity(0.30)),
                             in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            row
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(0.12)))
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .font(.footnote.weight(.semibold))
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
    }
}

/// 导航入口行（跳转到 v2 子页面：虚拟触控板 / 特殊键 / 片段库）
struct LinkRow<Destination: View>: View {
    let title: String
    var systemImage: String = "chevron.right.circle"
    var subtitle: String? = nil
    var tint: Color = .accentColor
    var disabled: Bool = false
    @ViewBuilder var destination: () -> Destination

    init(title: String, systemImage: String = "chevron.right.circle", subtitle: String? = nil,
         tint: Color = .accentColor, disabled: Bool = false,
         @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.systemImage = systemImage
        self.subtitle = subtitle
        self.tint = tint
        self.disabled = disabled
        self.destination = destination
    }

    var body: some View {
        if disabled {
            rowContent
                .opacity(0.5)
        } else {
            NavigationLink {
                destination()
            } label: {
                rowContent
            }
            .buttonStyle(.plain)
        }
    }

    private var rowContent: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemBackground))
        )
        .contentShape(Rectangle())
    }
}

struct AlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct SpinnerRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct ScreenPreview: View {
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?
    @State private var lastError: String?
    @State private var loading = false
    // 记忆：自动刷新开关与刷新间隔（退出重进保持上次选择）
    @AppStorage("screenAutoRefresh") private var auto = false
    @AppStorage("screenAutoRefreshInterval") private var interval = 1.0

    var body: some View {
        Card(title: "掌机屏幕", systemImage: "rectangle.on.rectangle") {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black)
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(loading ? "正在获取…" : "点击刷新查看掌机屏幕")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ErrorBanner(message: lastError)
            HStack(spacing: 8) {
                // 自动刷新开启时：按钮固定为不可点击的「自动刷新中…」+ 转圈，不再随每次请求在 刷新屏幕/刷新中 间跳动
                GhostButton(title: auto ? "自动刷新中…" : (loading ? "刷新中…" : "刷新屏幕"),
                            systemImage: auto ? nil : "arrow.clockwise",
                            disabled: auto || loading,
                            progress: auto) {
                    Task { await load() }
                }
                Toggle(isOn: $auto) {
                    Text("自动刷新").font(.footnote)
                }
                .fixedSize()
            }
            if auto {
                HStack(spacing: 8) {
                    Text("刷新间隔").font(.footnote).foregroundStyle(.secondary)
                    Picker("刷新间隔", selection: $interval) {
                        Text("0.5 秒").tag(0.5)
                        Text("1 秒").tag(1.0)
                        Text("2 秒").tag(2.0)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .task {
            await load()
        }
        .task(id: "\(auto)-\(interval)") {
            guard auto else { return }
            while !Task.isCancelled && auto {
                let ns = UInt64(max(0.25, interval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                if Task.isCancelled || !auto { break }
                await load()
            }
        }
    }

    @MainActor
    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let data = try await model.client.getData("/api/screen.png", timeout: 20)
            if let ui = UIImage(data: data) {
                image = ui
                lastError = nil
            } else {
                lastError = "截图数据无法解析"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
