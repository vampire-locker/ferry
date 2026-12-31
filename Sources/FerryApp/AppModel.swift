import AppKit
import FerryCore
import SwiftUI

struct FolderLocation: Identifiable {
  let id: UInt32
  let name: String
}

enum AppPage: Hashable {
  case browser, downloads, tools, settings
}

enum ConnectionStatusKind: String, Equatable {
  case disconnected, connecting, connected, demo
}

struct EnqueueFeedback: Identifiable {
  let id: Int
  let itemCount: Int
}

/// Only queue changes that affect browsing belong to AppModel. Byte progress
/// and timing stay on DownloadQueueController so they cannot rebuild the table.
struct DownloadQueueSummary: Equatable {
  var pendingTaskCount = 0
  var hasTasks = false
  var isTransferring = false
  var hasScheduledWork = false

  var hasPendingTasks: Bool { pendingTaskCount > 0 }
}

@MainActor
final class AppModel: ObservableObject {
  @Published private(set) var selectedPage: AppPage = .browser
  @Published var enqueueFeedback: EnqueueFeedback?
  @Published var enqueueRevision = 0
  @Published var demo =
    ProcessInfo.processInfo.arguments.contains("--demo")
    || ProcessInfo.processInfo.environment["FERRY_DEMO"] == "1"
  @Published var deviceName = L10n.text("尚未连接手机")
  @Published var storages: [DeviceStorage] = []
  @Published var usbDevices: [USBDeviceChoice] = []
  @Published var selectedUSBDeviceID: UInt64?
  @Published var frequentDirectories: [FrequentDirectory] = []
  @Published var storageID: UInt32 = 0
  @Published var entries: [RemoteEntry] = [] {
    didSet {
      filterCache.invalidateAll()
      if suppressNextEntriesFilterRefresh {
        suppressNextEntriesFilterRefresh = false
      } else {
        refreshVisibleEntries()
      }
    }
  }
  @Published var sortOrder = DirectoryOrdering.defaultOrder {
    didSet { if sortOrder != oldValue { resortDirectory() } }
  }
  @Published var hasUnloadedSizes = false
  @Published var hasUnloadedModified = false
  @Published var loadingVisibleInfo = false
  @Published var loadingModified = false
  @Published var loadingSizes = false
  @Published var sorting = false
  @Published var filtering = false
  @Published var selection = Set<UInt32>()
  @Published var folders: [FolderLocation] = []
  @Published var query = "" {
    didSet {
      if suppressNextQueryFilterRefresh {
        suppressNextQueryFilterRefresh = false
      } else if query != oldValue {
        refreshVisibleEntries()
      }
    }
  }
  @Published var yearFilter: DirectoryYearFilter = .all
  @Published var monthFilter: DirectoryMonthFilter = .all
  @Published var mediaFilter: DirectoryMediaFilter = .all
  @Published var yearOptions = [DirectoryYearOption(filter: .all, count: 0)]
  @Published var monthOptions = [DirectoryMonthOption(filter: .all, count: 0)]
  @Published var categoryBreakdown = DirectoryCategoryBreakdown.empty
  @Published var showHiddenFiles: Bool
  @Published var visibleEntries: [RemoteEntry] = [] {
    didSet { visibleEntriesRevision &+= 1 }
  }
  private(set) var visibleEntriesRevision: UInt64 = 0
  @Published var hiddenEntryCount = 0
  @Published private(set) var viewMode: BrowserViewMode
  @Published private(set) var sidebarCollapsed: Bool
  @Published private(set) var languagePreference: AppLanguage
  @Published private(set) var activeLocale: Locale
  @Published private(set) var localizationRevision = 0
  @Published private(set) var appearance: AppAppearance
  @Published private(set) var allowUSBCapture: Bool
  @Published private(set) var allowPasswordlessCameraRelease: Bool
  let appVersion: String
  let usbCaptureAvailable: Bool
  let usbCaptureRequiresAdministrator: Bool
  let deviceSource: any ReadOnlyDeviceSource
  let media: MediaController
  let downloadQueue: DownloadQueueController
  let photoDateRepair = PhotoDateRepairController()
  let duplicatePhotos = DuplicatePhotosController()
  let mediaArchive = LocalMediaArchiveController()
  let mediaRename = LocalMediaArchiveController(operation: .renameMedia)
  let motionPhotos = MotionPhotoToolController()
  let formatConvert = FormatConvertToolController()
  let imageCompress = ImageCompressToolController()
  let folderCleanup = FolderCleanupToolController()
  @Published private(set) var selectedLocalTool: LocalTool?
  @Published private(set) var recentLocalToolFolders: [URL] = []

  static let showHiddenFilesKey = AppPreferencesStore.showHiddenFilesKey
  static let viewModeKey = AppPreferencesStore.viewModeKey
  static let frequentDirectoriesKey = AppPreferencesStore.frequentDirectoriesKey
  static let createDownloadFolderKey = AppPreferencesStore.createDownloadFolderKey
  static let usePhotoCreationDateKey = AppPreferencesStore.usePhotoCreationDateKey
  static let archivePhotosByMonthKey = AppPreferencesStore.archivePhotosByMonthKey
  static let archiveVideosByMonthKey = AppPreferencesStore.archiveVideosByMonthKey
  static let sidebarCollapsedKey = AppPreferencesStore.sidebarCollapsedKey

  let preferencesStore: AppPreferencesStore
  var frequentCoordinator: FrequentDirectoriesCoordinator
  var directoryCache = DirectoryCacheStore()
  var filterCache = DirectoryFilterCache()

  @Published var createDownloadFolder = false
  @Published var usePhotoCreationDate = false
  @Published var archivePhotosByMonth = false
  @Published var archiveVideosByMonth = false
  @Published var exportLivePhotoCompanion = true
  @Published var busy = false
  @Published var downloadSummary = DownloadQueueSummary()
  var downloading: Bool { downloadSummary.isTransferring }
  @Published var cancelling = false
  @Published var status = L10n.text("正在检测已连接的手机…")
  @Published var error: String? {
    didSet {
      if error == nil { localizedErrorBuilder = nil }
    }
  }
  @Published var destination: URL
  let destinationIsAvailable: (URL) -> Bool
  @Published var foregroundOutput: URL?
  var output: URL? { downloadQueue.focusedTask?.output ?? foregroundOutput }
  var currentFile: String { downloadQueue.focusedTask?.currentFile ?? "" }
  var completed: Int { downloadQueue.focusedTask?.completed ?? 0 }
  var total: Int { downloadQueue.focusedTask?.total ?? 0 }
  var transferred: Int64 { downloadQueue.focusedTask?.transferred ?? 0 }
  var totalBytes: Int64 { downloadQueue.focusedTask?.totalBytes ?? 0 }
  var taskState: String { downloadQueue.focusedTask?.state.rawValue ?? "" }
  var downloadTiming: TransferTiming { downloadQueue.focusedTask?.timing ?? TransferTiming() }
  let uptime: () -> TimeInterval
  var downloadElapsed: TimeInterval? { downloadTiming.elapsed(at: uptime()) }
  var downloadRemaining: TimeInterval? { downloadTiming.estimatedRemaining(at: uptime()) }
  var runner: any EngineRunning { deviceSource.runner }
  var usbMonitor: any USBMonitoring { deviceSource.usbMonitor }

  var activeDeviceKind: DeviceKind {
    if demo { return .demo }
    if deviceKey.hasPrefix(AppleMediaRoute.keyPrefix) || activeUSBTarget?.isAppleDevice == true {
      return .appleMedia
    }
    if storages.isEmpty,
      let selectedID = selectedUSBDeviceID ?? (usbDevices.count == 1 ? usbDevices.first?.id : nil),
      let choice = usbDevices.first(where: { $0.id == selectedID }),
      choice.kind == .appleMedia
    {
      return .appleMedia
    }
    return deviceSource.kind
  }
  var activeDeviceCapabilities: DeviceCapabilities {
    switch activeDeviceKind {
    case .demo: return .demo
    case .appleMedia: return .appleMedia
    case .androidMTP: return .androidMTP
    }
  }
  var discoveredDevices: [DeviceDescriptor] { deviceSource.discoveredDevices(demo: demo) }
  var connectionStatus: ConnectionStatusKind {
    if demo { return storages.isEmpty ? (busy ? .connecting : .demo) : .demo }
    if !storages.isEmpty { return .connected }
    return busy ? .connecting : .disconnected
  }

  var deviceKey = ""
  var deviceRecoveryIdentity = ""
  var activeUSBTarget: USBDeviceTarget?
  var gridSelectionAnchor: UInt32?
  var yearIndex = DirectoryYearIndex()
  var visibleEntryIDs = Set<UInt32>()
  var appliedSortOrder = DirectoryOrdering.defaultOrder
  var sortTask: Task<Void, Never>?
  var sortGeneration = 0
  var filterTask: Task<Void, Never>?
  var filterGeneration = 0
  var modifiedTask: Task<Void, Never>?
  var modifiedTaskID: UUID?
  var modifiedGeneration = 0
  var suppressNextEntriesFilterRefresh = false
  var suppressNextQueryFilterRefresh = false
  var localizedStatusBuilder: (() -> String)? = { L10n.text("正在检测已连接的手机…") }
  var localizedErrorBuilder: (() -> String)?
  var task: Task<Void, Never>?
  var foregroundRequestStarted = false
  var autoConnectPolicy = AutoConnectPolicy()
  var autoConnectTask: Task<Void, Never>?
  var lifecycleStarted = false
  var usbMonitoringPaused = false
  var isShuttingDown = false
  var connectionInterfaces: Set<UInt64> = []
  var usbGeneration = 0

  init(
    runner: (any EngineRunning)? = nil, usbMonitor: any USBMonitoring = USBDeviceMonitor(),
    preferences: UserDefaults = .standard,
    uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    destinationIsAvailable: @escaping (URL) -> Bool = DownloadDestination.isAvailable,
    downloadStoreURL: URL? = nil,
    deviceSource: (any ReadOnlyDeviceSource)? = nil,
    appVersion: String? = nil
  ) {
    self.appVersion =
      appVersion
      ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
      ?? L10n.text("开发版")
    self.uptime = uptime
    let store = AppPreferencesStore(preferences)
    self.preferencesStore = store
    self.destinationIsAvailable = destinationIsAvailable
    frequentCoordinator = FrequentDirectoriesCoordinator(data: store.frequentDirectoriesData)
    allowUSBCapture = store.allowUSBCapture
    allowPasswordlessCameraRelease = store.allowPasswordlessCameraRelease
    let initialLanguage = store.languagePreference
    languagePreference = initialLanguage
    if preferences === UserDefaults.standard {
      L10n.setLanguage(initialLanguage)
    }
    activeLocale = L10n.locale
    deviceName = L10n.text("尚未连接手机")
    status = L10n.text("正在检测已连接的手机…")
    appearance = store.appearance
    showHiddenFiles = store.showHiddenFiles
    createDownloadFolder = store.createDownloadFolder
    usePhotoCreationDate = store.usePhotoCreationDate
    archivePhotosByMonth = store.archivePhotosByMonth
    archiveVideosByMonth = store.archiveVideosByMonth
    exportLivePhotoCompanion = store.exportLivePhotoCompanion
    viewMode = store.viewMode
    sidebarCollapsed = store.sidebarCollapsed
    destination = store.destination
    recentLocalToolFolders = store.recentLocalToolFolderPaths
      .filter { !$0.isEmpty }
      .map { URL(fileURLWithPath: $0, isDirectory: true) }
    let resolvedSource: any ReadOnlyDeviceSource
    if let deviceSource {
      resolvedSource = deviceSource
    } else if let runner {
      resolvedSource = AndroidMTPDeviceSource(runner: runner, usbMonitor: usbMonitor)
    } else {
      let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ferry-engine")
      let environmentPath = ProcessInfo.processInfo.environment["FERRY_ENGINE_PATH"]
      let appleMonitor = LiveAppleMediaMonitor()
      let appleRunner = AppleMediaEngineRunner(provider: appleMonitor, preferences: preferences)
      let androidRunner = EngineRunner(
        executable: environmentPath.map { URL(fileURLWithPath: $0) } ?? helper,
        preferences: preferences,
        canReleaseCameraDaemon: { [weak appleRunner] in appleRunner?.sessionIdentifier == nil })
      let compositeRunner = CompositeEngineRunner(android: androidRunner, apple: appleRunner)
      let compositeMonitor = CompositeDeviceMonitor(monitors: [usbMonitor, appleMonitor])
      resolvedSource = HybridDeviceSource(runner: compositeRunner, usbMonitor: compositeMonitor)
    }
    self.deviceSource = resolvedSource
    let resolvedRunner = resolvedSource.runner
    usbCaptureAvailable = resolvedRunner.usbCaptureSupported
    usbCaptureRequiresAdministrator = resolvedRunner.usbCaptureRequiresAdministrator
    media = MediaController(runner: resolvedRunner)
    downloadQueue = DownloadQueueController(
      runner: resolvedRunner, uptime: uptime, destinationIsAvailable: destinationIsAvailable,
      storeURL: downloadStoreURL ?? (runner == nil && deviceSource == nil ? DownloadTaskStore.defaultURL : nil))
    allowUSBCapture = allowUSBCapture && usbCaptureAvailable
    downloadQueue.beforeRequests = { [weak self] in
      guard let self else { return }
      self.media.suspend()
      await self.media.waitUntilIdle()
      await self.waitForModifiedLoadIdle()
    }
    downloadQueue.canResume = { [weak self] request, demo in
      guard let self else { return false }
      return self.demo == demo && self.deviceKey == request.deviceKey
        && self.activeUSBTarget == request.usbTarget
        && self.storages.contains { $0.id == request.storageID }
    }
    downloadQueue.recoveryRequest = { [weak self] request, demo in
      guard let self, self.demo == demo, !self.deviceKey.isEmpty,
        self.deviceKey == request.deviceKey, request.recoveryIdentity == self.deviceRecoveryIdentity
      else { return nil }
      if let old = request.usbTarget, !old.serialNumber.isEmpty,
        old.serialNumber != self.activeUSBTarget?.serialNumber
      {
        return nil
      }
      let matches = self.storages.filter {
        if let storage = request.sourceStorage {
          return $0.name == storage.name && $0.capacity == storage.capacity
        }
        return $0.id == request.storageID
      }
      guard matches.count == 1 else { return nil }
      var rebound = request
      rebound.storageID = matches[0].id
      rebound.usbTarget = self.activeUSBTarget
      return rebound
    }
    downloadQueue.onChange = { [weak self] in self?.synchronizeDownloads() }
    photoDateRepair.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    duplicatePhotos.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    mediaArchive.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    mediaRename.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    motionPhotos.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    formatConvert.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    imageCompress.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    folderCleanup.onSelectFolder = { [weak self] url in self?.recordRecentLocalToolFolder(url) }
    synchronizeDownloads()
  }

  func recordRecentLocalToolFolder(_ url: URL) {
    guard url.isFileURL else { return }
    let standardized = url.standardizedFileURL
    var updated = recentLocalToolFolders.filter { $0.standardizedFileURL.path != standardized.path }
    updated.insert(standardized, at: 0)
    if updated.count > 5 { updated = Array(updated.prefix(5)) }
    recentLocalToolFolders = updated
    preferencesStore.recentLocalToolFolderPaths = updated.map(\.path)
  }

  var localToolQuickFolders: [QuickLocalFolder] {
    var result: [QuickLocalFolder] = []
    var seen = Set<String>()
    func add(_ url: URL, tag: String, symbol: String) {
      let std = url.standardizedFileURL
      guard seen.insert(std.path).inserted else { return }
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir),
        isDir.boolValue
      else { return }
      result.append(QuickLocalFolder(url: std, tag: tag, symbol: symbol))
    }
    if let output = downloadQueue.focusedTask?.output {
      add(output, tag: L10n.text("最近下载"), symbol: "checkmark.circle")
    }
    add(destination, tag: L10n.text("下载保存目录"), symbol: "arrow.down.circle")
    for recent in recentLocalToolFolders where result.count < 4 {
      add(recent, tag: L10n.text("最近使用"), symbol: "clock.arrow.circlepath")
    }
    return result
  }

  func openLocalToolsWithFolder(_ url: URL) {
    recordRecentLocalToolFolder(url)
    selectLocalTool(nil)
    selectPage(.tools)
  }

  var loadingMetadata: Bool { loadingVisibleInfo || loadingModified || loadingSizes }
  var fileActionsBlocked: Bool { busy || filtering || selectedPage != .browser }
  var previewActionsBlocked: Bool {
    fileActionsBlocked || downloadQueue.hasPendingTasks || loadingMetadata
  }
  var connectionActionsBlocked: Bool { busy || downloadQueue.hasScheduledWork }
  var activeLocalToolID: String? {
    if photoDateRepair.isBusy { return "dates" }
    if duplicatePhotos.isBusy { return "duplicates" }
    if mediaArchive.isBusy { return "archive" }
    if mediaRename.isBusy { return "rename" }
    if motionPhotos.isBusy { return "motionPhotos" }
    if formatConvert.isBusy { return "formatConvert" }
    if imageCompress.isBusy { return "imageCompress" }
    if folderCleanup.isBusy { return "folderCleanup" }
    return nil
  }
  var hasActiveLocalTool: Bool { activeLocalToolID != nil }
  var languageActionsBlocked: Bool { connectionActionsBlocked || hasActiveLocalTool }

  var pinnedDirectoryIDs: Set<UInt32> {
    Set([UInt32(0)] + folders.map(\.id))
  }

  func setLocalizedStatus(_ builder: @escaping () -> String) {
    localizedStatusBuilder = builder
    status = builder()
  }

  func setRawStatus(_ message: String) {
    localizedStatusBuilder = nil
    status = message
  }

  func setLocalizedError(_ builder: @escaping () -> String) {
    localizedErrorBuilder = builder
    error = builder()
  }

  func setRawError(_ message: String?) {
    localizedErrorBuilder = nil
    error = message
  }

  func selectPage(_ page: AppPage) {
    guard page != selectedPage else { return }
    selectedPage = page
    if page != .browser {
      media.suspend()
      if page == .tools {
        autoConnectTask?.cancel()
        autoConnectTask = nil
      }
    } else {
      resumeMedia()
      if storages.isEmpty { scheduleAutoConnect() }
    }
  }

  func setSidebarCollapsed(_ collapsed: Bool) {
    guard sidebarCollapsed != collapsed else { return }
    sidebarCollapsed = collapsed
    preferencesStore.sidebarCollapsed = collapsed
  }

  func toggleSidebar() {
    setSidebarCollapsed(!sidebarCollapsed)
  }

  func selectLocalTool(_ tool: LocalTool?) {
    if let tool {
      guard !photoDateRepair.isBusy || tool == .dates,
        !duplicatePhotos.isBusy || tool == .duplicates,
        !mediaArchive.isBusy || tool == .archive,
        !mediaRename.isBusy || tool == .rename,
        !motionPhotos.isBusy || tool == .motionPhotos,
        !formatConvert.isBusy || tool == .formatConvert,
        !imageCompress.isBusy || tool == .imageCompress,
        !folderCleanup.isBusy || tool == .folderCleanup
      else { return }
    }
    selectedLocalTool = tool
  }

  func setLanguage(_ language: AppLanguage) {
    guard !languageActionsBlocked else { return }
    let previousIdentifier = L10n.languageIdentifier
    languagePreference = language
    preferencesStore.languagePreference = language
    L10n.setLanguage(language)
    let resolvedIdentifier = L10n.languageIdentifier
    activeLocale = L10n.locale
    if storages.isEmpty {
      deviceName = L10n.text("尚未连接手机")
    } else if demo {
      deviceName = L10n.text("演示 Android 手机")
      storages = storages.map {
        DeviceStorage(
          id: $0.id, name: L10n.text("内部存储（演示）"), capacity: $0.capacity, free: $0.free)
      }
    } else if activeDeviceKind == .appleMedia {
      storages = storages.map {
        DeviceStorage(
          id: $0.id, name: L10n.text("照片图库"), capacity: $0.capacity, free: $0.free)
      }
    }
    if let errorBuilder = localizedErrorBuilder {
      error = errorBuilder()
    } else if previousIdentifier != resolvedIdentifier, error != nil {
      // Clear stale raw helper/system errors emitted in the previous language
      // so old-language banners never linger after a live language switch.
      error = nil
      if storages.isEmpty && !busy {
        let isDemo = demo
        setLocalizedStatus {
          isDemo ? L10n.text("演示模式使用合成文件，不访问手机") : L10n.text("等待手机接入，请在手机上选择 USB 文件传输")
        }
      }
    }
    if let builder = localizedStatusBuilder {
      status = builder()
    }
    localizationRevision += 1
  }

  func setAppearance(_ value: AppAppearance) {
    appearance = value
    preferencesStore.appearance = value
    NSApp?.appearance = value.nativeAppearance
  }

  func setAllowUSBCapture(_ enabled: Bool) {
    guard !connectionActionsBlocked, usbCaptureAvailable, enabled != allowUSBCapture else { return }
    allowUSBCapture = enabled
    preferencesStore.allowUSBCapture = enabled
    disconnectPhone()
  }

  func setAllowPasswordlessCameraRelease(_ enabled: Bool) {
    guard !connectionActionsBlocked, enabled != allowPasswordlessCameraRelease else { return }
    allowPasswordlessCameraRelease = enabled
    preferencesStore.allowPasswordlessCameraRelease = enabled
    disconnectPhone()
  }

  func setExportLivePhotoCompanion(_ enabled: Bool) {
    exportLivePhotoCompanion = enabled
    preferencesStore.exportLivePhotoCompanion = enabled
  }

  func setViewMode(_ mode: BrowserViewMode) {
    guard !busy else { return }
    media.suspend()
    viewMode = mode
    preferencesStore.viewMode = mode
    resumeMedia()
  }

  func makeDiagnosticsSnapshot(resolvedAppearance: String) -> AppDiagnosticsSnapshot {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
    let build = info?["CFBundleVersion"] as? String ?? ""
    return AppDiagnosticsSnapshot(
      appVersion: version,
      buildNumber: build,
      osVersion: AppDiagnosticsSnapshot.currentOSVersion,
      architecture: AppDiagnosticsSnapshot.currentArchitecture,
      appearancePreference: appearance.rawValue,
      resolvedAppearance: resolvedAppearance,
      languagePreference: languagePreference.rawValue,
      resolvedLanguage: L10n.languageIdentifier,
      demoMode: demo,
      deviceKind: activeDeviceKind,
      connectionState: connectionStatus.rawValue,
      detectedDeviceCount: demo ? 1 : usbDevices.count,
      usbCaptureSupported: usbCaptureAvailable,
      usbCaptureEnabled: allowUSBCapture,
      usbCaptureRequiresAdministrator: usbCaptureRequiresAdministrator,
      passwordlessCameraReleaseEnabled: allowPasswordlessCameraRelease,
      pendingDownloadCount: downloadQueue.currentPendingTaskCount,
      activeLocalTool: activeLocalToolID)
  }

  func setEntriesWithPrecomputedFilter(
    _ newEntries: [RemoteEntry], filterResult: DirectoryFilterResult
  ) {
    cancelFiltering()
    suppressNextEntriesFilterRefresh = true
    entries = newEntries
    applyFilterResult(filterResult)
  }

  func resumeMedia() {
    guard selectedPage == .browser, !filtering, !busy, !loadingMetadata,
      !downloadQueue.hasPendingTasks
    else {
      return
    }
    media.resume(
      deviceKey: deviceKey, demo: demo, showHiddenFiles: showHiddenFiles, usbTarget: activeUSBTarget
    )
  }

  func activate() {
    NSApp?.appearance = appearance.nativeAppearance
    if preferencesStore.defaults === UserDefaults.standard {
      L10n.setLanguage(languagePreference)
      activeLocale = L10n.locale
    }
    guard !lifecycleStarted else { return }
    lifecycleStarted = true
    if demo { connect() } else { startUSBMonitoring() }
  }

  func shutdown() {
    isShuttingDown = true
    photoDateRepair.shutdown()
    duplicatePhotos.shutdown()
    mediaArchive.shutdown()
    mediaRename.shutdown()
    motionPhotos.shutdown()
    formatConvert.shutdown()
    imageCompress.shutdown()
    folderCleanup.shutdown()
    downloadQueue.shutdown()
    cancelFiltering()
    cancelSorting()
    cancelModifiedLoad()
    autoConnectTask?.cancel()
    autoConnectTask = nil
    usbMonitor.stop()
    runner.shutdown()
    media.shutdown()
  }
}
