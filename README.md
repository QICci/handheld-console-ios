# 设备控制台 iOS 客户端（HandheldConsole）

RG40XX-V 掌机「设备控制台」的原生 iOS 客户端，SwiftUI（iOS 17+）。v1.3 起只通过局域网 HTTPS 接口（webd，固定端口 8443）与掌机通信，并对设备自签证书做 SHA-256 固定指纹校验；不再使用 HTTP 明文。v1.3.1 在同一安全通道上新增掌机服务开关（震动 / ADB / SSH / 提示音 / WiFi / 蓝牙）。

## 功能

- **TLS 强认证（v1.3）**：只允许 `https://host:8443`，端口固定不可改；手输 host、旧版保存的 `devicePort=8080`、扫码深链里的 `port` 字段都会被规范化/忽略。每次请求都由 `URLSession` 的 `ServerTrust` 校验挑战比对叶证书 DER 的 SHA-256，必须等于固定指纹 `fbba41e8665a2b90c9b8515beb628872eef7e681b46520420cebbd7096d725e4`（设备自签证书，SAN 含 192.168.1.22 / 192.168.4.1）。指纹不符或 TLS 握手失败会报错并拒绝连接，**绝不回退到 HTTP/明文**。错误提示区分「指纹不匹配 / 连接失败 / 密钥错误」；设置页显示当前固定指纹便于核对。
- **掌机服务开关（v1.3.1）**：设置页新增「掌机设置」卡，含震动（vib）、ADB（adb）、SSH（ssh）、提示音（snd）四个 Toggle；网络页 WiFi 与蓝牙分区标题行各加对应开关。状态读取 `GET /api/status` 的 `services`（`vib` 缺失时按开启兼容；旧固件没有 `services` 时开关保持不可用）；切换调用 `POST /api/services`，JSON `{"key":"vib"|"adb"|"ssh"|"snd"|"wifi"|"bt","on":true|false}`，返回 `{"ok":bool,"reply":str,"services":{...}}`。成功以返回的 `services` 更新本地状态；失败 toast 设备 `reply`（或超时/TLS 错误原因），随后重新拉 `/api/status`，请求期间显示转圈并禁用开关，超时/失败不会卡住界面。关闭或开启 WiFi 前先确认（关闭后掌机自动开热点、当前连接会断开；开启后掌机连接已保存网络并关闭热点）；蓝牙开关同样先确认并提示当前连接可能短暂中断；`bt_hw=false` 时蓝牙开关禁用。所有请求仍走原有 HTTPS 8443 + 固定证书指纹通道，不引入 v2 功能。
- **控制**：查看连接状态 / 协议 / 电池；掌机屏幕实时预览（`/api/screen.png`）；发送文字到掌机（USB 键盘键入，支持中断）；快捷组合键。
- **终端**：远程执行命令（`/api/exec`），带超时设置与历史输出。
- **网络**：WiFi 状态、扫描、连接（输入密码）、断开，以及 WiFi 分区标题行的 WiFi 服务开关（确认后切换）；蓝牙状态、扫描、尝试连接/断开，以及蓝牙分区标题行的蓝牙服务开关（确认后切换，无蓝牙硬件时禁用）。
- **系统**：屏幕亮度、音量滑块（每秒与设备双向同步：掌机按键/菜单调整后 App 自动跟上）；存储与分区列表；系统信息；重启 / 关机。
- **设置**：设备地址、固定的 HTTPS 8443 端口显示、「掌机设置」（震动 / ADB / SSH / 提示音开关）、安全连接（固定证书指纹）卡片、扫码绑定说明、解绑、关于。
- **扫码绑定**：掌机 M 菜单二维码内容为 `hhctl://bind?host=<ip>&port=8080&key=<6位密钥>`（旧版二维码可能仍带 `port=8080`），用 iPhone 相机扫码即可打开本 App 并自动带上地址与配对密钥（`CFBundleURLTypes` 注册了 `hhctl` scheme）。v1.3 客户端只取 `host` 与 `key`，忽略二维码里的 `port`，一律使用 HTTPS 8443。
- **配对密钥**：设备端除 ping 外所有接口都要求配对密钥（`X-Pair-Key` 头 / `?key=`）；App 的所有请求（包括 `/api/status`、屏幕预览、轮询、心跳）都走 HTTPS 8443 并带 `X-Pair-Key`。密钥在掌机二维码下方显示，手动绑定需填写；设置页可查看当前密钥与重新绑定。
- **绑定状态**：掌机二维码下方显示「设备端服务已就绪/未就绪」，再接「设备暂未绑定 / 设备已绑定，客户端未在线 / 设备已绑定，客户端在线」；只有带密钥的客户端绑定/心跳（App 每 5 秒向 `/api/client/bind` 心跳，PC 客户端发 wifid `bind` 命令）才算在线，SSH 等远程操作不算。
- **自动刷新**：开启后刷屏按钮固定为不可点击的「自动刷新中…」+ 转圈，不再闪烁。
- **WiFi 信号格数**：附近 WiFi 列表按信号强度（dBm）显示 1–4 格柱状条，不再是统一图标。
- **界面**：iOS 26 使用原生 Liquid Glass（`glassEffect` / `.buttonStyle(.glass)` / `.glassProminent`，跟随系统「液态玻璃」透明度与色调设置）；iOS 17–25 自动回退到实心卡片 + 描边按钮。
- **记忆**：掌机屏幕「自动刷新」开关与刷新间隔（0.5 / 1 / 2 秒）、终端超时时间、设备地址等都会记住上次选择（端口不再记忆，固定 HTTPS 8443）。
- **组合键反馈**：发送快捷组合键时按钮显示「发送中…」，发送中禁用其他组合键，完成后有「已发送 xxx」提示，失败弹窗。
- **版本边界**：v1.3.1 = v1.3 功能基线（v1.2 + TLS 强认证）+ 掌机服务开关（仅复用 webd 的 `/api/status`、`/api/services`）；不包含 v2.0/v2.1 的会话/片段库/虚拟触控板/特殊键/wifid TCP 客户端，也没有“TLS 不可用时回退明文”的可选模式。

## 常见错误

| 提示 | 含义 / 处理 |
| --- | --- |
| **指纹不匹配** | 设备出示的叶证书 SHA-256 与 App 固定指纹不一致，连接已被拒绝且不会回退 HTTP。设置 →「安全连接（TLS 固定指纹）」可核对固定值；若设备端没有更换过证书，请检查是否连到了错误的设备或被中间人劫持。 |
| **连接失败** | 设备离线、不在同一局域网、8443 未监听，或 TLS 握手失败/超时。请确认掌机已联网且 webd HTTPS 8443 正常运行。 |
| **密钥错误** | 设备以 HTTP 401/403 或鉴权失败回复拒绝了配对密钥。请核对二维码下方 6 位密钥，在设置里重新填写或重新扫码。 |

## 目录结构

```
project.yml                     XcodeGen 工程描述（版本 1.3.1 / build 7）
Supporting/Info.plist           应用信息（含 hhctl URL scheme）
HandheldConsole/                SwiftUI 源码
  HandheldConsoleApp.swift      @main 入口，onOpenURL 处理扫码绑定
  AppModel.swift                AppModel（host/固定 HTTPS 8443/绑定状态）+ DeviceStore（状态轮询）
  Models.swift                  设备接口数据模型与 JSON 宽松解析
  APIClient.swift               强制 HTTPS 8443 的客户端（X-Pair-Key、ServerTrust 指纹校验、错误分类）
  TLSSecurity.swift             固定指纹常量、叶证书 DER SHA-256、URLSession 证书校验 delegate
  RootView.swift                Onboarding + 5 Tab 主界面
  Components.swift              Card/按钮/ErrorBanner/屏幕预览/SignalBars 等
  ServiceControls.swift         v1.3.1 掌机服务开关：ServiceKey、确认信息、标题行开关、设置行与底部 toast
  ControlView.swift / TerminalView.swift / NetworkView.swift / SystemView.swift / SettingsView.swift
  Assets.xcassets               App 图标、主题色
tools/make_icon.py              用 Pillow 生成 1024 图标
.github/workflows/build-ios.yml GitHub Actions：macOS 上生成工程并构建未签名 ipa
```

## 构建

### GitHub Actions（推荐，无需 Mac）

push 到 `main` 或在 Actions 页手动触发 **Build iOS IPA**（例如 v1.3.1 分支：`gh workflow run "Build iOS IPA" --ref v1.3.1`），完成后在该次运行页下载 artifact `HandheldConsole-ipa`（`HandheldConsole.ipa`，未签名）。

### 本地（需要 macOS + Xcode 26+，iOS 26 SDK 提供 Liquid Glass API）

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project HandheldConsole.xcodeproj -scheme HandheldConsole -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/HandheldConsole.app Payload/
zip -r HandheldConsole.ipa Payload
```

## 安装到 iPhone

未签名 ipa 需自签：用 Sideloadly / AltStore / TrollStore 等工具以 Apple ID 重签后安装（免费开发者账号有效期 7 天）。应用不需要企业证书。

## 使用

1. 掌机联网（与 iPhone 同一局域网），并确认设备端 webd HTTPS 8443 已启动（证书指纹 `fbba41e8…`）。
2. 掌机上按 M 键打开菜单，用相机扫描左侧二维码 → 打开「设备控制台」→ 自动绑定进入主界面（二维码里的旧 `port=8080` 会被忽略，App 固定使用 HTTPS 8443）。
3. 也可以首次打开 App 时手动输入设备地址与二维码下方的 6 位密钥（端口固定显示 8443，无需填写）。
4. 可在「设置 → 安全连接（TLS 固定指纹）」查看当前固定指纹；「测试连接」会实际走一次 HTTPS 握手并给出明确错误分类。

## 更新记录

- **v1.3.1**（2026-12-26，build 7）：新增掌机服务开关——设置页「掌机设置」卡（震动 vib / ADB / SSH / 提示音 snd）；网络页 WiFi 与蓝牙分区标题行加入对应服务开关，无蓝牙硬件（`bt_hw=false`）时蓝牙开关禁用。状态来自 `GET /api/status` 的 `services`（`vib` 缺失按开启兼容），切换走 `POST /api/services`；成功以返回的 `services` 更新本地，失败 toast 设备 `reply` 或错误原因并重新拉 `/api/status`，请求中超时/失败不会卡住 UI。WiFi 开关先弹确认（关闭后掌机自动开热点、当前连接断开；开启后连接已保存网络并关闭热点），蓝牙开关同样确认并提示连接可能短暂中断。新状态以版本号避免被更早的在途轮询结果覆盖。继续保持 v1.3 的强制 HTTPS 8443 + 固定证书指纹，不引入 v2 功能。
- **v1.3**（2026-12-25，build 6）：只补 TLS 强认证——强制 HTTPS 8443、固定校验设备证书 DER SHA-256 指纹、指纹不符或握手失败拒绝且绝不回退明文、错误区分指纹不匹配/连接失败/密钥错误、设置页显示固定指纹；忽略旧 `port=8080` 设置与二维码 `port` 字段；修正 `project.yml` 版本号缩进及“测试连接”误报，补齐自动刷新按钮转圈所需的 `GhostButton` progress 参数。完整保留 v1.2 的配对密钥、绑定状态、WiFi 信号格数、自动刷新固定态、组合键反馈、液态玻璃等基线功能；不包含 v2.0/v2.1 新增功能与明文回退。
- **v1.2**（2026-12-25）：配对密钥鉴权（扫码深链带 key、请求带 `X-Pair-Key`）；绑定状态细分（服务就绪 / 未绑定 / 已绑定但客户端未在线 / 已绑定且客户端在线）；WiFi 列表按信号强度显示格数；自动刷新时按钮固定为「自动刷新中…」。
- **v1.1**（2026-12-24）：液态玻璃（iOS 26）；亮度/音量双向同步；自动刷新开关记忆 + 0.5/1/2 秒间隔；终端超时记忆；组合键发送反馈；绑定心跳与设备端「已绑定：IPHONE / PC」。
- **v1.0**（2026-12-24）：首个版本，5 个 Tab（控制/终端/网络/系统/设置），扫码绑定。

## 与网页版的关系

设备端 `webui.html` 与 `/` 路由保留未动（历史兼容，可继续用浏览器访问），但 iPhone 上推荐使用本 App。
