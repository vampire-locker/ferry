import AppKit
import FerryCore
import Foundation

extension AppModel {
  func chooseDestination() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.title = L10n.text("选择下载位置")
    panel.prompt = L10n.text("选择此文件夹")
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = destination
    if panel.runModal() == .OK, let url = panel.url { setDestination(url) }
  }

  func setDestination(_ url: URL) {
    guard url.isFileURL, DownloadDestination.isValidPath(url.path) else { return }
    destination = url
    preferencesStore.destination = url
    error = nil
  }

  func setCreateDownloadFolder(_ enabled: Bool) {
    createDownloadFolder = enabled
    preferencesStore.createDownloadFolder = enabled
  }

  func setUsePhotoCreationDate(_ enabled: Bool) {
    usePhotoCreationDate = enabled
    preferencesStore.usePhotoCreationDate = enabled
  }

  func setArchivePhotosByMonth(_ enabled: Bool) {
    archivePhotosByMonth = enabled
    preferencesStore.archivePhotosByMonth = enabled
  }

  func setArchiveVideosByMonth(_ enabled: Bool) {
    archiveVideosByMonth = enabled
    preferencesStore.archiveVideosByMonth = enabled
  }

  func download() {
    guard !fileActionsBlocked, !selectedEntries.isEmpty else { return }
    guard destinationIsAvailable(destination) else {
      enqueueFeedback = nil
      let path = destination.path
      setLocalizedError {
        L10n.text("保存位置不可用或无法写入，请连接对应硬盘或重新选择文件夹：\(path)")
      }
      return
    }
    error = nil
    let chosen = selectedEntries
    let title = chosen.count == 1 ? chosen[0].name : L10n.text("\(chosen.count) 个项目 · \(path)")
    var request = EngineRequest(
      operation: "download", deviceKey: deviceKey, storageID: storageID,
      parentID: folders.last?.id ?? 0,
      objectIDs: chosen.map(\.id), destination: destination.path,
      showHiddenFiles: showHiddenFiles, usbTarget: activeUSBTarget,
      downloadLayout: createDownloadFolder ? "folder" : "direct",
      reportDirectory: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
      ).first!
      .appendingPathComponent("Ferry/Transfers", isDirectory: true).path,
      usePhotoCreationDate: usePhotoCreationDate, archivePhotosByMonth: archivePhotosByMonth,
      archiveVideosByMonth: archiveVideosByMonth,
      exportLivePhotoCompanion: activeDeviceKind == .appleMedia ? exportLivePhotoCompanion : nil,
      promptConflicts: true)
    request.durableRecovery = activeDeviceKind != .appleMedia
    request.recoveryIdentity = deviceRecoveryIdentity
    request.sourceDirectory = folders.map(\.name)
    request.sourceSelection = chosen
    request.sourceStorage = storages.first { $0.id == storageID }
    guard
      downloadQueue.enqueue(
        title: title, request: request, demo: demo, filterSummary: downloadFilterSummary)
    else {
      enqueueFeedback = nil
      if let recoveryError = downloadQueue.recoveryError {
        setRawError(recoveryError)
      } else {
        setLocalizedError { L10n.text("请先取消其他手机的等待任务，再添加当前手机的下载。") }
      }
      return
    }
    enqueueRevision += 1
    enqueueFeedback = EnqueueFeedback(id: enqueueRevision, itemCount: chosen.count)
  }

  private var downloadFilterSummary: String {
    var conditions = [mediaFilter.title]
    switch yearFilter {
    case .all: conditions.append(L10n.text("全部年份"))
    case .year(let year): conditions.append(L10n.text("修改年份：\(year)"))
    case .unknown: conditions.append(L10n.text("日期未知"))
    }
    switch monthFilter {
    case .all: conditions.append(L10n.text("全部月份"))
    case .month(let month): conditions.append(L10n.text("修改月份：\(month)"))
    }
    if !query.isEmpty { conditions.append(L10n.text("搜索“\(query)”")) }
    conditions.append(L10n.text(showHiddenFiles ? "包含隐藏文件" : "不含隐藏文件"))
    return L10n.text("筛选：\(conditions.joined(separator: " · "))")
  }

  func dismissEnqueueFeedback(id: Int) {
    guard enqueueFeedback?.id == id else { return }
    enqueueFeedback = nil
  }

  func synchronizeDownloads() {
    let next = DownloadQueueSummary(
      pendingTaskCount: downloadQueue.pendingTaskCount,
      hasTasks: !downloadQueue.tasks.isEmpty,
      isTransferring: downloadQueue.isTransferring,
      hasScheduledWork: downloadQueue.hasScheduledWork)
    guard next != downloadSummary else { return }
    let finishedPendingWork = downloadSummary.hasPendingTasks && !next.hasPendingTasks
    downloadSummary = next
    if finishedPendingWork && !busy && !isShuttingDown {
      if hasUnloadedModified
        || (folders.last?.id ?? 0) != 0 && activeDeviceKind == .androidMTP && hasUnloadedSizes
      {
        scheduleBackgroundMetadataLoad(
          includeSizesOnly: (folders.last?.id ?? 0) != 0 && activeDeviceKind == .androidMTP)
      }
      resumeMedia()
    }
  }

  func revealOutput() {
    guard let output else { return }
    NSWorkspace.shared.open(output)
  }
}
