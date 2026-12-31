import AppKit
import FerryCore
import SwiftUI

struct ImageCompressToolView: View {
  @ObservedObject var controller: ImageCompressToolController
  var quickFolders: [QuickLocalFolder] = []
  var onBack: (() -> Void)? = nil

  var body: some View {
    ScrollViewReader { proxy in
      content.onChange(of: controller.previewPage) { _, _ in
        if controller.phase == .ready {
          proxy.scrollTo("image-compress-preview", anchor: .top)
        }
      }
    }
    .ferryLightbox(
      item: $controller.activePreview,
      onDismiss: { controller.dismissLivePreview() }
    ) { presentation in
      ImageCompressComparisonLightbox(
        presentation: presentation,
        controller: controller,
        onClose: { controller.dismissLivePreview() }
      )
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        LocalToolDetailHeader(
          title: L10n.text("图片批量压缩"),
          subtitle: L10n.text(
            "针对博客、图床与摄影相册的离线批量压缩：支持一键场景预设、AVIF / WebP / JPG / 原格式、三档 EXIF 隐私控制、可选长边缩图与单张实时试压对比。原图片始终保持不变。"
          ),
          onBack: onBack
        )

        if let folder = controller.folder {
          SelectedFolderCard(
            folder: folder,
            disabled: controller.isBusy,
            chooseFolder: chooseSourceFolder,
            onDropFolder: { controller.selectFolder($0) })
        } else {
          FolderDropHeroView(
            symbol: LocalTool.imageCompress.symbol,
            title: L10n.text("拖入文件夹，开始图片压缩扫描"),
            subtitle: L10n.text(
              "支持 JPG、PNG、HEIC、WebP、AVIF、TIFF 与 BMP；扫描阶段只读预览，支持单张实时试压放大对比画质。"
            ),
            footerNote: L10n.text("本机离线压缩 · 原文件完全不动，保留色彩配置并自动纠正方向"),
            disabled: controller.isBusy,
            quickFolders: quickFolders,
            chooseFolder: chooseSourceFolder,
            onDropFolder: { controller.selectFolder($0) })
        }

        // One-click Scene Presets
        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
              Text(L10n.text("场景预设"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Spacer()
              if let matched = controller.options.matchingPreset {
                Text(matched.title)
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                  .padding(.horizontal, 8).padding(.vertical, 2.5)
                  .background(FerryTheme.navActiveBackground, in: Capsule())
              } else {
                Text(L10n.text("自定义配置"))
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(FerryTheme.muted)
                  .padding(.horizontal, 8).padding(.vertical, 2.5)
                  .background(FerryTheme.surfaceSubtle, in: Capsule())
              }
            }

            LazyVGrid(
              columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10
            ) {
              ForEach(ImageCompressPreset.allCases) { preset in
                presetCard(preset)
              }
            }
          }
        }

        // Format, Quality, Long Edge, EXIF Policy & Output Settings
        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 14) {
            // Output Format
            VStack(alignment: .leading, spacing: 8) {
              Text(L10n.text("输出格式"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              HStack(spacing: 6) {
                ForEach(ImageCompressFormat.allCases) { fmt in
                  formatChip(fmt)
                }
              }
              Text(controller.options.format.subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(FerryTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
              if controller.options.format == .avif && !ImageCompressTool.isAVIFEncodingSupported {
                FerryNoticeBanner(
                  message: L10n.text("当前 Mac 或虚拟机不支持系统原生 AVIF 编码，请改选 WebP 或 JPG。")
                )
              }
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            // Quality Slider + Quick Values
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                Text(L10n.text("压缩画质"))
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                Text("\(controller.options.qualityPercent)%")
                  .font(.system(size: 12, weight: .semibold, design: .monospaced))
                  .foregroundStyle(FerryTheme.inkStrong)
                  .padding(.horizontal, 8).padding(.vertical, 2)
                  .background(FerryTheme.surfaceSubtle, in: Capsule())
                Spacer()
                ForEach([72, 82, 85, 88, 92], id: \.self) { value in
                  Button("\(value)%") {
                    controller.setOptions(qualityPercent: value)
                  }
                  .buttonStyle(
                    FerrySecondaryButtonStyle(compact: true)
                  )
                  .opacity(controller.options.qualityPercent == value ? 1 : 0.72)
                  .disabled(controller.isBusy)
                }
              }
              Slider(
                value: Binding(
                  get: { Double(controller.options.qualityPercent) },
                  set: { controller.setOptions(qualityPercent: Int($0.rounded())) }
                ),
                in: Double(ImageCompressOptions.minQuality)...Double(ImageCompressOptions.maxQuality),
                step: 1
              )
              .tint(FerryTheme.primaryBackground)
              .disabled(controller.isBusy)
              Text(L10n.text("摄影作品推荐 85%–90%，网页配图推荐 78%–85%；越接近 95% 越接近无损但体积更大。"))
                .font(.system(size: 11.5))
                .foregroundStyle(FerryTheme.muted)
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            // Max Long Edge
            VStack(alignment: .leading, spacing: 8) {
              Text(L10n.text("长边最大像素（仅缩小不放大）"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              HStack(spacing: 6) {
                ForEach(ImageCompressMaxLongEdge.allCases) { edge in
                  longEdgeChip(edge)
                }
              }
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            // EXIF 3-tier Policy
            VStack(alignment: .leading, spacing: 8) {
              Text(L10n.text("EXIF 元数据与隐私"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              VStack(spacing: 8) {
                ForEach(ImageCompressExifPolicy.allCases) { policy in
                  exifPolicyRow(policy)
                }
              }
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            // Output Folder & Checkboxes
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(L10n.text("输出位置"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FerryTheme.inkStrong)
                  Text(
                    controller.options.customOutputFolder?.path
                      ?? (controller.resolvedOutputPath
                        ?? L10n.text("默认输出到源文件夹下的 Compressed 子目录"))
                  )
                  .font(.system(size: 11.5, design: .monospaced))
                  .foregroundStyle(FerryTheme.muted)
                  .lineLimit(2)
                  .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                if controller.options.customOutputFolder != nil {
                  Button(L10n.text("恢复默认")) {
                    controller.setCustomOutputFolder(nil)
                  }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(controller.isBusy)
                }
                Button(L10n.text("自定义目录…")) {
                  chooseCustomOutputFolder()
                }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                .disabled(controller.isBusy)
              }

              HStack(spacing: 20) {
                FerryCheckbox(
                  title: L10n.text("体积变大时跳过"),
                  isOn: Binding(
                    get: { controller.options.skipIfLarger },
                    set: { controller.setOptions(skipIfLarger: $0) }),
                  disabled: controller.isBusy)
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
        }

        if controller.folder != nil && !(controller.plan != nil && controller.phase == .ready) {
          HStack(spacing: 10) {
            Button(L10n.text("重新扫描")) { controller.scan() }
              .buttonStyle(FerrySecondaryButtonStyle())
              .disabled(controller.folder == nil || controller.isBusy)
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
                      "正在压缩 \(controller.progress.processed) / \(controller.progress.total)")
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
                      "已扫描 \(plan.summary.matchedImages) 张图片（共 \(Display.bytes(plan.summary.totalBytes))）"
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
                Button(L10n.text("重新扫描")) { controller.scan() }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(controller.folder == nil || controller.isBusy)
                Button(L10n.text("压缩已选 \(controller.selectedCount) 张图片")) { controller.apply() }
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
                Text(L10n.text("该文件夹中没有找到可压缩的图片。"))
                  .font(.caption).foregroundStyle(FerryTheme.muted)
              }
            }
          }

          if !plan.items.isEmpty {
            FerryCard(padding: 18) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                  Text(L10n.text("待压缩清单"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FerryTheme.inkStrong)
                  Text(L10n.text("点击任意行的「试压对比」可实时放大检查画质与 EXIF"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(FerryTheme.muted)
                  Spacer()
                }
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
                  HStack(alignment: .center, spacing: 10) {
                    FerryCheckmarkBox(
                      isOn: controller.selectedIDs.contains(item.id),
                      accessibilityLabel: L10n.text("选择文件 \(item.relativePath)")
                    ) {
                      controller.selectItem(
                        item.id, selected: !controller.selectedIDs.contains(item.id))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                      HStack(spacing: 6) {
                        Text(item.relativePath)
                          .font(.system(size: 12.5, weight: .medium))
                          .foregroundStyle(FerryTheme.inkStrong)
                          .lineLimit(1).truncationMode(.middle)
                          .help(item.relativePath)
                        Text("\(item.sourceExtension.uppercased()) → \(item.targetExtension.uppercased())")
                          .font(.system(size: 10, weight: .semibold, design: .monospaced))
                          .foregroundStyle(FerryTheme.inkSecondary)
                          .padding(.horizontal, 6).padding(.vertical, 1.5)
                          .background(FerryTheme.surfaceSubtle, in: Capsule())
                        if !item.dimensionsText.isEmpty {
                          Text(item.dimensionsText)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(FerryTheme.muted)
                        }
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
                    Button {
                      controller.startLivePreview(for: item)
                    } label: {
                      Label(L10n.text("试压对比"), systemImage: "eye")
                        .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                    .help(L10n.text("按当前参数实时试压该图片，并放大对比原图画质与 EXIF"))
                  }
                  .padding(.vertical, 2)
                  Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                }
                previewPagination
              }
            }
            .id("image-compress-preview")
          }
        }

        if let result = controller.result {
          FerryCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text(result.cancelled ? L10n.text("压缩已停止") : L10n.text("压缩完成"))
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

              if result.succeeded > 0 {
                let pctText = String(format: "%.1f%%", result.savedRatio * 100)
                Text(
                  L10n.text(
                    "已压缩 \(result.succeeded) 张：\(Display.bytes(result.originalBytes)) → \(Display.bytes(result.outputBytes))（节省 \(Display.bytes(result.savedBytes))，减少 \(pctText)）"
                  )
                )
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FerryTheme.inkStrong)
              } else {
                Text(L10n.text("本次未生成新的压缩文件。"))
                  .font(.system(size: 13))
                  .foregroundStyle(FerryTheme.inkSecondary)
              }

              if result.skippedLarger > 0 || result.failed > 0 {
                Text(
                  L10n.text(
                    "体积未减小已跳过 \(result.skippedLarger) 张 · 失败 \(result.failed) 张"
                  )
                )
                .font(.system(size: 12))
                .foregroundStyle(FerryTheme.muted)
              }

              if !result.outcomes.isEmpty {
                Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                VStack(alignment: .leading, spacing: 5) {
                  ForEach(result.outcomes.prefix(20)) { outcome in
                    HStack(spacing: 8) {
                      Text(outcome.relativePath)
                        .font(.system(size: 11.5))
                        .foregroundStyle(FerryTheme.ink)
                        .lineLimit(1).truncationMode(.middle)
                      Spacer()
                      if outcome.status == .skippedLarger {
                        Text(L10n.text("体积未减小，已跳过"))
                          .font(.system(size: 11))
                          .foregroundStyle(FerryTheme.muted)
                      } else {
                        let ratio =
                          outcome.originalBytes > 0
                          ? Double(outcome.originalBytes - outcome.outputBytes) * 100.0
                            / Double(outcome.originalBytes)
                          : 0
                        let deltaText = String(format: "%.1f%%", abs(ratio))
                        Text(
                          "\(Display.bytes(outcome.originalBytes)) → \(Display.bytes(outcome.outputBytes)) (\(ratio >= 0 ? "-" : "+")\(deltaText))"
                        )
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FerryTheme.muted)
                      }
                    }
                  }
                  if result.outcomes.count > 20 {
                    Text(L10n.text("其余 \(result.outcomes.count - 20) 项已输出到目标文件夹。"))
                      .font(.caption)
                      .foregroundStyle(FerryTheme.mutedSoft)
                  }
                }
              }

              if !result.issues.isEmpty {
                Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                Text(L10n.text("问题明细（最多 50 条）")).font(.caption.weight(.medium))
                ForEach(result.issues) { issue in
                  Text("\(issue.path) · \(issue.message)")
                    .font(.caption).foregroundStyle(FerryTheme.muted)
                    .textSelection(.enabled)
                }
              }
            }
          }
        }

        Text(
          L10n.text(
            "AVIF / JPG / HEIC 使用 macOS 原生 ImageIO 硬件编码，WebP 使用内置离线 libwebp 编码；自动跳过隐藏文件、符号链接、硬链接与照片资料库。原图始终不变，新文件自动编号避免覆盖。"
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

  private func presetCard(_ preset: ImageCompressPreset) -> some View {
    let active = controller.options.matchingPreset == preset
    return Button {
      controller.applyPreset(preset)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 7) {
          Image(systemName: preset.symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.navIcon)
          Text(preset.title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Spacer(minLength: 0)
          if active {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 13))
              .foregroundStyle(FerryTheme.inkStrong)
          }
        }
        Text(preset.badgeSummary)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(FerryTheme.muted)
          .lineLimit(1)
      }
      .padding(.horizontal, 12).padding(.vertical, 10)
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

  private func formatChip(_ fmt: ImageCompressFormat) -> some View {
    let active = controller.options.format == fmt
    return Button {
      controller.setOptions(format: fmt)
    } label: {
      Text(fmt.title)
        .font(.system(size: 12, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? FerryTheme.primaryInk : FerryTheme.inkSecondary)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(
          active ? FerryTheme.primaryBackground : FerryTheme.surfaceSoft,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(active ? Color.clear : FerryTheme.border, lineWidth: 1)
        }
    }
    .buttonStyle(.plain)
    .disabled(controller.isBusy)
    .opacity(controller.isBusy ? 0.55 : 1)
  }

  private func longEdgeChip(_ edge: ImageCompressMaxLongEdge) -> some View {
    let active = controller.options.maxLongEdge == edge
    return Button {
      controller.setOptions(maxLongEdge: edge)
    } label: {
      Text(edge.title)
        .font(.system(size: 12, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? FerryTheme.primaryInk : FerryTheme.inkSecondary)
        .padding(.horizontal, 10).padding(.vertical, 5.5)
        .background(
          active ? FerryTheme.primaryBackground : FerryTheme.surfaceSoft,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(active ? Color.clear : FerryTheme.border, lineWidth: 1)
        }
    }
    .buttonStyle(.plain)
    .disabled(controller.isBusy)
    .opacity(controller.isBusy ? 0.55 : 1)
  }

  private func exifPolicyRow(_ policy: ImageCompressExifPolicy) -> some View {
    let active = controller.options.exifPolicy == policy
    return Button {
      controller.setOptions(exifPolicy: policy)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: active ? "largecircle.fill.circle" : "circle")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.muted)
          .padding(.top, 1.5)
        VStack(alignment: .leading, spacing: 2.5) {
          Text(policy.title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(policy.subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(FerryTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .padding(10)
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

  private func chooseSourceFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    if panel.runModal() == .OK, let url = panel.url { controller.selectFolder(url) }
  }

  private func chooseCustomOutputFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    panel.prompt = L10n.text("选作输出目录")
    if panel.runModal() == .OK, let url = panel.url {
      controller.setCustomOutputFolder(url)
    }
  }
}

/// Interactive single-photo live compression comparison lightbox:
/// toggles between Compressed and Original while preserving exact zoom & pan position,
/// and displays real-time byte savings plus verified EXIF / GPS / ICC metadata from output bytes.
private struct ImageCompressComparisonLightbox: View {
  enum ViewMode: Hashable { case compressed, original }

  let presentation: ImageCompressPreviewPresentation
  @ObservedObject var controller: ImageCompressToolController
  let onClose: () -> Void

  @State private var mode: ViewMode = .compressed
  @StateObject private var zoom = PreviewZoomState()

  var body: some View {
    VStack(spacing: 0) {
      // Top header bar
      HStack(spacing: 10) {
        Image(systemName: "photo")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(FerryTheme.navIcon)
        VStack(alignment: .leading, spacing: 1) {
          Text(presentation.item.filename)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
            .lineLimit(1).truncationMode(.middle)
          if let preview = controller.previewResult {
            Text(
              "\(preview.originalWidth)×\(preview.originalHeight) → \(preview.compressedWidth)×\(preview.compressedHeight) · \(preview.outputExtension.uppercased()) \(controller.options.qualityPercent)%"
            )
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(FerryTheme.muted)
          }
        }
        Spacer(minLength: 8)
        FerrySegmentedControl(
          options: [
            FerrySegmentedOption(value: ViewMode.compressed, title: L10n.text("压缩后")),
            FerrySegmentedOption(value: ViewMode.original, title: L10n.text("原图")),
          ],
          selection: $mode,
          accessibilityLabel: L10n.text("对比视图切换")
        )
        Button {
          onClose()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(FerryTheme.inkSecondary)
            .frame(width: 28, height: 28)
            .background(FerryTheme.surfaceSubtle, in: Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.text("关闭预览（Esc）"))
      }
      .padding(.horizontal, 18).padding(.vertical, 12)
      .background(FerryTheme.surface)

      Rectangle().fill(FerryTheme.border).frame(height: 1)

      // Zoomable comparison stage
      ZStack {
        FerryTheme.canvasBackground
        if let preview = controller.previewResult {
          let shown = mode == .compressed ? preview.compressedImage : preview.originalImage
          ZoomableCGImageRepresentable(image: shown, zoom: zoom, preserveZoomOnSwap: true)
            .overlay(alignment: .bottomLeading) {
              comparisonBadge(preview)
                .padding(14)
            }
            .overlay(alignment: .bottomTrailing) {
              PreviewZoomControls(zoom: zoom)
                .padding(14)
            }
        } else if let error = controller.previewError {
          VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
              .font(.title2).foregroundStyle(FerryTheme.warningInk)
            Text(error)
              .font(.system(size: 13))
              .foregroundStyle(FerryTheme.inkSecondary)
          }
          .padding(24)
        }

        if controller.previewLoading {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L10n.text("正在实时试压…"))
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkStrong)
          }
          .padding(.horizontal, 14).padding(.vertical, 9)
          .background(FerryTheme.surface.opacity(0.95), in: Capsule())
          .overlay { Capsule().strokeBorder(FerryTheme.border, lineWidth: 1) }
          .shadow(color: FerryTheme.shadowPanel, radius: 10, y: 3)
        }
      }
      .frame(minWidth: 720, minHeight: 460)

      Rectangle().fill(FerryTheme.border).frame(height: 1)

      // Bottom size & verified EXIF summary bar
      if let preview = controller.previewResult {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 10) {
            let pctText = String(format: "%.1f%%", abs(preview.savedPercent))
            if preview.savedBytes >= 0 {
              Text(
                L10n.text(
                  "体积对比：\(Display.bytes(preview.originalBytes)) → \(Display.bytes(preview.compressedBytes))（节省 \(Display.bytes(preview.savedBytes))，-\(pctText)）"
                )
              )
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
            } else {
              Text(
                L10n.text(
                  "体积对比：\(Display.bytes(preview.originalBytes)) → \(Display.bytes(preview.compressedBytes))（体积增加 +\(pctText)）"
                )
              )
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(FerryTheme.warningInk)
            }
            if preview.wouldSkipLarger {
              Text(L10n.text("批量压缩将自动跳过"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(FerryTheme.warningInk)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(FerryTheme.surfaceSubtle, in: Capsule())
            }
            Spacer()
            Text(L10n.text("滚轮或双指缩放 · 切换原图/压缩后保持缩放位置"))
              .font(.system(size: 11))
              .foregroundStyle(FerryTheme.mutedSoft)
          }

          HStack(spacing: 8) {
            if !preview.exifBadges.isEmpty {
              Text(L10n.text("输出 EXIF：\(preview.exifBadges.joined(separator: " · "))"))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(FerryTheme.inkSecondary)
                .lineLimit(1).truncationMode(.tail)
            } else {
              Text(L10n.text("输出 EXIF：已全部清除"))
                .font(.system(size: 11.5))
                .foregroundStyle(FerryTheme.muted)
            }
            Text(preview.hasGPS ? L10n.text("包含 GPS") : L10n.text("无 GPS 位置"))
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(preview.hasGPS ? FerryTheme.warningInk : FerryTheme.inkSecondary)
              .padding(.horizontal, 7).padding(.vertical, 1.5)
              .background(FerryTheme.surfaceSubtle, in: Capsule())
            if preview.hasColorProfile {
              Text(L10n.text("色彩配置已保留"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(FerryTheme.inkSecondary)
                .padding(.horizontal, 7).padding(.vertical, 1.5)
                .background(FerryTheme.surfaceSubtle, in: Capsule())
            }
            Spacer(minLength: 0)
          }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(FerryTheme.surface)
      }
    }
    .background(
      LightboxKeyCapture(
        onDismiss: onClose,
        dismissOnSpace: false,
        onZoomIn: { zoom.zoomIn() },
        onZoomOut: { zoom.zoomOut() },
        onZoomReset: { zoom.reset() }
      )
    )
  }

  private func comparisonBadge(_ preview: ImageCompressPreviewResult) -> some View {
    HStack(spacing: 6) {
      FerryStatusDot(color: mode == .compressed ? FerryTheme.brand : FerryTheme.muted, size: 6)
      Text(
        mode == .compressed
          ? L10n.text("压缩后 · \(Display.bytes(preview.compressedBytes))")
          : L10n.text("原图 · \(Display.bytes(preview.originalBytes))")
      )
      .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
      .foregroundStyle(FerryTheme.inkStrong)
    }
    .padding(.horizontal, 10).padding(.vertical, 5)
    .background(FerryTheme.surface.opacity(0.94), in: Capsule())
    .overlay { Capsule().strokeBorder(FerryTheme.border, lineWidth: 1) }
    .shadow(color: FerryTheme.shadowPanel, radius: 10, y: 3)
  }
}
