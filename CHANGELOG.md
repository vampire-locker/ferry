# 更新日志 (Changelog)

本文件记录渡舟（Ferry）的架构、界面、功能与工程化重要变更。

## 0.2.0 (2026-12-31)

### 新增本地工具
- **第 8 款离线本地工具「图片批量压缩」**：
  - **一键场景预设**：内置「摄影博客相册（AVIF · 88% · 2560px · 留参数清 GPS）」「摄影博客配图（JPG · 85% · 1920px · 清全部 EXIF）」「网页图床通用（WebP · 82% · 1920px · 清全部 EXIF）」「高清原尺寸轻压（原格式 · 90% · 原尺寸 · 完整 EXIF）」，微调任意项自动切为自定义配置且保留当前勾选。
  - **全离线多格式编码**：AVIF / JPG / HEIC / PNG 使用 macOS 14+ 原生 ImageIO 硬件编码；新增静态链接的 Google `libwebp 1.6.0`（BSD-3-Clause，含 `libwebpmux` 与 `libsharpyuv`，固定版本 + SHA-256 校验构建），完全离线输出高质量 WebP 并写入 EXIF 与 ICC 色彩配置。
  - **三档 EXIF 隐私控制与色彩/方向保护**：支持「清除全部 EXIF」「保留拍摄参数，仅清除 GPS（含 IPTC 地点标签）」「完整保留 EXIF」三档；缩放或非正向照片自动烘焙旋转方向并保留 ICC 色彩配置（避免竖图横倒与 Display P3 偏灰）。
  - **单张实时试压放大对比**：支持点击待压缩清单任意照片在内存实时试压，在灯箱内滚轮/双指缩放并**保持缩放与平移位置**一键切换「压缩后 / 原图」，实时显示体积节省比例及从压缩输出字节反解的 EXIF / GPS / ICC 核验状态。
  - **非破坏安全输出**：支持默认输出至独立子目录 `Compressed/` 或自定义目标目录（拒绝与源目录相同、应用包、照片资料库或符号链接）、可选长边缩图（仅缩小不放大）、体积变大自动跳过与不覆盖 `(1)` 编号，原文件始终完全不变；本地工具首页升级为 4 + 4 对称 2×2 布局。

## 0.1.0 (2026-12-29)

### 新平台与连接体验突破
- **原生 iPhone / iPad 只读相册导出（`ImageCaptureCore`）**：
  - 新增 `LiveAppleMediaMonitor`、`AppleMediaEngineRunner`、`AppleMediaTransferSession`、`CompositeDeviceMonitor`、`CompositeEngineRunner` 与 `HybridDeviceSource`，显式隔离 Apple USB VID（`0x05AC`）与 Android MTP，多机接入下始终维持单一活动会话。
  - 解锁并信任电脑即可直连读取照片图库，无需管理员授权或 USB 驱动接管；完整支持筛选排序、缩略图、空格预览、直接/批次/年月归档、EXIF 创建日期写入、64 MiB 空间预检、前置跳过/保留两者/跳过/复核后原子替换冲突弹窗、APFS 原子提交/exFAT 复制校验、同会话取消继续与 SHA-256 报告。
- **Android USB 免密优先连接**：
  - `ferry-engine` 对 `LIBUSB_ERROR_ACCESS` / `LIBUSB_ERROR_BUSY` 显式输出 `state=usb_busy`；`EngineRunner` 改为始终优先尝试普通非提权连接。
  - 新增当前用户级 `DarwinCameraDaemonReleaser`（纯 Darwin `libproc`，严格限定 `pbi_uid == getuid()` 且进程名为 `ptpcamerad`）与活动 iOS 会话互斥守卫，自动免密释放系统相机占用并快速重试，一次性管理员授权退为兜底选项。
  - 修复 vendored MTP 在免密释放后独占申请接口时遇到残留 `SessionAlreadyOpened` 未自动恢复的问题（限制单次 `CloseSession` + `OpenSession`）。

### 实况照片与动态照片全链路支持
- **iPhone 实况照片自动配对与联动导出**：
  - 新增 `AppleMediaLivePhotoMatcher`，按 `sidecarFiles`、`groupUUID` 与同名时间自动配对折叠 `.HEIC` + 伴生 `.MOV`，在列表与预览网格标注「实况」徽标。
  - 默认连带无损导出伴生 `.MOV` 到同一目录（含年月归档与同名编号同步），可在「设置 → 浏览与下载」及浏览页筛选栏下方复选框随时开关（带悬停 `?` 说明气泡，入队按任务冻结）。
  - 空格预览支持 Apple 原生 `PHLivePhotoView` 实况播放、重播与动态/静态切换。
- **Android 动态照片解析与预览**：
  - 新增 `MotionPhotoDetector` / `MotionPhotoConverter`，支持 Google Motion Photo V2（含小米 HyperOS / Ultra HDR GainMap 偏移）、MicroVideo V1 与 Samsung `MotionPhoto_Data` / `SEFT` 尾标，并校验完整 ISO BMFF 盒链；导出原样保留字节，应用内空格预览自动切片播放动态片段。
- **第 5 个本地工具「动态照片处理」**：
  - 支持拖入本地文件夹只读扫描 Android 动态 JPG 与已成对 iOS 实况照片，单条可在线播放动态片段；提供「转为 Mac 实况照片（JPG + MOV，写入 `MakerApple["17"]`、`com.apple.quicktime.content.identifier` 与 `still-image-time` 轨道）」与「无损提取内嵌视频（.mp4）」两种模式，原文件完全不动。
- **本地相册工具体验与能力升级**：
  - **实况照片成对防拆散保护**：年月归档与按拍摄时间重命名自动配对同目录 `.HEIC`/`.JPG` 与伴生 `.MOV`，重命名保持相同 `IMG_yyyyMMdd_HHmmss` 前缀与同步日期，冲突编号与跳过整对联动，避免拆散实况照片。
  - **微信 / 应用 13 位毫秒时间戳识别**：日期修复、年月归档与重命名均支持识别 `mmexport...`、`wx_camera_...`、`microMsg....` 等 13 位毫秒时间戳文件名并在预览标注来源。
  - **重复图片/视频整理与快捷衔接**：查重支持图片与视频分别勾选（大文件首尾预筛 + 完整 SHA-256 核验）、只读画面/视频预览弹窗、访达定位以及「规整文件名 / 较浅目录 / 最早创建」智能保留策略；各本地工具拖入区支持快捷复用上次下载目录和最近使用文件夹，下载任务完成后支持一键「本地整理」。
  - **新增第 6 / 7 款本地工具「格式兼容转换」与「空文件夹与残留清理」**：支持将 HEIC / WebP 等离线批量转为高质量通用 JPG 或无损像素 PNG（保留 EXIF 与拍摄日期，输出至独立子目录，原文件不变）；支持只读扫描空文件夹、`.DS_Store` / `Thumbs.db` / `._*` 系统残留与可选非隐藏 0 字节文件，默认不勾选，确认后按深到浅复核目录为空并仅移入系统废纸篓。
  - **预览灯箱与单色控件优化**：预览窗口支持鼠标滚轮 / 触控板双指无极缩放、拖动平移、双击切换适合/放大与点击外部背景关闭，浏览页「列表 / 预览」与预览页「动态 / 静态」统一升级为自定义单色分段控件；列表页聚焦选中统一改为单色 Zinc 圆角背景并去除交替灰条。
  - **多设备切换即时生效与结构化传输报告**：修复连接 iPhone 后接入 Android 并通过侧边栏下拉切换设备时仍停留旧手机缓存画面与会话的问题（切换下拉立即清理旧设备目录/缩略图/会话并连接新选设备）；新增统一报告解析器（`TransferReportDocument`，兼容 Android JSON 与 iOS 文本报告）与单色 Studio 结构化报告视图（`TransferReportView`），支持概览/原始报告切换、状态筛选与搜索、人性化文件大小、一键复制 SHA-256 及逐文件访达定位。
  - **Android MTP 大目录（4.5 万级文件）全链路提速与渐进式加载**：
    - vendored MTP `bulkRead` 读缓冲由 32 KiB 升至 256 KiB，Go 属性列表解码重写为零反射字节切片解码（ASCII 栈快路径），stdout 与 Swift 管道读缓冲升至 256 KiB；普通免密 `--serve` 模式同步将阶段耗时日志镜像到系统统一日志。
    - 协议新增 `includeModified` 与 `info` / `dates` / `sizes` 渐进式三步补齐：Android MTP 非根目录首屏仅 3 次属性读取即刻展示全部文件，随后先对当前可见前 32 项发起批量 `info`（~50 ms 立即显示真实大小与修改日期，小目录一步完成），再后台自动依次补齐全部 `dates`（解锁年份/月份筛选）与全部 `sizes`（补齐所有文件大小与分类总容量），并复用在途表头排序。
    - Mac 侧新增纯 UTF-8 ASCII 自然排序快路径、纯 UTF-8 扩展名提取（消除 9 万+ 次 `NSString` 桥接）、POSIX `localtime_r` 年月索引与单遍首屏筛选（移除空搜索词 60 ms 人工延迟），并将手机文件列表替换为原生 AppKit `NSTableView`（`FileListTableView`），彻底消除 4.5 万行筛选/清除筛选伴随大批量勾选时的主线程转圈卡顿与 `NSTableView` 代理重入警告。

### 架构、界面与工程化重构
- **拆分 `AppModel` 与多设备源抽象**：解耦 `AppPreferencesStore`、`DirectoryCacheStore`、`DirectoryFilterCache`、`FrequentDirectoriesCoordinator`，新增 `ReadOnlyDeviceSource` / `DeviceCapabilities` / `DeviceDescriptor` 及 `DirectoryCategoryBreakdown` 单次遍历分类统计。
- **全新 Monochrome Zinc 桌面界面**：引入 `FerryTheme` 动态颜色令牌、无边框透明标题栏、可折叠悬停侧边栏（`⌘\`）、内嵌设置页（`⌘,`）、实时主题预览舞台、一键脱敏诊断摘要（`AppDiagnostics`）、目录分类占比条、预览网格缩略图居中对齐与统一拖放只读扫描卡片。
- **运行时语言热切换**：Swift `L10n` 与 Go `ferry-engine` 支持空闲时无断连实时切换简体中文 / English（活动任务期自动锁定），同步刷新原生下拉菜单与错误状态。
- **工程化与发布防线**：新增 `scripts/check_localization.py`（校验 Swift 879 / Go 128 键与占位符）与 `scripts/check_release.py`（版本一致性、构建机绝对路径泄漏扫描、签名/rpath/`SHA256SUMS`/包内 helper 烟雾校验）；升级 `scripts/build-app.sh` 支持仓外 release 缓存目录、运行中防误覆盖保护与条件正式签名/Apple 公证；CI 拆分为只读构建 + 最小权限 Draft Release，并补充 `README.en.md`、`SECURITY.md` 与 `CONTRIBUTING.md`。

## 0.0.2

- 初始本地预览版：支持 Android USB MTP 只读浏览与下载、协作队列与断点恢复、按拍摄年月归档、四个本机图片/视频整理工具、中英双语与浅深色外观。
