import Foundation

/// Serial, strictly read-only EngineRunning implementation backed by native
/// ImageCaptureCore (or an injected mock provider in tests).
/// Never requests administrator privileges and never deletes or modifies files
/// on the connected iPhone / iPad.
public final class AppleMediaEngineRunner: EngineRunning, @unchecked Sendable {
  public static let exportLivePhotoCompanionPreferenceKey = "exportLivePhotoCompanion"
  public let usbCaptureSupported: Bool = false
  public let usbCaptureRequiresAdministrator: Bool = false

  private final class ActiveConnection {
    let id = UUID()
    let uuid: String
    let session: any AppleMediaDeviceSession
    let items: [AppleMediaItemMetadata]
    let itemsByID: [UInt32: AppleMediaItemMetadata]

    init(uuid: String, session: any AppleMediaDeviceSession, items: [AppleMediaItemMetadata]) {
      self.uuid = uuid
      self.session = session
      self.items = items
      self.itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }
  }

  private let provider: any AppleMediaSessionProvider
  private let preferences: UserDefaults
  private let lock = NSLock()
  private let serialExecutor = SerialAsyncQueue()
  private let transfers = AppleMediaTransferSession()

  private var connection: ActiveConnection?
  private var activeCancellation: PhotoRepairCancellation?
  private var epoch = 0
  private var stopped = false

  public init(provider: any AppleMediaSessionProvider, preferences: UserDefaults = .standard) {
    self.provider = provider
    self.preferences = preferences
  }

  private var exportLivePhotoCompanion: Bool {
    preferences.object(forKey: Self.exportLivePhotoCompanionPreferenceKey) as? Bool ?? true
  }

  public var sessionIdentifier: UUID? {
    lock.lock()
    defer { lock.unlock() }
    return connection?.id
  }

  public func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<
    EngineEvent, Error
  > {
    lock.lock()
    let ticket = epoch
    lock.unlock()

    return AsyncThrowingStream { continuation in
      let work = serialExecutor.enqueue { [self] in
        let cancellation = PhotoRepairCancellation()
        let invalid = self.lock.withLock { () -> Bool in
          let expired = self.stopped || ticket != self.epoch
          if !expired { self.activeCancellation = cancellation }
          return expired
        }

        if invalid {
          continuation.finish(throwing: CancellationError())
          return
        }

        defer {
          self.lock.withLock {
            if self.activeCancellation === cancellation {
              self.activeCancellation = nil
            }
          }
        }

        let emit: @Sendable (EngineEvent) -> Void = { event in
          continuation.yield(event)
        }

        do {
          try await self.execute(
            request: request, ticket: ticket, cancellation: cancellation, emit: emit)
          continuation.finish()
        } catch is CancellationError {
          emit(
            EngineEvent(
              type: "error",
              message: L10n.text("操作已停止"),
              state: "cancelled"))
          continuation.finish()
        } catch {
          emit(
            EngineEvent(
              type: "error",
              message: error.localizedDescription,
              state: "failed"))
          continuation.finish()
        }
      }

      continuation.onTermination = { _ in
        work.cancel()
      }
    }
  }

  private func execute(
    request: EngineRequest,
    ticket: Int,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    if request.operation == "connect" {
      try await handleConnect(request: request, cancellation: cancellation, emit: emit)
      return
    }

    guard let active = currentConnection() else {
      throw EngineFailure(L10n.text("请先连接 iPhone / iPad 后重试。"))
    }
    guard request.deviceKey.isEmpty || request.deviceKey == active.session.info.deviceKey else {
      throw EngineFailure(L10n.text("设备已变化，请重新连接后选择文件"))
    }
    guard request.storageID == 0 || request.storageID == AppleMediaRoute.storageID else {
      throw EngineFailure(L10n.text("存储已变化，请重新连接手机"))
    }

    switch request.operation {
    case "list":
      let entries = active.items.map { $0.toRemoteEntry(storageID: AppleMediaRoute.storageID) }
      emit(EngineEvent(type: "listed", entries: entries))

    case "sizes":
      let sizes = active.items.map { RemoteObjectSize(id: $0.id, size: $0.size) }
      emit(EngineEvent(type: "sized", sizes: sizes))

    case "thumbnails":
      try await handleThumbnails(
        request: request, active: active, cancellation: cancellation, emit: emit)

    case "preview":
      try await handlePreview(
        request: request, active: active, cancellation: cancellation, emit: emit)

    case "download":
      try await transfers.handle(
        request: request, session: active.session, catalog: active.itemsByID,
        exportLivePhotoCompanion: request.exportLivePhotoCompanion ?? exportLivePhotoCompanion,
        cancellation: cancellation, emit: emit)

    default:
      throw EngineFailure(L10n.text("未知操作"))
    }
  }

  private func handleConnect(
    request: EngineRequest,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    await retireConnection()

    let uuid = try resolveTargetUUID(from: request)
    guard let session = provider.makeSession(forUUID: uuid) else {
      throw EngineFailure(L10n.text("所选手机已断开或发生变化，请重新选择手机后连接。"))
    }

    let items = try await session.openAndLoadCatalog(cancellation: cancellation) { status in
      emit(EngineEvent(type: "status", message: status))
    }
    if cancellation.isCancelled {
      await session.close()
      throw CancellationError()
    }

    let fresh = ActiveConnection(uuid: uuid, session: session, items: items)
    lock.withLock { connection = fresh }

    let storage = DeviceStorage(
      id: AppleMediaRoute.storageID,
      name: L10n.text("照片图库"),
      capacity: 0,
      free: 0)
    emit(
      EngineEvent(
        type: "connected",
        deviceName: session.info.name,
        deviceKey: session.info.deviceKey,
        storages: [storage],
        recoveryIdentity: session.info.recoveryIdentity))
  }

  private func resolveTargetUUID(from request: EngineRequest) throws -> String {
    if let explicit = AppleMediaRoute.uuid(from: request) {
      if provider.deviceInfo(forUUID: explicit) != nil { return explicit }
      // Fallback match by serial number if request came from usbTarget.
      if let match = provider.allDiscoveredDevices().first(where: {
        $0.serialNumber == explicit || $0.uuid == explicit
      }) {
        return match.uuid
      }
      throw EngineFailure(L10n.text("所选手机已断开或发生变化，请重新选择手机后连接。"))
    }
    let discovered = provider.allDiscoveredDevices()
    if discovered.count == 1 { return discovered[0].uuid }
    if discovered.count > 1 {
      throw EngineFailure(L10n.text("检测到多台手机，请先选择要连接的手机。"))
    }
    throw EngineFailure(L10n.text("未能连接 iPhone / iPad。请解锁设备并轻点“信任此电脑”后重试。"))
  }

  private func handleThumbnails(
    request: EngineRequest,
    active: ActiveConnection,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    guard !request.destination.isEmpty else {
      throw EngineFailure(L10n.text("缩略图输出目录无效。"))
    }
    let dir = URL(fileURLWithPath: request.destination, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    for id in request.objectIDs {
      if cancellation.isCancelled { throw CancellationError() }
      guard let item = active.itemsByID[id] else { continue }
      guard RemoteEntry.isImageFilename(item.name) || RemoteEntry.isVideoFilename(item.name) else {
        continue
      }
      do {
        if let data = try await active.session.requestThumbnailData(for: id, maxPixelSize: 384),
          !data.isEmpty
        {
          let output = dir.appendingPathComponent("thumb-\(id).jpg")
          try data.write(to: output, options: .atomic)
          emit(EngineEvent(objectID: id, type: "thumbnail", output: output.path))
        } else {
          emit(
            EngineEvent(
              objectID: id, type: "thumbnail",
              message: L10n.text("设备未提供缩略图")))
        }
      } catch {
        if cancellation.isCancelled { throw CancellationError() }
        emit(EngineEvent(objectID: id, type: "thumbnail", message: error.localizedDescription))
      }
    }
    emit(EngineEvent(type: "completed", state: "completed"))
  }

  private func handlePreview(
    request: EngineRequest,
    active: ActiveConnection,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    guard request.objectIDs.count == 1, let id = request.objectIDs.first else {
      throw EngineFailure(L10n.text("请每次选择一个文件预览"))
    }
    guard let item = active.itemsByID[id] else {
      throw EngineFailure(L10n.text("文件不属于当前存储，请刷新手机后重试"))
    }
    let entry = item.toRemoteEntry(storageID: AppleMediaRoute.storageID)
    guard entry.isPreviewable else {
      throw EngineFailure(L10n.text("此格式暂不支持预览，可下载后打开"))
    }
    let dir = URL(fileURLWithPath: request.destination, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let companion = item.companionVideo
    let combinedTotal = max(0, item.size) + max(0, companion?.size ?? 0)
    let tempName = "preview-\(id)-\(item.name)"
    let outputURL = try await active.session.downloadFile(
      itemID: id, into: dir, filename: tempName, cancellation: cancellation
    ) { done, total in
      let expected = combinedTotal > 0 ? combinedTotal : (total > 0 ? total : item.size)
      emit(
        EngineEvent(
          objectID: id, type: "progress", currentFile: item.name,
          bytes: done, totalBytes: expected))
    }

    var companionURL: URL?
    if let companion {
      let companionName = "preview-\(id)-\(companion.name)"
      let primaryDone = max(0, item.size)
      // Best-effort companion download for Live Photo playback; if the movie
      // fails transiently (unless cancelled), still allow static still preview.
      do {
        companionURL = try await active.session.downloadFile(
          itemID: companion.id, into: dir, filename: companionName, cancellation: cancellation
        ) { done, _ in
          emit(
            EngineEvent(
              objectID: id, type: "progress", currentFile: companion.name,
              bytes: primaryDone + done, totalBytes: max(combinedTotal, primaryDone + done)))
        }
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        companionURL = nil
      }
    }

    emit(
      EngineEvent(
        objectID: id, type: "completed", output: outputURL.path,
        companionOutput: companionURL?.path, state: "completed"))
  }

  private func currentConnection() -> ActiveConnection? {
    lock.lock()
    defer { lock.unlock() }
    return connection
  }

  private func retireConnection() async {
    transfers.reset()
    let old = lock.withLock { () -> ActiveConnection? in
      let current = connection
      connection = nil
      return current
    }
    if let old {
      await old.session.close()
    }
  }

  public func cancel() {
    lock.lock()
    epoch += 1
    let current = activeCancellation
    lock.unlock()
    current?.cancel()
  }

  public func disconnect() {
    lock.lock()
    epoch += 1
    let current = activeCancellation
    let old = connection
    connection = nil
    lock.unlock()
    current?.cancel()
    serialExecutor.enqueue { [self] in
      self.transfers.reset()
      if let old { await old.session.close() }
    }
  }

  public func shutdown() {
    lock.lock()
    stopped = true
    lock.unlock()
    disconnect()
  }
}

/// Strictly FIFO serial executor for async work without blocking threads.
private final class SerialAsyncQueue: @unchecked Sendable {
  private let lock = NSLock()
  private var tail: Task<Void, Never>?

  @discardableResult
  func enqueue(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
    lock.lock()
    let previous = tail
    let next = Task.detached(priority: .userInitiated) {
      _ = await previous?.value
      await operation()
    }
    tail = next
    lock.unlock()
    return next
  }
}
