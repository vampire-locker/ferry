import FerryCore
import Foundation

private enum FrequentNavigationFailure: Error {
  case cancelled, notFound
}

extension AppModel {
  var path: String {
    ([storages.first(where: { $0.id == storageID })?.name ?? L10n.text("手机")] + folders.map(\.name))
      .joined(separator: " / ")
  }

  func selectStorage(_ id: UInt32) {
    guard !busy else { return }
    selectPage(.browser)
    if storageID != id {
      directoryCache.removeAll()
      media.reset()
    }
    storageID = id
    folders = []
    loadDirectory(useCache: true)
  }

  func open(_ entry: RemoteEntry) {
    guard entry.isDirectory, !busy else { return }
    folders.append(FolderLocation(id: entry.id, name: entry.name))
    loadDirectory(useCache: true)
  }

  func up() {
    guard !folders.isEmpty else { return }
    navigateToFolder(atDepth: folders.count - 1)
  }

  func navigateToFolder(atDepth depth: Int) {
    guard !busy, storageID != 0, depth >= 0, depth < folders.count else { return }
    folders = Array(folders.prefix(depth))
    loadDirectory(useCache: true)
  }

  func loadDirectory() {
    guard !busy else { return }
    media.reset()
    loadDirectory(useCache: false)
  }

  func loadDirectorySizes() {
    guard !busy, hasUnloadedSizes, storageID != 0 else { return }
    start(
      EngineRequest(
        operation: "sizes", deviceKey: deviceKey, storageID: storageID,
        parentID: folders.last?.id ?? 0))
  }

  func loadDirectoryDates() {
    guard !busy, hasUnloadedModified, storageID != 0 else { return }
    start(
      EngineRequest(
        operation: "dates", deviceKey: deviceKey, storageID: storageID,
        parentID: folders.last?.id ?? 0))
  }

  func cancelModifiedLoad() {
    modifiedGeneration += 1
    loadingVisibleInfo = false
    loadingModified = false
    loadingSizes = false
  }

  func waitForModifiedLoadIdle() async {
    let pending = modifiedTask
    let pendingID = modifiedTaskID
    await pending?.value
    if modifiedTaskID == pendingID {
      modifiedTask = nil
      modifiedTaskID = nil
      loadingVisibleInfo = false
      loadingModified = false
      loadingSizes = false
    }
  }

  /// Runs a three-step progressive metadata pipeline on the warm serial session:
  /// 1. Visible-row `info` batch (<= 32 files, ~40-80ms) so on-screen rows show
  ///    real sizes and modified dates immediately (and small folders finish in one shot).
  /// 2. Full-folder `dates` (0xdc09) so Year/Month filters activate across all items.
  /// 3. Full-folder `sizes` (0xdc04), benefiting from the Android FUSE cache warmed
  ///    in step 2, populating every file size and the category bar's capacity totals.
  func scheduleBackgroundMetadataLoad(includeSizesOnly: Bool = false) {
    let needsDates = hasUnloadedModified
    let needsSizes = hasUnloadedSizes && (needsDates || includeSizesOnly)
    guard !isShuttingDown, !busy, !loadingMetadata, needsDates || needsSizes,
      !downloadQueue.hasPendingTasks, storageID != 0, !entries.isEmpty
    else { return }
    let parentID = folders.last?.id ?? 0
    let currentStorageID = storageID
    let generation = usbGeneration
    let key = deviceKey
    let target = activeUSBTarget
    let currentMode = demo
    modifiedGeneration += 1
    let token = modifiedGeneration
    let taskID = UUID()
    modifiedTaskID = taskID
    loadingVisibleInfo = true
    media.suspend()
    let previous = modifiedTask
    modifiedTask = Task { [weak self] in
      await previous?.value
      guard let self else { return }
      await self.media.waitUntilIdle()
      defer {
        if self.modifiedTaskID == taskID {
          self.modifiedTask = nil
          self.modifiedTaskID = nil
        }
      }
      @MainActor func isStillCurrent() -> Bool {
        !self.isShuttingDown && generation == self.usbGeneration
          && token == self.modifiedGeneration && !self.busy
          && !self.downloadQueue.hasPendingTasks
          && self.storageID == currentStorageID
          && (self.folders.last?.id ?? 0) == parentID
      }
      @MainActor func finishEarly(resume: Bool) {
        if token == self.modifiedGeneration {
          self.loadingVisibleInfo = false
          self.loadingModified = false
          self.loadingSizes = false
          if resume { self.resumeMedia() }
        }
      }

      guard isStillCurrent() else {
        finishEarly(resume: true)
        return
      }

      // Step A: Immediately inspect up to 32 visible unloaded files so the rows on screen
      // show real Size and Date Modified within ~50ms.
      let visibleUnloadedIDs = Array(
        self.visibleEntries
          .filter { !$0.isDirectory && (!$0.hasKnownSize || !$0.hasKnownModified) }
          .prefix(32)
          .map(\.id))
      if !visibleUnloadedIDs.isEmpty {
        let infoRequest = EngineRequest(
          operation: "info", deviceKey: key, storageID: currentStorageID,
          parentID: parentID, objectIDs: visibleUnloadedIDs, usbTarget: target)
        var inspected: [RemoteEntry]?
        do {
          for try await event in self.runner.events(for: infoRequest, demo: currentMode) {
            if event.type == "inspected" { inspected = event.entries ?? [] }
          }
        } catch {
          inspected = nil
        }
        guard isStillCurrent() else {
          finishEarly(resume: false)
          return
        }
        if let inspected, !inspected.isEmpty {
          let source = self.entries
          let filterKey = self.fileFilterKey
          let yearFilter = self.yearFilter
          let monthFilter = self.monthFilter
          let mediaFilter = self.mediaFilter
          let showHidden = self.showHiddenFiles
          let query = self.query
          let stepAResult = try? await Task.detached(priority: .userInitiated) {
            let merged = try DirectoryMetadata.applying(
              inspected, to: source,
              checkCancellation: { try Task.checkCancellation() })
            let stillUnloadedSizes = merged.contains { !$0.hasKnownSize }
            let stillUnloadedModified = merged.contains { !$0.hasKnownModified }
            let newYearIndex =
              stillUnloadedModified ? DirectoryYearIndex() : DirectoryYearIndex(merged)
            let filterResult = try DirectoryFilterInput(
              entries: merged, yearIndex: newYearIndex, yearFilter: yearFilter,
              mediaFilter: mediaFilter, showHiddenFiles: showHidden, query: query,
              monthFilter: monthFilter
            ).evaluate(checkCancellation: { try Task.checkCancellation() })
            return (merged, newYearIndex, stillUnloadedSizes, stillUnloadedModified, filterResult)
          }.value
          guard isStillCurrent() else {
            finishEarly(resume: false)
            return
          }
          if let stepAResult {
            self.yearIndex = stepAResult.1
            self.hasUnloadedSizes = stepAResult.2
            self.hasUnloadedModified = stepAResult.3
            if self.fileFilterKey == filterKey && !self.filtering {
              self.setEntriesWithPrecomputedFilter(stepAResult.0, filterResult: stepAResult.4)
            } else {
              self.entries = stepAResult.0
            }
            self.directoryCache.store(
              DirectorySnapshot(
                entries: self.entries, sortOrder: self.appliedSortOrder, yearIndex: self.yearIndex,
                hasUnloadedSizes: self.hasUnloadedSizes,
                hasUnloadedModified: self.hasUnloadedModified),
              for: parentID, pinnedIDs: self.pinnedDirectoryIDs)
          }
        }
      }
      self.loadingVisibleInfo = false

      // Step B: Full directory modified dates (0xdc09) so Year/Month filters activate.
      if self.hasUnloadedModified {
        guard isStillCurrent() else {
          finishEarly(resume: false)
          return
        }
        self.loadingModified = true
        let dateRequest = EngineRequest(
          operation: "dates", deviceKey: key, storageID: currentStorageID,
          parentID: parentID, usbTarget: target)
        var receivedDates: [RemoteObjectDate]?
        var datesFailed = false
        do {
          for try await event in self.runner.events(for: dateRequest, demo: currentMode) {
            if event.type == "dated" { receivedDates = event.dates ?? [] }
            if event.type == "error" { datesFailed = true }
          }
        } catch {
          datesFailed = true
        }
        guard isStillCurrent() else {
          finishEarly(resume: false)
          return
        }
        if !datesFailed, let receivedDates {
          let source = self.entries
          let requestedOrder = self.sortOrder
          let needsSort = requestedOrder != self.appliedSortOrder && !self.needsSizeOrder
          let filterKey = self.fileFilterKey
          let yearFilter = self.yearFilter
          let monthFilter = self.monthFilter
          let mediaFilter = self.mediaFilter
          let showHidden = self.showHiddenFiles
          let query = self.query
          let mergedResult = try? await Task.detached(priority: .userInitiated) {
            let merged = try DirectoryDates.applying(
              receivedDates, to: source,
              checkCancellation: { try Task.checkCancellation() })
            let ordered =
              needsSort
              ? try DirectoryOrdering.sortedCancellable(merged, using: requestedOrder) : merged
            let newYearIndex = DirectoryYearIndex(ordered)
            let filterResult = try DirectoryFilterInput(
              entries: ordered, yearIndex: newYearIndex, yearFilter: yearFilter,
              mediaFilter: mediaFilter, showHiddenFiles: showHidden, query: query,
              monthFilter: monthFilter
            ).evaluate(checkCancellation: { try Task.checkCancellation() })
            return (ordered, newYearIndex, filterResult)
          }.value
          guard isStillCurrent() else {
            finishEarly(resume: false)
            return
          }
          self.loadingModified = false
          if let mergedResult {
            if needsSort { self.appliedSortOrder = requestedOrder }
            self.yearIndex = mergedResult.1
            self.hasUnloadedModified = false
            if self.fileFilterKey == filterKey && !self.filtering {
              self.setEntriesWithPrecomputedFilter(mergedResult.0, filterResult: mergedResult.2)
            } else {
              self.entries = mergedResult.0
            }
            if self.sorting && self.appliedSortOrder == self.sortOrder {
              self.sorting = false
            }
            self.directoryCache.store(
              DirectorySnapshot(
                entries: self.entries, sortOrder: self.appliedSortOrder, yearIndex: self.yearIndex,
                hasUnloadedSizes: self.hasUnloadedSizes, hasUnloadedModified: false),
              for: parentID, pinnedIDs: self.pinnedDirectoryIDs)
          } else if self.sorting && self.needsModifiedOrder {
            self.sorting = false
            self.sortOrder = self.appliedSortOrder
          }
        } else {
          self.loadingModified = false
          if self.sorting && self.needsModifiedOrder {
            self.sorting = false
            self.sortOrder = self.appliedSortOrder
          }
        }
      }

      // Step C: Full directory sizes (0xdc04), benefiting from the warm Android FUSE cache.
      if self.hasUnloadedSizes && !self.hasUnloadedModified {
        guard isStillCurrent() else {
          finishEarly(resume: false)
          return
        }
        self.loadingSizes = true
        let sizeRequest = EngineRequest(
          operation: "sizes", deviceKey: key, storageID: currentStorageID,
          parentID: parentID, usbTarget: target)
        var receivedSizes: [RemoteObjectSize]?
        var sizesFailed = false
        do {
          for try await event in self.runner.events(for: sizeRequest, demo: currentMode) {
            if event.type == "sized" { receivedSizes = event.sizes ?? [] }
            if event.type == "error" { sizesFailed = true }
          }
        } catch {
          sizesFailed = true
        }
        guard isStillCurrent() else {
          finishEarly(resume: false)
          return
        }
        if !sizesFailed, let receivedSizes {
          let source = self.entries
          let requestedOrder = self.sortOrder
          let needsSort = requestedOrder != self.appliedSortOrder
          let existingYearIndex = self.yearIndex
          let filterKey = self.fileFilterKey
          let yearFilter = self.yearFilter
          let monthFilter = self.monthFilter
          let mediaFilter = self.mediaFilter
          let showHidden = self.showHiddenFiles
          let query = self.query
          let mergedResult = try? await Task.detached(priority: .userInitiated) {
            let merged = try DirectorySizes.applying(
              receivedSizes, to: source,
              checkCancellation: { try Task.checkCancellation() })
            let ordered =
              needsSort
              ? try DirectoryOrdering.sortedCancellable(merged, using: requestedOrder) : merged
            let filterResult = try DirectoryFilterInput(
              entries: ordered, yearIndex: existingYearIndex, yearFilter: yearFilter,
              mediaFilter: mediaFilter, showHiddenFiles: showHidden, query: query,
              monthFilter: monthFilter
            ).evaluate(checkCancellation: { try Task.checkCancellation() })
            return (ordered, filterResult)
          }.value
          guard isStillCurrent() else {
            finishEarly(resume: false)
            return
          }
          self.loadingSizes = false
          if let mergedResult {
            if needsSort { self.appliedSortOrder = requestedOrder }
            self.hasUnloadedSizes = false
            if self.fileFilterKey == filterKey && !self.filtering {
              self.setEntriesWithPrecomputedFilter(mergedResult.0, filterResult: mergedResult.1)
            } else {
              self.entries = mergedResult.0
            }
            if self.sorting && self.appliedSortOrder == self.sortOrder {
              self.sorting = false
            }
            self.directoryCache.store(
              DirectorySnapshot(
                entries: self.entries, sortOrder: self.appliedSortOrder, yearIndex: self.yearIndex,
                hasUnloadedSizes: false, hasUnloadedModified: false),
              for: parentID, pinnedIDs: self.pinnedDirectoryIDs)
          } else if self.sorting && self.needsSizeOrder {
            self.sorting = false
            self.sortOrder = self.appliedSortOrder
          }
        } else {
          self.loadingSizes = false
          if self.sorting && self.needsSizeOrder {
            self.sorting = false
            self.sortOrder = self.appliedSortOrder
          }
        }
      }

      if isStillCurrent() {
        if self.appliedSortOrder != self.sortOrder {
          self.resortDirectory()
        }
        self.resumeMedia()
      }
    }
  }

  private func loadDirectory(useCache: Bool) {
    guard storageID != 0, !busy else { return }
    cancelFiltering()
    cancelSorting()
    cancelModifiedLoad()
    filterCache.invalidateOptionsForMediaChange()
    media.suspend()
    let parentID = folders.last?.id ?? 0
    if !useCache {
      directoryCache.invalidateForRefresh(parentID: parentID, pinnedIDs: pinnedDirectoryIDs)
    } else {
      directoryCache.prune(pinnedIDs: pinnedDirectoryIDs)
    }
    selection = []
    gridSelectionAnchor = nil
    if useCache {
      yearFilter = .all
      monthFilter = .all
      mediaFilter = .all
    }
    query = ""
    if useCache, let cached = directoryCache.snapshot(for: parentID) {
      directoryCache.touch(parentID)
      appliedSortOrder = cached.sortOrder
      yearIndex = cached.yearIndex
      hasUnloadedSizes = cached.hasUnloadedSizes
      hasUnloadedModified = cached.hasUnloadedModified
      entries = cached.entries
      error = nil
      let count = entries.count
      setLocalizedStatus { L10n.text("已从缓存恢复 \(count) 项，刷新可获取最新内容") }
      if appliedSortOrder != sortOrder { resortDirectory() }
      recordFrequentVisit()
      if hasUnloadedModified || (parentID != 0 && activeDeviceKind == .androidMTP && hasUnloadedSizes)
      {
        scheduleBackgroundMetadataLoad(
          includeSizesOnly: parentID != 0 && activeDeviceKind == .androidMTP)
      }
      resumeMedia()
      return
    }
    directoryCache.remove(parentID)
    yearIndex = DirectoryYearIndex()
    hasUnloadedSizes = false
    hasUnloadedModified = false
    entries = []
    let requestIncludeModified: Bool? =
      (parentID != 0 && !needsImmediateModified && activeDeviceKind == .androidMTP) ? false : nil
    start(
      EngineRequest(
        operation: "list", deviceKey: deviceKey, storageID: storageID,
        parentID: parentID, includeSizes: needsSizeOrder, includeModified: requestIncludeModified),
      after: useCache ? { [weak self] in self?.recordFrequentVisit() } : nil)
  }

  func configureFrequentDevice() {
    frequentCoordinator.configure(deviceKey: deviceKey, demo: demo, usbTarget: activeUSBTarget)
    refreshFrequentDirectories()
  }

  func refreshFrequentDirectories() {
    frequentDirectories = frequentCoordinator.visibleEntries(includeHidden: showHiddenFiles)
  }

  func recordFrequentVisit() {
    guard let storage = storages.first(where: { $0.id == storageID }) else { return }
    frequentCoordinator.recordVisit(
      storageID: storageID, storageName: storage.name, folders: folders
    ) { data in
      preferencesStore.frequentDirectoriesData = data
    }
    refreshFrequentDirectories()
  }

  func removeFrequentDirectory(_ id: UUID) {
    frequentCoordinator.remove(id) { data in
      preferencesStore.frequentDirectoriesData = data
    }
    refreshFrequentDirectories()
  }

  func isCurrentFrequentDirectory(_ entry: FrequentDirectory) -> Bool {
    frequentCoordinator.isCurrent(entry, storageID: storageID, folders: folders)
  }

  func isFrequentStorageAvailable(_ entry: FrequentDirectory) -> Bool {
    frequentCoordinator.isStorageAvailable(entry, in: storages)
  }

  func openFrequentDirectory(_ entry: FrequentDirectory) {
    guard !busy, !isShuttingDown, frequentCoordinator.belongsToCurrentDevice(entry),
      showHiddenFiles || !entry.components.contains(where: { $0.hasPrefix(".") })
    else { return }
    guard isFrequentStorageAvailable(entry) else {
      setLocalizedError { L10n.text("该目录所在存储当前不可用，请检查手机存储后重试。") }
      return
    }
    selectPage(.browser)
    guard !isCurrentFrequentDirectory(entry) else { return }
    if storageID == entry.storageID, let path = frequentCoordinator.cachedSessionPath(for: entry.id),
      let finalID = path.last?.id, directoryCache.contains(finalID)
    {
      folders = path
      loadDirectory(useCache: true)
    } else {
      resolveFrequentDirectory(entry)
    }
  }

  /// Cold shortcuts resolve names in this connection. Intermediate directories
  /// stay local until the entire jump succeeds; cancelled/failed jumps publish
  /// neither a new browser location nor a new visit.
  private func resolveFrequentDirectory(_ entry: FrequentDirectory) {
    let reservation = downloadQueue.reserveForeground()
    cancelFiltering()
    cancelSorting()
    cancelModifiedLoad()
    media.suspend()
    busy = true
    cancelling = false
    foregroundRequestStarted = false
    error = nil
    let entryName = entry.name
    setLocalizedStatus { L10n.text("正在定位目录“\(entryName)”…") }
    let generation = usbGeneration
    let key = deviceKey
    let target = activeUSBTarget
    let currentMode = demo
    let currentKind = activeDeviceKind
    let wantedOrder = sortOrder
    let includeTargetSizes = needsSizeOrder
    let includeTargetModified = needsModifiedOrder
    let showHidden = showHiddenFiles
    let cached = storageID == entry.storageID ? directoryCache.allSnapshots() : [:]
    task = Task {
      await downloadQueue.waitUntilIdle()
      await media.waitUntilIdle()
      await waitForModifiedLoadIdle()
      var helperUsable = true
      var succeeded = false
      do {
        @MainActor func checkCurrent() throws {
          guard !isShuttingDown, generation == usbGeneration, !cancelling else {
            throw FrequentNavigationFailure.cancelled
          }
        }
        var snapshots: [UInt32: DirectorySnapshot] = [:]
        @MainActor func read(_ parent: UInt32, final: Bool) async throws -> (
          DirectorySnapshot, DirectoryFilterResult?
        ) {
          try checkCurrent()
          if let snapshot = snapshots[parent] ?? cached[parent] {
            if !final { return (snapshot, nil) }
            let filterResult = await Task.detached(priority: .userInitiated) {
              DirectoryFilterInput(
                entries: snapshot.entries, yearIndex: snapshot.yearIndex, yearFilter: .all,
                mediaFilter: .all, showHiddenFiles: showHidden, query: "", monthFilter: .all
              ).evaluate(checkCancellation: {})
            }.value
            try checkCurrent()
            return (snapshot, filterResult)
          }
          foregroundRequestStarted = true
          let requestIncludeModified: Bool? =
            (parent != 0 && currentKind == .androidMTP && !(final && includeTargetModified))
            ? false : nil
          let request = EngineRequest(
            operation: "list", deviceKey: key, storageID: entry.storageID,
            parentID: parent, includeSizes: final && includeTargetSizes,
            includeModified: requestIncludeModified, usbTarget: target)
          var received: [RemoteEntry]?
          var failure: String?
          for try await event in runner.events(for: request, demo: currentMode) {
            if event.type == "listed" { received = event.entries ?? [] }
            if event.type == "error" {
              if event.state == "authorization_denied" {
                autoConnectPolicy.suppressCurrentAttachment()
              }
              failure = event.message ?? L10n.text("目录读取失败，请重试。")
            }
            if event.type == "status", !cancelling, generation == usbGeneration,
              let message = event.message
            {
              setRawStatus(message)
            }
          }
          if let failure { throw EngineFailure(failure) }
          try checkCurrent()
          guard let received else { throw EngineFailure(L10n.text("目录读取响应不完整，请重试。")) }
          let order =
            !final && (includeTargetSizes || includeTargetModified)
            ? DirectoryOrdering.defaultOrder : wantedOrder
          let computed = await Task.detached(priority: .userInitiated) {
            let sorted = DirectoryOrdering.sorted(received, using: order)
            let yearIndex = DirectoryYearIndex(sorted)
            let snapshot = DirectorySnapshot(
              entries: sorted, sortOrder: order, yearIndex: yearIndex,
              hasUnloadedSizes: sorted.contains { !$0.hasKnownSize },
              hasUnloadedModified: sorted.contains { !$0.hasKnownModified })
            let filterResult: DirectoryFilterResult? =
              final
              ? DirectoryFilterInput(
                entries: sorted, yearIndex: yearIndex, yearFilter: .all,
                mediaFilter: .all, showHiddenFiles: showHidden, query: "", monthFilter: .all
              ).evaluate(checkCancellation: {})
              : nil
            return (snapshot, filterResult)
          }.value
          try checkCurrent()
          snapshots[parent] = computed.0
          return computed
        }
        try checkCurrent()
        var path: [FolderLocation] = []
        var parent: UInt32 = 0
        for component in entry.components {
          let (snapshot, _) = try await read(parent, final: false)
          let matches = await Task.detached(priority: .userInitiated) {
            snapshot.entries.filter { $0.isDirectory && $0.name.utf8.elementsEqual(component.utf8) }
          }.value
          try checkCurrent()
          guard matches.count == 1, let match = matches.first,
            !path.contains(where: { $0.id == match.id })
          else { throw FrequentNavigationFailure.notFound }
          path.append(FolderLocation(id: match.id, name: match.name))
          parent = match.id
        }
        let (snapshot, finalFilter) = try await read(parent, final: true)
        try checkCurrent()
        if storageID != entry.storageID {
          directoryCache.removeAll()
        }
        storageID = entry.storageID
        folders = path
        yearFilter = .all
        monthFilter = .all
        mediaFilter = .all
        query = ""
        selection = []
        gridSelectionAnchor = nil
        appliedSortOrder = snapshot.sortOrder
        yearIndex = snapshot.yearIndex
        hasUnloadedSizes = snapshot.hasUnloadedSizes
        hasUnloadedModified = snapshot.hasUnloadedModified
        if let finalFilter, showHiddenFiles == showHidden {
          setEntriesWithPrecomputedFilter(snapshot.entries, filterResult: finalFilter)
        } else {
          entries = snapshot.entries
        }
        let pinned = pinnedDirectoryIDs
        for (id, value) in snapshots { directoryCache.store(value, for: id, pinnedIDs: pinned) }
        directoryCache.store(snapshot, for: parent, pinnedIDs: pinned)
        recordFrequentVisit()
        setLocalizedStatus { L10n.text("已打开常用目录“\(entryName)”") }
        succeeded = true
      } catch FrequentNavigationFailure.cancelled {
        // A local stop discards already-drained reads, preserving a staged job.
      } catch FrequentNavigationFailure.notFound {
        setLocalizedError { L10n.text("目录已移动、重命名或删除，请从手机文件中重新打开。") }
        setLocalizedStatus { L10n.text("目录未能打开") }
      } catch {
        helperUsable = false
        runner.disconnect()
        setRawError(error.localizedDescription)
        setLocalizedStatus { L10n.text("目录未能打开") }
      }
      let stopped = cancelling || isShuttingDown
      busy = false
      cancelling = false
      foregroundRequestStarted = false
      if generation != usbGeneration {
        clearDevice()
        error = nil
        setLocalizedStatus { L10n.text("手机已断开，等待重新连接…") }
        scheduleAutoConnect()
      } else if stopped {
        setLocalizedStatus { L10n.text("操作已停止") }
      }
      downloadQueue.releaseForeground(
        reservation,
        connectionUsable: helperUsable && generation == usbGeneration)
      if !isShuttingDown {
        if succeeded && appliedSortOrder != sortOrder { resortDirectory() }
        if succeeded
          && (hasUnloadedModified
            || (folders.last?.id ?? 0) != 0 && activeDeviceKind == .androidMTP && hasUnloadedSizes)
        {
          scheduleBackgroundMetadataLoad(
            includeSizesOnly: (folders.last?.id ?? 0) != 0 && activeDeviceKind == .androidMTP)
        }
        resumeMedia()
      }
    }
  }
}
