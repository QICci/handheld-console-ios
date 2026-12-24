# 设备控制台 iOS 客户端（HandheldConsole）

RG40XX-V 掌机「设备控制台」的原生 iOS 客户端，SwiftUI（iOS 17+）。v1.2 的功能走局域网 HTTP 接口（webd，默认 8080 端口）；v2 新增的会话/片段库/HID 走 wifid 的 TCP 行 JSON 接口（默认 8765 端口）；v2.1 新增可选 TLS（自签证书指纹固定，失败回退明文）。用来替代原来的网页控制台。

## 功能

- **控制**：查看连接状态 / 协议 / 电池；掌机屏幕实时预览（`/api/screen.png`）；发送文字到掌机（USB 键盘键入，支持中断）；快捷组合键。
- **终端**：远程执行命令（`/api/exec`），带超时设置与历史输出。
- **网络**：WiFi 状态、扫描、连接（输入密码）、断开；蓝牙状态、扫描、尝试连接/断开。
- **系统**：屏幕亮度、音量滑块（每秒与设备双向同步：掌机按键/菜单调整后 App 自动跟上）；存储与分区列表；系统信息；重启 / 关机。
- **设置**：设备地址、扫码绑定说明、解绑、关于、传输加密（TLS）状态与证书指纹。
- **扫码绑定**：掌机 M 菜单二维码内容为 `hhctl://bind?host=<ip>&port=8080&key=<6位密钥>`，用 iPhone 相机扫码即可打开本 App 并自动带上地址、端口和配对密钥（`CFBundleURLTypes` 注册了 `hhctl` scheme）。
- **配对密钥**：设备端（webd 8080 / wifid 8765）除 ping 外所有接口都要求配对密钥（`X-Pair-Key` 头 / `key` 参数 / wifid JSON 的 `key` 字段），密钥在掌机二维码下方显示。手动绑定需填写密钥；设置页可查看当前密钥与重新绑定。
- **绑定状态**：掌机二维码下方显示「设备端服务已就绪/未就绪」，再接「设备暂未绑定 / 设备已绑定，客户端未在线 / 设备已绑定，客户端在线」；只有带密钥的客户端绑定/心跳（App 每 5 秒向 `/api/client/bind` 心跳，PC 客户端发 wifid `bind` 命令）才算在线，SSH 等远程操作不算。
- **自动刷新**：开启后刷屏按钮固定为不可点击的「自动刷新中…」+ 转圈，不再闪烁。
- **WiFi 信号格数**：附近 WiFi 列表按信号强度（dBm）显示 1–4 格柱状条，不再是统一图标。
- **界面**：iOS 26 使用原生 Liquid Glass（`glassEffect` / `.buttonStyle(.glass)` / `.glassProminent`，跟随系统「液态玻璃」透明度与色调设置）；iOS 17–25 自动回退到实心卡片 + 描边按钮。
- **记忆**：掌机屏幕「自动刷新」开关与刷新间隔（0.5 / 1 / 2 秒）、终端超时时间、设备地址等都会记住上次选择。
- **组合键反馈**：发送快捷组合键时按钮显示「发送中…」，发送中禁用其他组合键，完成后有「已发送 xxx」提示，失败弹窗。
- **v2 会话与控制权**（wifid `session` / 控制页「会话与控制权」卡片）：本机以 `iphone:<id>` 身份每 4.5 秒心跳（回前台立即心跳+刷新，退后台停止心跳并释放所有按住的 HID 按键）；显示当前控制者、我的角色（操作者/观察者）、控制策略；按钮：申请控制（claim）、接管控制（takeover，先弹确认）、释放控制（release）、策略切换（owner/open，仅操作者）、暂停（pause）、恢复（resume）、紧急停止（estop，红色，任何在线客户端可用）。暂停时显示「已暂停，输入被锁定」并禁用文字/组合键/片段/HID 等发送类控件。策略为 owner 时只有操作者能发送输入，open 时任意在线客户端可发送。
- **v2 片段库**（wifid `snippets` / `snippet_send` / `snippet_status` / `abort`；控制页「片段库」）：列表、新建/编辑/删除、行间延时（5–200ms）、发送前预览字数/行数/预计耗时；异步发送并入队，显示进度（已发送行数/总行数/已键入字数）与状态，可随时「中断发送」。模板变量 `{{name}}` 在客户端弹窗填值后把替换结果交给设备发送。敏感模式：SecureField 遮挡输入、只显示字符数、不保存到片段库、不写日志、成功后立即清空输入框；进度只含行数/字数不含正文。
- **v2 虚拟触控板**（wifid `hid`；控制页「虚拟触控板」）：在触控区拖动 → 约 40ms 节拍发送相对位移 `mouse dx/dy`；左/中/右键点击切换保持/松开（`mbutton mask`，bit0 左/1 右/2 中）；滚轮上/下；按住左键再拖动即拖拽；「全部释放」与离开页面/退后台时自动释放防粘键。显示设备 HID 状态（enabled/协议/布局/Caps·Num·Scroll Lock/当前鼠标按键掩码）。设备端 `mode=="keyboard"`（纯键盘模式）或 disabled 时禁用触控板并提示原因。
- **v2 特殊键面板**（combo 命令）：F1–F12、方向键、Home/End/PgUp/PgDn/Del/Ins、Enter/Tab/Esc/Backspace/Space/PrtSc，可先点选 Ctrl/Alt/Shift/Win 修饰键；每个键通过 combo 发送，发送中禁用并显示「…」。
- **v2 键盘布局**：控制页可选 US / UK / DE，`type` 与 `snippet_send` 均携带 `layout`。
- **v2 兼容降级**：旧固件对 `session` / `snippets` / `hid` 返回未知命令（ERR 未知命令）时不崩溃、不影响 v1.2 功能，界面显示「设备端需升级」；wifid 连不上时判定为观察者/不锁定本地输入，文字与组合键仍会回退 webd HTTP 发送。
- **v2.1 可选 TLS**（`TLSSecurity.swift` + `APIClient` / `WifiClient`）：
  - 设备端 `wifid` 的 `tls` 命令返回 `{ok:true,reply:"TLS",wifid_port:8766,web_port:8443,fp:"<sha256 hex>"}`，或 `/api/status` 带 `tls:{enabled:true,wifid_port:8766,web_port:8443,fp:"<hex>"}`；`fp` 是设备自签证书 DER 的 SHA-256（小写 hex）。字段缺失/未知按“无 TLS”处理，完全兼容旧固件。
  - 进入主界面（或设备/绑定变化）时用明文探测一次设备 TLS 信息：首次发现即固定指纹并启用加密（TOFU）；之后发现指纹不一致只提示「发现新指纹，待确认」，不会静默覆盖，也不影响当前连接；用户可在设置里「信任新指纹」或「清除固定指纹」。
  - 已固定且启用时：HTTP 客户端优先 `https://host:8443`，wifid 行 JSON 优先 TLS `host:8766`。自签证书不走系统根证书信任：URLSession delegate / Network.framework 的 TLS verify block 取出服务器叶证书，用 SHA-256(证书 DER) 与固定指纹逐一比对，一致才放行；HTTP 网络失败回退一次明文 8080，wifid 仅在请求正文尚未发出时（TLS 端口未监听 / 握手失败 / 连接超时）回退明文 8765；**指纹不匹配则拒绝连接且不回退明文**。
  - 设置页「传输加密（TLS）」卡片显示状态、已固定指纹（分组展示、可选中复制）、TLS 端口；提供「重新检测 TLS」「信任新指纹…」「清除固定指纹」。

## 目录结构

```
project.yml                     XcodeGen 工程描述
Supporting/Info.plist           应用信息（含 hhctl URL scheme、ATS 允许 HTTP）
HandheldConsole/                SwiftUI 源码
  HandheldConsoleApp.swift      @main 入口，onOpenURL 处理扫码绑定
  AppModel.swift                AppModel（host/port/绑定状态）+ DeviceStore（状态轮询）
  Models.swift                  设备接口数据模型与 JSON 宽松解析
  APIClient.swift               HTTP 客户端（GET/POST/超时）
  TLSSecurity.swift             TLS 证书指纹（DER SHA-256）计算/固定校验、URLSession delegate、TLS 通告解析
  RootView.swift                Onboarding + 5 Tab 主界面
  Components.swift              Card/按钮/ErrorBanner/屏幕预览等
  ControlView.swift / TerminalView.swift / NetworkView.swift / SystemView.swift / SettingsView.swift
  WifiClient.swift               wifid TCP 行 JSON 短连接客户端（每请求一行：cmd/key → 一行 JSON 回复）
  SessionStore.swift            v2 会话心跳/控制权/暂停急停/输入（type·combo·abort，回退 webd）/HID 调用
  SessionCard.swift             会话与控制权卡片（控制者/角色/策略/暂停/恢复/急停）
  SnippetsStore.swift           片段库状态、模板/预览/发送轮询/中断
  SnippetsView.swift            片段库页面、发送确认、敏感发送、新建/编辑
  TouchpadView.swift            虚拟触控板（相对鼠标、保持式按键、滚轮、拖拽）
  SpecialKeysView.swift         特殊键面板
  Assets.xcassets               App 图标、主题色
tools/make_icon.py              用 Pillow 生成 1024 图标
.github/workflows/build-ios.yml GitHub Actions：macOS 上生成工程并构建未签名 ipa
```

## 构建

### GitHub Actions（推荐，无需 Mac）

push 到 `main` 或在 Actions 页手动触发 **Build iOS IPA**，完成后在该次运行页下载 artifact `HandheldConsole-ipa`（`HandheldConsole.ipa`，未签名）。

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

1. 掌机联网（与 iPhone 同一局域网）。
2. 掌机上按 M 键打开菜单，用相机扫描左侧二维码 → 打开「设备控制台」→ 自动绑定进入主界面。
3. 也可以首次打开 App 时手动输入设备地址、端口与二维码下方的 6 位密钥。
4. v2 功能使用 wifid 的 TCP 行 JSON 端口（默认 8765）。设置页可修改「wifid 端口」；扫码深链也支持可选的 `&wifid=<端口>` 参数覆盖。若掌机固件较旧：控制页顶部只显示 v1.2 的原有功能，v2 卡片/页面会提示「设备端需升级」。
5. 若掌机固件支持 TLS：首次进入主界面会自动固定设备证书指纹并优先加密（设置页「传输加密（TLS）」可查看/重新检测/清除）。若设备重新生成了证书，App 会提示「发现新指纹，待确认」，核对指纹后点「信任新指纹…」才会更新；指纹不匹配时拒绝连接，不会明文回退。

## 更新记录

- **v2.1**（2026-12-25）：可选 TLS（设备端 `tls` 命令 / `/api/status` 的 `tls` 对象）：自签证书 DER SHA-256 指纹固定（TOFU，按 host 记忆）、wifid TCP TLS（Network.framework + Security verify block + CryptoKit 二次比对）与 webd HTTPS（URLSession delegate）优先加密、网络失败回退明文、指纹不匹配拒绝且不回退、新指纹候选待确认、设置页「传输加密（TLS）」卡片。保留 v2.0 全部功能。
- **v2.0**（2026-12-25）：会话与控制权（心跳/申请/接管/释放/策略/暂停/恢复/紧急停止）；片段库（增删改查、延时、预览、进度与中断、模板变量、敏感模式）；虚拟触控板（相对鼠标、按键保持、滚轮、拖拽、纯键盘模式禁用）；特殊键面板；US/UK/DE 键盘布局；旧固件优雅降级。保留全部 v1.2 功能与液态玻璃样式。
- **v1.2**（2026-12-25）：配对密钥鉴权（扫码深链带 key、请求带 `X-Pair-Key`）；绑定状态细分（服务就绪 / 未绑定 / 已绑定但客户端未在线 / 已绑定且客户端在线）；WiFi 列表按信号强度显示格数；自动刷新时按钮固定为「自动刷新中…」。
- **v1.1**（2026-12-24）：液态玻璃（iOS 26）；亮度/音量双向同步；自动刷新开关记忆 + 0.5/1/2 秒间隔；终端超时记忆；组合键发送反馈；绑定心跳与设备端「已绑定：IPHONE / PC」。
- **v1.0**（2026-12-24）：首个版本，5 个 Tab（控制/终端/网络/系统/设置），扫码绑定。

## 与网页版的关系

设备端 `webui.html` 与 `/` 路由保留未动（历史兼容，可继续用浏览器访问），但 iPhone 上推荐使用本 App。
