# 参与贡献 (Contributing to Ferry)

欢迎提交 Issue 和 Pull Request！提交改动前请先阅读 [AGENTS.md](AGENTS.md) 与 [技术架构](docs/architecture.md) 中的核心边界与约束。

## 目录结构

- `Sources/FerryCore/` — Swift 核心层（进程协议、引擎运行器、设备源抽象、USB 监听、目录筛选排序、脱敏诊断、本地媒体工具核心逻辑与本地化资源）
- `Sources/FerryApp/` — macOS SwiftUI + AppKit 界面层（视觉令牌、主壳层导航、保活原生浏览表、下载队列调度与展示、本地工具控制器与视图）
- `engine/` — 独立 Go USB/MTP helper（`cmd/ferry-engine`、`internal/*` 与固定补丁的 `vendor/`）
- `Tests/` — `FerryCoreTests` 与 `FerryAppTests` 自动化测试套件
- `scripts/` — 测试、静态本地化校验、发布检查、依赖编译与 `.app` 打包脚本
- `docs/` — 使用指南、技术架构、USB 授权、本地化说明与验证状态记录

## 开发与验证

需要 macOS 14+、Xcode / Swift 工具链、Go 1.26+、`pkg-config` 和 Python 3。

提交 PR 前必须通过完整本地检查（默认全部使用模拟设备与合成临时文件，不访问真实手机或用户照片）：

```sh
./scripts/test.sh
```

单独运行静态检查或生产打包检查（如应用正在运行，请务必指定独立 `FERRY_DIST_DIR`）：

```sh
python3 scripts/check_localization.py
python3 scripts/check_release.py versions
FERRY_DIST_DIR=/tmp/ferry-staging ./scripts/build-app.sh
```

## 工程规范

- **严守只读与防覆盖红线**：未经明确设计确认，不添加任何手机端写入/删除能力；本地工具必须保持「扫描只读、确认后执行」。
- **协议同步**：修改 `Sources/FerryCore/Models.swift` 或 `engine/internal/transfer/types.go` 时，须同步两端与 `Tests/FerryCoreTests/ProtocolTests.swift`；`diagnostic` 不得改变终结或 `ready` 状态。
- **保留 `-mod=vendor`**：切勿直接执行覆盖补丁的 `go mod vendor`，变更底层依赖须核对 [engine/vendor/README.ferry.md](engine/vendor/README.ferry.md)。
- **双语一致性**：所有用户可见 Swift 文案使用 `L10n.text(...)`，Go 文案使用 `i18n.Text(...)`，同步更新中英文资源并确保 `python3 scripts/check_localization.py` 通过。
- **外观由 `NSApp.appearance` 统一驱动**：使用 `FerryTheme` 动态语义色，不在视图上叠加 `.preferredColorScheme()`。
- **诚实记录验证范围**：真机验证与模拟测试在 [docs/validation.md](docs/validation.md) 中严格区分，不得把模拟回归写成真机验收结论。
- **隐私卫生**：切勿提交 `.cache`、`.build`、`dist`、设备抓包、传输报告或个人文件。
