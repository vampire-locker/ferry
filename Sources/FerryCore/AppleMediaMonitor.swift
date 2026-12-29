import Foundation
import ImageCaptureCore

/// Passive discovery for locally connected Apple iOS devices via ImageCaptureCore.
/// Filters strictly to Apple USB vendor ID (0x05AC) so Android MTP phones are
/// never claimed by ptpcamerad/ImageCaptureCore, and never opens a session
/// during device enumeration.
public final class LiveAppleMediaMonitor: NSObject, USBMonitoring, AppleMediaSessionProvider,
  ICDeviceBrowserDelegate, @unchecked Sendable
{
  public var onChange: ((Set<UInt64>) -> Void)?
  public private(set) var devices: Set<UInt64> = []
  public private(set) var choices: [USBDeviceChoice] = []

  private let lock = NSLock()
  private var browser: ICDeviceBrowser?
  private var camerasByUUID: [String: ICCameraDevice] = [:]
  private var infosByUUID: [String: AppleMediaDeviceInfo] = [:]

  public override init() {
    super.init()
  }

  public func start() throws {
    precondition(Thread.isMainThread)
    guard browser == nil else { return }
    let instance = ICDeviceBrowser()
    instance.delegate = self
    // Local USB cameras only (never Bonjour/network scanners or remote shares).
    let mask =
      ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
    if let typedMask = ICDeviceTypeMask(rawValue: mask) {
      instance.browsedDeviceTypeMask = typedMask
    }
    browser = instance
    instance.start()
  }

  public func stop() {
    precondition(Thread.isMainThread)
    if let browser {
      browser.stop()
      browser.delegate = nil
    }
    browser = nil
    lock.lock()
    camerasByUUID.removeAll()
    infosByUUID.removeAll()
    lock.unlock()
    devices = []
    choices = []
  }

  // MARK: - AppleMediaSessionProvider

  public func allDiscoveredDevices() -> [AppleMediaDeviceInfo] {
    lock.lock()
    defer { lock.unlock() }
    return infosByUUID.values.sorted { lhs, rhs in
      if lhs.name == rhs.name { return lhs.uuid < rhs.uuid }
      return lhs.name < rhs.name
    }
  }

  public func deviceInfo(forUUID uuid: String) -> AppleMediaDeviceInfo? {
    lock.lock()
    defer { lock.unlock() }
    return infosByUUID[uuid]
  }

  public func makeSession(forUUID uuid: String) -> (any AppleMediaDeviceSession)? {
    lock.lock()
    let camera = camerasByUUID[uuid]
    let info = infosByUUID[uuid]
    lock.unlock()
    guard let camera, let info else { return nil }
    return LiveAppleCameraSession(camera: camera, info: info)
  }

  // MARK: - ICDeviceBrowserDelegate

  public func deviceBrowser(
    _ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool
  ) {
    guard let camera = Self.appleCameraDevice(device) else { return }
    let info = Self.makeInfo(from: camera)
    lock.lock()
    camerasByUUID[info.uuid] = camera
    infosByUUID[info.uuid] = info
    lock.unlock()
    if !moreComing { publishOnMain() }
  }

  public func deviceBrowser(
    _ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool
  ) {
    guard let camera = device as? ICCameraDevice else { return }
    let uuid = Self.stableUUID(for: camera)
    lock.lock()
    let removed = camerasByUUID.removeValue(forKey: uuid) != nil
    infosByUUID.removeValue(forKey: uuid)
    lock.unlock()
    if removed && !moreGoing { publishOnMain() }
  }

  public func deviceBrowser(_ browser: ICDeviceBrowser, deviceDidChangeName device: ICDevice) {
    guard let camera = Self.appleCameraDevice(device) else { return }
    let info = Self.makeInfo(from: camera)
    lock.lock()
    camerasByUUID[info.uuid] = camera
    infosByUUID[info.uuid] = info
    lock.unlock()
    publishOnMain()
  }

  public func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) {
    publishOnMain()
  }

  private func publishOnMain() {
    let apply = { [weak self] in
      guard let self else { return }
      let nextChoices = self.allDiscoveredDevices().map { $0.toChoice() }.sorted {
        if $0.label == $1.label { return $0.id < $1.id }
        return $0.label < $1.label
      }
      let nextDevices = Set(nextChoices.map(\.id))
      guard nextChoices != self.choices || nextDevices != self.devices else { return }
      self.choices = nextChoices
      self.devices = nextDevices
      self.onChange?(nextDevices)
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  private static func appleCameraDevice(_ device: ICDevice) -> ICCameraDevice? {
    guard let camera = device as? ICCameraDevice else { return nil }
    // Restrict strictly to Apple USB devices (0x05AC) so Android phones stay on libusb/MTP.
    guard camera.usbVendorID == Int(USBDeviceTarget.appleVendorID) else { return nil }
    return camera
  }

  private static func stableUUID(for camera: ICCameraDevice) -> String {
    if let uuid = camera.uuidString, !uuid.isEmpty { return uuid }
    if let serial = camera.serialNumberString, !serial.isEmpty { return serial }
    return "\(camera.usbVendorID)-\(camera.usbProductID)-\(camera.usbLocationID)"
  }

  private static func makeInfo(from camera: ICCameraDevice) -> AppleMediaDeviceInfo {
    let uuid = stableUUID(for: camera)
    let rawName = camera.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return AppleMediaDeviceInfo(
      uuid: uuid,
      name: rawName.isEmpty ? L10n.text("iPhone / iPad") : rawName,
      vendorID: UInt16(clamping: max(0, camera.usbVendorID)),
      productID: UInt16(clamping: max(0, camera.usbProductID)),
      locationID: UInt32(bitPattern: Int32(clamping: camera.usbLocationID)),
      serialNumber: camera.serialNumberString ?? "",
      isAccessRestricted: camera.isAccessRestrictedAppleDevice,
      iCloudPhotosEnabled: camera.iCloudPhotosEnabled)
  }
}

/// Strictly read-only ImageCaptureCore session for a single connected iPhone/iPad.
/// Never calls requestDeleteFiles and always passes deleteAfterDownload = false.
final class LiveAppleCameraSession: NSObject, AppleMediaDeviceSession, ICCameraDeviceDelegate,
  @unchecked Sendable
{
  let info: AppleMediaDeviceInfo
  private let camera: ICCameraDevice
  private let lock = NSLock()
  private var filesByID: [UInt32: ICCameraFile] = [:]
  private var catalogReady = false
  private var accessRestricted = false
  private var removed = false
  private var discoveredCount = 0
  private var statusHandler: (@Sendable (String) -> Void)?
  private var sessionOpen = false

  init(camera: ICCameraDevice, info: AppleMediaDeviceInfo) {
    self.camera = camera
    self.info = info
    self.accessRestricted = camera.isAccessRestrictedAppleDevice
    super.init()
  }

  func openAndLoadCatalog(
    cancellation: PhotoRepairCancellation,
    onStatus: @escaping @Sendable (String) -> Void
  ) async throws -> [AppleMediaItemMetadata] {
    if cancellation.isCancelled { throw CancellationError() }
    lock.withLock {
      statusHandler = onStatus
      catalogReady = false
      removed = false
      discoveredCount = 0
      accessRestricted = camera.isAccessRestrictedAppleDevice
    }

    await MainActor.run {
      camera.delegate = self
    }

    onStatus(L10n.text("正在连接 iPhone / iPad…"))

    // Open session
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      camera.requestOpenSession(options: nil) { [weak self] error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          self?.lock.withLock { self?.sessionOpen = true }
          continuation.resume()
        }
      }
    }

    if cancellation.isCancelled {
      await close()
      throw CancellationError()
    }

    // Wait while iPhone/iPad is locked or awaiting "Trust This Computer"
    let lockDeadline = Date().addingTimeInterval(60)
    var announcedLocked = false
    while true {
      if cancellation.isCancelled {
        await close()
        throw CancellationError()
      }
      let (isRemoved, isLocked, isReady) = readFlags()
      if isRemoved {
        throw EngineFailure(L10n.text("手机已断开，请重新连接。"))
      }
      if isReady { break }
      if isLocked {
        if !announcedLocked {
          announcedLocked = true
          onStatus(L10n.text("请在 iPhone / iPad 上解锁并轻点“信任此电脑”…"))
        }
        if Date() >= lockDeadline {
          await close()
          throw EngineFailure(L10n.text("iPhone / iPad 仍处于锁定或未信任状态，请解锁手机并轻点“信任此电脑”后重试。"))
        }
      } else if announcedLocked {
        announcedLocked = false
        onStatus(L10n.text("正在读取 iPhone 相册目录…"))
      }
      // Check if catalog already reached 100% before our delegate observed it.
      let alreadyComplete = await MainActor.run {
        !camera.isAccessRestrictedAppleDevice && camera.contentCatalogPercentCompleted >= 100
          && (camera.mediaFiles != nil)
      }
      if alreadyComplete { break }
      try? await Task.sleep(nanoseconds: 150_000_000)
    }

    if cancellation.isCancelled {
      await close()
      throw CancellationError()
    }

    // Snapshot media files (and any sidecarFiles such as Live Photo .MOV clips)
    // on MainActor where ImageCaptureCore maintains its arrays.
    let (items, map) = await MainActor.run { () -> ([AppleMediaItemMetadata], [UInt32: ICCameraFile]) in
      let topLevel = (camera.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
      var allFiles: [ICCameraFile] = []
      var seenObjects = Set<ObjectIdentifier>()
      var seenKeys = Set<String>()

      func fileIdentityKey(_ file: ICCameraFile) -> String {
        if let fp = file.fingerprint, !fp.isEmpty { return "fp:\(fp)" }
        let name = (file.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "nm:\(name)-\(max(0, Int64(file.fileSize)))"
      }

      func appendUnique(_ file: ICCameraFile) {
        let objID = ObjectIdentifier(file)
        let key = fileIdentityKey(file)
        guard seenObjects.insert(objID).inserted, seenKeys.insert(key).inserted else { return }
        allFiles.append(file)
      }

      for file in topLevel {
        appendUnique(file)
        if let sidecars = file.sidecarFiles {
          for sidecar in sidecars {
            if let sidecarFile = sidecar as? ICCameraFile {
              appendUnique(sidecarFile)
            }
          }
        }
      }

      var rawItems: [AppleMediaItemMetadata] = []
      var table: [UInt32: ICCameraFile] = [:]
      rawItems.reserveCapacity(allFiles.count)
      table.reserveCapacity(allFiles.count)
      var nextID: UInt32 = 1
      for file in allFiles {
        let name = (file.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0") else { continue }
        let id = nextID
        nextID &+= 1
        let creation = file.exifCreationDate ?? file.fileCreationDate ?? file.creationDate
        let modification = file.fileModificationDate ?? file.modificationDate ?? creation
        let bestDate = creation ?? modification
        let modifiedSeconds = bestDate.map { Int64($0.timeIntervalSince1970) } ?? 0
        let size = max(0, Int64(file.fileSize))
        let identifier = file.fingerprint ?? "\(name)-\(size)-\(modifiedSeconds)"
        let sidecarIDs: [String] = (file.sidecarFiles ?? []).compactMap { item in
          guard let sc = item as? ICCameraFile else { return nil }
          let scName = (sc.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          guard !scName.isEmpty else { return nil }
          let scCreation = sc.exifCreationDate ?? sc.fileCreationDate ?? sc.creationDate
          let scMod = sc.fileModificationDate ?? sc.modificationDate ?? scCreation
          let scSeconds = (scCreation ?? scMod).map { Int64($0.timeIntervalSince1970) } ?? 0
          let scSize = max(0, Int64(sc.fileSize))
          return sc.fingerprint ?? "\(scName)-\(scSize)-\(scSeconds)"
        }
        table[id] = file
        rawItems.append(
          AppleMediaItemMetadata(
            id: id,
            identifier: identifier,
            name: name,
            size: size,
            modified: modifiedSeconds,
            creationDate: creation,
            modificationDate: modification,
            uti: file.uti,
            groupUUID: file.groupUUID,
            sidecarIdentifiers: sidecarIDs))
      }
      let paired = AppleMediaLivePhotoMatcher.pair(rawItems)
      return (paired, table)
    }

    lock.withLock {
      filesByID = map
      statusHandler = nil
    }
    return items
  }

  func requestThumbnailData(for itemID: UInt32, maxPixelSize: Int) async throws -> Data? {
    let (file, isRemoved) = lock.withLock { (filesByID[itemID], removed) }
    if isRemoved { throw EngineFailure(L10n.text("手机已断开，请重新连接。")) }
    guard let file else { return nil }
    let options: [ICCameraItemThumbnailOption: Any] = [
      .imageSourceThumbnailMaxPixelSize: maxPixelSize
    ]
    return try await withCheckedThrowingContinuation { continuation in
      let guardOnce = ResumeOnce()
      file.requestThumbnailData(options: options) { data, error in
        guard guardOnce.claim() else { return }
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: data)
        }
      }
    }
  }

  func downloadFile(
    itemID: UInt32,
    into directory: URL,
    filename: String,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> URL {
    if cancellation.isCancelled { throw CancellationError() }
    let (file, isRemoved) = lock.withLock { (filesByID[itemID], removed) }
    if isRemoved { throw EngineFailure(L10n.text("手机已断开，请重新连接。")) }
    guard let file else { throw EngineFailure(L10n.text("文件不存在或设备内容已变化，请刷新目录。")) }

    let expectedTotal = max(0, Int64(file.fileSize))
    // Strictly read-only download options: never overwrite, never delete from phone.
    let options: [ICDownloadOption: Any] = [
      .downloadsDirectoryURL: directory,
      .saveAsFilename: filename,
      .overwrite: false,
      .deleteAfterSuccessfulDownload: false,
    ]

    let savedName: String = try await withCheckedThrowingContinuation { continuation in
      let guardOnce = ResumeOnce()
      var progressObservation: NSKeyValueObservation?
      let cancelWatcher = Task.detached(priority: .utility) { [weak self] in
        while !Task.isCancelled && !guardOnce.isClaimed {
          if cancellation.isCancelled {
            self?.camera.cancelDownload()
            break
          }
          try? await Task.sleep(nanoseconds: 100_000_000)
        }
      }
      let progress = file.requestDownload(options: options) { resultName, error in
        progressObservation?.invalidate()
        progressObservation = nil
        cancelWatcher.cancel()
        guard guardOnce.claim() else { return }
        if cancellation.isCancelled {
          continuation.resume(throwing: CancellationError())
        } else if let error {
          continuation.resume(throwing: error)
        } else if let resultName, !resultName.isEmpty {
          continuation.resume(returning: resultName)
        } else {
          continuation.resume(returning: filename)
        }
      }
      if let progress {
        progressObservation = progress.observe(\.completedUnitCount, options: [.new]) { prog, _ in
          let total = prog.totalUnitCount > 0 ? prog.totalUnitCount : expectedTotal
          let done = min(total > 0 ? total : prog.completedUnitCount, max(0, prog.completedUnitCount))
          onProgress(done, total)
        }
      }
    }

    if cancellation.isCancelled { throw CancellationError() }
    let outputURL = directory.appendingPathComponent(savedName)
    guard FileManager.default.fileExists(atPath: outputURL.path) else {
      throw EngineFailure(L10n.text("未能读取下载后的临时文件。"))
    }
    return outputURL
  }

  func close() async {
    let wasOpen = lock.withLock { () -> Bool in
      let open = sessionOpen
      sessionOpen = false
      statusHandler = nil
      filesByID.removeAll()
      return open
    }

    camera.cancelDownload()
    if wasOpen {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let guardOnce = ResumeOnce()
        camera.requestCloseSession(options: nil) { _ in
          if guardOnce.claim() { continuation.resume() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
          if guardOnce.claim() { continuation.resume() }
        }
      }
    }
    await MainActor.run {
      if camera.delegate === self {
        camera.delegate = nil
      }
    }
  }

  private func readFlags() -> (removed: Bool, restricted: Bool, ready: Bool) {
    lock.lock()
    defer { lock.unlock() }
    return (removed, accessRestricted, catalogReady)
  }

  // MARK: - ICCameraDeviceDelegate

  func didRemove(_ device: ICDevice) {
    lock.lock()
    removed = true
    lock.unlock()
  }

  func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {}

  func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {}

  func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
    let mediaAdded = items.reduce(0) { $0 + ($1 is ICCameraFile ? 1 : 0) }
    guard mediaAdded > 0 else { return }
    lock.lock()
    discoveredCount += mediaAdded
    let total = discoveredCount
    let callback = statusHandler
    lock.unlock()
    if total == mediaAdded || total % 50 == 0 {
      callback?(L10n.text("正在读取 iPhone 相册目录（已发现 \(total) 项）…"))
    }
  }

  func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

  func cameraDevice(
    _ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem,
    error: (any Error)?
  ) {}

  func cameraDevice(
    _ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?,
    for item: ICCameraItem, error: (any Error)?
  ) {}

  func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

  func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

  func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

  func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
    lock.lock()
    accessRestricted = false
    catalogReady = true
    lock.unlock()
  }

  func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
    lock.lock()
    accessRestricted = false
    let callback = statusHandler
    lock.unlock()
    callback?(L10n.text("正在读取 iPhone 相册目录…"))
  }

  func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
    lock.lock()
    accessRestricted = true
    let callback = statusHandler
    lock.unlock()
    callback?(L10n.text("请在 iPhone / iPad 上解锁并轻点“信任此电脑”…"))
  }
}

private final class ResumeOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var claimed = false

  var isClaimed: Bool {
    lock.lock()
    defer { lock.unlock() }
    return claimed
  }

  func claim() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !claimed else { return false }
    claimed = true
    return true
  }
}
