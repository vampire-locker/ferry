import AppKit
import FerryCore
import Foundation
import SwiftUI
import XCTest

@testable import FerryApp

private final class AppTestAppleMonitor: USBMonitoring, AppleMediaSessionProvider,
  @unchecked Sendable
{
  var onChange: ((Set<UInt64>) -> Void)?
  var devices: Set<UInt64> = []
  var choices: [USBDeviceChoice] = []
  let info: AppleMediaDeviceInfo
  let session: AppTestAppleSession

  init(info: AppleMediaDeviceInfo, items: [AppleMediaItemMetadata]) {
    self.info = info
    self.session = AppTestAppleSession(info: info, items: items)
  }

  func start() throws {
    let choice = info.toChoice()
    choices = [choice]
    devices = [choice.id]
    onChange?(devices)
  }

  func stop() {
    choices = []
    devices = []
  }

  func allDiscoveredDevices() -> [AppleMediaDeviceInfo] { [info] }
  func deviceInfo(forUUID uuid: String) -> AppleMediaDeviceInfo? { uuid == info.uuid ? info : nil }
  func makeSession(forUUID uuid: String) -> (any AppleMediaDeviceSession)? {
    uuid == info.uuid ? session : nil
  }
}

private final class AppTestAppleSession: AppleMediaDeviceSession, @unchecked Sendable {
  let info: AppleMediaDeviceInfo
  let items: [AppleMediaItemMetadata]

  init(info: AppleMediaDeviceInfo, items: [AppleMediaItemMetadata]) {
    self.info = info
    self.items = items
  }

  func openAndLoadCatalog(
    cancellation: PhotoRepairCancellation,
    onStatus: @escaping @Sendable (String) -> Void
  ) async throws -> [AppleMediaItemMetadata] { items }

  func requestThumbnailData(for itemID: UInt32, maxPixelSize: Int) async throws -> Data? { nil }

  func downloadFile(
    itemID: UInt32, into directory: URL, filename: String,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> URL {
    let url = directory.appendingPathComponent(filename)
    try Data("fixture".utf8).write(to: url)
    return url
  }

  func close() async {}
}

private final class AppTestUnusedAndroidRunner: EngineRunning, @unchecked Sendable {
  private(set) var invocations = 0
  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    invocations += 1
    return AsyncThrowingStream { $0.finish() }
  }
  func cancel() {}
  func shutdown() {}
}

@MainActor
final class AppleMediaAppTests: XCTestCase {
  func testAppModelConnectsToAppleMediaSourceAndUpdatesLanguageLive() async throws {
    defer { L10n.resetRuntimeLanguage() }
    let domain = "ferry-apple-app-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }

    let info = AppleMediaDeviceInfo(
      uuid: "IPHONE-APP-1", name: "iPhone 16 Pro", productID: 0x12A8, locationID: 0x0110_0000,
      serialNumber: "SN-APP-1")
    let items = [
      AppleMediaItemMetadata(
        id: 1, identifier: "1", name: "IMG_1001.HEIC", size: 2_400_000, modified: 1_760_000_000),
      AppleMediaItemMetadata(
        id: 2, identifier: "2", name: "IMG_1002.MOV", size: 18_500_000, modified: 1_760_100_000),
    ]
    let appleMonitor = AppTestAppleMonitor(info: info, items: items)
    let androidRunner = AppTestUnusedAndroidRunner()
    let appleRunner = AppleMediaEngineRunner(provider: appleMonitor)
    let compositeRunner = CompositeEngineRunner(android: androidRunner, apple: appleRunner)
    let source = HybridDeviceSource(runner: compositeRunner, usbMonitor: appleMonitor)

    let model = AppModel(
      preferences: preferences,
      destinationIsAvailable: { _ in true },
      deviceSource: source)
    defer { model.shutdown() }
    model.setLanguage(.simplifiedChinese)
    model.startUSBMonitoring()

    XCTAssertEqual(model.usbDevices.count, 1)
    XCTAssertEqual(model.usbDevices.first?.kind, .appleMedia)
    XCTAssertEqual(model.activeDeviceKind, .appleMedia)
    XCTAssertFalse(model.activeDeviceCapabilities.supportsDirectoryTree)
    XCTAssertFalse(model.activeDeviceCapabilities.requiresTemporaryUSBCapture)

    model.connect()
    let deadline = Date().addingTimeInterval(3)
    while (model.busy || model.entries.isEmpty) && Date() < deadline {
      try await Task.sleep(nanoseconds: 25_000_000)
    }

    XCTAssertEqual(androidRunner.invocations, 0, "Connecting to iPhone must never invoke Android helper")
    XCTAssertEqual(model.deviceName, "iPhone 16 Pro")
    XCTAssertEqual(model.storages.first?.name, "照片图库")
    XCTAssertEqual(model.entries.count, 2)
    XCTAssertEqual(model.categoryBreakdown.images, 1)
    XCTAssertEqual(model.categoryBreakdown.videos, 1)

    // Diagnostics report appleMedia cleanly without leaking personal names
    let diag = AppDiagnostics.format(model.makeDiagnosticsSnapshot(resolvedAppearance: "light"))
    XCTAssertTrue(diag.contains("Source: appleMedia"))
    XCTAssertFalse(diag.contains("iPhone 16 Pro"))

    // Live language switch updates iOS storage label cleanly
    model.setLanguage(.english)
    XCTAssertEqual(model.storages.first?.name, "Photo Library")

    // Verify rendering in Light and Dark appearances without crashes
    _ = NSApplication.shared
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance)
      let host = NSHostingView(
        rootView: ContentView(model: model).environment(\.locale, model.activeLocale))
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      host.layoutSubtreeIfNeeded()
      XCTAssertGreaterThan(host.bounds.width, 800)
      if let snapshotDir = ProcessInfo.processInfo.environment["FERRY_WORKSPACE_SNAPSHOTS"] {
        let folder = URL(fileURLWithPath: snapshotDir)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let suffix = appearance == .darkAqua ? "dark" : "light"
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
          to: folder.appendingPathComponent("11-ios-library-\(suffix).png"))
      }
    }
  }

  func testMotionPhotoToolViewAndDynamicPreviewController() async throws {
    // Prepare a synthetic Android Motion Photo (.jpg + demo.mp4) inside a temp folder.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-app-motion-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let fixtureMP4 = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("engine/internal/device/fixtures/demo.mp4")
    let mp4Data = try Data(contentsOf: fixtureMP4)

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(red: 0.2, green: 0.7, blue: 0.4, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let cgImage = try XCTUnwrap(ctx.makeImage())
    let rawJPEG = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(rawJPEG, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, cgImage, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    let baseJPEG = rawJPEG as Data
    let xmp =
      "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description GCamera:MicroVideo=\"1\" GCamera:MicroVideoOffset=\"\(mp4Data.count)\"/></rdf:RDF></x:xmpmeta>"
    var payload = Data("http://ns.adobe.com/xap/1.0/\0".utf8)
    payload.append(Data(xmp.utf8))
    let segLen = payload.count + 2
    var motionJPEG = Data()
    motionJPEG.append(baseJPEG.prefix(2))
    motionJPEG.append(contentsOf: [0xFF, 0xE1, UInt8((segLen >> 8) & 0xFF), UInt8(segLen & 0xFF)])
    motionJPEG.append(payload)
    motionJPEG.append(baseJPEG.dropFirst(2))
    motionJPEG.append(mp4Data)
    try motionJPEG.write(to: root.appendingPathComponent("MVIMG_APP.jpg"))

    // 1. MediaController extracts previewMotionVideoURL for Android Motion Photo and cleans up.
    final class PreviewStubRunner: EngineRunning, @unchecked Sendable {
      let motionBytes: Data
      let movBytes: Data
      init(motionBytes: Data, movBytes: Data) {
        self.motionBytes = motionBytes
        self.movBytes = movBytes
      }
      func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
        let dir = URL(fileURLWithPath: request.destination, isDirectory: true)
        let id = request.objectIDs.first ?? 0
        return AsyncThrowingStream { continuation in
          do {
            if id == 1 {
              let out = dir.appendingPathComponent("MVIMG_APP.jpg")
              try self.motionBytes.write(to: out)
              continuation.yield(
                EngineEvent(objectID: 1, type: "completed", output: out.path, state: "completed"))
            } else {
              let out = dir.appendingPathComponent("IMG_LIVE.HEIC")
              let mov = dir.appendingPathComponent("IMG_LIVE.MOV")
              try Data("heic".utf8).write(to: out)
              try self.movBytes.write(to: mov)
              continuation.yield(
                EngineEvent(
                  objectID: 2, type: "completed", output: out.path, companionOutput: mov.path,
                  state: "completed"))
            }
            continuation.finish()
          } catch {
            continuation.finish(throwing: error)
          }
        }
      }
      func cancel() {}
      func shutdown() {}
    }

    let media = MediaController(runner: PreviewStubRunner(motionBytes: motionJPEG, movBytes: mp4Data))
    defer { media.shutdown() }
    media.resume(deviceKey: "dev", demo: false, showHiddenFiles: false)

    let androidEntry = RemoteEntry(
      id: 1, storageID: 1, name: "MVIMG_APP.jpg", isDirectory: false,
      size: Int64(motionJPEG.count), modified: 1_760_000_000)
    media.openPreview(androidEntry)
    let deadline1 = Date().addingTimeInterval(3)
    while media.previewURL == nil && Date() < deadline1 {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    let extractedClip = try XCTUnwrap(media.previewMotionVideoURL)
    XCTAssertEqual(try Data(contentsOf: extractedClip), mp4Data)
    XCTAssertNil(media.previewCompanionURL)
    media.closePreview()

    let liveEntry = RemoteEntry(
      id: 2, storageID: 1, name: "IMG_LIVE.HEIC", isDirectory: false,
      size: Int64(4 + mp4Data.count), modified: 1_760_000_000, isLivePhoto: true)
    media.openPreview(liveEntry)
    let deadline2 = Date().addingTimeInterval(3)
    while media.previewURL == nil && Date() < deadline2 {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertNotNil(media.previewCompanionURL)
    XCTAssertNil(media.previewMotionVideoURL)
    media.closePreview()

    // 2. MotionPhotoToolController scans & MotionPhotoToolView renders cleanly in Light & Dark.
    let controller = MotionPhotoToolController()
    defer { controller.shutdown() }
    controller.selectFolder(root)
    let deadline3 = Date().addingTimeInterval(3)
    while controller.isBusy && Date() < deadline3 {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(controller.plan?.items.count, 1)

    _ = NSApplication.shared
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 920, height: 760),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance)
      let host = NSHostingView(rootView: MotionPhotoToolView(controller: controller))
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      host.layoutSubtreeIfNeeded()
      XCTAssertGreaterThan(host.bounds.width, 800)
    }
  }

  func testSwitchingFromConnectedIPhoneToNewlyAttachedAndroidLoadsAndroidFilesImmediately()
    async throws
  {
    final class MutableAndroidMonitor: USBMonitoring {
      var onChange: ((Set<UInt64>) -> Void)?
      var devices: Set<UInt64> = []
      var choices: [USBDeviceChoice] = []
      func start() throws { onChange?(devices) }
      func stop() {}
      func attach(_ choice: USBDeviceChoice) {
        choices = [choice]
        devices = [choice.id]
        onChange?(devices)
      }
    }

    final class StubAndroidRunner: EngineRunning, @unchecked Sendable {
      let lock = NSLock()
      var requests: [EngineRequest] = []
      var disconnectCalls = 0

      func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error>
      {
        lock.lock()
        requests.append(request)
        lock.unlock()
        return AsyncThrowingStream { continuation in
          if request.operation == "connect" {
            continuation.yield(
              EngineEvent(
                type: "connected",
                deviceName: "Xiaomi 14",
                deviceKey: "android:xiaomi14",
                storages: [
                  DeviceStorage(
                    id: 65537, name: "内部共享存储空间", capacity: 256_000_000_000,
                    free: 120_000_000_000)
                ]))
          } else if request.operation == "list" {
            continuation.yield(
              EngineEvent(
                type: "listed",
                entries: [
                  RemoteEntry(
                    id: 101, storageID: 65537, name: "DCIM", isDirectory: true, size: 0,
                    modified: 1_760_000_000),
                  RemoteEntry(
                    id: 102, storageID: 65537, name: "MVIMG_20261229.jpg", isDirectory: false,
                    size: 4_200_000, modified: 1_760_000_500),
                ]))
          }
          continuation.finish()
        }
      }
      func cancel() {}
      func disconnect() {
        lock.lock()
        disconnectCalls += 1
        lock.unlock()
      }
      func shutdown() {}
    }

    let domain = "ferry-switch-ios-android-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }

    let iphoneInfo = AppleMediaDeviceInfo(
      uuid: "IPHONE-SWITCH-1", name: "iPhone 16 Pro", productID: 0x12A8, locationID: 0x0110_0000,
      serialNumber: "SN-IP-1")
    let iphoneItems = [
      AppleMediaItemMetadata(
        id: 1, identifier: "1", name: "IMG_IPHONE_01.HEIC", size: 2_100_000,
        modified: 1_760_000_000),
      AppleMediaItemMetadata(
        id: 2, identifier: "2", name: "IMG_IPHONE_02.HEIC", size: 2_200_000,
        modified: 1_760_000_100),
    ]
    let appleMonitor = AppTestAppleMonitor(info: iphoneInfo, items: iphoneItems)
    let androidMonitor = MutableAndroidMonitor()
    let compositeMonitor = CompositeDeviceMonitor(monitors: [androidMonitor, appleMonitor])

    let androidRunner = StubAndroidRunner()
    let appleRunner = AppleMediaEngineRunner(provider: appleMonitor)
    let compositeRunner = CompositeEngineRunner(android: androidRunner, apple: appleRunner)
    let source = HybridDeviceSource(runner: compositeRunner, usbMonitor: compositeMonitor)

    let model = AppModel(
      preferences: preferences,
      destinationIsAvailable: { _ in true },
      deviceSource: source)
    defer { model.shutdown() }
    model.startUSBMonitoring()

    // 1. Connect initially attached iPhone and confirm iPhone photos are displayed.
    model.connect()
    let deadline1 = Date().addingTimeInterval(3)
    while (model.busy || model.entries.count != 2) && Date() < deadline1 {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(model.activeDeviceKind, .appleMedia)
    XCTAssertEqual(model.entries.map(\.name), ["IMG_IPHONE_01.HEIC", "IMG_IPHONE_02.HEIC"])
    XCTAssertEqual(model.storages.first?.name, L10n.text("照片图库"))

    // 2. Plug in Xiaomi 14 while iPhone is connected; iPhone stays active until user switches.
    let xiaomiTarget = try XCTUnwrap(
      USBDeviceTarget(
        locationID: 0x0114_0000, vendorID: 0x2717, productID: 0xFF40, serialNumber: "XM14"))
    let xiaomiChoice = USBDeviceChoice(
      id: 9001, name: "Xiaomi 14", target: xiaomiTarget, kind: .androidMTP)
    androidMonitor.attach(xiaomiChoice)
    XCTAssertEqual(model.usbDevices.count, 2)
    XCTAssertEqual(model.activeDeviceKind, .appleMedia)
    XCTAssertEqual(model.entries.map(\.name), ["IMG_IPHONE_01.HEIC", "IMG_IPHONE_02.HEIC"])

    // 3. Switch picker to Xiaomi 14 -> must immediately clear iPhone state and load Xiaomi 14!
    model.selectUSBDevice(xiaomiChoice.id)
    XCTAssertFalse(model.entries.contains { $0.name == "IMG_IPHONE_01.HEIC" })
    let deadline2 = Date().addingTimeInterval(3)
    while (model.busy || model.deviceName != "Xiaomi 14" || model.entries.isEmpty)
      && Date() < deadline2
    {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(model.activeDeviceKind, .androidMTP)
    XCTAssertEqual(model.deviceName, "Xiaomi 14")
    XCTAssertEqual(model.storages.first?.name, "内部共享存储空间")
    XCTAssertEqual(model.entries.map(\.name), ["DCIM", "MVIMG_20261229.jpg"])
    XCTAssertNil(appleRunner.sessionIdentifier, "iPhone session must be cleared after switching")

    // 4. Switch picker back to iPhone -> must immediately clear Android state and load iPhone!
    model.selectUSBDevice(iphoneInfo.token)
    let deadline3 = Date().addingTimeInterval(3)
    while (model.busy || model.activeDeviceKind != .appleMedia || model.entries.count != 2)
      && Date() < deadline3
    {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertEqual(model.deviceName, "iPhone 16 Pro")
    XCTAssertEqual(model.entries.map(\.name), ["IMG_IPHONE_01.HEIC", "IMG_IPHONE_02.HEIC"])
  }
}
