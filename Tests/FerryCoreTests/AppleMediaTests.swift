import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import FerryCore

// MARK: - Synthetic ImageCaptureCore Fixtures (zero real hardware access)

private final class StubMonitor: USBMonitoring {
  var onChange: ((Set<UInt64>) -> Void)?
  var devices: Set<UInt64> = []
  var choices: [USBDeviceChoice] = []
  private(set) var started = false

  func start() throws { started = true }
  func stop() {
    started = false
    devices = []
    choices = []
  }

  func emit(_ next: [USBDeviceChoice]) {
    choices = next
    devices = Set(next.map(\.id))
    onChange?(devices)
  }
}

private final class StubRunner: EngineRunning, @unchecked Sendable {
  let id = UUID()
  private let lock = NSLock()
  private(set) var requests: [EngineRequest] = []
  private(set) var disconnectCount = 0

  var sessionIdentifier: UUID? { id }

  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    lock.withLock { requests.append(request) }
    return AsyncThrowingStream { continuation in
      continuation.yield(EngineEvent(type: "completed", state: "completed"))
      continuation.finish()
    }
  }
  func cancel() {}
  func disconnect() { lock.withLock { disconnectCount += 1 } }
  func shutdown() { disconnect() }
}

private final class MockAppleSession: AppleMediaDeviceSession, @unchecked Sendable {
  let info: AppleMediaDeviceInfo
  let items: [AppleMediaItemMetadata]
  let payloads: [UInt32: Data]
  let thumbnails: [UInt32: Data]
  private let lock = NSLock()
  private(set) var downloadedIDs: [UInt32] = []
  private(set) var closed = false
  var openError: Error?

  init(
    info: AppleMediaDeviceInfo,
    items: [AppleMediaItemMetadata],
    payloads: [UInt32: Data],
    thumbnails: [UInt32: Data] = [:]
  ) {
    self.info = info
    self.items = items
    self.payloads = payloads
    self.thumbnails = thumbnails
  }

  var recordedDownloads: [UInt32] {
    lock.withLock { downloadedIDs }
  }

  var isClosed: Bool {
    lock.withLock { closed }
  }

  func openAndLoadCatalog(
    cancellation: PhotoRepairCancellation,
    onStatus: @escaping @Sendable (String) -> Void
  ) async throws -> [AppleMediaItemMetadata] {
    if let openError { throw openError }
    onStatus(L10n.text("正在读取 iPhone 相册目录…"))
    return items
  }

  func requestThumbnailData(for itemID: UInt32, maxPixelSize: Int) async throws -> Data? {
    thumbnails[itemID]
  }

  func downloadFile(
    itemID: UInt32,
    into directory: URL,
    filename: String,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> URL {
    if cancellation.isCancelled { throw CancellationError() }
    guard let data = payloads[itemID] else {
      throw EngineFailure("Missing mock payload for item \(itemID)")
    }
    lock.withLock { downloadedIDs.append(itemID) }
    let destination = directory.appendingPathComponent(filename)
    try data.write(to: destination, options: .atomic)
    onProgress(Int64(data.count), Int64(data.count))
    return destination
  }

  func close() async {
    lock.withLock { closed = true }
  }
}

private final class MockAppleProvider: AppleMediaSessionProvider, @unchecked Sendable {
  private let lock = NSLock()
  private var sessions: [String: MockAppleSession]

  init(sessions: [MockAppleSession]) {
    self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.info.uuid, $0) })
  }

  func allDiscoveredDevices() -> [AppleMediaDeviceInfo] {
    lock.withLock { sessions.values.map(\.info) }
  }

  func deviceInfo(forUUID uuid: String) -> AppleMediaDeviceInfo? {
    lock.withLock { sessions[uuid]?.info }
  }

  func makeSession(forUUID uuid: String) -> (any AppleMediaDeviceSession)? {
    lock.withLock { sessions[uuid] }
  }
}

// MARK: - Tests

final class AppleMediaTests: XCTestCase {
  private func makeTempDir(_ prefix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func makeSyntheticJPEG(exifDateTimeOriginal: String? = nil) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(red: 0.1, green: 0.5, blue: 0.4, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let image = try XCTUnwrap(ctx.makeImage())
    let data = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    var properties: [CFString: Any] = [:]
    if let exifDateTimeOriginal {
      properties[kCGImagePropertyExifDictionary] = [
        kCGImagePropertyExifDateTimeOriginal: exifDateTimeOriginal
      ]
    }
    CGImageDestinationAddImage(dest, image, properties as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return data as Data
  }

  private func drain(_ stream: AsyncThrowingStream<EngineEvent, Error>) async throws
    -> [EngineEvent]
  {
    var events: [EngineEvent] = []
    for try await event in stream { events.append(event) }
    return events
  }

  func testAppleVendorIDIsExcludedFromAndroidMTPCandidates() {
    XCTAssertFalse(
      USBInterfaceDescriptor(
        classCode: 6, subclassCode: 1, name: "PTP", vendorID: USBDeviceTarget.appleVendorID
      ).isMTPCandidate,
      "Apple iOS PTP devices (0x05AC) must not be captured as Android MTP")
    XCTAssertTrue(
      USBInterfaceDescriptor(classCode: 6, subclassCode: 1, name: "MTP", vendorID: 0x18D1)
        .isMTPCandidate,
      "Google/Android PTP/MTP devices remain Android MTP candidates")
    XCTAssertTrue(
      USBInterfaceDescriptor(classCode: 255, subclassCode: 0, name: "MTP", vendorID: 0x04E8)
        .isMTPCandidate)
  }

  func testCompositeDeviceMonitorMergesAndroidAndAppleWithoutCollision() throws {
    let android = StubMonitor()
    let apple = StubMonitor()
    let composite = CompositeDeviceMonitor(monitors: [android, apple])
    var seenUpdates: [Set<UInt64>] = []
    composite.onChange = { seenUpdates.append($0) }

    try composite.start()
    let androidTarget = USBDeviceTarget(
      locationID: 0x0210_0000, vendorID: 0x18D1, productID: 0x4EE1, serialNumber: "ANDROID123")
    let androidChoice = USBDeviceChoice(
      id: 100, name: "Pixel 9 Pro", target: androidTarget, kind: .androidMTP)
    let appleInfo = AppleMediaDeviceInfo(
      uuid: "IPHONE-UUID-1", name: "iPhone 16 Pro", productID: 0x12A8, locationID: 0x0110_0000,
      serialNumber: "SN-IOS-1")
    let appleChoice = appleInfo.toChoice()

    android.emit([androidChoice])
    apple.emit([appleChoice])

    XCTAssertEqual(composite.choices.count, 2)
    XCTAssertEqual(composite.devices, Set([androidChoice.id, appleChoice.id]))
    XCTAssertTrue(composite.choices.contains { $0.kind == .androidMTP && $0.name == "Pixel 9 Pro" })
    XCTAssertTrue(
      composite.choices.contains {
        $0.kind == .appleMedia && $0.name == "iPhone 16 Pro" && $0.appleUUID == "IPHONE-UUID-1"
      })

    apple.emit([])
    XCTAssertEqual(composite.choices, [androidChoice])
    composite.stop()
    XCTAssertTrue(composite.choices.isEmpty)
  }

  func testCompositeEngineRunnerRoutesAndEnforcesSingleActiveSession() async throws {
    let android = StubRunner()
    let apple = StubRunner()
    let composite = CompositeEngineRunner(android: android, apple: apple)

    _ = try await drain(composite.events(for: EngineRequest(operation: "connect"), demo: false))
    XCTAssertEqual(android.requests.count, 1)
    XCTAssertEqual(apple.requests.count, 0)
    XCTAssertEqual(composite.sessionIdentifier, android.id)

    let appleReq = EngineRequest(operation: "connect", deviceKey: "apple:IPHONE-1")
    _ = try await drain(composite.events(for: appleReq, demo: false))
    XCTAssertEqual(android.disconnectCount, 1, "Switching to Apple must disconnect Android session")
    XCTAssertEqual(apple.requests.count, 1)
    XCTAssertEqual(composite.sessionIdentifier, apple.id)

    _ = try await drain(composite.events(for: EngineRequest(operation: "connect"), demo: true))
    XCTAssertEqual(apple.disconnectCount, 1, "Switching to Demo/Android must disconnect Apple session")
    XCTAssertEqual(android.requests.count, 2)
  }

  func testAppleMediaConnectListThumbnailsAndPreview() async throws {
    let jpeg = try makeSyntheticJPEG(exifDateTimeOriginal: "2024:08:15 14:22:10")
    let thumb = try makeSyntheticJPEG()
    let info = AppleMediaDeviceInfo(uuid: "IOS-1", name: "iPhone 16 Pro", serialNumber: "SER-1")
    let item = AppleMediaItemMetadata(
      id: 1, identifier: "fp-1", name: "IMG_0001.JPG", size: Int64(jpeg.count),
      modified: 1_723_702_930)
    let session = MockAppleSession(
      info: info, items: [item], payloads: [1: jpeg], thumbnails: [1: thumb])
    let runner = AppleMediaEngineRunner(provider: MockAppleProvider(sessions: [session]))
    defer { runner.shutdown() }

    let connectEvents = try await drain(
      runner.events(for: EngineRequest(operation: "connect", deviceKey: "apple:IOS-1"), demo: false)
    )
    let connected = try XCTUnwrap(connectEvents.first { $0.type == "connected" })
    XCTAssertEqual(connected.deviceName, "iPhone 16 Pro")
    XCTAssertEqual(connected.deviceKey, "apple:IOS-1")
    XCTAssertEqual(connected.storages?.count, 1)

    let listEvents = try await drain(
      runner.events(
        for: EngineRequest(operation: "list", deviceKey: "apple:IOS-1", storageID: 1), demo: false))
    let listed = try XCTUnwrap(listEvents.first { $0.type == "listed" })
    XCTAssertEqual(listed.entries?.count, 1)
    XCTAssertEqual(listed.entries?.first?.name, "IMG_0001.JPG")
    XCTAssertEqual(listed.entries?.first?.size, Int64(jpeg.count))

    let tempDir = try makeTempDir("ferry-ios-media")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // Thumbnails never trigger full file downloads
    let thumbEvents = try await drain(
      runner.events(
        for: EngineRequest(
          operation: "thumbnails", deviceKey: "apple:IOS-1", storageID: 1, objectIDs: [1],
          destination: tempDir.path),
        demo: false))
    let thumbEvent = try XCTUnwrap(thumbEvents.first { $0.type == "thumbnail" })
    let thumbPath = try XCTUnwrap(thumbEvent.output)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: thumbPath)), thumb)
    XCTAssertTrue(session.recordedDownloads.isEmpty, "Thumbnails must not download full originals")

    // Full preview downloads to isolated directory
    let previewEvents = try await drain(
      runner.events(
        for: EngineRequest(
          operation: "preview", deviceKey: "apple:IOS-1", storageID: 1, objectIDs: [1],
          destination: tempDir.path),
        demo: false))
    let previewDone = try XCTUnwrap(previewEvents.first { $0.type == "completed" })
    let previewPath = try XCTUnwrap(previewDone.output)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: previewPath)), jpeg)
    XCTAssertEqual(session.recordedDownloads, [1])
  }

  func testAppleMediaArchiveAndPhotoCreationDateWithExistingYearMonthRoots() async throws {
    let jpeg = try makeSyntheticJPEG(exifDateTimeOriginal: "2024:08:15 14:22:10")
    let modDate = Date(timeIntervalSince1970: 1_760_000_000)
    let info = AppleMediaDeviceInfo(uuid: "IOS-2", name: "iPhone 15", serialNumber: "SER-2")
    let item = AppleMediaItemMetadata(
      id: 1, identifier: "fp-1", name: "IMG_2024.JPG", size: Int64(jpeg.count),
      modified: Int64(modDate.timeIntervalSince1970),
      creationDate: modDate, modificationDate: modDate)
    let session = MockAppleSession(info: info, items: [item], payloads: [1: jpeg])
    let runner = AppleMediaEngineRunner(provider: MockAppleProvider(sessions: [session]))
    defer { runner.shutdown() }

    _ = try await drain(
      runner.events(for: EngineRequest(operation: "connect", deviceKey: "apple:IOS-2"), demo: false)
    )

    let root = try makeTempDir("ferry-ios-archive")
    defer { try? FileManager.default.removeItem(at: root) }
    let reports = root.appendingPathComponent("reports", isDirectory: true)

    // 1) Normal root -> creates 2024/08月/IMG_2024.JPG, sets EXIF creation date & keeps mod date.
    let normalDest = root.appendingPathComponent("Export", isDirectory: true)
    try FileManager.default.createDirectory(at: normalDest, withIntermediateDirectories: true)
    let dlID1 = UUID().uuidString
    var req1 = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-2", storageID: 1, objectIDs: [1],
      destination: normalDest.path, downloadID: dlID1, downloadAction: "begin",
      downloadLayout: "direct", reportDirectory: reports.path,
      usePhotoCreationDate: true, archivePhotosByMonth: true, promptConflicts: true)
    _ = try await drain(runner.events(for: req1, demo: false))
    req1.downloadAction = "next"
    let done1 = try await drain(runner.events(for: req1, demo: false))
    let completed1 = try XCTUnwrap(done1.first { $0.type == "completed" })
    XCTAssertEqual(completed1.state, "completed")
    let archivedFile = normalDest.appendingPathComponent("2024/08月/IMG_2024.JPG")
    XCTAssertEqual(try Data(contentsOf: archivedFile), jpeg)

    var st = stat()
    XCTAssertEqual(lstat(archivedFile.path, &st), 0)
    let expectedExif = try XCTUnwrap(PhotoDateRepair.parseDate("2024:08:15 14:22:10"))
    XCTAssertEqual(Double(st.st_birthtimespec.tv_sec), expectedExif.timeIntervalSince1970, accuracy: 2)
    XCTAssertEqual(Double(st.st_mtimespec.tv_sec), modDate.timeIntervalSince1970, accuracy: 2)

    let reportPath = try XCTUnwrap(completed1.reportPath)
    let reportText = try String(contentsOfFile: reportPath, encoding: .utf8)
    XCTAssertTrue(reportText.contains("sha256="))
    XCTAssertTrue(reportText.contains("[date:EXIF]"))

    // 2) Already a matching YYYY/MM月 directory -> saves directly inside without nesting 2024/08月 again.
    let existingMonthDir = root.appendingPathComponent("2024/08月", isDirectory: true)
    try FileManager.default.createDirectory(at: existingMonthDir, withIntermediateDirectories: true)
    let dlID2 = UUID().uuidString
    var req2 = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-2", storageID: 1, objectIDs: [1],
      destination: existingMonthDir.path, downloadID: dlID2, downloadAction: "begin",
      downloadLayout: "direct", archivePhotosByMonth: true, promptConflicts: true)
    _ = try await drain(runner.events(for: req2, demo: false))
    req2.downloadAction = "next"
    _ = try await drain(runner.events(for: req2, demo: false))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: existingMonthDir.appendingPathComponent("IMG_2024.JPG").path))
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: existingMonthDir.appendingPathComponent("2024").path))
  }

  func testAppleMediaConflictsEarlySkipKeepBothReplaceTargetChangeAndCancelResume() async throws {
    let img1 = try makeSyntheticJPEG(exifDateTimeOriginal: "2025:03:01 10:00:00")
    let img2 = try makeSyntheticJPEG(exifDateTimeOriginal: "2025:03:02 11:00:00")
    let info = AppleMediaDeviceInfo(uuid: "IOS-3", name: "iPhone 16", serialNumber: "SER-3")
    let item1 = AppleMediaItemMetadata(
      id: 1, identifier: "a", name: "IMG_1.JPG", size: Int64(img1.count), modified: 1_740_823_200)
    let item2 = AppleMediaItemMetadata(
      id: 2, identifier: "b", name: "IMG_2.JPG", size: Int64(img2.count), modified: 1_740_913_200)
    let session = MockAppleSession(
      info: info, items: [item1, item2], payloads: [1: img1, 2: img2])
    let runner = AppleMediaEngineRunner(provider: MockAppleProvider(sessions: [session]))
    defer { runner.shutdown() }

    _ = try await drain(
      runner.events(for: EngineRequest(operation: "connect", deviceKey: "apple:IOS-3"), demo: false)
    )

    let dest = try makeTempDir("ferry-ios-conflicts")
    defer { try? FileManager.default.removeItem(at: dest) }
    let existing1 = dest.appendingPathComponent("IMG_1.JPG")
    let existing2 = dest.appendingPathComponent("IMG_2.JPG")
    try Data("old-1".utf8).write(to: existing1)
    try Data("old-2".utf8).write(to: existing2)

    // 1) Early skip with applyToAll skips BOTH files without reading a single byte from iPhone!
    let skipID = UUID().uuidString
    var skipReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-3", storageID: 1, objectIDs: [1, 2],
      destination: dest.path, downloadID: skipID, downloadAction: "begin",
      downloadLayout: "direct", promptConflicts: true)
    _ = try await drain(runner.events(for: skipReq, demo: false))
    skipReq.downloadAction = "next"
    let conflictEvents = try await drain(runner.events(for: skipReq, demo: false))
    let conflict = try XCTUnwrap(conflictEvents.last?.conflict)
    XCTAssertEqual(conflict.kind, "file")
    XCTAssertTrue(conflict.canReplace)
    XCTAssertTrue(session.recordedDownloads.isEmpty, "Early conflict must prompt before reading")

    skipReq.downloadAction = "resolve"
    skipReq.conflictDecision = DownloadConflictDecision(
      id: conflict.id, choice: "skip", applyToAll: true)
    _ = try await drain(runner.events(for: skipReq, demo: false))
    skipReq.downloadAction = "next"
    skipReq.conflictDecision = nil
    let skipDone = try await drain(runner.events(for: skipReq, demo: false))
    XCTAssertEqual(skipDone.last?.type, "completed")
    XCTAssertEqual(skipDone.last?.skipped, 2)
    XCTAssertTrue(session.recordedDownloads.isEmpty, "Skipping must never download from phone")
    XCTAssertEqual(try Data(contentsOf: existing1), Data("old-1".utf8))

    // 2) KeepBoth writes IMG_1 (1).JPG without overwriting IMG_1.JPG; then cancel & resume!
    let resumeID = UUID().uuidString
    var runReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-3", storageID: 1, objectIDs: [1, 2],
      destination: dest.path, downloadID: resumeID, downloadAction: "begin",
      downloadLayout: "direct", promptConflicts: true)
    _ = try await drain(runner.events(for: runReq, demo: false))
    runReq.downloadAction = "next"
    let c1Events = try await drain(runner.events(for: runReq, demo: false))
    let c1 = try XCTUnwrap(c1Events.last?.conflict)
    runReq.downloadAction = "resolve"
    runReq.conflictDecision = DownloadConflictDecision(id: c1.id, choice: "keepBoth")
    _ = try await drain(runner.events(for: runReq, demo: false))
    XCTAssertEqual(
      try Data(contentsOf: dest.appendingPathComponent("IMG_1 (1).JPG")), img1)
    XCTAssertEqual(session.recordedDownloads, [1])

    // Cancel after file 1 completes -> yields resumeToken
    runReq.downloadAction = "cancel"
    runReq.conflictDecision = nil
    let cancelEvents = try await drain(runner.events(for: runReq, demo: false))
    let cancelDone = try XCTUnwrap(cancelEvents.last)
    XCTAssertEqual(cancelDone.state, "cancelled")
    let token = try XCTUnwrap(cancelDone.resumeToken)

    // Resume from checkpoint -> prompts for IMG_2, target changes during wait -> re-prompts!
    let resumeReqID = UUID().uuidString
    var resReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-3", storageID: 1, objectIDs: [1, 2],
      destination: dest.path, downloadID: resumeReqID, downloadAction: "resume",
      downloadLayout: "direct", promptConflicts: true)
    resReq.resumeToken = token
    _ = try await drain(runner.events(for: resReq, demo: false))
    resReq.downloadAction = "next"
    resReq.resumeToken = nil
    let c2Events = try await drain(runner.events(for: resReq, demo: false))
    let c2 = try XCTUnwrap(c2Events.last?.conflict)
    // Mutate target before confirming replace -> must re-prompt instead of silently overwriting!
    try Data("mutated-during-wait".utf8).write(to: existing2)
    resReq.downloadAction = "resolve"
    resReq.conflictDecision = DownloadConflictDecision(id: c2.id, choice: "replace")
    let repromptEvents = try await drain(runner.events(for: resReq, demo: false))
    let c2Fresh = try XCTUnwrap(repromptEvents.last?.conflict)
    XCTAssertNotEqual(c2Fresh.id, c2.id, "Changed target must trigger a fresh conflict ID")
    // Now confirm replace on fresh conflict -> replaces cleanly
    resReq.conflictDecision = DownloadConflictDecision(id: c2Fresh.id, choice: "replace")
    let finalDone = try await drain(runner.events(for: resReq, demo: false))
    XCTAssertEqual(finalDone.last?.type, "completed")
    XCTAssertEqual(try Data(contentsOf: existing2), img2)
    XCTAssertEqual(session.recordedDownloads, [1, 2], "Resume must not re-download file 1")

    // 3) Target is a directory -> cannot replace
    let dirDest = try makeTempDir("ferry-ios-dirconflict")
    defer { try? FileManager.default.removeItem(at: dirDest) }
    try FileManager.default.createDirectory(
      at: dirDest.appendingPathComponent("IMG_1.JPG"), withIntermediateDirectories: true)
    let dirID = UUID().uuidString
    var dirReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-3", storageID: 1, objectIDs: [1],
      destination: dirDest.path, downloadID: dirID, downloadAction: "begin",
      downloadLayout: "direct", promptConflicts: true)
    _ = try await drain(runner.events(for: dirReq, demo: false))
    dirReq.downloadAction = "next"
    let dirEvents = try await drain(runner.events(for: dirReq, demo: false))
    let dirConflict = try XCTUnwrap(dirEvents.last?.conflict)
    XCTAssertFalse(dirConflict.canReplace, "Directories must never be replaceable")
  }

  func testLivePhotoPairingLinkedArchiveExportNumberingPreferenceAndPreview() async throws {
    // 1. Matcher pairs by sidecarIdentifiers, groupUUID, and identical stem, while keeping standalone videos.
    let raw: [AppleMediaItemMetadata] = [
      AppleMediaItemMetadata(
        id: 1, identifier: "heic-sidecar", name: "IMG_1001.HEIC", size: 100, modified: 1_700_000_000,
        sidecarIdentifiers: ["mov-sidecar"]),
      AppleMediaItemMetadata(
        id: 2, identifier: "mov-sidecar", name: "IMG_1001.MOV", size: 200, modified: 1_700_000_000),
      AppleMediaItemMetadata(
        id: 3, identifier: "heic-group", name: "IMG_1002.HEIC", size: 150, modified: 1_700_000_100,
        groupUUID: "GRP-A"),
      AppleMediaItemMetadata(
        id: 4, identifier: "mov-group", name: "IMG_1002.MOV", size: 250, modified: 1_700_000_100,
        groupUUID: "GRP-A"),
      AppleMediaItemMetadata(
        id: 5, identifier: "heic-stem", name: "IMG_1003.HEIC", size: 120, modified: 1_700_000_200),
      AppleMediaItemMetadata(
        id: 6, identifier: "mov-stem", name: "IMG_1003.MOV", size: 220, modified: 1_700_000_202),
      AppleMediaItemMetadata(
        id: 7, identifier: "standalone-vid", name: "VID_2001.MOV", size: 900, modified: 1_700_000_500),
    ]
    let paired = AppleMediaLivePhotoMatcher.pair(raw)
    XCTAssertEqual(paired.map(\.name), ["IMG_1001.HEIC", "IMG_1002.HEIC", "IMG_1003.HEIC", "VID_2001.MOV"])
    XCTAssertEqual(paired[0].companionVideo?.id, 2)
    XCTAssertEqual(paired[1].companionVideo?.id, 4)
    XCTAssertEqual(paired[2].companionVideo?.id, 6)
    XCTAssertNil(paired[3].companionVideo)

    // 2. End-to-end runner test: list, preview companionOutput, archived linked export + synchronized numbering.
    let imgData = try makeSyntheticJPEG(exifDateTimeOriginal: "2026:05:12 10:20:30")
    let movData = Data("mock-quicktime-live-clip".utf8)
    let standaloneData = Data("standalone-movie".utf8)

    let liveItem = AppleMediaItemMetadata(
      id: 10, identifier: "live-10", name: "IMG_1001.HEIC",
      size: Int64(imgData.count), modified: 1_778_581_230,
      companionVideo: AppleMediaCompanionVideo(
        id: 11, name: "IMG_1001.MOV", size: Int64(movData.count), modified: 1_778_581_230))
    let standaloneItem = AppleMediaItemMetadata(
      id: 12, identifier: "vid-12", name: "VID_2001.MOV",
      size: Int64(standaloneData.count), modified: 1_778_581_500)

    let info = AppleMediaDeviceInfo(uuid: "IOS-LIVE", name: "iPhone Live", serialNumber: "SLIVE")
    let session = MockAppleSession(
      info: info,
      items: [liveItem, standaloneItem],
      payloads: [10: imgData, 11: movData, 12: standaloneData])
    let provider = MockAppleProvider(sessions: [session])

    let suite = "ferry.test.live.\(UUID().uuidString)"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set(true, forKey: AppleMediaEngineRunner.exportLivePhotoCompanionPreferenceKey)

    let runner = AppleMediaEngineRunner(provider: provider, preferences: prefs)
    defer { runner.shutdown() }

    _ = try await drain(
      runner.events(for: EngineRequest(operation: "connect", deviceKey: "apple:IOS-LIVE"), demo: false))

    let listed = try await drain(
      runner.events(for: EngineRequest(operation: "list", deviceKey: "apple:IOS-LIVE", storageID: 1), demo: false))
    let entries = try XCTUnwrap(listed.first(where: { $0.type == "listed" })?.entries)
    XCTAssertEqual(entries.count, 2)
    XCTAssertTrue(entries[0].livePhoto)
    XCTAssertEqual(entries[0].size, Int64(imgData.count + movData.count))
    XCTAssertFalse(entries[1].livePhoto)

    // Preview returns both output and companionOutput inside temp folder.
    let previewDir = try makeTempDir("ferry-ios-live-preview")
    defer { try? FileManager.default.removeItem(at: previewDir) }
    let prevEvents = try await drain(
      runner.events(
        for: EngineRequest(
          operation: "preview", deviceKey: "apple:IOS-LIVE", storageID: 1,
          objectIDs: [10], destination: previewDir.path),
        demo: false))
    let prevDone = try XCTUnwrap(prevEvents.last(where: { $0.type == "completed" }))
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(prevDone.output))), imgData)
    XCTAssertEqual(
      try Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(prevDone.companionOutput))), movData)

    // Linked export with archivePhotosByMonth=true, archiveVideosByMonth=false -> BOTH land in 2026/05月!
    let dest = try makeTempDir("ferry-ios-live-dest")
    defer { try? FileManager.default.removeItem(at: dest) }

    func runExport(promptConflicts: Bool, keepBoth: Bool = false) async throws {
      let id = UUID().uuidString
      var req = EngineRequest(
        operation: "download", deviceKey: "apple:IOS-LIVE", storageID: 1, objectIDs: [10],
        destination: dest.path, downloadID: id, downloadAction: "begin", downloadLayout: "direct",
        archivePhotosByMonth: true, archiveVideosByMonth: false, promptConflicts: promptConflicts)
      _ = try await drain(runner.events(for: req, demo: false))
      req.downloadAction = "next"
      let step = try await drain(runner.events(for: req, demo: false))
      if let conflict = step.last?.conflict, keepBoth {
        req.downloadAction = "resolve"
        req.conflictDecision = DownloadConflictDecision(id: conflict.id, choice: "keepBoth")
        let done = try await drain(runner.events(for: req, demo: false))
        XCTAssertEqual(done.last?.type, "completed")
      } else {
        XCTAssertEqual(step.last?.type, "completed")
      }
    }

    try await runExport(promptConflicts: false)
    let monthDir = dest.appendingPathComponent("2026/05月", isDirectory: true)
    XCTAssertEqual(try Data(contentsOf: monthDir.appendingPathComponent("IMG_1001.HEIC")), imgData)
    XCTAssertEqual(try Data(contentsOf: monthDir.appendingPathComponent("IMG_1001.MOV")), movData)

    // Second export with keepBoth -> BOTH files receive synchronized " (1)" numbering!
    try await runExport(promptConflicts: true, keepBoth: true)
    XCTAssertEqual(try Data(contentsOf: monthDir.appendingPathComponent("IMG_1001 (1).HEIC")), imgData)
    XCTAssertEqual(try Data(contentsOf: monthDir.appendingPathComponent("IMG_1001 (1).MOV")), movData)

    // Turning OFF companion export -> exports only .HEIC, does NOT download companion .MOV!
    prefs.set(false, forKey: AppleMediaEngineRunner.exportLivePhotoCompanionPreferenceKey)
    let destOff = try makeTempDir("ferry-ios-live-off")
    defer { try? FileManager.default.removeItem(at: destOff) }
    let beforeCount = session.recordedDownloads.count
    var offReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-LIVE", storageID: 1, objectIDs: [10],
      destination: destOff.path, downloadID: UUID().uuidString, downloadAction: "begin",
      downloadLayout: "direct")
    _ = try await drain(runner.events(for: offReq, demo: false))
    offReq.downloadAction = "next"
    let offDone = try await drain(runner.events(for: offReq, demo: false))
    XCTAssertEqual(offDone.last?.type, "completed")
    XCTAssertTrue(FileManager.default.fileExists(atPath: destOff.appendingPathComponent("IMG_1001.HEIC").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: destOff.appendingPathComponent("IMG_1001.MOV").path))
    XCTAssertEqual(session.recordedDownloads.dropFirst(beforeCount), [10])

    // Explicit per-request exportLivePhotoCompanion=true overrides a false UserDefaults preference (frozen at enqueue).
    let destFrozen = try makeTempDir("ferry-ios-live-frozen")
    defer { try? FileManager.default.removeItem(at: destFrozen) }
    var frozenReq = EngineRequest(
      operation: "download", deviceKey: "apple:IOS-LIVE", storageID: 1, objectIDs: [10],
      destination: destFrozen.path, downloadID: UUID().uuidString, downloadAction: "begin",
      downloadLayout: "direct", exportLivePhotoCompanion: true)
    _ = try await drain(runner.events(for: frozenReq, demo: false))
    frozenReq.downloadAction = "next"
    let frozenDone = try await drain(runner.events(for: frozenReq, demo: false))
    XCTAssertEqual(frozenDone.last?.type, "completed")
    XCTAssertEqual(try Data(contentsOf: destFrozen.appendingPathComponent("IMG_1001.HEIC")), imgData)
    XCTAssertEqual(try Data(contentsOf: destFrozen.appendingPathComponent("IMG_1001.MOV")), movData)
  }
}
