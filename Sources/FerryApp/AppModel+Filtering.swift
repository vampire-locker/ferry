import FerryCore
import Foundation

extension AppModel {
  var fileFilterKey: FileFilterKey {
    FileFilterKey(
      year: yearFilter, month: monthFilter, media: mediaFilter, showHidden: showHiddenFiles,
      query: query)
  }

  var needsSizeOrder: Bool {
    sortOrder.contains { $0.keyPath == \RemoteEntry.sortSize || $0.keyPath == \RemoteEntry.size }
  }

  var needsModifiedOrder: Bool {
    sortOrder.contains { $0.keyPath == \RemoteEntry.modified }
  }

  var needsImmediateModified: Bool {
    needsModifiedOrder || yearFilter != .all || monthFilter != .all
  }

  var selectedEntries: [RemoteEntry] {
    filtering ? [] : visibleEntries.filter { selection.contains($0.id) }
  }

  var previewableSelection: RemoteEntry? {
    guard !previewActionsBlocked, selection.count == 1, let id = selection.first else { return nil }
    return visibleEntries.first(where: { $0.id == id && !$0.isDirectory })
  }

  func isEntryVisible(_ entry: RemoteEntry) -> Bool {
    !filtering && entry.storageID == storageID && visibleEntryIDs.contains(entry.id)
  }

  func previewSelection() {
    guard !previewActionsBlocked, let entry = previewableSelection else { return }
    media.openPreview(entry)
  }

  func cancelFiltering() {
    filterGeneration += 1
    filterTask?.cancel()
    filterTask = nil
    filtering = false
  }

  func applyFilterResult(_ result: DirectoryFilterResult) {
    // Stable options keep the native popup's menu from being rebuilt on every
    // year change. Only the actual input counts/type/visibility can change them.
    if yearOptions != result.yearOptions { yearOptions = result.yearOptions }
    if monthOptions != result.monthOptions { monthOptions = result.monthOptions }
    if categoryBreakdown != result.categoryBreakdown {
      categoryBreakdown = result.categoryBreakdown
    }
    let key = fileFilterKey
    filterCache.record(result, for: key, yearFilter: yearFilter)
    hiddenEntryCount = result.hiddenCount
    visibleEntryIDs = result.visibleIDs
    selection.formIntersection(result.visibleIDs)
    if filterCache.appliedKey != key { visibleEntries = result.entries }
    filterCache.appliedKey = key
  }

  func refreshVisibleEntries(deferred: Bool = false) {
    let wasFiltering = filtering
    cancelFiltering()
    let input = DirectoryFilterInput(
      entries: entries, yearIndex: yearIndex, yearFilter: yearFilter,
      mediaFilter: mediaFilter, showHiddenFiles: showHiddenFiles, query: query,
      cachedYearOptions: filterCache.cachedYearOptions, monthFilter: monthFilter,
      cachedMonthOptions: filterCache.cachedMonthOptions[yearFilter],
      cachedCategoryBreakdown: filterCache.cachedCategoryBreakdown)
    let cached = filterCache.result(for: fileFilterKey)
    if !deferred && (entries.count <= 1000 || cached != nil) {
      applyFilterResult(cached ?? input.evaluate(checkCancellation: {}))
      if wasFiltering && !busy && !isShuttingDown { resumeMedia() }
      return
    }
    filtering = true
    media.suspend()
    let token = filterGeneration
    filterTask = Task { [weak self] in
      do {
        if deferred {
          // Do not impose a fixed delay on a menu click. A default-mode run-loop
          // block resumes after native menu event tracking has ended, and explicit
          // CFRunLoopWakeUp guarantees it never stalls on an idle run loop.
          await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let mainLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.defaultMode.rawValue) {
              continuation.resume()
            }
            CFRunLoopWakeUp(mainLoop)
          }
        } else if !input.query.isEmpty {
          // Debounce rapid typing in large directories, but never sleep when clearing
          // search or restoring an unfiltered view.
          try await Task.sleep(nanoseconds: 60_000_000)
        }
        try Task.checkCancellation()
        let result: DirectoryFilterResult
        if let cached {
          result = cached
        } else {
          let work = Task.detached(priority: .userInitiated) {
            try input.evaluate(checkCancellation: { try Task.checkCancellation() })
          }
          result = try await withTaskCancellationHandler(
            operation: { try await work.value }, onCancel: { work.cancel() })
        }
        guard let self, !Task.isCancelled, !self.isShuttingDown,
          token == self.filterGeneration
        else { return }
        self.applyFilterResult(result)
        self.filtering = false
        self.filterTask = nil
        if !self.busy { self.resumeMedia() }
      } catch {
        guard let self, token == self.filterGeneration else { return }
        self.filtering = false
        self.filterTask = nil
      }
    }
  }

  func setYearFilter(_ filter: DirectoryYearFilter) {
    guard !busy, filter != yearFilter, yearOptions.contains(where: { $0.filter == filter }) else {
      return
    }
    media.suspend()
    yearFilter = filter
    gridSelectionAnchor = nil
    refreshVisibleEntries(deferred: true)
    resumeMedia()
  }

  func setMonthFilter(_ filter: DirectoryMonthFilter) {
    guard !busy, filter != monthFilter, monthOptions.contains(where: { $0.filter == filter }) else {
      return
    }
    media.suspend()
    monthFilter = filter
    gridSelectionAnchor = nil
    refreshVisibleEntries(deferred: true)
    resumeMedia()
  }

  func setMediaFilter(_ filter: DirectoryMediaFilter) {
    guard !busy, filter != mediaFilter else { return }
    media.suspend()
    mediaFilter = filter
    filterCache.invalidateOptionsForMediaChange()
    gridSelectionAnchor = nil
    refreshVisibleEntries(deferred: categoryBreakdown.total == 0)
    resumeMedia()
  }

  func clearFileFilters() {
    guard !busy else { return }
    media.suspend()
    yearFilter = .all
    monthFilter = .all
    mediaFilter = .all
    filterCache.invalidateOptionsForMediaChange()
    gridSelectionAnchor = nil
    if !query.isEmpty {
      suppressNextQueryFilterRefresh = true
      query = ""
    }
    refreshVisibleEntries(deferred: false)
    resumeMedia()
  }

  func cancelSorting() {
    sortGeneration += 1
    sortTask?.cancel()
    sortTask = nil
    sorting = false
  }

  func resortDirectory() {
    cancelSorting()
    guard !busy, !isShuttingDown, !entries.isEmpty else { return }
    if hasUnloadedSizes && needsSizeOrder {
      if loadingMetadata {
        sorting = true
      } else {
        loadDirectorySizes()
      }
      return
    }
    if hasUnloadedModified && needsModifiedOrder {
      if loadingMetadata {
        sorting = true
      } else {
        loadDirectoryDates()
      }
      return
    }
    sorting = true
    let source = entries
    let requestedOrder = sortOrder
    let token = sortGeneration
    sortTask = Task { [weak self] in
      do {
        // Coalesce rapid header clicks before starting a large-directory sort.
        try await Task.sleep(nanoseconds: 100_000_000)
        let work = Task.detached(priority: .userInitiated) {
          try DirectoryOrdering.sortedCancellable(source, using: requestedOrder)
        }
        let sorted = try await withTaskCancellationHandler(
          operation: { try await work.value }, onCancel: { work.cancel() })
        guard let self, !Task.isCancelled, token == self.sortGeneration else { return }
        self.appliedSortOrder = requestedOrder
        self.entries = sorted
        let parentID = self.folders.last?.id ?? 0
        if self.directoryCache.contains(parentID) {
          self.directoryCache.store(
            DirectorySnapshot(
              entries: sorted, sortOrder: requestedOrder, yearIndex: self.yearIndex,
              hasUnloadedSizes: self.hasUnloadedSizes,
              hasUnloadedModified: self.hasUnloadedModified),
            for: parentID, pinnedIDs: self.pinnedDirectoryIDs)
        }
        self.sorting = false
        self.sortTask = nil
      } catch {
        guard let self, token == self.sortGeneration else { return }
        self.sorting = false
        self.sortTask = nil
      }
    }
  }

  func setShowHiddenFiles(_ enabled: Bool) {
    guard !busy else { return }
    media.suspend()
    showHiddenFiles = enabled
    filterCache.invalidateOptionsForHiddenChange()
    preferencesStore.showHiddenFiles = enabled
    refreshFrequentDirectories()
    refreshVisibleEntries()
    resumeMedia()
  }

  func setSelected(_ id: UInt32, selected: Bool) {
    guard !fileActionsBlocked, visibleEntryIDs.contains(id) else { return }
    if selected { selection.insert(id) } else { selection.remove(id) }
  }

  func selectAllVisible() {
    guard !fileActionsBlocked else { return }
    selection = visibleEntryIDs
  }

  func clearSelection() {
    guard !fileActionsBlocked else { return }
    selection = []
  }

  func selectGridEntry(_ entry: RemoteEntry, extending: Bool, toggling: Bool) {
    guard !fileActionsBlocked, let end = visibleEntries.firstIndex(where: { $0.id == entry.id })
    else { return }
    if extending, let anchor = gridSelectionAnchor,
      let start = visibleEntries.firstIndex(where: { $0.id == anchor })
    {
      let range = Set(visibleEntries[min(start, end)...max(start, end)].map(\.id))
      selection = toggling ? selection.union(range) : range
    } else if toggling {
      setSelected(entry.id, selected: !selection.contains(entry.id))
      gridSelectionAnchor = entry.id
    } else {
      selection = [entry.id]
      gridSelectionAnchor = entry.id
    }
  }
}
