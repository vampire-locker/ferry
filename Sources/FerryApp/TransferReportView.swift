import AppKit
import FerryCore
import SwiftUI

/// Structured Studio Zinc viewer for Android JSON & iOS ImageCaptureCore transfer reports,
/// with instant switching to the raw file, Finder reveal per file, and one-click SHA-256 copy.
struct TransferReportView: View {
  enum DisplayMode: Hashable { case overview, raw }
  enum ItemFilter: Hashable, CaseIterable {
    case all, completed, skipped, failed

    var title: String {
      switch self {
      case .all: return L10n.text("全部")
      case .completed: return L10n.text("已完成")
      case .skipped: return L10n.text("已跳过")
      case .failed: return L10n.text("失败")
      }
    }
  }

  let url: URL
  let onClose: () -> Void

  @State private var document: TransferReportDocument?
  @State private var loadError: String?
  @State private var mode: DisplayMode = .overview
  @State private var filter: ItemFilter = .all
  @State private var searchQuery = ""
  @State private var copiedItemID: String?
  @State private var copiedAll = false

  var body: some View {
    VStack(spacing: 0) {
      headerBar
      Rectangle().fill(FerryTheme.border).frame(height: 1)
      Group {
        if let loadError {
          ContentUnavailableView(
            L10n.text("无法读取传输报告"),
            systemImage: "exclamationmark.triangle",
            description: Text(loadError)
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let document {
          if mode == .overview && document.isStructured {
            overviewBody(document)
          } else {
            rawBody(document)
          }
        } else {
          ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .background(FerryTheme.canvasBackground)
    }
    .background(FerryTheme.surface)
    .background(LightboxKeyCapture(onDismiss: onClose))
    .frame(minWidth: 700, idealWidth: 860, minHeight: 480, idealHeight: 620)
    .task(id: url) {
      await loadDocument()
    }
  }

  // MARK: - Header Bar

  private var headerBar: some View {
    HStack(spacing: 12) {
      ZStack {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(FerryTheme.surfaceSubtle)
          .frame(width: 32, height: 32)
          .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(FerryTheme.border, lineWidth: 1)
          }
        Image(systemName: "doc.text")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(FerryTheme.ink)
      }

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Text(L10n.text("传输报告"))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          if let document, document.isStructured {
            statusPill(document.state)
            if document.platform != .unknown {
              Text(platformLabel(document.platform))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(FerryTheme.muted)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(FerryTheme.surfaceSubtle, in: Capsule())
            }
          }
        }
        Text(url.lastPathComponent)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(FerryTheme.muted)
          .lineLimit(1).truncationMode(.middle)
      }

      Spacer(minLength: 8)

      if document?.isStructured == true {
        FerrySegmentedControl(
          options: [
            FerrySegmentedOption(value: DisplayMode.overview, title: L10n.text("概览")),
            FerrySegmentedOption(value: DisplayMode.raw, title: L10n.text("原始报告")),
          ],
          selection: $mode,
          accessibilityLabel: L10n.text("报告视图")
        )
      }

      Button {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } label: {
        Image(systemName: "folder")
      }
      .buttonStyle(FerrySecondaryButtonStyle(compact: true))
      .help(L10n.text("在访达中显示报告文件"))
      .accessibilityLabel(L10n.text("在访达中显示报告文件"))

      if let document {
        Button {
          copyToPasteboard(document.rawText)
          copiedAll = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedAll = false }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: copiedAll ? "checkmark" : "doc.on.doc")
              .font(.system(size: 11, weight: .medium))
            Text(copiedAll ? L10n.text("已复制") : L10n.text("复制"))
          }
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
      }

      Button {
        onClose()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "xmark")
            .font(.system(size: 10.5, weight: .semibold))
          Text(L10n.text("关闭"))
        }
      }
      .buttonStyle(FerrySecondaryButtonStyle(compact: true))
      .keyboardShortcut(.cancelAction)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .background(FerryTheme.surface)
  }

  // MARK: - Overview Mode

  private func overviewBody(_ doc: TransferReportDocument) -> some View {
    let filtered = filteredItems(doc)
    let hasMultipleStates =
      [doc.completedCount > 0, doc.skippedCount > 0, doc.failedCount > 0].filter { $0 }.count > 1

    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        // 1) Compact KPI metrics row
        HStack(spacing: 10) {
          metricCard(
            title: L10n.text("来源设备"),
            value: doc.deviceName.isEmpty ? "—" : doc.deviceName,
            detail: platformLabel(doc.platform))
          metricCard(
            title: L10n.text("文件记录"),
            value: L10n.text("\(doc.completedCount) 个已完成"),
            detail: countDetail(doc))
          metricCard(
            title: L10n.text("写入大小"),
            value: Display.bytes(doc.totalBytes),
            detail: L10n.text("共 \(doc.items.count) 条记录"))
          metricCard(
            title: L10n.text("完成时间"),
            value: formattedTimestamp(doc.finishedAt ?? doc.startedAt),
            detail: elapsedDescription(doc))
        }

        // 2) Output directory strip
        if !doc.outputPath.isEmpty {
          let outputURL = URL(fileURLWithPath: doc.outputPath)
          let exists = FileManager.default.fileExists(atPath: doc.outputPath)
          FerryCard(padding: 13) {
            HStack(spacing: 10) {
              Image(systemName: "folder")
                .font(.system(size: 13))
                .foregroundStyle(FerryTheme.muted)
              VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text("保存位置"))
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(FerryTheme.muted)
                Text(doc.outputPath)
                  .font(.system(size: 12, design: .monospaced))
                  .foregroundStyle(FerryTheme.inkStrong)
                  .lineLimit(1).truncationMode(.middle)
                  .textSelection(.enabled)
                  .help(doc.outputPath)
              }
              Spacer(minLength: 8)
              Button(L10n.text("打开文件夹")) {
                NSWorkspace.shared.open(outputURL)
              }
              .buttonStyle(FerrySecondaryButtonStyle(compact: true))
              .disabled(!exists)
            }
          }
        }

        if let errorMessage = doc.errorMessage {
          FerryNoticeBanner(message: errorMessage)
        }

        // 3) Exported file manifest card
        FerryCard(padding: 16) {
          VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
              Text(L10n.text("文件明细"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text("\(filtered.count)")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(FerryTheme.muted)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(FerryTheme.surfaceSubtle, in: Capsule())
              Spacer(minLength: 8)
              if hasMultipleStates {
                HStack(spacing: 5) {
                  filterChip(.all, count: doc.items.count)
                  if doc.completedCount > 0 { filterChip(.completed, count: doc.completedCount) }
                  if doc.skippedCount > 0 { filterChip(.skipped, count: doc.skippedCount) }
                  if doc.failedCount > 0 { filterChip(.failed, count: doc.failedCount) }
                }
              }
              if doc.items.count > 6 {
                FerrySearchField(placeholder: L10n.text("搜索文件名或路径"), text: $searchQuery)
                  .frame(width: 190)
              }
            }

            Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

            if filtered.isEmpty {
              Text(L10n.text("当前筛选下没有匹配的文件记录。"))
                .font(.system(size: 12.5))
                .foregroundStyle(FerryTheme.muted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
            } else {
              LazyVStack(spacing: 0) {
                ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                  entryRow(item)
                  if index < filtered.count - 1 {
                    Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
                  }
                }
              }
            }
          }
        }
      }
      .padding(18)
    }
  }

  private func entryRow(_ item: TransferReportEntry) -> some View {
    let destExists =
      !item.destinationPath.isEmpty && FileManager.default.fileExists(atPath: item.destinationPath)
    let isCopied = copiedItemID == item.id

    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: itemStateSymbol(item.state))
          .font(.system(size: 13.5))
          .foregroundStyle(itemStateColor(item.state))
          .frame(width: 16)

        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(item.filename)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
              .lineLimit(1).truncationMode(.middle)
              .help(item.filename)

            if item.size > 0 {
              Text(Display.bytes(item.size))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(FerryTheme.muted)
            }

            if !item.dateSource.isEmpty {
              Text(dateSourceLabel(item.dateSource))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(FerryTheme.inkSecondary)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(FerryTheme.surfaceSubtle, in: Capsule())
            }

            if !item.conflictAction.isEmpty {
              Text(conflictActionLabel(item.conflictAction))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(FerryTheme.warningInk)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(FerryTheme.warningBackground, in: Capsule())
            }
          }

          if !item.relativeDestinationPath.isEmpty {
            Text(item.relativeDestinationPath)
              .font(.system(size: 11.5, design: .monospaced))
              .foregroundStyle(FerryTheme.muted)
              .lineLimit(1).truncationMode(.middle)
              .help(item.destinationPath)
          }
        }

        Spacer(minLength: 8)

        if !item.sha256.isEmpty {
          Button {
            copyToPasteboard(item.sha256)
            copiedItemID = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
              if copiedItemID == item.id { copiedItemID = nil }
            }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: isCopied ? "checkmark" : "number")
                .font(.system(size: 9.5, weight: .semibold))
              Text(isCopied ? L10n.text("已复制 SHA-256") : shortHash(item.sha256))
                .font(.system(size: 10.5, design: .monospaced))
            }
            .foregroundStyle(isCopied ? FerryTheme.brand : FerryTheme.muted)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(FerryTheme.surfaceSubtle, in: Capsule())
            .overlay {
              Capsule().strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
            }
          }
          .buttonStyle(.plain)
          .help("SHA-256: \(item.sha256)")
        }

        if !item.destinationPath.isEmpty {
          Button {
            NSWorkspace.shared.activateFileViewerSelecting([
              URL(fileURLWithPath: item.destinationPath)
            ])
          } label: {
            Image(systemName: "folder")
              .font(.system(size: 12))
              .foregroundStyle(destExists ? FerryTheme.inkSecondary : FerryTheme.mutedSoft)
              .frame(width: 24, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!destExists)
          .help(destExists ? L10n.text("在访达中显示") : L10n.text("文件已不在原保存位置"))
          .accessibilityLabel(L10n.text("在访达中显示"))
        }
      }

      if !item.warning.isEmpty {
        Text(item.warning)
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.warningInk)
          .padding(.leading, 26)
      }
      if !item.error.isEmpty {
        Text(item.error)
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.dangerBackground)
          .padding(.leading, 26)
      }
    }
    .padding(.vertical, 9)
  }

  // MARK: - Raw Report Mode

  private func rawBody(_ doc: TransferReportDocument) -> some View {
    VStack(spacing: 0) {
      if doc.truncated {
        HStack {
          Text(L10n.text("报告较大，仅预览前 8 MiB；点击右上角文件夹图标可打开完整文件。"))
            .font(.caption).foregroundStyle(FerryTheme.muted)
          Spacer()
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(FerryTheme.surfaceSoft)
        Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
      }
      ScrollView {
        Text(doc.rawText)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(FerryTheme.ink)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(18)
      }
      .background(FerryTheme.codeBackground)
    }
  }

  // MARK: - Small Components & Helpers

  private func metricCard(title: String, value: String, detail: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(FerryTheme.muted)
      Text(value)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(FerryTheme.inkStrong)
        .lineLimit(1).truncationMode(.tail)
        .help(value)
      Text(detail)
        .font(.system(size: 11))
        .foregroundStyle(FerryTheme.muted)
        .lineLimit(1).truncationMode(.tail)
    }
    .padding(.horizontal, 13).padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(FerryTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(FerryTheme.border, lineWidth: 1)
    }
  }

  private func filterChip(_ candidate: ItemFilter, count: Int) -> some View {
    let active = filter == candidate
    return Button {
      filter = candidate
    } label: {
      HStack(spacing: 4) {
        Text(candidate.title)
        Text("\(count)").monospacedDigit()
          .foregroundStyle(active ? FerryTheme.primaryInk.opacity(0.8) : FerryTheme.muted)
      }
      .font(.system(size: 11.5, weight: active ? .semibold : .medium))
      .foregroundStyle(active ? FerryTheme.primaryInk : FerryTheme.inkSecondary)
      .padding(.horizontal, 8.5).padding(.vertical, 3.5)
      .background(active ? FerryTheme.primaryBackground : FerryTheme.surfaceSubtle, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func statusPill(_ state: TransferReportDocument.State) -> some View {
    let (label, color, bg): (String, Color, Color)
    switch state {
    case .completed:
      (label, color, bg) = (L10n.text("已完成"), FerryTheme.brand, FerryTheme.brandSoft)
    case .cancelled:
      (label, color, bg) = (L10n.text("已停止"), FerryTheme.warningInk, FerryTheme.warningBackground)
    case .failed:
      (label, color, bg) = (
        L10n.text("未完成"), FerryTheme.dangerBackground, FerryTheme.dangerBackground.opacity(0.12)
      )
    case .running:
      (label, color, bg) = (L10n.text("进行中"), FerryTheme.inkSecondary, FerryTheme.surfaceSubtle)
    case .unknown(let raw):
      (label, color, bg) = (
        raw.isEmpty ? L10n.text("已完成") : raw, FerryTheme.inkSecondary, FerryTheme.surfaceSubtle
      )
    }
    return Text(label)
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(color)
      .padding(.horizontal, 8).padding(.vertical, 2.5)
      .background(bg, in: Capsule())
  }

  private func filteredItems(_ doc: TransferReportDocument) -> [TransferReportEntry] {
    let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return doc.items.filter { item in
      switch filter {
      case .all: break
      case .completed: if item.state != .completed { return false }
      case .skipped: if item.state != .skipped { return false }
      case .failed: if item.state != .failed { return false }
      }
      if !q.isEmpty {
        return item.filename.lowercased().contains(q)
          || item.relativeDestinationPath.lowercased().contains(q)
          || item.sha256.lowercased().contains(q)
      }
      return true
    }
  }

  private func platformLabel(_ platform: TransferReportDocument.Platform) -> String {
    switch platform {
    case .androidMTP: return "Android · USB MTP"
    case .appleMedia: return "iOS · ImageCaptureCore"
    case .unknown: return L10n.text("本地传输")
    }
  }

  private func countDetail(_ doc: TransferReportDocument) -> String {
    var parts: [String] = []
    if doc.skippedCount > 0 { parts.append(L10n.text("跳过 \(doc.skippedCount)")) }
    if doc.failedCount > 0 { parts.append(L10n.text("失败 \(doc.failedCount)")) }
    return parts.isEmpty ? L10n.text("校验完整，无异常") : parts.joined(separator: " · ")
  }

  private func formattedTimestamp(_ date: Date?) -> String {
    guard let date else { return "—" }
    let formatter = DateFormatter()
    formatter.locale = L10n.locale
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter.string(from: date)
  }

  private func elapsedDescription(_ doc: TransferReportDocument) -> String {
    if let start = doc.startedAt, let end = doc.finishedAt, end >= start {
      let secs = max(1, Int(end.timeIntervalSince(start).rounded()))
      if secs < 60 { return L10n.text("用时 \(secs) 秒") }
      return L10n.text("用时 \(secs / 60) 分 \(secs % 60) 秒")
    }
    return L10n.text("已核验 SHA-256")
  }

  private func itemStateSymbol(_ state: TransferReportEntry.State) -> String {
    switch state {
    case .completed: return "checkmark.circle.fill"
    case .skipped: return "arrow.uturn.forward.circle"
    case .failed: return "exclamationmark.triangle.fill"
    case .pending: return "circle"
    }
  }

  private func itemStateColor(_ state: TransferReportEntry.State) -> Color {
    switch state {
    case .completed: return FerryTheme.brand
    case .skipped: return FerryTheme.muted
    case .failed: return FerryTheme.dangerBackground
    case .pending: return FerryTheme.mutedSoft
    }
  }

  private func dateSourceLabel(_ raw: String) -> String {
    switch raw.lowercased() {
    case "exif": return L10n.text("EXIF 拍摄时间")
    case "video_metadata", "video": return L10n.text("视频元数据")
    case "container": return L10n.text("容器创建日期")
    case "modified": return L10n.text("手机修改日期")
    case "unknown": return L10n.text("日期未知")
    default: return raw
    }
  }

  private func conflictActionLabel(_ raw: String) -> String {
    switch raw.lowercased() {
    case "keepboth": return L10n.text("保留两者")
    case "skip": return L10n.text("已跳过")
    case "replace": return L10n.text("已替换")
    default: return raw
    }
  }

  private func shortHash(_ hash: String) -> String {
    guard hash.count > 14 else { return hash }
    return "\(hash.prefix(8))…\(hash.suffix(6))"
  }

  private func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  private func loadDocument() async {
    loadError = nil
    let targetURL = url
    do {
      let loaded = try await Task.detached(priority: .userInitiated) {
        try TransferReportDocument.load(from: targetURL)
      }.value
      document = loaded
      mode = loaded.isStructured ? .overview : .raw
    } catch {
      loadError = error.localizedDescription
    }
  }
}
