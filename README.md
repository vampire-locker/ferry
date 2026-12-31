<p align="center">
  <img src="docs/images/icon.png" width="80" height="80" alt="渡舟 Ferry 图标">
</p>

<h1 align="center">渡舟 Ferry</h1>

<p align="center">
  面向 macOS 的本地优先只读手机导出与本机相册整理工具 —— 让文件，轻松靠岸。
</p>

<p align="center">
  <a href="https://github.com/vampire-locker/ferry/releases"><img src="https://img.shields.io/github/v/release/vampire-locker/ferry?display_name=tag&style=flat-square&color=10b981" alt="Release"></a>
  <a href="https://github.com/vampire-locker/ferry/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/vampire-locker/ferry/ci.yml?branch=main&label=CI&style=flat-square" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555555?style=flat-square" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-3b82f6?style=flat-square" alt="macOS 14+">
</p>

<p align="center">
  <strong>简体中文</strong> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="docs/usage.md">使用指南</a> ·
  <a href="docs/usb-access.md">USB 授权说明</a> ·
  <a href="docs/architecture.md">技术架构</a> ·
  <a href="docs/validation.md">验证状态</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="SECURITY.md">安全说明</a>
</p>

渡舟将 **Android 文件导出（USB MTP）**、**iPhone / iPad 相册导出（原生 `ImageCaptureCore`）** 以及 **8 款离线本机相册整理工具** 整合到一个原生 macOS 桌面应用中：**手机端无需安装 App，Android 无需开启 USB 调试，全流程手机端严格只读**，不上传、不修改、不删除手机原文件，纯本机运行、零遥测。

> **当前版本：`0.2.0` 本地预览版**（macOS 14+）。默认构建采用本地 ad-hoc 签名，未做 Apple Developer ID 签名与公证（支持通过环境变量配置正式签名与公证）。真机实测与验证边界详见 [验证状态](docs/validation.md)。

<p align="center">
  <img src="docs/images/zh-browser.jpg" width="900" alt="渡舟 Ferry — Android 文件浏览与批量导出">
</p>

---

## 界面预览

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/zh-ios-live.jpg" alt="iPhone 照片图库与实况照片联动导出"><br>
      <sub><b>iPhone 照片图库</b>：免授权直连预览网格，实况照片自动配对并联动导出伴生 <code>.MOV</code></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/zh-tools.jpg" alt="8 款离线本机相册整理工具"><br>
      <sub><b>本机整理工具</b>：日期修复、查重、年月归档、拍摄时间重命名、图片压缩、格式转换、动态照片与残留清理</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/zh-motion-tool.jpg" alt="Android 动态照片本地处理"><br>
      <sub><b>动态照片处理</b>：扫描 Android 动态 JPG 与 iOS 实况对，转为 Mac 实况照片或无损提取 MP4</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/zh-settings-dark.jpg" alt="深色模式与内嵌设置页"><br>
      <sub><b>深色模式与内嵌设置</b>：浅色 / 深色 / 跟随系统实时预览，中英双语即时切换</sub>
    </td>
  </tr>
</table>

---

## 核心特性

- **双平台严格只读导出（Android + iPhone / iPad）**：
  - **Android（USB MTP）**：独立 Go `ferry-engine` 隔离进程串行通信；连接时优先普通无密码直连，若被 macOS 相机服务（`ptpcamerad`）占用且无活动 iOS 会话，默认免密释放当前用户相机服务并自动恢复残留会话，无需每次输入管理员密码（一次性系统授权保留为兜底开关）。
  - **iPhone / iPad（原生 `ImageCaptureCore`）**：解锁并轻点“信任此电脑”即可直连读取照片图库，**零管理员授权、零驱动接管**；多台设备同时接入时支持在侧栏自由切换，始终维持单一活动会话。
- **实况照片与动态照片全链路支持**：
  - **iPhone 实况照片（Live Photo）**：自动配对 `.HEIC` 与伴生 `.MOV`，在列表和网格中折叠显示「实况」徽标；默认连带无损导出伴生 `.MOV` 到同一目录（支持年月归档与同名编号同步，也可在浏览页或设置随时开关），空格直接调用原生 `PHLivePhotoView` 播放动态效果。
  - **Android 动态照片（Motion Photo）**：导出时逐字节原样无损拷贝 `.JPG`（保留完整内嵌 MP4，支持小米 HyperOS、Pixel、Samsung 等格式）；应用内按空格直接播放动态片段，并支持通过本地「动态照片处理」工具转换为可拖入 macOS「照片」App 的成对实况照片或无损提取 `.mp4`。
- **高效浏览、大目录性能与协作下载队列**：
  - 原生 AppKit `NSTableView`（固定行高、切换页面不重建、4.5 万+ 文件筛选与清除筛选无卡顿）、Android 大目录三步渐进式加载（首屏秒开、可视行优先显示真实大小与修改日期、后台自动补齐全部日期与大小并写入缓存）、缩略图网格、单次遍历目录分类占比条、按修改年月与图片/视频筛选、常用目录「经常访问」及空格原图/视频/文档/文本无极缩放预览。
  - 协作式文件边界下载队列：支持下载期间继续浏览和追加任务、默认直接保存或按批次新建目录、64 MiB 空间预检、APFS 原子无覆盖提交与 exFAT 校验复制、同名弹窗（保留两者 / 跳过 / 替换）、取消与断线重启后手动恢复，以及结构化传输报告（概览/原始切换、筛选搜索、一键复制 SHA-256 与访达定位）。
- **8 款离线本机相册整理工具（无需连手机）**：
  - 全部遵循「拖入文件夹 → 只读扫描预览 → 明确确认后执行」，自动跳过隐藏文件、符号链接、硬链接、应用包与照片资料库，互不干扰。
- **原生 macOS 桌面体验**：
  - 单色 Zinc 设计令牌（浅色 / 深色 / 跟随系统）、无边框透明标题栏、可折叠悬停侧边栏（`⌘\`）、内嵌设置页（`⌘,`）、运行时中英双语即时热切换（同步传输引擎提示），以及一键复制脱敏诊断摘要。

---

## 快速上手：你想做什么

| 你想做什么 | 推荐入口 |
| --- | --- |
| 把 Android 文件或 iPhone / iPad 相册无损拷到 Mac | 连接手机后勾选下载；按拍摄年月分类可在「设置 → 浏览与下载」开启归档 |
| 导出 iPhone 实况照片并保留动态效果 | 保持「实况照片同时导出动态视频（.MOV）」勾选，将导出的同名文件一起拖入 Mac「照片」App |
| 让导出的 Android 动态 JPG 能在 Mac「照片」App 播实况 | **本地工具 → 动态照片处理**（转为 Mac 实况照片对，或无损提取 `.mp4`，原文件不动） |
| 修复 Mac 文件夹里照片/视频的创建日期（可选同步修改日期） | **本地工具 → 图片/视频日期修复**（EXIF / 视频元数据优先，支持微信 13 位时间戳，保留原文件名） |
| 把散落照片和视频整理进 `2026/01月/` | **本地工具 → 图片/视频归档**（保护实况照片成对，支持已有年份/年月目录，不重复嵌套） |
| 按拍摄时间统一命名为 `IMG_` / `VID_` 并同步日期 | **本地工具 → 按拍摄时间重命名**（保护实况伴生 `.MOV` 同名配对，支持微信时间戳，保留 EXIF） |
| 找出字节完全相同的重复图片和视频释放空间 | **本地工具 → 重复图片/视频整理**（完整 SHA-256 校验、只读预览、智能保留策略，副本仅移入废纸篓） |
| 把 HEIC / WebP 批量转成 Windows / U 盘通用格式 | **本地工具 → 格式兼容转换**（转为高质量 JPG 或无损 PNG，保留 EXIF 与拍摄日期，原文件不变） |
| 批量压缩博客/图床/摄影相册图片并控制 EXIF 隐私 | **本地工具 → 图片批量压缩**（一键场景预设、AVIF/WebP/JPG/原格式、三档 EXIF 与单张实时试压对比，原文件不变） |
| 清理归档后留下的空文件夹和 `.DS_Store` 垃圾 | **本地工具 → 空文件夹与残留清理**（深层优先复核为空、默认不勾选，确认后仅移入废纸篓） |

### 没有手机也能体验

在「设置 → 体验与测试」开启 **演示模式（示例数据）**，或从终端启动：

```bash
open dist/Ferry.app --args --demo
```

演示模式使用内置合成数据体验目录浏览、筛选、预览与下载队列，不会访问真实 USB 设备。

---

## 安装与要求

- **系统要求**：macOS 14.0+（优先提供 Apple Silicon 预构建包；Intel Mac 可从源码在本机架构构建）。
- **下载预构建包**：前往 [GitHub Releases](https://github.com/vampire-locker/ferry/releases) 下载对应版本的 `Ferry-<版本>-macos-apple-silicon-local.zip`、配套 `libusb-1.0.29-source.tar.bz2` 与 `SHA256SUMS`。
- **校验与首次打开**：
  1. 解压前建议核对完整性：
     ```bash
     shasum -a 256 -c SHA256SUMS
     ```
  2. 默认发布包为本地 ad-hoc 签名（无 Developer ID 与 Apple 公证）。首次打开如遇 macOS 拦截提示，确认校验和一致后，请按 macOS「系统设置 → 隐私与安全性」提示放行。
- **默认保存位置**：首次使用默认保存到系统「下载」目录（`~/Downloads`）；一旦你通过「选择文件夹…」指定其他目录或外接硬盘，渡舟会记住该路径，外接盘未挂载时会提示而不会悄悄改存到其他位置。

---

## 常见问题

| 问题 | 说明与处理 |
| --- | --- |
| 会不会修改或删除手机上的文件？ | 不会。Android MTP 与 iPhone `ImageCaptureCore` 均严格只读，不上传、不修改、不重命名、不删除手机原文件。 |
| 连接 Android 手机时还会弹出密码吗？ | 默认优先普通无密码连接；若被 macOS 相机服务（`ptpcamerad`）占用且当前未连 iPhone，会自动以当前用户权限免密释放并重试，通常无需输入密码。仅在免密释放失败且开启兜底开关时才会请求一次系统授权，连接后立即永久降权。可在「设置 → USB 连接」随时调整。 |
| 导出的动态照片为什么在访达（Finder）里不动？ | macOS 访达不会把散文件合体播实况，也不识别 Android Motion Photo。iPhone 实况把成对的 `.HEIC + .MOV` 一起拖入 Mac「照片」App 即可播；Android 动态 JPG 可在渡舟内按空格直接播，或用「本地工具 → 动态照片处理」转成实况对再拖入「照片」App。 |
| 找不到手机或提示 `LIBUSB_ERROR_ACCESS`？ | 确认使用支持数据传输的 USB 线、手机已解锁并选择「文件传输」（iPhone 轻点「信任此电脑」），退出 OpenMTP / Android File Transfer 等占用程序后重连。 |
| 取消、断线或重启后未完成的下载怎么办？ | 重新连接原手机并确保原目标目录可用后，在「下载任务」页点击「继续未完成」即可核对已完成文件并续传剩余项目（不自动后台重跑）。 |

更多排障、exFAT 兼容说明与目录筛选规则详见 [使用指南](docs/usage.md) 与 [USB 授权说明](docs/usb-access.md)。

---

## 安全、隐私与卸载

- **纯本机离线运行**：无账号、无遥测、无自动更新网络请求、不监听网络端口；设置页「关于与诊断」复制的摘要严格脱敏，不包含路径、文件名、设备名称或序列号。
- **最小权限与进程隔离**：主界面进程不加载 USB/MTP 原生库；兜底管理员授权仅用于单次初始化连接，成功后立即永久降权，不安装常驻提权服务，不保存密码。
- **本地数据与卸载**：退出并删除 `Ferry.app` 即可卸载。应用偏好保存在 macOS `local.ferry.app` 域，任务恢复索引与传输报告保存在 `~/Library/Application Support/Ferry/`，删除应用不会自动清除你的下载文件或历史报告，可按需手动清理。安全边界与漏洞报告方式见 [SECURITY.md](SECURITY.md)。

---

## 从源码构建与测试

需要 macOS 14+、Xcode / Swift 工具链、Go 1.26+、`pkg-config` 和 Python 3：

```bash
xcode-select --install
brew install go pkg-config
```

在仓库根目录执行：

```bash
# 运行全量检查（本地化巡检、版本校验、Go race/vet/vendored MTP、Swift 300+ 测试、引擎烟雾测试）
./scripts/test.sh

# 构建本机架构 .app、ZIP、libusb 源码包与 SHA256SUMS（含路径泄漏检查与严格签名校验）
./scripts/build-app.sh

# 启动应用
open dist/Ferry.app
```

> 首次构建会自动下载固定版本 `libusb` 源码并核对 SHA-256 在项目内编译打包，Go 使用仓库内固定的 vendored 依赖（`-mod=vendor`）。测试默认全程使用模拟设备，不触碰真实 USB 手机、真实照片或系统废纸篓。

---

## 文档、贡献与许可证

| 文档 | 内容 |
| --- | --- |
| [使用指南](docs/usage.md) | 连接设备、筛选排序、实况/动态照片、下载队列、7 款本地工具与排障 |
| [USB 授权说明](docs/usb-access.md) | 免密优先释放、一次性管理员兜底、串行会话与安全边界 |
| [技术架构](docs/architecture.md) | 应用层架构、双设备源路由、进程协议、下载事务与渲染隔离 |
| [本地化说明](docs/localization.md) | 中英双语资源结构、实时热切换与 `check_localization.py` |
| [验证状态](docs/validation.md) | 模拟回归、外接盘与真机实测记录及未覆盖边界 |
| [更新日志](CHANGELOG.md) · [安全说明](SECURITY.md) · [参与贡献](CONTRIBUTING.md) | 版本历史、隐私安全边界与开发协作规范 |

欢迎提交 Issue 和 Pull Request（反馈问题时建议附上「设置 → 关于与诊断」的脱敏摘要）。

本项目第一方源码基于 [MIT License](LICENSE) 开源；发行包附带动态链接 `libusb`（LGPL-2.1-or-later）完整源码包与第三方开源许可声明（[ThirdPartyNotices/README.txt](ThirdPartyNotices/README.txt)）。
