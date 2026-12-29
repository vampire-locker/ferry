import FerryCore
import Foundation

extension AppModel {
  func startUSBMonitoring() {
    usbMonitor.onChange = { [weak self] devices in self?.usbDevicesChanged(devices) }
    do { try usbMonitor.start() } catch {
      setLocalizedStatus { L10n.text("自动检测暂不可用") }
      setRawError(error.localizedDescription)
    }
  }

  func clearDevice() {
    frequentCoordinator.resetConnection()
    frequentDirectories = []
    enqueueFeedback = nil
    downloadQueue.invalidateConnection(L10n.text("手机连接已变化，等待任务需连接原手机后手动继续。"))
    runner.disconnect()
    cancelFiltering()
    cancelSorting()
    cancelModifiedLoad()
    media.reset()
    directoryCache.removeAll()
    storages = []
    storageID = 0
    yearFilter = .all
    monthFilter = .all
    mediaFilter = .all
    yearIndex = DirectoryYearIndex()
    hasUnloadedSizes = false
    hasUnloadedModified = false
    entries = []
    selection = []
    folders = []
    deviceKey = ""
    deviceRecoveryIdentity = ""
    activeUSBTarget = nil
    deviceName = L10n.text("尚未连接手机")
    query = ""
  }

  func usbDevicesChanged(_ devices: Set<UInt64>) {
    guard !demo else { return }
    usbDevices = usbMonitor.choices
    if selectedUSBDeviceID == nil || !devices.contains(selectedUSBDeviceID!) {
      selectedUSBDeviceID = devices.count == 1 ? devices.first : nil
    }
    autoConnectTask?.cancel()
    autoConnectTask = nil
    autoConnectPolicy.update(devices: devices)
    if !connectionInterfaces.isEmpty && connectionInterfaces.isDisjoint(with: devices) {
      usbGeneration += 1
      connectionInterfaces = []
      clearDevice()
      // Removing the selected phone must not silently capture another one.
      if !devices.isEmpty { autoConnectPolicy.suppressCurrentAttachment() }
      error = nil
      if busy {
        cancelling = true
        runner.cancel()
      }
      setLocalizedStatus { L10n.text("手机已断开，等待重新连接…") }
    }
    guard !busy, storages.isEmpty else { return }
    if devices.isEmpty {
      setLocalizedStatus { L10n.text("等待手机接入，请在手机上选择 USB 文件传输") }
    } else if devices.count > 1 {
      setLocalizedStatus { L10n.text("检测到多台手机，请选择要连接的手机") }
    } else {
      scheduleAutoConnect()
    }
  }

  func scheduleAutoConnect(delay: UInt64 = 800_000_000) {
    guard !isShuttingDown, selectedPage != .tools, selectedPage != .settings,
      !downloadQueue.hasPendingTasks
    else { return }
    guard
      let candidate = autoConnectPolicy.candidate(
        isBusy: busy, hasConnection: !storages.isEmpty, isDemo: demo)
    else { return }
    autoConnectTask?.cancel()
    let isFirst = autoConnectPolicy.attemptCount(for: candidate) == 0
    setLocalizedStatus {
      isFirst
        ? L10n.text("发现手机，正在准备自动连接…") : L10n.text("手机尚未就绪，稍后自动重试…")
    }
    autoConnectTask = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: delay) } catch { return }
      guard let self, !Task.isCancelled,
        self.autoConnectPolicy.candidate(
          isBusy: self.busy,
          hasConnection: !self.storages.isEmpty, isDemo: self.demo) == candidate,
        self.autoConnectPolicy.claim(candidate)
      else { return }
      self.connect(automaticCandidate: candidate)
    }
  }

  func changeMode(_ enabled: Bool) {
    guard !connectionActionsBlocked else { return }
    autoConnectTask?.cancel()
    autoConnectTask = nil
    usbMonitor.stop()
    autoConnectPolicy = AutoConnectPolicy()
    usbMonitoringPaused = false
    connectionInterfaces = []
    usbDevices = []
    selectedUSBDeviceID = nil
    usbGeneration += 1
    demo = enabled
    clearDevice()
    error = nil
    setLocalizedStatus {
      enabled ? L10n.text("演示模式使用合成文件，不访问手机") : L10n.text("正在检测已连接的手机…")
    }
    if !enabled { startUSBMonitoring() }
  }

  func connect() { connect(automaticCandidate: nil) }

  func selectUSBDevice(_ id: UInt64?) {
    guard !connectionActionsBlocked, id == nil || usbDevices.contains(where: { $0.id == id }) else {
      return
    }
    guard selectedUSBDeviceID != id else { return }
    autoConnectTask?.cancel()
    autoConnectTask = nil
    selectedUSBDeviceID = id
    guard !demo else { return }
    if id == nil {
      if !storages.isEmpty || !connectionInterfaces.isEmpty {
        usbGeneration += 1
        connectionInterfaces = []
        clearDevice()
        error = nil
        setLocalizedStatus { L10n.text("请选择要连接的手机") }
      }
      return
    }
    usbGeneration += 1
    connect()
  }

  func disconnectPhone() {
    guard !connectionActionsBlocked else { return }
    autoConnectTask?.cancel()
    autoConnectTask = nil
    autoConnectPolicy.suppressCurrentAttachment()
    usbMonitoringPaused = true
    usbMonitor.stop()
    usbGeneration += 1
    connectionInterfaces = []
    clearDevice()
    error = nil
    setLocalizedStatus { L10n.text("连接已释放，点击连接按钮可重新连接手机") }
  }

  func cancel() {
    if !busy {
      if let id = downloadQueue.activeTaskID { downloadQueue.cancel(id) }
      return
    }
    guard !cancelling else { return }
    autoConnectPolicy.suppressCurrentAttachment()
    autoConnectTask?.cancel()
    autoConnectTask = nil
    cancelling = true
    setLocalizedStatus { L10n.text("正在停止，等待当前设备请求返回…") }
    // While a download owns a staged job, stopping browsing only discards its
    // result. It must not terminate the helper or the file being downloaded.
    if (foregroundRequestStarted || modifiedTask != nil) && downloadQueue.activeTaskID == nil {
      runner.cancel()
    }
  }

  private func connect(automaticCandidate: UInt64?) {
    guard !connectionActionsBlocked else { return }
    if automaticCandidate == nil, usbMonitoringPaused && !demo {
      usbMonitoringPaused = false
      startUSBMonitoring()
    }
    autoConnectTask?.cancel()
    autoConnectTask = nil
    let candidate =
      automaticCandidate ?? selectedUSBDeviceID
      ?? (autoConnectPolicy.devices.count == 1 ? autoConnectPolicy.devices.first : nil)
    let choice = usbDevices.first { $0.id == candidate }
    if !demo && autoConnectPolicy.devices.count > 1
      && (choice == nil || (choice?.kind != .appleMedia && choice?.target == nil))
    {
      error = nil
      setLocalizedStatus { L10n.text("请先选择要连接的手机；无法识别的设备请重新插拔后重试") }
      return
    }
    if automaticCandidate == nil { autoConnectPolicy.suppressCurrentAttachment() }
    clearDevice()
    activeUSBTarget = demo ? nil : choice?.target
    connectionInterfaces = demo ? [] : candidate.map { [$0] } ?? autoConnectPolicy.devices
    error = nil
    var connectRequest = EngineRequest(operation: "connect")
    if !demo, let choice, choice.kind == .appleMedia {
      connectRequest.deviceKey = AppleMediaRoute.keyPrefix + (choice.appleUUID ?? String(choice.id))
    }
    start(connectRequest, automaticCandidate: automaticCandidate) {
      [weak self] in
      guard let self, !self.storages.isEmpty else { return }
      self.storageID = self.storages[0].id
      self.loadDirectory()
    }
  }

  func start(
    _ request: EngineRequest, automaticCandidate: UInt64? = nil, after: (() -> Void)? = nil
  ) {
    guard !isShuttingDown else { return }
    var request = request
    request.usbTarget = activeUSBTarget
    let reservation = downloadQueue.reserveForeground()
    cancelSorting()
    cancelModifiedLoad()
    media.suspend()
    busy = true
    cancelling = false
    foregroundRequestStarted = false
    error = nil
    let operation = request.operation
    let transferring = downloadQueue.isTransferring
    let waitingMetadata = modifiedTask != nil
    setLocalizedStatus {
      operation == "sizes"
        ? L10n.text("正在读取文件大小…")
        : operation == "dates"
          ? L10n.text("正在读取修改日期…")
          : transferring
            ? L10n.text("等待当前文件传输完成后读取目录…")
            : waitingMetadata
              ? L10n.text("等待当前目录后台读取返回…")
              : L10n.text("正在连接手机…")
    }
    let currentMode = demo
    let generation = usbGeneration
    task = Task {
      await downloadQueue.waitUntilIdle()
      await media.waitUntilIdle()
      await waitForModifiedLoadIdle()
      var receivedListing = false
      var authorizationDenied = false
      var startedRequest = false
      var helperSucceeded = true
      var succeeded = !isShuttingDown && generation == usbGeneration && !cancelling
      if succeeded {
        startedRequest = true
        foregroundRequestStarted = true
        do {
          for try await event in runner.events(for: request, demo: currentMode) {
            if event.type == "error" {
              succeeded = false
              helperSucceeded = false
              if event.state == "authorization_denied" { authorizationDenied = true }
            }
            guard generation == usbGeneration else { continue }
            if cancelling && ["connected", "listed", "sized", "dated"].contains(event.type) {
              continue
            }
            try await handle(event, generation: generation)
            if event.type == "listed" && !cancelling { receivedListing = true }
          }
        } catch {
          succeeded = false
          helperSucceeded = false
          // Swift-side validation may fail while the helper still owns a job.
          // The foreground reservation guarantees we are between files.
          runner.disconnect()
          setRawError(error.localizedDescription)
          setLocalizedStatus { L10n.text("操作未完成") }
        }
      }
      let wasCancelled = cancelling
      if (request.operation == "sizes" || request.operation == "dates")
        && (!succeeded || wasCancelled)
      {
        sortOrder = appliedSortOrder
      }
      busy = false
      cancelling = false
      foregroundRequestStarted = false
      if generation != usbGeneration {
        clearDevice()
        error = nil
        setLocalizedStatus { L10n.text("手机已断开，等待重新连接…") }
        scheduleAutoConnect()
      } else if wasCancelled {
        setLocalizedStatus { L10n.text("操作已停止") }
      } else if succeeded {
        if (request.operation == "list" && receivedListing
          || (request.operation == "sizes" || request.operation == "dates")
            && directoryCache.contains(request.parentID))
          && !isShuttingDown
        {
          directoryCache.store(
            DirectorySnapshot(
              entries: entries, sortOrder: appliedSortOrder, yearIndex: yearIndex,
              hasUnloadedSizes: hasUnloadedSizes, hasUnloadedModified: hasUnloadedModified),
            for: request.parentID, pinnedIDs: pinnedDirectoryIDs)
        }
        after?()
      } else if authorizationDenied {
        autoConnectPolicy.suppressCurrentAttachment()
      } else if let candidate = automaticCandidate {
        if autoConnectPolicy.attemptCount(for: candidate) < autoConnectPolicy.maximumAttempts {
          scheduleAutoConnect(
            delay: autoConnectPolicy.attemptCount(for: candidate) == 1
              ? 2_000_000_000 : 5_000_000_000)
        } else {
          setLocalizedStatus { L10n.text("自动连接未成功，请解锁手机并允许文件访问后手动重试") }
        }
      } else {
        scheduleAutoConnect()
      }
      downloadQueue.releaseForeground(
        reservation,
        connectionUsable: generation == usbGeneration && (!startedRequest || helperSucceeded))
      if !busy && !isShuttingDown {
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

  private func handle(_ event: EngineEvent, generation: Int) async throws {
    if let location = event.output { foregroundOutput = URL(fileURLWithPath: location) }
    switch event.type {
    case "status":
      if !cancelling, let message = event.message { setRawStatus(message) }
    case "connected":
      if !demo && connectionInterfaces.isEmpty { connectionInterfaces = autoConnectPolicy.devices }
      deviceKey = event.deviceKey ?? ""
      deviceRecoveryIdentity = event.recoveryIdentity ?? ""
      deviceName = event.deviceName ?? L10n.text("Android 手机")
      storages = event.storages ?? []
      configureFrequentDevice()
      setLocalizedStatus { L10n.text("手机已连接") }
    case "listed":
      let received = event.entries ?? []
      let requestedOrder = sortOrder
      let currentYearFilter = yearFilter
      let currentMonthFilter = monthFilter
      let currentMediaFilter = mediaFilter
      let currentShowHidden = showHiddenFiles
      let currentQuery = query
      if !cancelling {
        let receivedCount = received.count
        setLocalizedStatus { L10n.text("已读取 \(receivedCount) 项，正在整理目录…") }
      }
      let result = await Task.detached(priority: .userInitiated) {
        let sorted = DirectoryOrdering.sorted(received, using: requestedOrder)
        let yearIndex = DirectoryYearIndex(sorted)
        let hasUnloadedSizes = sorted.contains { !$0.hasKnownSize }
        let hasUnloadedModified = sorted.contains { !$0.hasKnownModified }
        let filterResult = DirectoryFilterInput(
          entries: sorted, yearIndex: yearIndex, yearFilter: currentYearFilter,
          mediaFilter: currentMediaFilter, showHiddenFiles: currentShowHidden,
          query: currentQuery, monthFilter: currentMonthFilter
        ).evaluate(checkCancellation: {})
        return (sorted, yearIndex, hasUnloadedSizes, hasUnloadedModified, filterResult)
      }.value
      guard generation == usbGeneration, !isShuttingDown else { return }
      if cancelling {
        setLocalizedStatus { L10n.text("目录读取已停止") }
      } else {
        appliedSortOrder = requestedOrder
        yearIndex = result.1
        hasUnloadedSizes = result.2
        hasUnloadedModified = result.3
        if yearFilter == currentYearFilter && monthFilter == currentMonthFilter
          && mediaFilter == currentMediaFilter && showHiddenFiles == currentShowHidden
          && query == currentQuery
        {
          setEntriesWithPrecomputedFilter(result.0, filterResult: result.4)
        } else {
          entries = result.0
        }
        let count = entries.count
        setLocalizedStatus { L10n.text("共 \(count) 项") }
      }
    case "sized":
      let source = entries
      let requestedOrder = sortOrder
      let needsSort = requestedOrder != appliedSortOrder
      let result = try await Task.detached(priority: .userInitiated) {
        let merged = try DirectorySizes.applying(
          event.sizes ?? [], to: source,
          checkCancellation: { try Task.checkCancellation() })
        return needsSort
          ? try DirectoryOrdering.sortedCancellable(merged, using: requestedOrder) : merged
      }.value
      guard generation == usbGeneration, !isShuttingDown, !cancelling else { return }
      appliedSortOrder = requestedOrder
      hasUnloadedSizes = false
      entries = result
      let count = entries.count
      setLocalizedStatus { L10n.text("文件大小已读取，共 \(count) 项") }
    case "dated":
      let source = entries
      let requestedOrder = sortOrder
      let needsSort = requestedOrder != appliedSortOrder
      let currentYearFilter = yearFilter
      let currentMonthFilter = monthFilter
      let currentMediaFilter = mediaFilter
      let currentShowHidden = showHiddenFiles
      let currentQuery = query
      let result = try await Task.detached(priority: .userInitiated) {
        let merged = try DirectoryDates.applying(
          event.dates ?? [], to: source,
          checkCancellation: { try Task.checkCancellation() })
        let ordered =
          needsSort
          ? try DirectoryOrdering.sortedCancellable(merged, using: requestedOrder) : merged
        let newYearIndex = DirectoryYearIndex(ordered)
        let filterResult = try DirectoryFilterInput(
          entries: ordered, yearIndex: newYearIndex, yearFilter: currentYearFilter,
          mediaFilter: currentMediaFilter, showHiddenFiles: currentShowHidden,
          query: currentQuery, monthFilter: currentMonthFilter
        ).evaluate(checkCancellation: { try Task.checkCancellation() })
        return (ordered, newYearIndex, filterResult)
      }.value
      guard generation == usbGeneration, !isShuttingDown, !cancelling else { return }
      appliedSortOrder = requestedOrder
      yearIndex = result.1
      hasUnloadedModified = false
      if yearFilter == currentYearFilter && monthFilter == currentMonthFilter
        && mediaFilter == currentMediaFilter && showHiddenFiles == currentShowHidden
        && query == currentQuery
      {
        setEntriesWithPrecomputedFilter(result.0, filterResult: result.2)
      } else {
        entries = result.0
      }
      let count = entries.count
      setLocalizedStatus { L10n.text("修改日期已读取，共 \(count) 项") }
    case "error":
      let isCancelled = event.state == "cancelled"
      setLocalizedStatus {
        isCancelled ? L10n.text("操作已停止，已完成文件保留") : L10n.text("操作未完成")
      }
      setRawError(event.message)
    default: break
    }
  }
}
