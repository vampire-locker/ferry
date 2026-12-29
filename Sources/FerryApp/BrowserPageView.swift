import FerryCore
import SwiftUI

struct BrowserPageView: View {
  @ObservedObject var model: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(spacing: 0) {
      pageHeader
      if let error = model.error {
        FerryNoticeBanner(message: error) { model.error = nil }
          .padding(.horizontal, 28)
          .padding(.bottom, 10)
      }
      Group {
        if model.storages.isEmpty { welcome } else { browser }
      }
      if model.downloadSummary.hasTasks {
        Rectangle().fill(FerryTheme.border).frame(height: 1)
        if model.selectedPage == .browser {
          DownloadStatusBar(controller: model.downloadQueue) { model.selectPage(.downloads) }
        } else {
          // Preserve the table's viewport without observing progress offscreen.
          Color.clear.frame(height: DownloadStatusBar.height)
        }
      }
      Rectangle().fill(FerryTheme.border).frame(height: 1)
      downloadBar
    }
    .disabled(model.selectedPage != .browser)
  }

  private var pageHeader: some View {
    HStack(alignment: .center, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .center, spacing: 10) {
          Text(
            model.storages.isEmpty
              ? L10n.text("从手机，传到 Mac")
              : (model.activeDeviceKind == .appleMedia ? L10n.text("iOS 照片图库") : L10n.text("手机文件"))
          )
          .font(.system(size: 21, weight: .semibold))
          .foregroundStyle(FerryTheme.inkStrong)
          if model.demo {
            HStack(spacing: 5) {
              Image(systemName: "play.rectangle.fill")
                .font(.system(size: 11))
              Text(L10n.text("演示模式"))
                .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(FerryTheme.warningInk)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(FerryTheme.warningBackground, in: Capsule())
            .overlay {
              Capsule().strokeBorder(FerryTheme.warningBorder, lineWidth: 1)
            }
            .help(L10n.text("当前使用合成的示例数据，不连接或读取真实手机。"))
          }
        }
        Text(model.status)
          .font(.system(size: 12.5))
          .foregroundStyle(FerryTheme.muted)
          .lineLimit(2)
      }
      Spacer(minLength: 8)
      if model.busy {
        ProgressView().controlSize(.small)
        Button(model.cancelling ? L10n.text("停止中…") : L10n.text("停止")) { model.cancel() }
          .buttonStyle(FerrySecondaryButtonStyle(compact: true))
          .disabled(model.cancelling)
      }
    }
    .padding(.horizontal, 28)
    .padding(.top, 30)
    .padding(.bottom, 10)
  }

  private var welcome: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        FerryCard(padding: 32) {
          VStack(spacing: 22) {
            FerryEmblem(
              symbol: model.demo ? "sparkles.rectangle.stack" : "externaldrive.badge.plus",
              compact: false)
            VStack(spacing: 6) {
              Text(model.demo ? L10n.text("先体验一次轻松传输") : L10n.text("把手机里的珍藏带回 Mac"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text(
                model.demo
                  ? L10n.text("使用合成的文件和文件夹，完整体验浏览与下载。")
                  : L10n.text("支持 Android（USB 文件传输）与 iPhone / iPad（信任此电脑）只读导出。")
              )
              .font(.system(size: 13))
              .foregroundStyle(FerryTheme.muted)
              .multilineTextAlignment(.center)
            }
            HStack(alignment: .top, spacing: 12) {
              setupStep("1", L10n.text("连接数据线"), L10n.text("使用支持数据传输的 USB 线连接 Android 或 iPhone"))
              setupStep("2", L10n.text("解锁并授权"), L10n.text("Android 选“文件传输”；iPhone 轻点“信任此电脑”"))
              setupStep("3", L10n.text("开始导出"), L10n.text("手机端严格只读，不会修改或删除原文件"))
            }
            Button {
              model.connect()
            } label: {
              HStack(spacing: 7) {
                Image(systemName: "cable.connector")
                  .font(.system(size: 13))
                Text(model.demo ? L10n.text("连接演示手机") : L10n.text("手动连接"))
              }
            }
            .buttonStyle(FerryPrimaryButtonStyle())
            .disabled(model.connectionActionsBlocked)
          }
          .frame(maxWidth: .infinity)
        }

        HStack(spacing: 6) {
          Image(systemName: "lock.shield")
            .font(.system(size: 12))
            .foregroundStyle(FerryTheme.mutedSoft)
          Text(L10n.text("手机端严格只读 · 不上传、不修改、不删除手机原文件"))
            .font(.system(size: 12))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        .padding(.leading, 2)
      }
      .frame(maxWidth: 740, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
      .padding(.horizontal, 28)
      .padding(.vertical, 18)
    }
  }

  private func setupStep(_ number: String, _ title: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(number)
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(FerryTheme.inkStrong)
        .frame(width: 22, height: 22)
        .background(FerryTheme.surface, in: Circle())
        .overlay {
          Circle().strokeBorder(FerryTheme.border, lineWidth: 1)
        }
      Text(title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(FerryTheme.inkStrong)
      Text(detail)
        .font(.system(size: 12))
        .foregroundStyle(FerryTheme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(FerryTheme.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private var browser: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Button {
          model.up()
        } label: {
          Image(systemName: "chevron.left")
            .font(.system(size: 12.5, weight: .medium))
            .frame(width: 28, height: 28)
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(model.busy || model.folders.isEmpty).help(L10n.text("返回上一级"))
        BreadcrumbPath(model: model)
        if model.sorting { ProgressView().controlSize(.small).help(L10n.text("正在排序当前目录")) }
        FerrySegmentedControl(
          options: [
            FerrySegmentedOption(
              value: BrowserViewMode.list, title: L10n.text("列表"), symbol: "list.bullet"),
            FerrySegmentedOption(
              value: BrowserViewMode.preview, title: L10n.text("预览"), symbol: "square.grid.2x2"),
          ],
          selection: Binding(get: { model.viewMode }, set: { model.setViewMode($0) }),
          accessibilityLabel: L10n.text("浏览视图"),
          disabled: model.previewActionsBlocked
        )
        .id(model.localizationRevision)
        Button {
          model.previewSelection()
        } label: {
          Image(systemName: "eye")
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(model.previewActionsBlocked || model.previewableSelection == nil).help(
          L10n.text("预览所选文件（空格）"))
        FerrySearchField(
          placeholder: L10n.text("搜索当前目录"), text: $model.query, disabled: model.busy
        )
        .frame(width: 192)
        Button {
          model.loadDirectory()
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(model.busy).help(L10n.text("刷新目录"))
      }
      .padding(.horizontal, 24).padding(.bottom, 8)

      if model.categoryBreakdown.total > 0 {
        DirectoryCategoryBar(
          breakdown: model.categoryBreakdown,
          selectedFilter: model.mediaFilter,
          disabled: model.busy
        ) { model.setMediaFilter($0) }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
      }

      let showLivePhotoToggle =
        model.activeDeviceKind == .appleMedia && model.entries.contains(where: \.livePhoto)
      let showMediaPicker = model.categoryBreakdown.total == 0

      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) {
          yearFilterControl
          monthFilterControl
          if showMediaPicker { mediaFilterControl }
          metadataLoadingIndicator
          clearFiltersButton
          Spacer(minLength: 8)
          if showLivePhotoToggle { livePhotoCompanionInlineControl }
        }
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            yearFilterControl
            monthFilterControl
            if showMediaPicker { mediaFilterControl }
            Spacer(minLength: 0)
            clearFiltersButton
          }
          if model.loadingMetadata {
            metadataLoadingIndicator
          }
          if showLivePhotoToggle {
            livePhotoCompanionInlineControl
          }
        }
      }
      .padding(.horizontal, 24).padding(.bottom, 9)

      Rectangle().fill(FerryTheme.border).frame(height: 1)

      Group {
        if model.viewMode == .list {
          fileList
        } else {
          PreviewGrid(model: model, media: model.media)
        }
      }
      .disabled(model.fileActionsBlocked)
      .overlay {
        if model.filtering {
          VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(L10n.text("正在筛选…")).font(.caption).foregroundStyle(.secondary)
          }
          .padding(20)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        } else if model.entries.isEmpty && !model.busy {
          ContentUnavailableView(
            model.error == nil ? L10n.text("这里还没有文件") : L10n.text("目录未能加载"),
            systemImage: "folder",
            description: Text(
              model.error == nil ? L10n.text("可以返回上一级浏览其他目录。") : L10n.text("请检查连接，然后刷新目录。")))
        } else if !model.entries.isEmpty && model.visibleEntries.isEmpty {
          if !model.query.isEmpty {
            ContentUnavailableView.search(text: model.query)
          } else if model.yearFilter != .all || model.monthFilter != .all
            || model.mediaFilter != .all
          {
            ContentUnavailableView {
              Label(L10n.text("没有符合筛选条件的文件"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
              Text(L10n.text("可调整修改年份、月份或类型，或清除筛选查看全部项目。"))
            } actions: {
              Button(L10n.text("清除筛选")) { model.clearFileFilters() }
            }
          } else {
            ContentUnavailableView(
              L10n.text("此目录的项目已隐藏"), systemImage: "eye.slash",
              description: Text(L10n.text("可在设置中开启“显示隐藏文件和文件夹”。")))
          }
        }
      }

      Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

      HStack(spacing: 10) {
        Text(model.filtering ? L10n.text("正在筛选…") : L10n.text("\(model.visibleEntries.count) 项"))
          .monospacedDigit()
        if model.hiddenEntryCount > 0 { Text(L10n.text("· 已隐藏 \(model.hiddenEntryCount) 项")) }
        if !model.selection.isEmpty { Text(L10n.text("· 已选择 \(model.selection.count) 项")) }
        Button(L10n.text("全选")) { model.selectAllVisible() }
          .buttonStyle(FerryInlinePillButtonStyle())
          .disabled(model.fileActionsBlocked || model.visibleEntries.isEmpty)
        Button(L10n.text("取消选择")) { model.clearSelection() }
          .buttonStyle(FerryInlinePillButtonStyle())
          .disabled(model.fileActionsBlocked || model.selection.isEmpty)
        if model.hasUnloadedSizes && !model.loadingMetadata
          && model.activeDeviceCapabilities.supportsOnDemandSizes
        {
          Button(L10n.text("读取大小")) { model.loadDirectorySizes() }
            .buttonStyle(FerryInlinePillButtonStyle())
            .disabled(model.fileActionsBlocked)
            .help(L10n.text("按需读取当前目录的文件大小；点击大小列排序也会读取。"))
        }
        Spacer()
        Text(L10n.text("空格预览 · 双击打开 · ⌘ / Shift 多选"))
      }
      .font(.caption).foregroundStyle(FerryTheme.muted)
      .padding(.horizontal, 24).padding(.vertical, 9)
    }
  }

  private var yearFilterControl: some View {
    HStack(spacing: 8) {
      Label(L10n.text("修改年份"), systemImage: "calendar").foregroundStyle(FerryTheme.muted)
      Picker(
        L10n.text("按修改年份筛选"),
        selection: Binding(
          get: { model.yearFilter }, set: { model.setYearFilter($0) }
        )
      ) {
        ForEach(model.yearOptions) { option in Text(option.title).tag(option.filter) }
      }
      .labelsHidden().frame(width: 156)
      .id(model.localizationRevision)
      .disabled(model.busy || model.yearOptions.count <= 1)
      .help(L10n.text("按当前目录文件的修改年份筛选，不包含文件夹；日期缺失的文件可选择“日期未知”。"))
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  @ViewBuilder private var metadataLoadingIndicator: some View {
    if model.loadingModified || model.loadingVisibleInfo {
      HStack(spacing: 5) {
        ProgressView().controlSize(.mini)
        Text(L10n.text("正在补齐全部日期…"))
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.muted)
      }
      .fixedSize(horizontal: true, vertical: false)
      .help(L10n.text("当前屏幕可见文件会优先显示大小与日期；正在向手机读取全部修改日期以启用年份与月份筛选，大目录首次读取可能需要数秒至数十秒。"))
    } else if model.loadingSizes {
      HStack(spacing: 5) {
        ProgressView().controlSize(.mini)
        Text(L10n.text("正在补齐全部大小…"))
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.muted)
      }
      .fixedSize(horizontal: true, vertical: false)
      .help(L10n.text("正在后台补齐全部文件大小与总容量，不影响浏览、筛选与选择。"))
    }
  }

  private var monthFilterControl: some View {
    HStack(spacing: 8) {
      Text(L10n.text("月份")).foregroundStyle(FerryTheme.muted)
      Picker(
        L10n.text("按修改月份筛选"),
        selection: Binding(
          get: { model.monthFilter }, set: { model.setMonthFilter($0) }
        )
      ) {
        ForEach(model.monthOptions) { option in Text(option.title).tag(option.filter) }
      }
      .labelsHidden().frame(width: 126)
      .id(model.localizationRevision)
      .disabled(model.busy || model.monthOptions.count <= 1)
      .help(L10n.text("按文件修改日期的月份筛选，可与年份叠加；选择具体月份时不包含文件夹或日期未知的文件。"))
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private var mediaFilterControl: some View {
    HStack(spacing: 8) {
      Label(L10n.text("类型"), systemImage: "line.3.horizontal.decrease.circle")
        .foregroundStyle(FerryTheme.muted)
      Picker(
        L10n.text("按媒体类型筛选"),
        selection: Binding(
          get: { model.mediaFilter }, set: { model.setMediaFilter($0) }
        )
      ) {
        ForEach(DirectoryMediaFilter.allCases) { filter in Text(filter.title).tag(filter) }
      }
      .labelsHidden().frame(width: 108).disabled(model.busy)
      .id(model.localizationRevision)
      .help(L10n.text("按文件扩展名筛选多种图片或视频格式，不区分大小写；选择图片或视频时不包含文件夹。"))
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  @ViewBuilder private var clearFiltersButton: some View {
    if model.yearFilter != .all || model.monthFilter != .all || model.mediaFilter != .all
      || !model.query.isEmpty
    {
      Button(L10n.text("清除筛选")) { model.clearFileFilters() }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .disabled(model.busy)
    }
  }

  private var fileList: some View {
    FileListTableView(
      entries: model.visibleEntries,
      entriesRevision: model.visibleEntriesRevision,
      selection: model.selection,
      sortOrder: model.sortOrder,
      fileActionsBlocked: model.fileActionsBlocked,
      previewActionsBlocked: model.previewActionsBlocked,
      hasPendingDownloadTasks: model.downloadSummary.hasPendingTasks,
      loadingVisibleInfo: model.loadingVisibleInfo,
      loadingModified: model.loadingModified,
      loadingSizes: model.loadingSizes,
      localizationRevision: model.localizationRevision,
      onSelectionChange: { ids in
        if !model.fileActionsBlocked && model.selection != ids { model.selection = ids }
      },
      onToggleSelection: { id, selected in
        model.setSelected(id, selected: selected)
      },
      onSortOrderChange: { order in
        if model.sortOrder != order { model.sortOrder = order }
      },
      onOpenFolder: { entry in
        model.open(entry)
      },
      onPreview: { id in
        model.selection = [id]
        model.previewSelection()
      },
      onDownload: { ids in
        model.selection = ids
        model.download()
      }
    )
    .disabled(model.fileActionsBlocked)
  }

  private var downloadBar: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: "folder")
        .font(.system(size: 14))
        .foregroundStyle(FerryTheme.muted)
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 5) {
        Text(DownloadDestination.saveLocationLabel(model.destination))
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(FerryTheme.inkStrong)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .help(model.destination.path)
        createFolderCheckbox
      }
      .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
      Button(L10n.text("选择文件夹…")) { model.chooseDestination() }
        .buttonStyle(FerrySecondaryButtonStyle())
        .fixedSize()
        .disabled(model.busy)
        .layoutPriority(1)
        .accessibilityIdentifier("choose-destination")
      Button {
        model.download()
      } label: {
        HStack(spacing: 6) {
          Image(systemName: model.downloadSummary.hasPendingTasks ? "text.badge.plus" : "arrow.down")
            .font(.system(size: 12.5, weight: .semibold))
            .symbolEffect(.bounce, value: reduceMotion ? 0 : model.enqueueRevision)
          Text(
            model.downloadSummary.hasPendingTasks
              ? (model.selection.isEmpty
                ? L10n.text("加入下载队列") : L10n.text("加入队列 \(model.selection.count) 项"))
              : (model.selection.isEmpty
                ? L10n.text("下载到 Mac") : L10n.text("下载 \(model.selection.count) 项"))
          )
        }
      }
      .buttonStyle(FerryPrimaryButtonStyle())
      .disabled(model.fileActionsBlocked || model.selection.isEmpty)
      .fixedSize()
      .layoutPriority(1)
      .accessibilityIdentifier("download-to-mac")
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 14)
  }

  private var createFolderCheckbox: some View {
    FerryCheckbox(
      title: L10n.text("为本次下载创建文件夹"),
      isOn: Binding(
        get: { model.createDownloadFolder }, set: { model.setCreateDownloadFolder($0) })
    )
    .help(L10n.text("默认直接保存到所选位置；同名文件会询问处理方式。"))
  }

  private var livePhotoCompanionInlineControl: some View {
    HStack(spacing: 6) {
      livePhotoCompanionCheckbox
      FerryHoverHelpIcon(
        title: L10n.text("iPhone 实况照片伴生视频说明"),
        message: L10n.text(
          "iPhone 实况照片由静态主图（.HEIC）与约 3 秒动态短片（.MOV）成对组成。\n\n• 勾选：导出时将同名图片与 .MOV 保存到同一目录（含年月归档与编号同步），一起拖入 macOS「照片」App 即可恢复动态效果。\n• 取消勾选：仅导出静态照片，不下载伴生 .MOV 视频。"
        )
      )
      .frame(width: 18, height: 18)
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private var livePhotoCompanionCheckbox: some View {
    FerryCheckbox(
      title: L10n.text("实况照片同时导出动态视频（.MOV）"),
      isOn: Binding(
        get: { model.exportLivePhotoCompanion }, set: { model.setExportLivePhotoCompanion($0) })
    )
    .help(L10n.text("开启时会将实况照片的配套 .MOV 短视频一起保存到同一目录，取消勾选则仅导出静态照片。"))
  }
}

/// Proportional breakdown bar and monochrome quick-filter capsules matching APKDev's ApkBrowser.
private struct DirectoryCategoryBar: View {
  let breakdown: DirectoryCategoryBreakdown
  let selectedFilter: DirectoryMediaFilter
  let disabled: Bool
  let selectFilter: (DirectoryMediaFilter) -> Void

  private struct Segment: Identifiable {
    let id: String
    let count: Int
    let color: Color
  }

  private var segments: [Segment] {
    [
      Segment(id: "images", count: breakdown.images, color: FerryTheme.categoryImage),
      Segment(id: "videos", count: breakdown.videos, color: FerryTheme.categoryVideo),
      Segment(id: "folders", count: breakdown.folders, color: FerryTheme.categoryFolder),
      Segment(id: "others", count: breakdown.others, color: FerryTheme.categoryOther),
    ].filter { $0.count > 0 }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      GeometryReader { proxy in
        HStack(spacing: 2) {
          let total = max(1, breakdown.total)
          let available = max(0, proxy.size.width - CGFloat(max(0, segments.count - 1)) * 2)
          ForEach(segments) { segment in
            let ratio = CGFloat(segment.count) / CGFloat(total)
            Capsule()
              .fill(segment.color)
              .frame(width: max(4, available * ratio))
          }
        }
      }
      .frame(height: 4)

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 7) {
          filterPill(
            title: L10n.text("全部"),
            count: breakdown.total,
            bytes: nil,
            color: nil,
            active: selectedFilter == .all
          ) { selectFilter(.all) }

          if breakdown.images > 0 || selectedFilter == .images {
            filterPill(
              title: L10n.text("图片"),
              count: breakdown.images,
              bytes: breakdown.hasUnknownSizes ? nil : breakdown.imageBytes,
              color: FerryTheme.categoryImage,
              active: selectedFilter == .images
            ) { selectFilter(.images) }
          }

          if breakdown.videos > 0 || selectedFilter == .videos {
            filterPill(
              title: L10n.text("视频"),
              count: breakdown.videos,
              bytes: breakdown.hasUnknownSizes ? nil : breakdown.videoBytes,
              color: FerryTheme.categoryVideo,
              active: selectedFilter == .videos
            ) { selectFilter(.videos) }
          }

          if breakdown.folders > 0 {
            statPill(
              title: L10n.text("文件夹"), count: breakdown.folders, bytes: nil,
              color: FerryTheme.categoryFolder)
          }

          if breakdown.others > 0 {
            statPill(
              title: L10n.text("其他"),
              count: breakdown.others,
              bytes: breakdown.hasUnknownSizes ? nil : breakdown.otherBytes,
              color: FerryTheme.categoryOther)
          }
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(FerryTheme.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private func filterPill(
    title: String, count: Int, bytes: Int64?, color: Color?, active: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let color { FerryStatusDot(color: color, size: 6) }
        Text(title).fontWeight(active ? .semibold : .medium)
        Text("\(count)").monospacedDigit()
          .foregroundStyle(active ? FerryTheme.primaryInk.opacity(0.85) : FerryTheme.muted)
        if let bytes, bytes > 0 {
          Text("· \(Display.bytes(bytes))").monospacedDigit()
            .foregroundStyle(active ? FerryTheme.primaryInk.opacity(0.78) : FerryTheme.muted)
        }
      }
      .font(.system(size: 12))
      .padding(.horizontal, 10)
      .padding(.vertical, 4.5)
      .background(active ? FerryTheme.primaryBackground : FerryTheme.surfaceSubtle, in: Capsule())
      .overlay {
        Capsule()
          .strokeBorder(active ? FerryTheme.primaryBackground : FerryTheme.subtleBorder, lineWidth: 1)
      }
      .foregroundStyle(active ? FerryTheme.primaryInk : FerryTheme.inkSecondary)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
  }

  private func statPill(title: String, count: Int, bytes: Int64?, color: Color) -> some View {
    HStack(spacing: 5) {
      FerryStatusDot(color: color, size: 6)
      Text(title)
      Text("\(count)").monospacedDigit()
      if let bytes, bytes > 0 {
        Text("· \(Display.bytes(bytes))").monospacedDigit()
      }
    }
    .font(.system(size: 12))
    .foregroundStyle(FerryTheme.muted)
    .padding(.horizontal, 10)
    .padding(.vertical, 4.5)
    .background(FerryTheme.surfaceSubtle, in: Capsule())
  }
}
