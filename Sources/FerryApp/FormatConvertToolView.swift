import AppKit
import FerryCore
import SwiftUI

struct FormatConvertToolView: View {
  @ObservedObject var controller: FormatConvertToolController
  var quickFolders: [QuickLocalFolder] = []
  var onBack: (() -> Void)? = nil

  var body: some View {
    ScrollViewReader { proxy in
      content.onChange(of: controller.previewPage) { _, _ in
        if controller.phase == .ready {
          proxy.scrollTo("format-convert-preview", anchor: .top)
        }
      }
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        LocalToolDetailHeader(
          title: L10n.text("格式兼容转换"),
          subtitle: L10n.text(
            "将 iPhone 的 HEIC 或 WebP 等图片批量转换为通用 JPG 或无损 PNG，方便在 Windows、U 盘或车载设备查看。原文件完全不变，结果输出到独立子文件夹并保留 EXIF 与拍摄日期。"
          ),
          onBack: onBack
        )

        if let folder = controller.folder {
          SelectedFolderCard(
            folder: folder,
            disabled: controller.isBusy,
            chooseFolder: chooseFolder,
            onDropFolder: { controller.selectFolder($0) })
        } else {
          FolderDropHeroView(
            symbol: LocalTool.formatConvert.symbol,
            title: L10n.text("拖入文件夹，开始格式转换扫描"),
            subtitle: L10n.text("自动发现 HEIC、HEIF、WebP 等图片并预览转换清单，扫描阶段绝不写入任何文件。"),
            footerNote: L10n.text("本机离线转换 · 原文件完全不动，保留 EXIF、色彩配置与拍摄日期"),
            disabled: controller.isBusy,
            quickFolders: quickFolders,
            chooseFolder: chooseFolder,
            onDropFolder: { controller.selectFolder($0) })
        }

        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("目标格式"))
              .font(.system(size: 13.5, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)

            VStack(spacing: 8) {
              ForEach(FormatConvertTarget.allCases) { target in
                targetRow(target)
              }
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            HStack(spacing: 18) {
              Text(L10n.text("源格式筛选"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(FerryTheme.inkSecondary)
              FerryCheckbox(
                title: L10n.text("HEIC / HEIF"),
                isOn: Binding(
                  get: { controller.options.includeHEIC },
                  set: { controller.setOptions(includeHEIC: $0) }),
                disabled: controller.isBusy)
              FerryCheckbox(
                title: L10n.text("WebP / AVIF"),
                isOn: Binding(
                  get: { controller.options.includeWebP },
                  set: { controller.setOptions(includeWebP: $0) }),
                disabled: controller.isBusy)
              FerryCheckbox(
                title: L10n.text("PNG / TIFF / BMP"),
                isOn: Binding(
                  get: { controller.options.includePNGAndOthers },
                  set: { controller.setOptions(includePNGAndOthers: $0) }),
                disabled: controller.isBusy)
            }

            HStack(spacing: 22) {
              FerryCheckbox(
                title: L10n.text("包含子文件夹"),
                isOn: Binding(
                  get: { controller.options.recursive },
                  set: { controller.setOptions(recursive: $0) }),
                disabled: controller.isBusy)
              FerryCheckbox(
                title: L10n.text("保持原有子目录结构"),
                isOn: Binding(
                  get: { controller.options.preserveSubfolders },
                  set: { controller.setOptions(preserveSubfolders: $0) }),
                disabled: controller.isBusy || !controller.options.recursive)
            }
          }
        }

        if controller.folder != nil && !(controller.plan != nil && controller.phase == .ready) {
          HStack(spacing: 10) {
            Button(L10n.text("扫描可转换图片")) { controller.scan() }
              .buttonStyle(FerrySecondaryButtonStyle())
              .disabled(
                controller.folder == nil || controller.isBusy || !controller.options.hasAnySourceType
              )
            if controller.isBusy {
              Button(L10n.text("停止")) { controller.cancel() }
                .buttonStyle(FerrySecondaryButtonStyle())
                .disabled(controller.phase == .stopping)
            }
          }
        }

        if controller.isBusy {
          FerryCard(padding: 18, highlighted: true) {
            VStack(alignment: .leading, spacing: 8) {
              Text(
                controller.phase == .stopping
                  ? L10n.text("正在停止…")
                  : controller.isScanning
                    ? L10n.text("正在扫描，已检查 \(controller.progress.processed) 张图片…")
                    : L10n.text(
                      "正在转换 \(controller.progress.processed) / \(controller.progress.total)")
              )
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkStrong)
              if controller.progress.total > 0 && !controller.isScanning {
                ProgressView(
                  value: Double(controller.progress.processed),
                  total: Double(controller.progress.total))
              } else {
                ProgressView().controlSize(.small)
              }
              Text(controller.progress.currentPath)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(FerryTheme.muted)
                .lineLimit(1).truncationMode(.middle)
            }
          }
        }

        if let error = controller.error {
          FerryNoticeBanner(message: error)
        }
        if controller.phase == .scanCancelled {
          Text(L10n.text("扫描已停止，未生成任何文件。")).font(.caption).foregroundStyle(FerryTheme.muted)
        }

        if let plan = controller.plan, controller.phase == .ready {
          FerryCard(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                  Text(
                    L10n.text(
                      "已检查 \(plan.summary.scannedImages) 张图片 · 匹配 \(plan.summary.matchedImages) 张（\(Display.bytes(plan.summary.totalBytes))）"
                    )
                  )
                  .font(.system(size: 13.5, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                  Text(L10n.text("输出目录：\(plan.outputFolder.path)"))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(FerryTheme.muted)
                    .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button(L10n.text("扫描可转换图片")) { controller.scan() }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(
                    controller.folder == nil || controller.isBusy
                      || !controller.options.hasAnySourceType)
                Button(L10n.text("转换已选 \(controller.selectedCount) 张图片")) { controller.apply() }
                  .buttonStyle(FerryPrimaryButtonStyle(compact: true))
                  .disabled(!controller.canApply)
              }
              if plan.summary.linksOrContainers > 0 || plan.summary.failures > 0 {
                Text(
                  L10n.text(
                    "链接或特殊目录：\(plan.summary.linksOrContainers) · 读取失败：\(plan.summary.failures)")
                )
                .font(.system(size: 11.5)).foregroundStyle(FerryTheme.muted)
              }
              if plan.items.isEmpty {
                Text(L10n.text("没有找到符合所选源格式的图片。")).font(.caption).foregroundStyle(FerryTheme.muted)
              }
            }
          }

          if !plan.items.isEmpty {
            FerryCard(padding: 18) {
              VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text("待转换清单"))
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                HStack(spacing: 10) {
                  Text(L10n.text("已选择 \(controller.selectedCount) 个文件"))
                    .font(.caption).foregroundStyle(FerryTheme.muted).monospacedDigit()
                  Spacer()
                  Button(L10n.text("全部选择")) { controller.selectAll(true) }
                    .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                    .disabled(controller.isAllSelected)
                  Button(L10n.text("清空选择")) { controller.selectAll(false) }
                    .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                    .disabled(controller.selectedCount == 0)
                }
                previewPagination
                Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                ForEach(Array(controller.previewItems)) { item in
                  HStack(alignment: .top, spacing: 10) {
                    FerryCheckmarkBox(
                      isOn: controller.selectedIDs.contains(item.id),
                      accessibilityLabel: L10n.text("选择文件 \(item.relativePath)")
                    ) {
                      controller.selectItem(item.id, selected: !controller.selectedIDs.contains(item.id))
                    }
                    .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                      HStack(spacing: 6) {
                        Text(item.relativePath)
                          .font(.system(size: 12.5, weight: .medium))
                          .foregroundStyle(FerryTheme.inkStrong)
                          .lineLimit(1).truncationMode(.middle)
                          .help(item.relativePath)
                        Text(item.sourceExtension)
                          .font(.system(size: 10, weight: .semibold, design: .monospaced))
                          .foregroundStyle(FerryTheme.inkSecondary)
                          .padding(.horizontal, 6).padding(.vertical, 1.5)
                          .background(FerryTheme.surfaceSubtle, in: Capsule())
                        Spacer()
                        Text(Display.bytes(item.fileSize))
                          .font(.system(size: 11.5)).monospacedDigit()
                          .foregroundStyle(FerryTheme.muted)
                      }
                      Text("→ \(item.destinationRelativePath)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(FerryTheme.muted)
                        .lineLimit(1).truncationMode(.middle)
                    }
                  }
                  .padding(.vertical, 2)
                  Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                }
                previewPagination
              }
            }
            .id("format-convert-preview")
          }
        }

        if let result = controller.result {
          FerryCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text(result.cancelled ? L10n.text("转换已停止") : L10n.text("处理完成"))
                  .font(.system(size: 14.5, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                Spacer()
                if result.succeeded > 0 {
                  Button(L10n.text("打开输出文件夹")) {
                    NSWorkspace.shared.open(result.outputFolder)
                  }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                }
              }
              Text(
                L10n.text(
                  "已转换 \(result.succeeded) 张（输出 \(Display.bytes(result.outputBytes))）· 文件变化已跳过 \(result.changed) 个 · 失败 \(result.failed) 个"
                )
              )
              .font(.system(size: 13))
              if !result.issues.isEmpty {
                Text(L10n.text("问题明细（最多 50 条）")).font(.caption.weight(.medium))
              }
              ForEach(result.issues) { issue in
                Text("\(issue.path) · \(issue.message)")
                  .font(.caption).foregroundStyle(FerryTheme.muted)
                  .textSelection(.enabled)
              }
            }
          }
        }

        Text(
          L10n.text(
            "使用 macOS 原生 ImageIO 离线解码与写入，自动跳过隐藏文件、符号链接、硬链接与照片资料库。原图片始终保持不变，新文件自动编号避免覆盖。"
          )
        )
        .font(.system(size: 12))
        .foregroundStyle(FerryTheme.mutedSoft)
      }
      .padding(.horizontal, 34)
      .padding(.top, 26)
      .padding(.bottom, 30)
      .frame(maxWidth: 900, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
    }
    .background(FerryTheme.canvasBackground)
  }

  private var previewPagination: some View {
    HStack(spacing: 10) {
      Text(
        L10n.text(
          "共 \(controller.plan?.items.count ?? 0) 个，当前第 \(controller.previewRange.lowerBound + 1)–\(controller.previewRange.upperBound) 个"
        )
      )
      .font(.caption).foregroundStyle(FerryTheme.muted).monospacedDigit()
      Spacer(minLength: 0)
      FerryCheckbox(
        title: L10n.text("本页全选"),
        isOn: Binding(get: { controller.isPageSelected }, set: { controller.selectPage($0) }),
        disabled: controller.pageItemIDs.isEmpty
      )
      Text(L10n.text("第 \(controller.previewPage + 1) / \(controller.previewPageCount) 页"))
        .font(.caption).monospacedDigit()
      Button(L10n.text("上一页")) { controller.showPreviewPage(controller.previewPage - 1) }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(controller.previewPage == 0)
      Button(L10n.text("下一页")) { controller.showPreviewPage(controller.previewPage + 1) }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(controller.previewPage + 1 >= controller.previewPageCount)
    }
  }

  private func targetRow(_ target: FormatConvertTarget) -> some View {
    let active = controller.options.target == target
    return Button {
      controller.setOptions(target: target)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: active ? "largecircle.fill.circle" : "circle")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.muted)
          .padding(.top, 1.5)
        VStack(alignment: .leading, spacing: 3) {
          Text(target.title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(target.subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(FerryTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .padding(11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        active ? FerryTheme.selectedSurface : FerryTheme.surfaceSoft,
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(active ? FerryTheme.focusBorder : FerryTheme.border, lineWidth: active ? 1.25 : 1)
      }
    }
    .buttonStyle(.plain)
    .disabled(controller.isBusy)
    .opacity(controller.isBusy ? 0.55 : 1)
  }

  private func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    if panel.runModal() == .OK, let url = panel.url { controller.selectFolder(url) }
  }
}
