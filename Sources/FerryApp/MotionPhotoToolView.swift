import AppKit
import FerryCore
import SwiftUI

struct MotionPhotoToolView: View {
  @ObservedObject var controller: MotionPhotoToolController
  var quickFolders: [QuickLocalFolder] = []
  var onBack: (() -> Void)? = nil

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        LocalToolDetailHeader(
          title: L10n.text("动态照片处理"),
          subtitle: L10n.text(
            "扫描本地文件夹中的 Android 动态照片（内嵌视频的 JPG），转换为 macOS「照片」App 可识别的实况照片对，或无损提取内嵌 MP4 视频。始终保留原文件不变。"),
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
            symbol: LocalTool.motionPhotos.symbol,
            title: L10n.text("拖入文件夹，开始动态照片扫描"),
            subtitle: L10n.text("自动识别 Android 动态 JPG（Xiaomi / Pixel / Samsung）及已成对的 iOS 实况照片，扫描阶段绝不修改文件。"),
            footerNote: L10n.text("本机离线处理 · 原文件完全不动，结果输出到独立子文件夹"),
            disabled: controller.isBusy,
            quickFolders: quickFolders,
            chooseFolder: chooseFolder,
            onDropFolder: { controller.selectFolder($0) })
        }

        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
              Text(L10n.text("处理方式"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Spacer(minLength: 8)
              FerryCheckbox(
                title: L10n.text("包含子文件夹"),
                isOn: Binding(
                  get: { controller.recursive }, set: { controller.setOptions(recursive: $0) }),
                disabled: controller.isBusy)
            }

            VStack(spacing: 8) {
              ForEach(MotionPhotoToolMode.allCases) { item in
                modeRow(item)
              }
            }
          }
        }

        if controller.folder != nil && controller.plan == nil {
          HStack(spacing: 10) {
            Button(L10n.text("扫描动态照片")) { controller.scan() }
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
                      "正在处理 \(controller.progress.processed) / \(controller.progress.total)")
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

        if let plan = controller.plan {
          FerryCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
              HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                  Text(
                    L10n.text(
                      "已检查 \(plan.summary.scannedImages) 张图片 · 发现 \(plan.summary.androidMotionPhotos) 张 Android 动态照片 · \(plan.summary.iosLivePhotoPairs) 组已成对 iOS 实况照片"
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
                Button(L10n.text("扫描动态照片")) { controller.scan() }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(controller.folder == nil || controller.isBusy)
                Button(actionButtonTitle) { controller.apply() }
                  .buttonStyle(FerryPrimaryButtonStyle(compact: true))
                  .disabled(!controller.canApply)
                if controller.isBusy {
                  Button(L10n.text("停止")) { controller.cancel() }
                    .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                    .disabled(controller.phase == .stopping)
                }
              }
              if plan.summary.iosLivePhotoPairs > 0 {
                Text(
                  L10n.text(
                    "已成对的 iOS 实况照片（.HEIC + .MOV）无需转换，直接将同名图片与视频一起拖入 macOS「照片」App 即可播放动态效果。")
                )
                .font(.system(size: 12)).foregroundStyle(FerryTheme.muted)
              }
              if plan.summary.linksOrContainers > 0 || plan.summary.failures > 0 {
                Text(
                  L10n.text(
                    "链接或特殊目录：\(plan.summary.linksOrContainers) · 读取失败：\(plan.summary.failures)")
                )
                .font(.system(size: 11.5)).foregroundStyle(FerryTheme.muted)
              }
            }
          }

          if !plan.items.isEmpty {
            FerryCard(padding: 18) {
              VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text("动态照片预览（前 20 个）"))
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
                Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                ForEach(Array(plan.items.prefix(20))) { item in
                  HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                      Label(item.relativePath, systemImage: "livephoto")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(FerryTheme.inkStrong)
                        .lineLimit(1).truncationMode(.middle)
                        .help(item.relativePath)
                      Text(
                        L10n.text(
                          "\(item.info.format.label) · 原图 \(Display.bytes(item.info.fileSize)) · 内嵌视频 \(Display.bytes(item.info.videoLength))"
                        )
                      )
                      .font(.system(size: 11.5))
                      .foregroundStyle(FerryTheme.muted)
                      .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Button {
                      controller.openPreview(item)
                    } label: {
                      Label(L10n.text("播放动态"), systemImage: "play.fill")
                    }
                    .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                    .disabled(controller.isBusy)
                  }
                  .padding(.vertical, 3)
                  Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                }
              }
            }
          }
        }

        if let result = controller.result {
          FerryCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text(result.cancelled ? L10n.text("处理已停止") : L10n.text("处理完成"))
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
                  "已生成 \(result.succeeded) 组 · 文件变化已跳过 \(result.changed) 个 · 失败 \(result.failed) 个")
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
            "扫描与处理均不会改动或删除原文件，结果采用不覆盖编号写入独立子文件夹，并保留源文件的创建和修改日期。跳过隐藏文件、符号链接与照片资料库。"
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
    .ferryLightbox(
      item: Binding(
        get: { controller.previewItem },
        set: { if $0 == nil { controller.closePreview() } }),
      onDismiss: { controller.closePreview() }
    ) { item in
      LocalMotionPreviewSheet(controller: controller, item: item)
    }
  }

  private var actionButtonTitle: String {
    let count = controller.plan?.items.count ?? 0
    switch controller.mode {
    case .appleLivePhoto:
      return L10n.text("转换 \(count) 张为实况照片")
    case .extractMP4:
      return L10n.text("提取 \(count) 个内嵌视频")
    }
  }

  private func modeRow(_ item: MotionPhotoToolMode) -> some View {
    let active = controller.mode == item
    return Button {
      controller.setOptions(mode: item)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: active ? "largecircle.fill.circle" : "circle")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.muted)
          .padding(.top, 1.5)
        VStack(alignment: .leading, spacing: 3) {
          Text(item.title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(item.subtitle)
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
    panel.prompt = L10n.text("选择文件夹")
    if panel.runModal() == .OK, let url = panel.url {
      controller.selectFolder(url)
    }
  }
}

private struct LocalMotionPreviewSheet: View {
  @ObservedObject var controller: MotionPhotoToolController
  let item: MotionPhotoPlanItem

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(FerryTheme.brandSoft)
            .frame(width: 32, height: 32)
            .overlay {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(FerryTheme.brand.opacity(0.25), lineWidth: 1)
            }
          Image(systemName: "livephoto")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(FerryTheme.brand)
        }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            Text(item.filename)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
              .lineLimit(1).truncationMode(.middle)
            Text(item.info.format.label)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(FerryTheme.brand)
              .padding(.horizontal, 7).padding(.vertical, 2.5)
              .background(FerryTheme.brandSoft, in: Capsule())
              .overlay {
                Capsule().strokeBorder(FerryTheme.brand.opacity(0.22), lineWidth: 1)
              }
          }
          Text(
            L10n.text(
              "\(item.info.format.label) · 原图 \(Display.bytes(item.info.fileSize)) · 内嵌视频 \(Display.bytes(item.info.videoLength))"
            )
          )
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.muted)
          .monospacedDigit()
        }
        Spacer(minLength: 8)
        Button {
          controller.closePreview()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "xmark")
              .font(.system(size: 11, weight: .semibold))
            Text(L10n.text("关闭"))
          }
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .keyboardShortcut(.cancelAction)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 13)
      .background(FerryTheme.surface)

      Rectangle().fill(FerryTheme.border).frame(height: 1)

      ZStack {
        FerryTheme.previewStageBackground
        Group {
          if let videoURL = controller.previewVideoURL {
            PlaybackPreview(url: videoURL, isVideo: true)
          } else if let error = controller.previewError {
            VStack(spacing: 12) {
              FerryEmblem(symbol: "exclamationmark.triangle", compact: false)
              Text(L10n.text("无法预览"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text(error)
                .font(.system(size: 12.5))
                .foregroundStyle(FerryTheme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            }
            .padding(28)
            .background(
              FerryTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
            }
          } else {
            VStack(spacing: 12) {
              ProgressView().controlSize(.small)
              Text(L10n.text("正在提取动态片段…"))
                .font(.system(size: 12.5)).foregroundStyle(FerryTheme.muted)
            }
            .padding(24)
            .background(
              FerryTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
            }
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(18)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

      HStack(spacing: 8) {
        Image(systemName: "checkmark.shield")
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.brand)
        Text(L10n.text("临时预览 · 原文件未修改 · 关闭后自动清理临时文件"))
          .font(.system(size: 11.5)).foregroundStyle(FerryTheme.muted)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 12)
        FerryKeycapHint(key: "Esc", label: L10n.text("点击外部或关闭"))
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .background(FerryTheme.surface)
    }
    .background(FerryTheme.surface)
    .background(LightboxKeyCapture(onDismiss: { controller.closePreview() }, dismissOnSpace: false))
    .frame(minWidth: 640, idealWidth: 840, minHeight: 460, idealHeight: 620)
  }
}
