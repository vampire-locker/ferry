import AppKit
import FerryCore
import Foundation
import SwiftUI
import XCTest

@testable import FerryApp

private final class SelectionEngine: EngineRunning, @unchecked Sendable {
  private let callsLock = NSRecursiveLock()
  @ThreadSafeTestValue var requests: [EngineRequest] = []
  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    callsLock.lock()
    defer { callsLock.unlock() }
    requests.append(request)
    return AsyncThrowingStream { continuation in
      continuation.yield(
        try! JSONDecoder().decode(
          EngineEvent.self,
          from: Data("{\"type\":\"completed\"}".utf8)))
      continuation.finish()
    }
  }
  func cancel() {}
  func shutdown() {}
}

@MainActor
final class BrowserSettingsTests: XCTestCase {
  func testVideoArchiveDefaultsOffPersistsAndFreezesIndependentlyAtEnqueue() throws {
    let domain = "ferry-video-archive-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    XCTAssertFalse(model.archiveVideosByMonth)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    model.setArchiveVideosByMonth(true)
    model.download()
    XCTAssertEqual(
      model.downloadQueue.tasks.map { $0.request.archiveVideosByMonth }, [false, true])
    XCTAssertFalse(model.downloadQueue.tasks[1].request.archivePhotosByMonth)
    XCTAssertFalse(model.downloadQueue.tasks[1].request.usePhotoCreationDate)
    let reopened = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { reopened.shutdown() }
    XCTAssertTrue(reopened.archiveVideosByMonth)
    XCTAssertFalse(reopened.archivePhotosByMonth)
    XCTAssertFalse(reopened.usePhotoCreationDate)
    model.setArchiveVideosByMonth(false)
    model.setArchivePhotosByMonth(true)
    XCTAssertTrue(model.downloadQueue.tasks[1].request.archiveVideosByMonth)
    XCTAssertFalse(model.downloadQueue.tasks[1].request.archivePhotosByMonth)
  }
  func testSaveLocationDefaultsToDownloadsAndRemembersConfirmedChoice() throws {
    let domain = "ferry-save-location-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(runner: SelectionEngine(), preferences: preferences)
    defer { model.shutdown() }
    XCTAssertEqual(model.destination, DownloadDestination.defaultURL)
    XCTAssertNil(preferences.object(forKey: DownloadDestination.preferenceKey))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-destination-\(UUID().uuidString)/照片 备份", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
    model.setDestination(directory)
    XCTAssertEqual(preferences.string(forKey: DownloadDestination.preferenceKey), directory.path)
    let reopened = AppModel(runner: SelectionEngine(), preferences: preferences)
    defer { reopened.shutdown() }
    XCTAssertEqual(reopened.destination.path, directory.path)
    reopened.setDestination(URL(string: "https://example.com/photos")!)
    XCTAssertEqual(reopened.destination.path, directory.path)
    XCTAssertEqual(preferences.string(forKey: DownloadDestination.preferenceKey), directory.path)
  }

  func testSaveLocationLabelShowsTheFullDirectoryPath() throws {
    let url = URL(
      fileURLWithPath: "/Volumes/wxx_4T/家庭相册备份/2026/11月/已经整理过的照片", isDirectory: true)
    let label = DownloadDestination.saveLocationLabel(url)
    XCTAssertEqual(label, L10n.text("保存到 \(url.path)"))
    XCTAssertNotEqual(label, L10n.text("保存到 \(url.lastPathComponent)"))
    let domain = "ferry-save-location-label-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    model.setDestination(url)
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 640), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: BrowserPageView(model: model))
    window.contentView = host
    defer {
      window.contentView = nil
      window.close()
    }
    host.layoutSubtreeIfNeeded()
    let texts = accessibilityTexts(in: host)
    XCTAssertTrue(
      texts.contains(where: { $0.contains(url.path) && !$0.contains("…") }),
      "Download bar must wrap the full folder path, got \(texts)")
    let pathFrame = try XCTUnwrap(
      pathFrames(in: host, containing: url.path).min { $0.width * $0.height < $1.width * $1.height },
      "Download bar must expose the full path as its own text field")
    XCTAssertTrue(host.bounds.contains(pathFrame), "Path frame \(pathFrame) leaves the page")
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let runs = buttonRuns(in: bitmap, host: host, beside: pathFrame)
    XCTAssertGreaterThanOrEqual(
      runs.count, 2,
      "Download bar must keep the folder picker and download buttons visible, runs \(runs)")
    XCTAssertTrue(runs.allSatisfy { $0 >= 40 }, "Download buttons must keep their width, runs \(runs)")
  }

  func testUnavailableSavedLocationIsRetainedAndRecoversWithoutRedirecting() throws {
    let domain = "ferry-missing-save-location-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-missing-destination-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("backup", isDirectory: true)
    preferences.set(directory.path, forKey: DownloadDestination.preferenceKey)
    let engine = SelectionEngine()
    let model = AppModel(runner: engine, preferences: preferences)
    defer { model.shutdown() }
    XCTAssertEqual(model.destination.path, directory.path)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    XCTAssertTrue(model.downloadQueue.tasks.isEmpty)
    XCTAssertTrue(engine.requests.isEmpty, "An unavailable folder must not initialize the engine")
    XCTAssertTrue(try XCTUnwrap(model.error).contains(directory.path))
    XCTAssertNil(model.enqueueFeedback)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    XCTAssertEqual(preferences.string(forKey: DownloadDestination.preferenceKey), directory.path)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    model.download()
    XCTAssertEqual(model.downloadQueue.tasks.count, 1)
    XCTAssertEqual(model.downloadQueue.tasks.first?.request.destination, directory.path)
    XCTAssertNil(model.error)
  }

  func testDestinationAvailabilityRejectsFilesMissingDirectoriesAndDeniedWrites() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-check-destination-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("file.txt")
    try Data("fixture".utf8).write(to: file)
    XCTAssertTrue(DownloadDestination.isAvailable(root))
    XCTAssertFalse(DownloadDestination.isAvailable(file))
    XCTAssertFalse(DownloadDestination.isAvailable(root.appendingPathComponent("missing")))
    let domain = "ferry-readonly-save-location-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let engine = SelectionEngine()
    // Simulate denied write access without relying on the test user's privileges.
    let model = AppModel(
      runner: engine, preferences: preferences, destinationIsAvailable: { _ in false })
    defer { model.shutdown() }
    model.setDestination(root)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    XCTAssertNotNil(model.error)
    XCTAssertTrue(model.downloadQueue.tasks.isEmpty)
    XCTAssertTrue(engine.requests.isEmpty)
    XCTAssertEqual(model.destination.path, root.path)
  }

  func testMalformedSaveLocationPreferencesUseInitialDefault() {
    let domain = "ferry-invalid-save-location-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    for value: Any in ["", "relative/path", "https://example.com/photos", "/bad\0path", 42, Data()]
    {
      preferences.set(value, forKey: DownloadDestination.preferenceKey)
      XCTAssertEqual(DownloadDestination.restore(from: preferences), DownloadDestination.defaultURL)
    }
  }

  func testMonthArchiveDefaultsOffPersistsAndIsIndependentAtEnqueue() throws {
    let domain = "ferry-month-archive-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    XCTAssertFalse(model.archivePhotosByMonth)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    model.setArchivePhotosByMonth(true)
    model.download()
    XCTAssertEqual(
      model.downloadQueue.tasks.map { $0.request.archivePhotosByMonth }, [false, true])
    XCTAssertFalse(model.downloadQueue.tasks[1].request.usePhotoCreationDate)
    let reopened = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { reopened.shutdown() }
    XCTAssertTrue(reopened.archivePhotosByMonth)
    XCTAssertFalse(reopened.usePhotoCreationDate)
    model.setArchivePhotosByMonth(false)
    model.setUsePhotoCreationDate(true)
    XCTAssertTrue(model.downloadQueue.tasks[1].request.archivePhotosByMonth)
    XCTAssertFalse(model.downloadQueue.tasks[1].request.usePhotoCreationDate)
  }

  func testPhotoCreationDateDefaultsOffPersistsAndIsFrozenAtEnqueue() throws {
    let domain = "ferry-photo-date-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    XCTAssertFalse(model.usePhotoCreationDate)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    model.setUsePhotoCreationDate(true)
    model.download()
    XCTAssertEqual(
      model.downloadQueue.tasks.map { $0.request.usePhotoCreationDate }, [false, true])
    let reopened = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { reopened.shutdown() }
    XCTAssertTrue(reopened.usePhotoCreationDate)
    model.setUsePhotoCreationDate(false)
    XCTAssertTrue(model.downloadQueue.tasks[1].request.usePhotoCreationDate)
  }

  func testDownloadFolderPreferenceDefaultsToDirectAndPersists() async throws {
    let domain = "ferry-save-layout-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let engine = SelectionEngine()
    let model = AppModel(
      runner: engine, preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    XCTAssertFalse(model.createDownloadFolder)
    model.entries = try entries()
    model.storageID = 1
    model.selection = [4]
    model.download()
    model.setCreateDownloadFolder(true)
    XCTAssertEqual(model.downloadQueue.tasks.first?.request.downloadLayout, "direct")
    XCTAssertNotNil(model.downloadQueue.tasks.first?.request.reportDirectory)
    let reopened = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { reopened.shutdown() }
    XCTAssertTrue(reopened.createDownloadFolder)
    reopened.entries = try entries()
    reopened.storageID = 1
    reopened.selection = [4]
    reopened.download()
    XCTAssertEqual(reopened.downloadQueue.tasks.first?.request.downloadLayout, "folder")
  }

  private func entries() throws -> [RemoteEntry] {
    try JSONDecoder().decode(
      [RemoteEntry].self,
      from: Data(
        """
        [{"id":1,"storageID":1,"name":".cache","isDirectory":true,"size":0,"modified":0},
         {"id":2,"storageID":1,"name":".nomedia","isDirectory":false,"size":0,"modified":0},
         {"id":3,"storageID":1,"name":"Camera","isDirectory":true,"size":0,"modified":0},
         {"id":4,"storageID":1,"name":"照片.jpg","isDirectory":false,"size":20,"modified":0}]
        """.utf8))
  }

  func testDefaultHiddenAndPersistedPreference() throws {
    let domain = "ferry-settings-test-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let first = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    first.entries = try entries()
    XCTAssertFalse(first.showHiddenFiles)
    XCTAssertEqual(first.visibleEntries.map(\.id), [3, 4])
    XCTAssertEqual(first.hiddenEntryCount, 2)
    first.setShowHiddenFiles(true)
    XCTAssertEqual(first.visibleEntries.count, 4)
    let reopened = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    reopened.entries = try entries()
    XCTAssertTrue(reopened.showHiddenFiles)
    XCTAssertEqual(reopened.visibleEntries.count, 4)
    reopened.setShowHiddenFiles(false)
    XCTAssertEqual(reopened.visibleEntries.map(\.id), [3, 4])
    first.shutdown()
    reopened.shutdown()
  }

  func testHiddenAndFilteredSelectionsCannotReachBackup() async throws {
    let domain = "ferry-selection-test-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let engine = SelectionEngine()
    let model = AppModel(
      runner: engine, preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    model.entries = try entries()
    model.storageID = 1
    model.selectAllVisible()
    XCTAssertEqual(model.selection, [3, 4])
    model.setShowHiddenFiles(true)
    model.selectAllVisible()
    XCTAssertEqual(model.selection, [1, 2, 3, 4])
    model.setShowHiddenFiles(false)
    XCTAssertEqual(model.selection, [3, 4])
    model.query = "照片"
    XCTAssertEqual(model.selection, [4])
    model.setSelected(1, selected: true)
    XCTAssertEqual(model.selection, [4])
    model.download()
    try await Task.sleep(nanoseconds: 50_000_000)
    XCTAssertEqual(engine.requests.last?.objectIDs, [4])
    XCTAssertEqual(engine.requests.last?.operation, "download")
    XCTAssertEqual(engine.requests.last?.showHiddenFiles, false)
    model.clearSelection()
    XCTAssertTrue(model.selection.isEmpty)
  }

  func testFolderDownloadUsesCurrentHiddenFilesSetting() async throws {
    for enabled in [false, true] {
      let domain = "ferry-download-settings-test-\(UUID().uuidString)"
      let preferences = UserDefaults(suiteName: domain)!
      defer { preferences.removePersistentDomain(forName: domain) }
      let engine = SelectionEngine()
      let model = AppModel(
        runner: engine, preferences: preferences, destinationIsAvailable: { _ in true })
      defer { model.shutdown() }
      model.entries = try entries()
      model.storageID = 1
      model.setShowHiddenFiles(enabled)
      model.query = "Camera"
      model.selectAllVisible()
      model.download()
      try await Task.sleep(nanoseconds: 50_000_000)
      XCTAssertEqual(engine.requests.last?.objectIDs, [3])
      XCTAssertEqual(engine.requests.last?.showHiddenFiles, enabled)
    }
  }

  func testCheckboxesSelectFilesAndFoldersAndBusyStateIsProtected() throws {
    let domain = "ferry-checkbox-test-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: SelectionEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    model.entries = try entries()
    model.setSelected(3, selected: true)
    model.setSelected(4, selected: true)
    XCTAssertEqual(model.selection, [3, 4])
    XCTAssertEqual(model.selectedEntries.count, 2)
    model.setSelected(3, selected: false)
    XCTAssertEqual(model.selection, [4])
    model.busy = true
    model.setShowHiddenFiles(true)
    model.setSelected(3, selected: true)
    model.clearSelection()
    XCTAssertFalse(model.showHiddenFiles)
    XCTAssertEqual(model.selection, [4])
    model.busy = false
    model.entries = []
    XCTAssertTrue(model.selection.isEmpty)
  }

  private func accessibilityTexts(in view: NSView) -> [String] {
    var texts: [String] = []
    func visit(_ view: NSView) {
      if let field = view as? NSTextField, !field.stringValue.isEmpty {
        texts.append(field.stringValue)
      }
      if let label = view.accessibilityLabel(), !label.isEmpty { texts.append(label) }
      if let value = view.accessibilityValue() as? String, !value.isEmpty { texts.append(value) }
      for child in view.subviews { visit(child) }
    }
    visit(view)
    return texts
  }

  private func buttonRuns(in bitmap: NSBitmapImageRep, host: NSView, beside pathFrame: CGRect)
    -> [CGFloat]
  {
    let scaleX = CGFloat(bitmap.pixelsWide) / host.bounds.width
    let scaleY = CGFloat(bitmap.pixelsHigh) / host.bounds.height
    func color(at point: CGPoint, flipped: Bool) -> NSColor? {
      let x = min(bitmap.pixelsWide - 1, max(0, Int((point.x * scaleX).rounded())))
      let yFromBottom = min(bitmap.pixelsHigh - 1, max(0, Int((point.y * scaleY).rounded())))
      let y = flipped ? bitmap.pixelsHigh - 1 - yFromBottom : yFromBottom
      return bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
    }
    func distance(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
      let red = lhs.redComponent - rhs.redComponent
      let green = lhs.greenComponent - rhs.greenComponent
      let blue = lhs.blueComponent - rhs.blueComponent
      return (red * red + green * green + blue * blue).squareRoot()
    }
    let background = color(at: CGPoint(x: 8, y: 8), flipped: false) ?? .windowBackgroundColor
    func contrast(flipped: Bool) -> Int {
      var hits = 0
      var x = pathFrame.minX + 4
      while x < pathFrame.maxX - 4 {
        if let sample = color(at: CGPoint(x: x, y: pathFrame.midY), flipped: flipped),
          distance(sample, background) > 0.25
        {
          hits += 1
        }
        x += 2
      }
      return hits
    }
    let flipped = contrast(flipped: true) > contrast(flipped: false)
    var runs: [CGFloat] = []
    var runStart: CGFloat?
    var x = pathFrame.maxX + 8
    let end = host.bounds.width - 2
    func closeRun(at x: CGFloat) {
      if let start = runStart, x - start >= 40 { runs.append(x - start) }
      runStart = nil
    }
    while x < end {
      let isContent = color(at: CGPoint(x: x, y: pathFrame.midY), flipped: flipped).map {
        distance($0, background) > 0.25
      } ?? false
      if isContent {
        if runStart == nil { runStart = x }
      } else if runStart != nil {
        closeRun(at: x)
      }
      x += 1
    }
    closeRun(at: end)
    return runs
  }

  private func pathFrames(in host: NSView, containing path: String) -> [CGRect] {
    var frames: [CGRect] = []
    func visit(_ view: NSView) {
      if let field = view as? NSTextField, field.stringValue.contains(path),
        !field.stringValue.contains("…")
      {
        frames.append(view.convert(view.bounds, to: host))
      }
      for child in view.subviews { visit(child) }
    }
    visit(host)
    return frames
  }
}
