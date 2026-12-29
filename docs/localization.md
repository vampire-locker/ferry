# 本地化与外观

应用支持简体中文和英文，开发语言与未知系统语言的回退为简体中文。界面语言默认跟随系统，也可在“设置 → 外观与语言”中随时切换；切换后在当前进程内即时生效，并自动同步主窗口标题、菜单栏与后续传输引擎消息。传输或本地工具正在运行时禁止切换语言，避免单次任务中混用语言。

## 资源与调用

- `Sources/FerryCore/Resources/<语言>.lproj/Localizable.strings` 包含界面、文件类型、动态状态与 Swift 错误文案。
- Swift 用 `L10n.text("文案")`，动态内容用 `L10n.text("共 \(count) 项")`。`LocalizedMessage` 将插值参数独立为 `%@`，用户文件名与实际数值不参与翻译键。`L10n` 使用带锁缓存的运行时语言状态，支持并发读取和 `L10n.setLanguage(_:)` 热切换。
- `engine/internal/i18n/locales/<语言>.json` 包含 Go helper 的状态、错误和操作名称；用 `i18n.Text("文案")` 取模板，仍通过 `fmt` 格式化或包装错误，保留 `%w`、`errors.Is` 和 `errors.As` 语义。Go 侧通过带 `sync.RWMutex` 保护的 `i18n.SetLanguage` 支持 `--serve` 会话内无断连热切换。
- `Resources/Localizations/<语言>.lproj/InfoPlist.strings` 包含系统显示名称与磁盘权限说明。
- `scripts/check_localization.py` 已接入 `./scripts/test.sh`，自动静态校验 Swift 源码所有 `L10n.text(...)` 键、Go 源码所有 `i18n.Text(...)` 键、中英文词典完整性、占位符匹配及 `InfoPlist.strings` 一致性。

中英文资源使用相同的开发语言模板作为稳定键。翻译须保留参数数量和类型；Swift 的 `%@` 可用 `%1$@` 等位置标记调整顺序，格式化文案中的字面百分号写成 `%%`。Go 的 `%d`、`%s`、`%q`、`%w` 等不能随意更改。不要把用户文件名或引擎返回的动态错误整段当成翻译键，也不要按翻译后的展示文本判断业务状态。

## 新增语言

1. 复制上述三组资源到新语言目录，使用 BCP-47 语言标识，例如 `fr`、`ja`、`pt-BR`，补全翻译并保留占位符。
2. 在 `Sources/FerryCore/Localization.swift` 的 `AppLanguage` 中注册语言标识与本国语言名称。跟随系统的匹配会读取此注册列表，缺失翻译回退开发语言。
3. 将语言标识加入 `Resources/Info.plist` 的 `CFBundleLocalizations`，让 macOS 菜单、应用名称与权限界面识别该语言。
4. `Package.swift` 自动处理 Swift 本地化目录；Go 的 embed 自动包含 JSON；`scripts/build-app.sh` 自动复制 Swift 资源包和系统本地化目录。运行构建即可生成含资源的应用。

应用优先从 `.app/Contents/Resources/Ferry_FerryCore.bundle` 读取 Swift 资源，SwiftPM 开发环境使用 `Bundle.module`；不能依赖开发机器的绝对构建路径。SwiftPM 会将部分目录名规范为小写，资源解析兼容此命名。

`EngineRunner` 为子进程设置 `FERRY_LANGUAGE` 并在每次发送的 `EngineRequest` 中默认附带当前 `language` 字段（CLI 省略该字段时回退 `FERRY_LANGUAGE` 或简体中文）。Go helper 仅在无活动下载任务（`downloads.job == nil`）时应用新请求携带的 `language`，确保单次传输任务内语言一致，且无需为了切换语言断开已授权的 USB 会话。报告的结构、状态值、原始文件名、`传输报告.json`、`任务记录.ndjson` 与任务目录前缀保持既有契约。

## 语言偏好与外观

语言偏好保存在 `appLanguage`；显式语言同步到应用偏好域的 `AppleLanguages`，跟随系统时移除此覆盖，同时即时调用 `L10n.setLanguage` 并递增 `AppModel.localizationRevision` 驱动界面、菜单栏与保活浏览页刷新。未设置语言或外观时分别使用跟随系统，不覆盖操作系统的全局偏好。

`AppAppearance` 定义跟随系统、浅色和深色，保存在 `appearance`。仅由 AppKit 的 NSApp.appearance 驱动外观：浅色/深色分别设为 aqua/darkAqua，跟随系统清空应用覆盖。`FerryTheme` 使用基于 `NSColor(name:dynamicProvider:)` 的动态语义令牌提供浅深色背景、侧栏、卡片表面、边框与分类色，主窗口、内嵌设置页和 SwiftUI 托管内容统一继承 `NSApp.appearance`，不再叠加 preferredColorScheme 或单独固定窗口外观，避免从显式颜色切回系统时标题栏与内容不同步。视频画面区域保持播放器自身样式。

浏览页的独立 NSHostingView 显式接收界面 locale 与品牌 tint，颜色外观仍从 AppKit 窗口继承；隐藏或切页不会固定另一套 ColorScheme。

任务进度条的小舟和水面图层通过继承的 effectiveAppearance 更新配色，深色下提高绿色的亮度，不覆盖窗口外观。进度条提供中英文“下载进度”及实际百分比的辅助功能文本；码头和小旗整体的可见右缘对齐轨道终点；码头、小旗及船锚沿用绿色与语义灰色，失败浮标使用系统橙色并随外观刷新。减少动态效果时移除浮动、进度插值与靠岸动画，直接显示对应场景，不改变真实传输进度。

本地工具的重命名图标统一取自 LocalTool.rename.symbol，使用 square.and.pencil，卡片与详情页保持一致。
