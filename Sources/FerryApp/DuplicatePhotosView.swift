import AppKit
import FerryCore
import SwiftUI

private struct DuplicatePreviewTarget: Identifiable {
  let url: URL
  let filename: String
  let isVideo: Bool
  var id: String { url.path }
}

struct DuplicatePhotosView: View {
  @ObservedObject var controller: DuplicatePhotosController
  var quickFolders: [QuickLocalFolder] = []
  var onBack: (() -> Void)? = nil
  @State private var confirming = false
  @State private var previewTarget: DuplicatePreviewTarget?

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 18) {
        LocalToolDetailHeader(
          title: L10n.text("重复图片/视频整理"),
          subtitle: L10n.text("按完整文件 SHA-256 查找内容完全相同的图片和视频，文件名和日期可以不同。画面相似但压缩或 EXIF 不同的文件不算重复。"),
          onBack: onBack
        )

        if let folder = controller.folder {
          SelectedFolderCard(
            folder: folder,
            disabled: controller.isBusy,
            chooseFolder: { chooseFolder(preferred: false) },
            onDropFolder: { controller.selectFolder($0) })
        } else {
          FolderDropHeroView(
            symbol: LocalTool.duplicates.symbol,
            title: L10n.text("拖入文件夹，开始查重扫描"),
            subtitle: L10n.text("拖入后立即按完整 SHA-256 只读比对重复图片与视频，绝不自动删除或移入废纸篓。"),
            footerNote: L10n.text("本机离线查重 · 每组保留一份，确认副本仅移入系统废纸篓"),
            disabled: controller.isBusy,
            quickFolders: quickFolders,
            chooseFolder: { chooseFolder(preferred: false) },
            onDropFolder: { controller.selectFolder($0) })
        }

        FerryCard(padding: 20) {
          VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("扫描选项"))
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)

            HStack(spacing: 22) {
              FerryCheckbox(
                title: L10n.text("图片"),
                isOn: Binding(
                  get: { controller.images }, set: { controller.setOptions(images: $0) }),
                disabled: controller.isBusy)
              FerryCheckbox(
                title: L10n.text("视频"),
                isOn: Binding(
                  get: { controller.videos }, set: { controller.setOptions(videos: $0) }),
                disabled: controller.isBusy)
              FerryCheckbox(
                title: L10n.text("包含子文件夹"),
                isOn: Binding(
                  get: { controller.recursive }, set: { controller.setOptions(recursive: $0) }),
                disabled: controller.isBusy)
            }

            Text(L10n.text("大文件会先做首尾快速过滤，最终分组与移入废纸篓前均严格核验完整 SHA-256，跳过隐藏文件、符号链接与照片资料库。"))
              .font(.system(size: 12))
              .foregroundStyle(FerryTheme.muted)
              .padding(11)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                FerryTheme.surfaceSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          }
        }

        if controller.folder != nil {
          HStack(spacing: 10) {
            Button(L10n.text("扫描重复媒体")) { controller.scan() }
              .buttonStyle(FerrySecondaryButtonStyle())
              .disabled(
                controller.folder == nil || controller.isBusy
                  || (!controller.images && !controller.videos))
            Button(L10n.text("将 \(controller.selectedCopies) 份副本移到废纸篓")) {
              confirming = true
            }
            .buttonStyle(FerryDangerButtonStyle())
            .disabled(!controller.canClean)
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
                    : controller.progress.stage == .hashing
                      ? L10n.text(
                        "正在核验完整内容 \(controller.progress.processed) / \(controller.progress.total)")
                      : L10n.text("正在扫描，已发现 \(controller.progress.processed) 个媒体文件…")
              )
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkStrong)
              if controller.progress.total > 0 {
                ProgressView(
                  value: Double(controller.progress.processed),
                  total: Double(controller.progress.total))
              } else {
                ProgressView().controlSize(.small)
              }
              HStack {
                Text(controller.progress.currentPath)
                  .font(.system(size: 11.5, design: .monospaced))
                  .foregroundStyle(FerryTheme.muted)
                  .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(L10n.text("停止")) { controller.cancel() }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                  .disabled(controller.phase == .stopping)
              }
            }
          }
        }

        if let error = controller.error {
          FerryNoticeBanner(message: error)
        }
        if controller.phase == .scanCancelled {
          Text(L10n.text("扫描已停止，未移动任何文件。")).font(.caption).foregroundStyle(FerryTheme.muted)
        }

        if let plan = controller.plan {
          FerryCard(padding: 18) {
            VStack(alignment: .leading, spacing: 6) {
              Text(
                L10n.text(
                  "已检查 \(plan.summary.totalFiles) 个（图片 \(plan.summary.images)、视频 \(plan.summary.videos)）· \(plan.groups.count) 组重复 · \(plan.summary.duplicateCopies) 份副本"
                )
              )
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
              Text(
                L10n.text(
                  "重复副本总大小 \(Display.bytes(plan.summary.duplicateBytes)) · 跳过 \(plan.summary.skipped) · 读取失败 \(plan.summary.failed)"
                )
              )
              .font(.system(size: 12.5)).foregroundStyle(FerryTheme.muted)
              if plan.groups.isEmpty {
                Text(L10n.text("没有找到完全相同的图片或视频。")).font(.caption).foregroundStyle(FerryTheme.muted)
              }
            }
          }

          if !plan.groups.isEmpty {
            HStack(spacing: 8) {
              Button(L10n.text("全选重复组")) { controller.selectAll(true) }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true))
              Button(L10n.text("取消选择")) { controller.selectAll(false) }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true))
              Menu {
                ForEach(DuplicateKeepStrategy.allCases) { strategy in
                  Button(strategy.title) { controller.applyKeepStrategy(strategy) }
                }
              } label: {
                Label(L10n.text("智能保留策略"), systemImage: "wand.and.stars")
              }
              .menuStyle(.borderlessButton)
              .fixedSize()
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(
                FerryTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(FerryTheme.border, lineWidth: 1)
              }
              Button(L10n.text("优先保留指定文件夹…")) { chooseFolder(preferred: true) }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true))
            }
            .disabled(controller.phase != .ready)
            if let strategy = controller.activeKeepStrategy {
              Text(L10n.text("当前保留策略：\(strategy.title)")).font(.caption)
                .foregroundStyle(FerryTheme.brand)
            } else if let folder = controller.preferredFolder {
              Text(L10n.text("优先保留：\(folder.path)")).font(.caption).foregroundStyle(FerryTheme.muted)
                .textSelection(.enabled)
            }
            Text(
              L10n.text(
                "已选 \(controller.selectedGroups.count) 组，将移动 \(controller.selectedCopies) 份副本（\(Display.bytes(controller.selectedBytes))）。每组保留一份，可点击缩略图或预览按钮核对画面。"
              )
            )
            .font(.system(size: 12.5)).foregroundStyle(FerryTheme.inkSecondary)
            if controller.phase == .finished {
              Text(L10n.text("处理后请重新扫描；下方为上次扫描结果。")).font(.caption).foregroundStyle(FerryTheme.muted)
            }
            ForEach(plan.groups) { group in
              DuplicateGroupView(
                group: group, plan: plan, selected: controller.selectedGroups.contains(group.id),
                keepID: controller.keepers[group.id] ?? group.photos[0].id,
                editable: controller.phase == .ready,
                select: { controller.selectGroup(group.id, selected: $0) },
                keep: { controller.keep($0, in: group.id) },
                preview: { item in
                  let url = plan.folder.appendingPathComponent(item.relativePath)
                  previewTarget = DuplicatePreviewTarget(
                    url: url, filename: url.lastPathComponent, isVideo: item.isVideo)
                })
            }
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
                  "已移到废纸篓 \(result.moved) 份 · 保留项异常跳过 \(result.skipped) 份 · 失败 \(result.failed) 份")
              )
              .font(.system(size: 13))
              if !result.issues.isEmpty {
                Text(L10n.text("问题明细（最多 50 条）")).font(.caption.weight(.medium))
              }
              ForEach(result.issues) { issue in
                Text("\(issue.path) · \(issue.message)").font(.caption).foregroundStyle(FerryTheme.muted)
                  .textSelection(.enabled)
              }
            }
          }
        }

        Text(
          L10n.text(
            "扫描不会修改图片。跳过隐藏文件、链接和照片资料库；移入废纸篓前重新核验副本和保留项。废纸篓不可用时报告失败，绝不永久删除。停止只终止剩余操作，已移动的副本可从废纸篓找回。显示的是文件大小，不保证实际释放空间。"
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
    .alert(L10n.text("将选中的副本移到废纸篓？"), isPresented: $confirming) {
      Button(L10n.text("取消"), role: .cancel) {}
      Button(L10n.text("移到废纸篓"), role: .destructive) { controller.clean() }
    } message: {
      Text(L10n.text("将移动 \(controller.selectedCopies) 份副本，每组保留选定的一份。不会永久删除文件；可在 Finder 废纸篓中找回。"))
    }
    .ferryLightbox(item: $previewTarget) { target in
      DuplicateMediaPreviewSheet(target: target) { previewTarget = nil }
    }
  }

  private func chooseFolder(preferred: Bool) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = true
    panel.directoryURL = controller.folder
    if panel.runModal() == .OK, let url = panel.url {
      if preferred { controller.preferFolder(url) } else { controller.selectFolder(url) }
    }
  }
}

private struct DuplicateGroupView: View {
  let group: DuplicatePhotoGroup
  let plan: DuplicatePhotoPlan
  let selected: Bool
  let keepID: String
  let editable: Bool
  let select: (Bool) -> Void
  let keep: (String) -> Void
  let preview: (DuplicatePhoto) -> Void
  @State private var expanded = false

  private var keeperItem: DuplicatePhoto {
    group.photos.first { $0.id == keepID } ?? group.photos[0]
  }

  var body: some View {
    FerryCard(padding: 16, highlighted: selected) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          FerryCheckbox(
            title: group.isVideo
              ? L10n.text("清理本组：\(group.photos.count) 份相同视频，每份 \(Display.bytes(group.photos[0].size))")
              : L10n.text("清理本组：\(group.photos.count) 份相同图片，每份 \(Display.bytes(group.photos[0].size))"),
            isOn: Binding(get: { selected }, set: select),
            disabled: !editable
          )
          if group.isVideo {
            Text(L10n.text("视频"))
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(FerryTheme.brand)
              .padding(.horizontal, 6).padding(.vertical, 1.5)
              .background(FerryTheme.brandSoft, in: Capsule())
          }
          Spacer(minLength: 4)
          Button {
            preview(keeperItem)
          } label: {
            Label(L10n.text("预览"), systemImage: "eye")
          }
          .buttonStyle(FerrySecondaryButtonStyle(compact: true))
          .help(L10n.text("只读预览画面，确认后再清理。"))
        }
        HStack(alignment: .top, spacing: 14) {
          Button {
            preview(keeperItem)
          } label: {
            DuplicateThumbnail(item: group.photos[0], plan: plan, digest: group.hash)
          }
          .buttonStyle(.plain)
          .help(L10n.text("点击预览画面"))
          VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
              Text(L10n.text("保留：\(plan.folder.appendingPathComponent(keepID).path)"))
                .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 4)
              Button {
                NSWorkspace.shared.activateFileViewerSelecting([
                  plan.folder.appendingPathComponent(keepID)
                ])
              } label: {
                Image(systemName: "folder")
                  .font(.system(size: 11.5))
                  .foregroundStyle(FerryTheme.muted)
              }
              .buttonStyle(.plain)
              .help(L10n.text("在访达中显示"))
              .accessibilityLabel(L10n.text("在访达中显示"))
            }
            DisclosureGroup(L10n.text("查看 \(group.photos.count) 份文件并选择保留项"), isExpanded: $expanded)
            {
              LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(group.photos) { photo in
                  HStack(alignment: .top, spacing: 8) {
                    Button {
                      keep(photo.id)
                    } label: {
                      HStack(alignment: .top, spacing: 8) {
                        Image(systemName: keepID == photo.id ? "largecircle.fill.circle" : "circle")
                          .foregroundStyle(keepID == photo.id ? FerryTheme.inkStrong : FerryTheme.muted)
                        VStack(alignment: .leading, spacing: 4) {
                          Text(plan.folder.appendingPathComponent(photo.relativePath).path)
                            .textSelection(.enabled)
                          Text(
                            L10n.text(
                              "修改：\(date(photo.modified)) · 创建：\(photo.created.map(date) ?? "—")")
                          )
                          .foregroundStyle(FerryTheme.muted)
                        }
                        .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                      }
                      .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!editable)
                    Button {
                      NSWorkspace.shared.activateFileViewerSelecting([
                        plan.folder.appendingPathComponent(photo.relativePath)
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
                }
              }
              .padding(.top, 8)
            }
            .font(.caption)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }

  private func date(_ value: Date) -> String {
    value.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale))
  }
}

private struct DuplicateMediaPreviewSheet: View {
  let target: DuplicatePreviewTarget
  let close: () -> Void
  @StateObject private var zoom = PreviewZoomState()

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(FerryTheme.surfaceSubtle)
            .frame(width: 32, height: 32)
            .overlay {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
            }
          Image(systemName: target.isVideo ? "video" : "photo")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(FerryTheme.ink)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(target.filename)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
            .lineLimit(1).truncationMode(.middle)
          Text(target.url.deletingLastPathComponent().path)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(FerryTheme.muted)
            .lineLimit(1).truncationMode(.middle)
        }
        Spacer(minLength: 8)
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([target.url])
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "folder")
              .font(.system(size: 11.5, weight: .medium))
            Text(L10n.text("在访达中显示"))
          }
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        Button {
          close()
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
          if target.isVideo {
            PlaybackPreview(url: target.url, isVideo: true)
          } else {
            ZoomableImageView(url: target.url, zoom: zoom)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(18)

        if !target.isVideo {
          VStack {
            Spacer()
            HStack {
              Spacer()
              PreviewZoomControls(zoom: zoom)
            }
          }
          .padding(18)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

      HStack(spacing: 8) {
        Image(systemName: "checkmark.shield")
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.brand)
        Text(target.url.path)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(FerryTheme.muted)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 12)
        if !target.isVideo {
          Text(L10n.text("滚轮缩放 · 拖动平移"))
            .font(.system(size: 11))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        FerryKeycapHint(key: "Esc", label: L10n.text("点击外部或关闭"))
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .background(FerryTheme.surface)
    }
    .background(FerryTheme.surface)
    .background(
      LightboxKeyCapture(
        onDismiss: close,
        dismissOnSpace: !target.isVideo,
        onZoomIn: target.isVideo ? nil : { zoom.zoomIn() },
        onZoomOut: target.isVideo ? nil : { zoom.zoomOut() },
        onZoomReset: target.isVideo ? nil : { zoom.reset() })
    )
    .frame(minWidth: 640, idealWidth: 860, minHeight: 460, idealHeight: 620)
  }
}

private struct DuplicateThumbnail: View {
  let item: DuplicatePhoto
  let plan: DuplicatePhotoPlan
  let digest: String
  @State private var image: CGImage?
  private final class CachedImage {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
  }
  private static let cache: NSCache<NSString, CachedImage> = {
    let cache = NSCache<NSString, CachedImage>()
    cache.countLimit = 80
    cache.totalCostLimit = 16 << 20
    return cache
  }()
  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      Group {
        if let image {
          Image(decorative: image, scale: 1).resizable().scaledToFit()
        } else {
          Image(systemName: item.isVideo ? "video" : "photo")
            .font(.title).foregroundStyle(FerryTheme.muted)
        }
      }
      .frame(width: 72, height: 72)
      .background(FerryTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8))
      if item.isVideo {
        Image(systemName: "play.fill")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(.white)
          .padding(4)
          .background(.black.opacity(0.62), in: Circle())
          .padding(4)
      }
    }
    .accessibilityLabel(L10n.text("重复组缩略图"))
    .task(id: digest) {
      if let cached = Self.cache.object(forKey: digest as NSString) {
        image = cached.image
        return
      }
      let cancellation = PhotoRepairCancellation()
      let result = await withTaskCancellationHandler {
        await Task.detached(priority: .utility) {
          DuplicatePhotos.thumbnail(item, plan: plan, cancellation: cancellation)
        }.value
      } onCancel: {
        cancellation.cancel()
      }
      guard !Task.isCancelled, let result else { return }
      Self.cache.setObject(
        CachedImage(result), forKey: digest as NSString, cost: result.bytesPerRow * result.height)
      image = result
    }
  }
}
