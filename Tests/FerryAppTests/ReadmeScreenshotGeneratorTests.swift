import AppKit
import CoreGraphics
import FerryCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import FerryApp

private final class ScreenshotStubRunner: EngineRunning, @unchecked Sendable {
  var sessionIdentifier: UUID? { UUID() }
  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func cancel() {}
  func shutdown() {}
}

private final class ScreenshotStubMonitor: USBMonitoring {
  var onChange: ((Set<UInt64>) -> Void)?
  var devices: Set<UInt64> = []
  var choices: [USBDeviceChoice] = []
  func start() throws {}
  func stop() {}
}

private final class ScreenshotAppleSession: AppleMediaDeviceSession, @unchecked Sendable {
  let info: AppleMediaDeviceInfo
  let items: [AppleMediaItemMetadata]
  let thumbnails: [UInt32: Data]

  init(
    info: AppleMediaDeviceInfo, items: [AppleMediaItemMetadata], thumbnails: [UInt32: Data]
  ) {
    self.info = info
    self.items = items
    self.thumbnails = thumbnails
  }

  func openAndLoadCatalog(
    cancellation: PhotoRepairCancellation,
    onStatus: @escaping @Sendable (String) -> Void
  ) async throws -> [AppleMediaItemMetadata] {
    items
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
    throw CancellationError()
  }

  func close() async {}
}

private final class ScreenshotAppleMonitor: USBMonitoring, AppleMediaSessionProvider,
  @unchecked Sendable
{
  var onChange: ((Set<UInt64>) -> Void)?
  let info: AppleMediaDeviceInfo
  let items: [AppleMediaItemMetadata]
  let thumbnails: [UInt32: Data]
  var devices: Set<UInt64> { [info.token] }
  var choices: [USBDeviceChoice] { [info.toChoice()] }

  init(
    info: AppleMediaDeviceInfo, items: [AppleMediaItemMetadata], thumbnails: [UInt32: Data]
  ) {
    self.info = info
    self.items = items
    self.thumbnails = thumbnails
  }

  func start() throws { onChange?(devices) }
  func stop() {}
  func allDiscoveredDevices() -> [AppleMediaDeviceInfo] { [info] }
  func deviceInfo(forUUID uuid: String) -> AppleMediaDeviceInfo? {
    uuid == info.uuid ? info : nil
  }
  func makeSession(forUUID uuid: String) -> (any AppleMediaDeviceSession)? {
    uuid == info.uuid
      ? ScreenshotAppleSession(info: info, items: items, thumbnails: thumbnails) : nil
  }
}

/// Opt-in screenshot generator for README documentation.
/// Only executes when `FERRY_GENERATE_README_SCREENSHOTS` points to an output
/// directory; skipped during normal `./scripts/test.sh` runs.
/// Uses 100% synthetic data and never exposes host usernames, real phones, or user photos.
@MainActor
final class ReadmeScreenshotGeneratorTests: XCTestCase {
  func testGenerateReadmeScreenshots() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["FERRY_GENERATE_README_SCREENSHOTS"],
      !outPath.isEmpty
    else {
      throw XCTSkip("Set FERRY_GENERATE_README_SCREENSHOTS=/path/to/dir to render README images")
    }
    defer {
      L10n.resetRuntimeLanguage()
      NSApp.appearance = nil
    }

    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    let infoPlistURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Resources/Info.plist")
    let plistData = try Data(contentsOf: infoPlistURL)
    let plist =
      (try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
      ?? [:]
    let version = plist["CFBundleShortVersionString"] as? String ?? "0.1.0"

    let fixtureMP4 = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("engine/internal/device/fixtures/demo.mp4")
    let mp4Data = try Data(contentsOf: fixtureMP4)

    // Create a clean synthetic local folder under /tmp/TravelPhotos2026 (zero username in path!).
    let motionFolder = URL(fileURLWithPath: "/tmp/TravelPhotos2026", isDirectory: true)
    try? FileManager.default.removeItem(at: motionFolder)
    try FileManager.default.createDirectory(at: motionFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: motionFolder) }
    try buildSyntheticMotionFolder(at: motionFolder, mp4Data: mp4Data)

    _ = NSApplication.shared

    for (prefix, lang) in [("zh", AppLanguage.simplifiedChinese), ("en", AppLanguage.english)] {
      L10n.setLanguage(lang)

      // 1) Hero: Android MTP File Browser (List View, Light)
      try await captureAndroidBrowser(
        outDir: outDir, filename: "\(prefix)-browser.jpg", language: lang, version: version)

      // 2) Tile 1: iPhone Live Photo Library (Preview Grid View, Light)
      try await captureIOSLiveGrid(
        outDir: outDir, filename: "\(prefix)-ios-live.jpg", language: lang, version: version)

      // 3) Tile 2: Local Tools Home (7 cards, Light)
      try await captureLocalToolsHome(
        outDir: outDir, filename: "\(prefix)-tools.jpg", language: lang, version: version)

      // 4) Tile 3: Motion Photo Local Tool (scanned results, Light)
      try await captureMotionPhotoTool(
        outDir: outDir, filename: "\(prefix)-motion-tool.jpg", language: lang, version: version,
        folder: motionFolder)

      // 5) Tile 4: Embedded Settings & Theme Preview Stage (Dark Mode)
      try await captureSettingsDark(
        outDir: outDir, filename: "\(prefix)-settings-dark.jpg", language: lang, version: version)
    }
  }

  // MARK: - Scene Builders

  private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suite = "ferry.readme.shots.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (defaults, suite)
  }

  private func captureAndroidBrowser(
    outDir: URL, filename: String, language: AppLanguage, version: String
  ) async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let monitor = ScreenshotStubMonitor()
    let target = try XCTUnwrap(
      USBDeviceTarget(
        locationID: 0x0114_0000, vendorID: 0x2717, productID: 0xFF40, serialNumber: "DEMO14"))
    monitor.choices = [USBDeviceChoice(id: 1, name: "Xiaomi 14", target: target)]
    monitor.devices = [1]

    let model = AppModel(
      runner: ScreenshotStubRunner(), usbMonitor: monitor, preferences: defaults,
      destinationIsAvailable: { _ in true }, appVersion: version)
    defer { model.shutdown() }
    model.setLanguage(language)
    model.setAppearance(.light)
    model.setDestination(URL(fileURLWithPath: "/Volumes/Photos/2026", isDirectory: true))
    model.setViewMode(.list)
    model.usbDevices = monitor.choices
    model.selectedUSBDeviceID = 1
    model.deviceName = "Xiaomi 14"
    model.deviceKey = "android-demo"
    model.storages = [
      DeviceStorage(
        id: 65537,
        name: language == .english ? "Internal Storage" : "内部共享存储空间",
        capacity: 256_000_000_000, free: 112_000_000_000)
    ]
    model.storageID = 65537
    model.folders = [
      FolderLocation(id: 1, name: "DCIM"),
      FolderLocation(id: 2, name: "Camera"),
    ]
    model.frequentDirectories = [
      FrequentDirectory(
        deviceID: "android-demo", storageID: 65537,
        storageName: language == .english ? "Internal Storage" : "内部共享存储空间",
        components: ["DCIM", "Camera"], visits: 12,
        lastVisited: Date(timeIntervalSince1970: 1_798_436_000)),
      FrequentDirectory(
        deviceID: "android-demo", storageID: 65537,
        storageName: language == .english ? "Internal Storage" : "内部共享存储空间",
        components: ["Pictures", "Screenshots"], visits: 5,
        lastVisited: Date(timeIntervalSince1970: 1_798_336_000)),
    ]
    model.entries = [
      RemoteEntry(
        id: 100, storageID: 65537, name: "Raw", isDirectory: true, size: 0, modified: 1_798_236_000),
      RemoteEntry(
        id: 101, storageID: 65537, name: "MVIMG_20261224_174210.jpg", isDirectory: false,
        size: 8_420_310, modified: 1_798_105_330),
      RemoteEntry(
        id: 102, storageID: 65537, name: "MVIMG_20261225_091544.jpg", isDirectory: false,
        size: 7_915_200, modified: 1_798_161_344),
      RemoteEntry(
        id: 103, storageID: 65537, name: "IMG_20261225_162809.jpg", isDirectory: false,
        size: 4_612_800, modified: 1_798_187_289),
      RemoteEntry(
        id: 104, storageID: 65537, name: "IMG_20261226_110532.jpg", isDirectory: false,
        size: 5_104_900, modified: 1_798_254_332),
      RemoteEntry(
        id: 105, storageID: 65537, name: "VID_20261226_192218.mp4", isDirectory: false,
        size: 142_680_000, modified: 1_798_284_138),
      RemoteEntry(
        id: 106, storageID: 65537, name: "IMG_20261227_083011.jpg", isDirectory: false,
        size: 3_980_420, modified: 1_798_331_411),
      RemoteEntry(
        id: 107, storageID: 65537, name: "VID_20261227_201405.mp4", isDirectory: false,
        size: 98_420_000, modified: 1_798_373_645),
      RemoteEntry(
        id: 108, storageID: 65537, name: "IMG_20261228_141029.jpg", isDirectory: false,
        size: 4_290_100, modified: 1_798_438_229),
      RemoteEntry(
        id: 109, storageID: 65537, name: "IMG_20261228_165502.jpg", isDirectory: false,
        size: 5_840_750, modified: 1_798_448_102),
    ]
    model.selection = [101, 102, 105]
    model.setLocalizedStatus {
      language == .english
        ? "Connected to Xiaomi 14 · 10 items"
        : "已连接 Xiaomi 14 · 共 10 项"
    }
    model.selectPage(.browser)

    try await renderWindowJPEG(
      ContentView(model: model).environment(\.locale, model.activeLocale),
      appearance: .aqua, width: 1120, height: 780,
      expectedTableRows: 10,
      to: outDir.appendingPathComponent(filename))
  }

  private func captureIOSLiveGrid(
    outDir: URL, filename: String, language: AppLanguage, version: String
  ) async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let info = AppleMediaDeviceInfo(
      uuid: "IPHONE-README-1", name: "iPhone 16 Pro", productID: 0x12A8, locationID: 0x0110_0000,
      serialNumber: "SN-README")

    // Generate pleasant minimalist synthetic photography cards (landscape & portrait).
    let specs: [(UInt32, String, Int64, Bool, Int, Int, (CGFloat, CGFloat, CGFloat), (CGFloat, CGFloat, CGFloat))] = [
      (1, "IMG_2041.HEIC", 3_120_000, true, 320, 240, (0.95, 0.56, 0.36), (0.28, 0.25, 0.48)),
      (2, "IMG_2042.HEIC", 2_890_000, true, 240, 320, (0.16, 0.58, 0.62), (0.09, 0.24, 0.36)),
      (3, "IMG_2043.HEIC", 2_450_000, false, 320, 240, (0.86, 0.78, 0.64), (0.48, 0.56, 0.46)),
      (4, "IMG_2044.HEIC", 3_410_000, true, 320, 240, (0.24, 0.44, 0.78), (0.68, 0.80, 0.94)),
      (5, "IMG_2045.MOV", 24_800_000, false, 320, 200, (0.18, 0.22, 0.28), (0.42, 0.48, 0.54)),
      (6, "IMG_2046.HEIC", 2_980_000, true, 240, 320, (0.92, 0.68, 0.50), (0.62, 0.34, 0.42)),
      (7, "IMG_2047.JPG", 1_940_000, false, 320, 240, (0.34, 0.64, 0.48), (0.14, 0.32, 0.26)),
      (8, "IMG_2048.HEIC", 3_250_000, true, 320, 240, (0.52, 0.42, 0.72), (0.94, 0.64, 0.54)),
      (9, "IMG_2049.HEIC", 2_760_000, false, 240, 320, (0.28, 0.52, 0.68), (0.76, 0.84, 0.88)),
      (10, "IMG_2050.HEIC", 3_540_000, true, 320, 240, (0.88, 0.52, 0.44), (0.22, 0.30, 0.46)),
    ]

    var items: [AppleMediaItemMetadata] = []
    var thumbs: [UInt32: Data] = [:]
    for (idx, spec) in specs.enumerated() {
      let companion: AppleMediaCompanionVideo? =
        spec.3
        ? AppleMediaCompanionVideo(
          id: 100 + spec.0, name: (spec.1 as NSString).deletingPathExtension + ".MOV",
          size: 2_350_000, modified: 1_798_336_000 + Int64(idx * 3600))
        : nil
      items.append(
        AppleMediaItemMetadata(
          id: spec.0, identifier: "id-\(spec.0)", name: spec.1, size: spec.2,
          modified: 1_798_336_000 + Int64(idx * 3600), companionVideo: companion))
      thumbs[spec.0] = try makeScenicThumbnailJPEG(
        width: spec.4, height: spec.5, topColor: spec.6, bottomColor: spec.7, seed: Int(spec.0))
    }

    let monitor = ScreenshotAppleMonitor(info: info, items: items, thumbnails: thumbs)
    let appleRunner = AppleMediaEngineRunner(provider: monitor, preferences: defaults)
    let compositeRunner = CompositeEngineRunner(
      android: ScreenshotStubRunner(), apple: appleRunner)
    let source = HybridDeviceSource(runner: compositeRunner, usbMonitor: monitor)

    let model = AppModel(
      preferences: defaults, destinationIsAvailable: { _ in true }, deviceSource: source,
      appVersion: version)
    defer { model.shutdown() }
    model.setLanguage(language)
    model.setAppearance(.light)
    model.setDestination(URL(fileURLWithPath: "/Volumes/Photos/iPhone", isDirectory: true))
    model.setViewMode(.preview)
    model.startUSBMonitoring()
    model.connect()

    let deadline = Date().addingTimeInterval(3)
    while (model.busy || model.entries.isEmpty) && Date() < deadline {
      try await Task.sleep(nanoseconds: 25_000_000)
    }
    model.selection = [1, 2]
    model.media.setThumbnailDemand(model.visibleEntries)
    let thumbDeadline = Date().addingTimeInterval(4)
    while model.visibleEntries.contains(where: { model.media.thumbnail(for: $0) == nil })
      && Date() < thumbDeadline
    {
      try await Task.sleep(nanoseconds: 30_000_000)
    }
    try await Task.sleep(nanoseconds: 100_000_000)

    try await renderWindowJPEG(
      ContentView(model: model).environment(\.locale, model.activeLocale),
      appearance: .aqua, width: 1120, height: 780,
      to: outDir.appendingPathComponent(filename))
  }

  private func captureLocalToolsHome(
    outDir: URL, filename: String, language: AppLanguage, version: String
  ) async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = AppModel(
      runner: ScreenshotStubRunner(), usbMonitor: ScreenshotStubMonitor(), preferences: defaults,
      destinationIsAvailable: { _ in true }, appVersion: version)
    defer { model.shutdown() }
    model.setLanguage(language)
    model.setAppearance(.light)
    model.selectPage(.tools)
    model.selectLocalTool(nil)

    try await renderWindowJPEG(
      ContentView(model: model).environment(\.locale, model.activeLocale),
      appearance: .aqua, width: 1120, height: 780,
      to: outDir.appendingPathComponent(filename))
  }

  private func captureMotionPhotoTool(
    outDir: URL, filename: String, language: AppLanguage, version: String, folder: URL
  ) async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = AppModel(
      runner: ScreenshotStubRunner(), usbMonitor: ScreenshotStubMonitor(), preferences: defaults,
      destinationIsAvailable: { _ in true }, appVersion: version)
    defer { model.shutdown() }
    model.setLanguage(language)
    model.setAppearance(.light)
    model.selectPage(.tools)
    model.selectLocalTool(.motionPhotos)
    model.motionPhotos.selectFolder(folder)

    let deadline = Date().addingTimeInterval(3)
    while model.motionPhotos.isBusy && Date() < deadline {
      try await Task.sleep(nanoseconds: 25_000_000)
    }

    try await renderWindowJPEG(
      ContentView(model: model).environment(\.locale, model.activeLocale),
      appearance: .aqua, width: 1120, height: 780,
      to: outDir.appendingPathComponent(filename))
  }

  private func captureSettingsDark(
    outDir: URL, filename: String, language: AppLanguage, version: String
  ) async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let model = AppModel(
      runner: ScreenshotStubRunner(), usbMonitor: ScreenshotStubMonitor(), preferences: defaults,
      destinationIsAvailable: { _ in true }, appVersion: version)
    defer { model.shutdown() }
    model.setLanguage(language)
    model.setAppearance(.dark)
    model.selectPage(.settings)

    try await renderWindowJPEG(
      ContentView(model: model).environment(\.locale, model.activeLocale),
      appearance: .darkAqua, width: 1120, height: 780,
      to: outDir.appendingPathComponent(filename))
  }

  // MARK: - Rendering & Synthetic Media Helpers

  private func findTable(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView { return table }
    for subview in view.subviews {
      if let found = findTable(in: subview) { return found }
    }
    return nil
  }

  private func renderWindowJPEG<V: View>(
    _ view: V, appearance: NSAppearance.Name, width: CGFloat, height: CGFloat,
    expectedTableRows: Int? = nil, to url: URL
  ) async throws {
    let resolved = NSAppearance(named: appearance)
    let previous = NSApp.appearance
    NSApp.appearance = resolved
    defer { NSApp.appearance = previous }

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = resolved

    let host = NSHostingView(rootView: view)
    window.contentView = host
    defer {
      window.contentView = nil
      window.close()
    }
    window.makeKey()
    host.layoutSubtreeIfNeeded()

    if let expectedTableRows {
      let deadline = Date().addingTimeInterval(3)
      while Date() < deadline {
        host.layoutSubtreeIfNeeded()
        if let table = findTable(in: host),
          table.numberOfRows == expectedTableRows,
          table.bounds.height > 100
        {
          break
        }
        try await Task.sleep(nanoseconds: 20_000_000)
      }
      try await Task.sleep(nanoseconds: 100_000_000)
      host.layoutSubtreeIfNeeded()
    } else {
      try await Task.sleep(nanoseconds: 60_000_000)
      host.layoutSubtreeIfNeeded()
    }
    window.displayIfNeeded()

    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let jpegData = try XCTUnwrap(
      bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.90]))
    try jpegData.write(to: url, options: .atomic)
  }

  private func makeScenicThumbnailJPEG(
    width: Int, height: Int,
    topColor: (CGFloat, CGFloat, CGFloat),
    bottomColor: (CGFloat, CGFloat, CGFloat),
    seed: Int
  ) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))

    // Smooth sky gradient
    let colors = [
      CGColor(red: topColor.0, green: topColor.1, blue: topColor.2, alpha: 1),
      CGColor(red: bottomColor.0, green: bottomColor.1, blue: bottomColor.2, alpha: 1),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
      ctx.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: 0, y: 0), options: [])
    }

    // Minimalist sun / moon orb
    let sunX = CGFloat(width) * (0.25 + CGFloat(seed % 5) * 0.12)
    let sunY = CGFloat(height) * 0.68
    let sunR = min(CGFloat(width), CGFloat(height)) * 0.13
    ctx.setFillColor(red: 1, green: 0.96, blue: 0.88, alpha: 0.82)
    ctx.fillEllipse(in: CGRect(x: sunX - sunR, y: sunY - sunR, width: sunR * 2, height: sunR * 2))

    // Layered minimalist mountain silhouettes
    ctx.setFillColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.32)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 0, y: 0))
    ctx.addLine(to: CGPoint(x: 0, y: CGFloat(height) * 0.34))
    ctx.addLine(to: CGPoint(x: CGFloat(width) * 0.32, y: CGFloat(height) * 0.52))
    ctx.addLine(to: CGPoint(x: CGFloat(width) * 0.66, y: CGFloat(height) * 0.36))
    ctx.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(height) * 0.48))
    ctx.addLine(to: CGPoint(x: CGFloat(width), y: 0))
    ctx.closePath()
    ctx.fillPath()

    ctx.setFillColor(red: 0.05, green: 0.07, blue: 0.10, alpha: 0.48)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 0, y: 0))
    ctx.addLine(to: CGPoint(x: 0, y: CGFloat(height) * 0.22))
    ctx.addLine(to: CGPoint(x: CGFloat(width) * 0.48, y: CGFloat(height) * 0.34))
    ctx.addLine(to: CGPoint(x: CGFloat(width) * 0.82, y: CGFloat(height) * 0.24))
    ctx.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(height) * 0.30))
    ctx.addLine(to: CGPoint(x: CGFloat(width), y: 0))
    ctx.closePath()
    ctx.fillPath()

    let image = try XCTUnwrap(ctx.makeImage())
    let raw = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(raw, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return raw as Data
  }

  private func buildSyntheticMotionFolder(at root: URL, mp4Data: Data) throws {
    let baseJPEG = try makeScenicThumbnailJPEG(
      width: 64, height: 48, topColor: (0.2, 0.5, 0.7), bottomColor: (0.1, 0.2, 0.3), seed: 1)

    // 2 Motion Photo V2 (Xiaomi HyperOS style) + 1 MicroVideo V1
    for (idx, name) in [
      "MVIMG_20261224_174210.jpg",
      "MVIMG_20261225_091544.jpg",
      "MVIMG_20261227_183012.jpg",
    ].enumerated() {
      let xmp: String
      if idx < 2 {
        xmp = """
          <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description Camera:MotionPhoto="1" Camera:MotionPhotoVersion="1">
                <Container:Directory>
                  <rdf:Seq>
                    <rdf:li rdf:parseType="Resource"><Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary"/></rdf:li>
                    <rdf:li rdf:parseType="Resource"><Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" Item:Length="\(mp4Data.count)"/></rdf:li>
                  </rdf:Seq>
                </Container:Directory>
              </rdf:Description>
            </rdf:RDF>
          </x:xmpmeta>
          """
      } else {
        xmp = """
          <x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description GCamera:MicroVideo="1" GCamera:MicroVideoOffset="\(mp4Data.count)"/>
            </rdf:RDF>
          </x:xmpmeta>
          """
      }
      var payload = Data("http://ns.adobe.com/xap/1.0/\0".utf8)
      payload.append(Data(xmp.utf8))
      let segLen = payload.count + 2
      var out = Data()
      out.append(baseJPEG.prefix(2))
      out.append(contentsOf: [0xFF, 0xE1, UInt8((segLen >> 8) & 0xFF), UInt8(segLen & 0xFF)])
      out.append(payload)
      out.append(baseJPEG.dropFirst(2))
      out.append(mp4Data)
      try out.write(to: root.appendingPathComponent(name))
    }

    // 2 already-paired iOS Live Photos so the scan summary shows both counts realistically.
    for name in ["IMG_2041", "IMG_2042"] {
      try baseJPEG.write(to: root.appendingPathComponent("\(name).HEIC"))
      try mp4Data.write(to: root.appendingPathComponent("\(name).MOV"))
    }
    try baseJPEG.write(to: root.appendingPathComponent("IMG_2043.JPG"))
  }
}
