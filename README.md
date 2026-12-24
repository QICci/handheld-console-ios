# 设备控制台 iOS 客户端（HandheldConsole）

RG40XX-V 掌机「设备控制台」的原生 iOS 客户端，SwiftUI（iOS 17+），通过局域网 HTTP 接口（webd，默认 8080 端口）与掌机通信，用来替代原来的网页控制台。

## 功能

- **控制**：查看连接状态 / 协议 / 电池；掌机屏幕实时预览（`/api/screen.png`）；发送文字到掌机（USB 键盘键入，支持中断）；快捷组合键。
- **终端**：远程执行命令（`/api/exec`），带超时设置与历史输出。
- **网络**：WiFi 状态、扫描、连接（输入密码）、断开；蓝牙状态、扫描、尝试连接/断开。
- **系统**：屏幕亮度、音量滑块（每秒与设备双向同步：掌机按键/菜单调整后 App 自动跟上）；存储与分区列表；系统信息；重启 / 关机。
- **设置**：设备地址、扫码绑定说明、解绑、关于。
- **扫码绑定**：掌机 M 菜单二维码内容为 `hhctl://bind?host=<ip>&port=8080&key=<6位密钥>`，用 iPhone 相机扫码即可打开本 App 并自动带上地址、端口和配对密钥（`CFBundleURLTypes` 注册了 `hhctl` scheme）。
- **配对密钥**：设备端（webd 8080 / wifid 8765）除 ping 外所有接口都要求配对密钥（`X-Pair-Key` 头 / `key` 参数 / wifid JSON 的 `key` 字段），密钥在掌机二维码下方显示。手动绑定需填写密钥；设置页可查看当前密钥与重新绑定。
- **绑定状态**：掌机二维码下方显示「设备端服务已就绪/未就绪」，再接「设备暂未绑定 / 设备已绑定，客户端未在线 / 设备已绑定，客户端在线」；只有带密钥的客户端绑定/心跳（App 每 5 秒向 `/api/client/bind` 心跳，PC 客户端发 wifid `bind` 命令）才算在线，SSH 等远程操作不算。
- **自动刷新**：开启后刷屏按钮固定为不可点击的「自动刷新中…」+ 转圈，不再闪烁。
- **WiFi 信号格数**：附近 WiFi 列表按信号强度（dBm）显示 1–4 格柱状条，不再是统一图标。
- **界面**：iOS 26 使用原生 Liquid Glass（`glassEffect` / `.buttonStyle(.glass)` / `.glassProminent`，跟随系统「液态玻璃」透明度与色调设置）；iOS 17–25 自动回退到实心卡片 + 描边按钮。
- **记忆**：掌机屏幕「自动刷新」开关与刷新间隔（0.5 / 1 / 2 秒）、终端超时时间、设备地址等都会记住上次选择。
- **组合键反馈**：发送快捷组合键时按钮显示「发送中…」，发送中禁用其他组合键，完成后有「已发送 xxx」提示，失败弹窗。

## 目录结构

```
project.yml                     XcodeGen 工程描述
Supporting/Info.plist           应用信息（含 hhctl URL scheme、ATS 允许 HTTP）
HandheldConsole/                SwiftUI 源码
  HandheldConsoleApp.swift      @main 入口，onOpenURL 处理扫码绑定
  AppModel.swift                AppModel（host/port/绑定状态）+ DeviceStore（状态轮询）
  Models.swift                  设备接口数据模型与 JSON 宽松解析
  APIClient.swift               HTTP 客户端（GET/POST/超时）
  RootView.swift                Onboarding + 5 Tab 主界面
  Components.swift              Card/按钮/ErrorBanner/屏幕预览等
  ControlView.swift / TerminalView.swift / NetworkView.swift / SystemView.swift / SettingsView.swift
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

## 更新记录

- **v1.2**（2026-12-25）：配对密钥鉴权（扫码深链带 key、请求带 `X-Pair-Key`）；绑定状态细分（服务就绪 / 未绑定 / 已绑定但客户端未在线 / 已绑定且客户端在线）；WiFi 列表按信号强度显示格数；自动刷新时按钮固定为「自动刷新中…」。
- **v1.1**（2026-12-24）：液态玻璃（iOS 26）；亮度/音量双向同步；自动刷新开关记忆 + 0.5/1/2 秒间隔；终端超时记忆；组合键发送反馈；绑定心跳与设备端「已绑定：IPHONE / PC」。
- **v1.0**（2026-12-24）：首个版本，5 个 Tab（控制/终端/网络/系统/设置），扫码绑定。

## 与网页版的关系

设备端 `webui.html` 与 `/` 路由保留未动（历史兼容，可继续用浏览器访问），但 iPhone 上推荐使用本 App。
