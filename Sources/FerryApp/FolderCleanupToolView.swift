import AppKit
import FerryCore
import SwiftUI

struct FolderCleanupToolView: View {
  @ObservedObject var controller: FolderCleanupToolController
  var quickFolders: [QuickLocalFolder] = []
  var onBack: (() -> Void)? = nil
  @State private var confirming = false

  var body: some View {
    ScrollViewReader { proxy in
      content.onChange(of: controller.previewPage) { _, _ in
        if controller.phase == .ready {
          proxy.scrollTo("folder-cleanup-preview", anchor: .top)
        }
      }
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        LocalToolDetailHeader(
          title: L10n.text("空文件夹与残留清理"),
          subtitle: L10n.text(
            "扫描归档或导出后遗留的空文件夹、系统元数据垃圾（.DS_Store / Thumbs.db / ._*）及可选 0 字节损坏文件。确认后仅移入系统废纸篓，绝不永久删除。"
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
            symbol: LocalTool.folderCleanup.symbol,
            title: L10n.text("拖入文件夹，开始清理扫描"),
            subtitle: L10n.text("只读扫描空目录与系统残留项，默认不勾选任何项目，核对确认后才移入系统废纸篓。"),
            footerNote: L10n.text("仅移入废纸篓可找回 · 移入前再次核验目录为空 · 自动保护照片资料库与隐藏目录"),
            disabled: controller.isBusy,
            quickFolders: quickFolders,
            chooseFolder: chooseFolder,
            onDropFolder: { controller.selectFolder($0) })
        }

        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("扫描范围"))
              .font(.system(size: 13.5, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)

            FerrySwitchRow(
              L10n.text("空文件夹（含仅剩空子目录的文件夹）"),
              subtitle: L10n.text("不会清理所选根目录本身，也不会进入隐藏目录、Git 仓库、应用包或照片资料库。"),
              isOn: Binding(
                get: { controller.options.includeEmptyFolders },
                set: { controller.setOptions(includeEmptyFolders: $0) }),
              disabled: controller.isBusy)

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            FerrySwitchRow(
              L10n.text("系统残留文件（.DS_Store / Thumbs.db / desktop.ini / ._*）"),
              subtitle: L10n.text("仅匹配常见操作系统缓存与 AppleDouble 侧车文件，自动避开普通用户文件。"),
              isOn: Binding(
                get: { controller.options.includeSystemJunk },
                set: { controller.setOptions(includeSystemJunk: $0) }),
              disabled: controller.isBusy)

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            FerrySwitchRow(
              L10n.text("0 字节空文件（默认关闭）"),
              subtitle: L10n.text("仅扫描非隐藏的 0 字节普通文件（如中断传输留下的损坏文件），跳过隐藏占位文件。"),
              isOn: Binding(
                get: { controller.options.includeZeroByteFiles },
                set: { controller.setOptions(includeZeroByteFiles: $0) }),
              disabled: controller.isBusy)
          }
        }

        if controller.folder != nil && !(controller.plan != nil && controller.phase == .ready) {
          HStack(spacing: 10) {
            Button(L10n.text("扫描可清理项")) { controller.scan() }
              .buttonStyle(FerrySecondaryButtonStyle())
              .disabled(
                controller.folder == nil || controller.isBusy || !controller.options.hasAnyCategory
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
                  : controller.progress.stage == .trashing
                    ? L10n.text(
                      "正在移到废纸篓 \(controller.progress.processed) / \(controller.progress.total)")
                    : L10n.text("正在扫描，已检查 \(controller.progress.processed) 个项目…")
              )
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkStrong)
              if controller.progress.total > 0 && controller.progress.stage == .trashing {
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
          Text(L10n.text("扫描已停止，未移动任何文件。")).font(.caption).foregroundStyle(FerryTheme.muted)
        }

        if let plan = controller.plan, controller.phase == .ready {
          FerryCard(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
              HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                  Text(
                    L10n.text(
                      "发现空文件夹 \(plan.summary.emptyFolders) 个 · 系统残留 \(plan.summary.systemJunkFiles) 个 · 0 字节文件 \(plan.summary.zeroByteFiles) 个"
                    )
                  )
                  .font(.system(size: 13.5, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                  Text(
                    L10n.text(
                      "已检查 \(plan.summary.scannedFolders) 个目录、\(plan.summary.scannedFiles) 个文件 · 受保护跳过 \(plan.summary.skippedProtected) · 读取失败 \(plan.summary.failures)"
                    )
                  )
                  .font(.system(size: 12)).foregroundStyle(FerryTheme.muted)
                }
                Spacer(minLength: 8)
                Button(L10n.text("扫描可清理项")) { controller.scan() }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(
                    controller.folder == nil || controller.isBusy
                      || !controller.options.hasAnyCategory)
                Button(L10n.text("将已选 \(controller.selectedCount) 项移到废纸篓")) {
                  confirming = true
                }
                .buttonStyle(FerryDangerButtonStyle(compact: true))
                .disabled(!controller.canClean)
              }
              if plan.items.isEmpty {
                Text(L10n.text("目录很整洁，未发现可清理的空文件夹或残留文件。")).font(.caption)
                  .foregroundStyle(FerryTheme.muted)
              }
            }
          }

          if !plan.items.isEmpty {
            FerryCard(padding: 18) {
              VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text("可清理项目预览"))
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                HStack(spacing: 8) {
                  Text(L10n.text("已选择 \(controller.selectedCount) 项"))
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
                  HStack(alignment: .center, spacing: 10) {
                    FerryCheckmarkBox(
                      isOn: controller.selectedIDs.contains(item.id),
                      accessibilityLabel: L10n.text("选择项目 \(item.relativePath)")
                    ) {
                      controller.selectItem(
                        item.id, selected: !controller.selectedIDs.contains(item.id))
                    }
                    Image(systemName: item.category.symbol)
                      .font(.system(size: 12.5))
                      .foregroundStyle(FerryTheme.muted)
                      .frame(width: 16)
                    Text(item.relativePath)
                      .font(.system(size: 12.5))
                      .foregroundStyle(FerryTheme.inkStrong)
                      .lineLimit(1).truncationMode(.middle)
                      .help(item.relativePath)
                    Spacer(minLength: 6)
                    Text(item.category.title)
                      .font(.system(size: 10.5, weight: .medium))
                      .foregroundStyle(FerryTheme.inkSecondary)
                      .padding(.horizontal, 7).padding(.vertical, 2)
                      .background(FerryTheme.surfaceSubtle, in: Capsule())
                    if item.fileSize > 0 {
                      Text(Display.bytes(item.fileSize))
                        .font(.system(size: 11.5)).monospacedDigit()
                        .foregroundStyle(FerryTheme.muted)
                    }
                    Button {
                      NSWorkspace.shared.activateFileViewerSelecting([
                        plan.folder.appendingPathComponent(item.relativePath)
                      ])
                    } label: {
                      Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(FerryTheme.muted)
                        .padding(3)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text("在访达中显示"))
                    .accessibilityLabel(L10n.text("在访达中显示"))
                  }
                  .padding(.vertical, 3)
                  Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                }
                previewPagination
              }
            }
            .id("folder-cleanup-preview")
          }
        }

        if let result = controller.result {
          FerryCard(padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(result.cancelled ? L10n.text("清理已停止") : L10n.text("处理完成"))
                  .font(.system(size: 14.5, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                Spacer()
                if let folder = controller.folder {
                  Button(L10n.text("在访达中打开")) {
                    NSWorkspace.shared.open(folder)
                  }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                }
              }
              Text(
                L10n.text(
                  "已移到废纸篓 \(result.moved) 项 · 非空或变化已跳过 \(result.skipped) 项 · 失败 \(result.failed) 项"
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
            "所有已选项仅移入系统废纸篓，不会永久删除；废纸篓不可用时直接跳过并报错。清理空文件夹前会从深层到浅层逐个重新核验目录为空，若期间出现新文件将自动安全跳过。"
          )
        )
        .font(.system(size: 12))
        .foregroundStyle(FerryTheme.mutedSoft)
      }
      .padding(.horizontal, 36)
      .padding(.top, 36)
      .padding(.bottom, 36)
      .frame(maxWidth: 880, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
    }
    .background(FerryTheme.canvasBackground)
    .alert(L10n.text("将选中的项目移到废纸篓？"), isPresented: $confirming) {
      Button(L10n.text("取消"), role: .cancel) {}
      Button(L10n.text("移到废纸篓"), role: .destructive) { controller.clean() }
    } message: {
      Text(L10n.text("将移动已选的 \(controller.selectedCount) 项到系统废纸篓，不会永久删除；如需恢复可在 Finder 废纸篓中找回。"))
    }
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

  private func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    if panel.runModal() == .OK, let url = panel.url { controller.selectFolder(url) }
  }
}
