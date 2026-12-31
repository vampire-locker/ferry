import FerryCore
import SwiftUI

enum LocalTool: CaseIterable, Hashable, Identifiable {
  case dates, duplicates, archive, rename, motionPhotos, formatConvert, imageCompress, folderCleanup
  var id: Self { self }
  var title: String {
    switch self {
    case .dates: return L10n.text("图片/视频日期修复")
    case .duplicates: return L10n.text("重复图片/视频整理")
    case .archive: return L10n.text("图片/视频归档")
    case .rename: return L10n.text("按拍摄时间重命名")
    case .motionPhotos: return L10n.text("动态照片处理")
    case .formatConvert: return L10n.text("格式兼容转换")
    case .imageCompress: return L10n.text("图片批量压缩")
    case .folderCleanup: return L10n.text("空文件夹与残留清理")
    }
  }
  var summary: String {
    switch self {
    case .dates: return L10n.text("修复图片和视频的创建日期，可选同步修改日期，保留原文件名。")
    case .duplicates: return L10n.text("按完整 SHA-256 找出重复图片和视频，智能选择保留项，将副本移到废纸篓。")
    case .archive: return L10n.text("按拍摄年月整理图片和视频，保护实况照片成对，保留文件内容与日期。")
    case .rename: return L10n.text("优先按拍摄时间命名，支持微信时间戳与实况照片成对保护，同步文件日期。")
    case .motionPhotos: return L10n.text("将 Android 动态 JPG 转为 Mac 实况照片对，或无损提取内嵌 MP4，原文件不变。")
    case .formatConvert: return L10n.text("将 HEIC / WebP 批量转为通用 JPG 或无损 PNG，保留 EXIF 与拍摄日期，原文件不变。")
    case .imageCompress:
      return L10n.text("面向博客与摄影相册的离线压缩，支持一键场景预设、AVIF/WebP/JPG、三档 EXIF 隐私控制与实时对比。")
    case .folderCleanup: return L10n.text("扫描空文件夹、.DS_Store / Thumbs.db 等系统残留与 0 字节文件，确认后移入废纸篓。")
    }
  }
  var symbol: String {
    switch self {
    case .dates: return "calendar.badge.clock"
    case .duplicates: return "square.on.square"
    case .archive: return "folder.badge.gearshape"
    case .rename: return "square.and.pencil"
    case .motionPhotos: return "livephoto"
    case .formatConvert: return "photo.on.rectangle.angled"
    case .imageCompress: return "arrow.down.right.and.arrow.up.left.rectangle"
    case .folderCleanup: return "folder.badge.minus"
    }
  }
}

private enum LocalToolStatus {
  case available, scanning, repairing, cleaning, archiving, renaming, converting, waitingConflict,
    stopping, ready, finished, stopped, issue
  var title: String {
    switch self {
    case .available: return L10n.text("打开工具")
    case .scanning: return L10n.text("正在扫描")
    case .repairing: return L10n.text("正在修复")
    case .cleaning: return L10n.text("正在清理")
    case .archiving: return L10n.text("正在归档")
    case .renaming: return L10n.text("正在重命名")
    case .converting: return L10n.text("正在处理")
    case .waitingConflict: return L10n.text("等待处理同名文件")
    case .stopping: return L10n.text("正在停止…")
    case .ready: return L10n.text("扫描完成 · 查看结果")
    case .finished: return L10n.text("处理完成 · 查看结果")
    case .stopped: return L10n.text("已停止 · 查看详情")
    case .issue: return L10n.text("遇到问题 · 查看详情")
    }
  }
  var isRunning: Bool {
    switch self {
    case .scanning, .repairing, .cleaning, .archiving, .renaming, .converting, .waitingConflict,
      .stopping:
      return true
    default: return false
    }
  }
}

struct LocalToolsView: View {
  @Binding var selection: LocalTool?
  @ObservedObject var dates: PhotoDateRepairController
  @ObservedObject var duplicates: DuplicatePhotosController
  @ObservedObject var archive: LocalMediaArchiveController
  @ObservedObject var rename: LocalMediaArchiveController
  @ObservedObject var motionPhotos: MotionPhotoToolController
  @ObservedObject var formatConvert: FormatConvertToolController
  @ObservedObject var imageCompress: ImageCompressToolController
  @ObservedObject var folderCleanup: FolderCleanupToolController
  let quickFolders: [QuickLocalFolder]

  init(
    selection: Binding<LocalTool?>,
    dates: PhotoDateRepairController,
    duplicates: DuplicatePhotosController,
    archive: LocalMediaArchiveController,
    rename: LocalMediaArchiveController,
    motionPhotos: MotionPhotoToolController? = nil,
    formatConvert: FormatConvertToolController? = nil,
    imageCompress: ImageCompressToolController? = nil,
    folderCleanup: FolderCleanupToolController? = nil,
    quickFolders: [QuickLocalFolder] = []
  ) {
    _selection = selection
    self.dates = dates
    self.duplicates = duplicates
    self.archive = archive
    self.rename = rename
    self.motionPhotos = motionPhotos ?? MotionPhotoToolController()
    self.formatConvert = formatConvert ?? FormatConvertToolController()
    self.imageCompress = imageCompress ?? ImageCompressToolController()
    self.folderCleanup = folderCleanup ?? FolderCleanupToolController()
    self.quickFolders = quickFolders
  }

  var body: some View {
    Group {
      if let selection {
        switch selection {
        case .dates:
          PhotoDateRepairView(controller: dates, quickFolders: quickFolders) { self.selection = nil }
        case .duplicates:
          DuplicatePhotosView(controller: duplicates, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .archive:
          LocalMediaArchiveView(controller: archive, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .rename:
          LocalMediaArchiveView(controller: rename, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .motionPhotos:
          MotionPhotoToolView(controller: motionPhotos, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .formatConvert:
          FormatConvertToolView(controller: formatConvert, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .imageCompress:
          ImageCompressToolView(controller: imageCompress, quickFolders: quickFolders) {
            self.selection = nil
          }
        case .folderCleanup:
          FolderCleanupToolView(controller: folderCleanup, quickFolders: quickFolders) {
            self.selection = nil
          }
        }
      } else {
        home
      }
    }
    .background(FerryTheme.canvasBackground)
  }

  private var isBusy: Bool {
    dates.isBusy || duplicates.isBusy || archive.isBusy || rename.isBusy || motionPhotos.isBusy
      || formatConvert.isBusy || imageCompress.isBusy || folderCleanup.isBusy
  }

  private var home: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.text("本地工具"))
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(L10n.text("先预览，确认后再处理文件。无需连接手机，支持直接拖入文件夹开始扫描。"))
            .font(.system(size: 13))
            .foregroundStyle(FerryTheme.muted)
        }
        if isBusy {
          HStack(spacing: 8) {
            FerryStatusDot(color: FerryTheme.brand, size: 7)
            Text(L10n.text("工具正在运行，点击对应卡片可返回查看进度。"))
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(FerryTheme.ink)
          }
          .padding(.horizontal, 12).padding(.vertical, 8)
          .background(FerryTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(FerryTheme.border, lineWidth: 1)
          }
        }

        toolSection(
          title: L10n.text("整理与命名"),
          tools: [.dates, .archive, .rename, .duplicates],
          preferThreeColumns: false)

        toolSection(
          title: L10n.text("转换与清理"),
          tools: [.imageCompress, .formatConvert, .motionPhotos, .folderCleanup],
          preferThreeColumns: false)
      }
      .padding(.horizontal, 34)
      .padding(.top, 28)
      .padding(.bottom, 28)
      .frame(maxWidth: 920, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
    }
  }

  private func toolSection(title: String, tools: [LocalTool], preferThreeColumns: Bool) -> some View
  {
    VStack(alignment: .leading, spacing: 10) {
      Text(title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(FerryTheme.muted)
        .padding(.leading, 2)

      if preferThreeColumns {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 230, maximum: .infinity), spacing: 14)],
          spacing: 14
        ) {
          ForEach(tools) { tool in
            let state = status(for: tool)
            LocalToolCard(tool: tool, status: state, compact: true) { selection = tool }
              .disabled(isBusy && !state.isRunning)
          }
        }
      } else {
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14
        ) {
          ForEach(tools) { tool in
            let state = status(for: tool)
            LocalToolCard(tool: tool, status: state, compact: false) { selection = tool }
              .disabled(isBusy && !state.isRunning)
          }
        }
      }
    }
  }

  private func status(for tool: LocalTool) -> LocalToolStatus {
    switch tool {
    case .dates:
      if !dates.isBusy && (dates.error != nil || (dates.result?.failed ?? 0) > 0) { return .issue }
      switch dates.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .applying: return .repairing
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return dates.result?.cancelled == true ? .stopped : .finished
      }
    case .duplicates:
      if !duplicates.isBusy && (duplicates.error != nil || (duplicates.result?.failed ?? 0) > 0) {
        return .issue
      }
      switch duplicates.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .trashing: return .cleaning
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return duplicates.result?.cancelled == true ? .stopped : .finished
      }
    case .archive, .rename:
      let archive = tool == .rename ? rename : archive
      if archive.conflict != nil { return .waitingConflict }
      if !archive.isBusy && (archive.error != nil || (archive.result?.failed ?? 0) > 0) {
        return .issue
      }
      switch archive.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .applying: return tool == .rename ? .renaming : .archiving
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return archive.result?.cancelled == true ? .stopped : .finished
      }
    case .motionPhotos:
      if !motionPhotos.isBusy
        && (motionPhotos.error != nil || (motionPhotos.result?.failed ?? 0) > 0)
      {
        return .issue
      }
      switch motionPhotos.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .applying: return .converting
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return motionPhotos.result?.cancelled == true ? .stopped : .finished
      }
    case .formatConvert:
      if !formatConvert.isBusy
        && (formatConvert.error != nil || (formatConvert.result?.failed ?? 0) > 0)
      {
        return .issue
      }
      switch formatConvert.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .applying: return .converting
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return formatConvert.result?.cancelled == true ? .stopped : .finished
      }
    case .imageCompress:
      if !imageCompress.isBusy
        && (imageCompress.error != nil || (imageCompress.result?.failed ?? 0) > 0)
      {
        return .issue
      }
      switch imageCompress.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .applying: return .converting
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return imageCompress.result?.cancelled == true ? .stopped : .finished
      }
    case .folderCleanup:
      if !folderCleanup.isBusy
        && (folderCleanup.error != nil || (folderCleanup.result?.failed ?? 0) > 0)
      {
        return .issue
      }
      switch folderCleanup.phase {
      case .idle: return .available
      case .scanning: return .scanning
      case .trashing: return .cleaning
      case .stopping: return .stopping
      case .ready: return .ready
      case .scanCancelled: return .stopped
      case .finished: return folderCleanup.result?.cancelled == true ? .stopped : .finished
      }
    }
  }
}

/// Clean single-layer back link & title header shared by all 4 local tool detail views.
struct LocalToolDetailHeader: View {
  let title: String
  let subtitle: String
  let onBack: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let onBack {
        Button(action: onBack) {
          HStack(spacing: 4) {
            Image(systemName: "chevron.left")
              .font(.system(size: 11.5, weight: .semibold))
            Text(L10n.text("返回本地工具"))
              .font(.system(size: 12.5, weight: .medium))
          }
          .foregroundStyle(FerryTheme.muted)
        }
        .buttonStyle(.plain)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.system(size: 21, weight: .semibold))
          .foregroundStyle(FerryTheme.inkStrong)
        Text(subtitle)
          .font(.system(size: 13))
          .foregroundStyle(FerryTheme.muted)
      }
    }
  }
}

private struct LocalToolCard: View {
  let tool: LocalTool
  let status: LocalToolStatus
  var compact: Bool = false
  let open: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  private var showsStatusBadge: Bool {
    !isEnabled || status != .available
  }

  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 11) {
          FerryEmblem(symbol: tool.symbol, compact: true)
          Text(tool.title)
            .font(.system(size: compact ? 14 : 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          Image(systemName: "chevron.right")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        Text(tool.summary)
          .font(.system(size: 12.5))
          .foregroundStyle(FerryTheme.muted)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minHeight: compact ? 52 : 36, alignment: .topLeading)
        if showsStatusBadge {
          HStack(spacing: 6) {
            if status.isRunning {
              FerryStatusDot(color: FerryTheme.brand, size: 6)
            }
            Text(isEnabled ? status.title : L10n.text("等待当前工具结束"))
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(status.isRunning ? FerryTheme.inkStrong : FerryTheme.inkSecondary)
          }
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(
            status.isRunning ? FerryTheme.navActiveBackground : FerryTheme.surfaceSubtle,
            in: Capsule()
          )
        }
      }
      .frame(
        maxWidth: .infinity, minHeight: compact ? 116 : 92, maxHeight: .infinity,
        alignment: .topLeading)
      .padding(.horizontal, 18)
      .padding(.vertical, 16)
      .background(FerryTheme.surface, in: RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
          .strokeBorder(
            status.isRunning ? FerryTheme.focusBorder : FerryTheme.border,
            lineWidth: status.isRunning ? 1.25 : 1
          )
      }
      .shadow(color: FerryTheme.shadowTiny, radius: 2, y: 1)
      .shadow(color: FerryTheme.shadowPanel, radius: 10, y: 3)
      .contentShape(RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous))
    }
    .buttonStyle(.plain)
    .opacity(isEnabled ? 1 : 0.55)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(tool.title)
    .accessibilityValue(isEnabled ? status.title : L10n.text("等待当前工具结束"))
    .accessibilityHint(tool.summary)
  }
}
