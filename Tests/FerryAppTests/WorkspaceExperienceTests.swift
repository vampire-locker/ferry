import AppKit
import FerryCore
import Foundation
import SwiftUI
import XCTest

@testable import FerryApp

private final class WorkspaceStubEngine: EngineRunning, @unchecked Sendable {
  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func cancel() {}
  func shutdown() {}
}

@MainActor
final class WorkspaceExperienceTests: XCTestCase {
  func testSidebarCollapsePersistsAndToggles() {
    let domain = "ferry-sidebar-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(runner: WorkspaceStubEngine(), preferences: preferences)
    defer { model.shutdown() }

    XCTAssertFalse(model.sidebarCollapsed)
    model.toggleSidebar()
    XCTAssertTrue(model.sidebarCollapsed)
    XCTAssertTrue(preferences.bool(forKey: AppModel.sidebarCollapsedKey))

    let reopened = AppModel(runner: WorkspaceStubEngine(), preferences: preferences)
    defer { reopened.shutdown() }
    XCTAssertTrue(reopened.sidebarCollapsed)
    reopened.setSidebarCollapsed(false)
    XCTAssertFalse(reopened.sidebarCollapsed)
  }

  func testRuntimeLanguageSwitchUpdatesStateAndBlocksWhileBusy() {
    defer { L10n.resetRuntimeLanguage() }
    let domain = "ferry-lang-hot-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(runner: WorkspaceStubEngine(), preferences: preferences)
    defer { model.shutdown() }

    model.setLanguage(.simplifiedChinese)
    let zhRevision = model.localizationRevision
    XCTAssertEqual(model.activeLocale.identifier, "zh-Hans")
    XCTAssertEqual(model.deviceName, "尚未连接手机")

    model.setLanguage(.english)
    XCTAssertEqual(model.localizationRevision, zhRevision + 1)
    XCTAssertEqual(model.activeLocale.identifier, "en")
    XCTAssertEqual(L10n.languageIdentifier, "en")
    XCTAssertEqual(model.deviceName, "No phone connected")

    // Language changes must be blocked while a foreground or transfer operation is active.
    model.busy = true
    XCTAssertTrue(model.languageActionsBlocked)
    model.setLanguage(.simplifiedChinese)
    XCTAssertEqual(model.languagePreference, .english)
    XCTAssertEqual(L10n.languageIdentifier, "en")

    model.busy = false
    XCTAssertFalse(model.languageActionsBlocked)
    model.setRawError("Unable to connect: no MTP devices found")
    model.setLanguage(.simplifiedChinese)
    XCTAssertEqual(model.languagePreference, .simplifiedChinese)
    XCTAssertEqual(model.deviceName, "尚未连接手机")
    XCTAssertNil(model.error, "Stale raw engine errors from the previous language must clear on switch")

    // Swift-generated localized errors re-translate live until dismissed.
    model.setLocalizedError { L10n.text("该目录所在存储当前不可用，请检查手机存储后重试。") }
    XCTAssertEqual(model.error, "该目录所在存储当前不可用，请检查手机存储后重试。")
    model.setLanguage(.english)
    XCTAssertEqual(
      model.error,
      "The storage for this folder is unavailable. Check the phone storage and try again.")
    model.error = nil
    model.setLanguage(.simplifiedChinese)
    XCTAssertNil(model.error, "Dismissed errors must not reappear after switching languages")

    // Connected demo device and storage labels re-localize cleanly on live switch.
    model.demo = true
    model.deviceName = "演示 Android 手机"
    model.storages = [
      DeviceStorage(id: 1, name: "内部存储（演示）", capacity: 64_000_000_000, free: 32_000_000_000)
    ]
    model.setLanguage(.english)
    XCTAssertEqual(model.deviceName, "Demo Android phone")
    XCTAssertEqual(model.storages.first?.name, "Internal storage (demo)")
    model.setLanguage(.simplifiedChinese)
    XCTAssertEqual(model.deviceName, "演示 Android 手机")
    XCTAssertEqual(model.storages.first?.name, "内部存储（演示）")
  }

  func testEmbeddedSettingsNavigationAndDiagnosticsSnapshot() throws {
    let domain = "ferry-settings-nav-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(runner: WorkspaceStubEngine(), preferences: preferences)
    defer { model.shutdown() }

    model.selectPage(.settings)
    XCTAssertEqual(model.selectedPage, .settings)
    XCTAssertTrue(model.fileActionsBlocked)

    let snapshot = model.makeDiagnosticsSnapshot(resolvedAppearance: "dark")
    let formatted = AppDiagnostics.format(snapshot)
    XCTAssertTrue(formatted.contains("Appearance: system (dark)"))
    XCTAssertTrue(formatted.contains("Downloads: 0 pending"))
    XCTAssertFalse(formatted.contains("/Users/"))

    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: ContentView(model: model))
    window.contentView = host
    defer {
      window.contentView = nil
      window.close()
    }
    host.layoutSubtreeIfNeeded()
    XCTAssertNil(window.appearance)
  }

  func testFolderDropValidationAcceptsSingleDirectoryAndRejectsFilesOrMultiple() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-drop-test-\(UUID().uuidString)", isDirectory: true)
    let sub = root.appendingPathComponent("Album", isDirectory: true)
    let file = root.appendingPathComponent("photo.jpg")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: root) }

    XCTAssertEqual(FolderDropValidation.validate(urls: [sub]), .directory(sub))

    if case .rejected = FolderDropValidation.validate(urls: [file]) {
      // Expected rejection for non-directory files.
    } else {
      XCTFail("Dropping a single file must be rejected")
    }

    if case .rejected = FolderDropValidation.validate(urls: [root, sub]) {
      // Expected rejection for multiple items.
    } else {
      XCTFail("Dropping multiple items must be rejected")
    }

    if case .rejected = FolderDropValidation.validate(urls: [URL(string: "https://example.com")!]) {
      // Expected rejection for non-file URLs.
    } else {
      XCTFail("Dropping a non-file URL must be rejected")
    }
  }

  func testDirectoryCacheStorePinsActivePathAndPrunesOldRecentFolders() throws {
    var cache = DirectoryCacheStore(recentDirectoryLimit: 2, recentEntryLimit: 100)
    func snapshot(_ id: UInt32) throws -> DirectorySnapshot {
      let entry = try JSONDecoder().decode(
        RemoteEntry.self,
        from: Data(
          "{\"id\":\(id),\"storageID\":1,\"name\":\"f-\(id).jpg\",\"isDirectory\":false,\"size\":10,\"modified\":0}"
            .utf8))
      return DirectorySnapshot(
        entries: [entry], sortOrder: DirectoryOrdering.defaultOrder,
        yearIndex: DirectoryYearIndex([entry]), hasUnloadedSizes: false)
    }

    let pinned: Set<UInt32> = [0, 10]
    cache.store(try snapshot(1), for: 0, pinnedIDs: pinned)
    cache.store(try snapshot(2), for: 10, pinnedIDs: pinned)
    cache.store(try snapshot(3), for: 20, pinnedIDs: pinned)
    cache.store(try snapshot(4), for: 30, pinnedIDs: pinned)
    cache.store(try snapshot(5), for: 40, pinnedIDs: pinned)

    XCTAssertTrue(cache.contains(0), "Pinned root must survive LRU pruning")
    XCTAssertTrue(cache.contains(10), "Pinned current folder must survive LRU pruning")
    XCTAssertFalse(cache.contains(20), "Oldest unpinned folder must be evicted")
    XCTAssertTrue(cache.contains(30))
    XCTAssertTrue(cache.contains(40))

    cache.invalidateForRefresh(parentID: 10, pinnedIDs: pinned)
    XCTAssertTrue(cache.contains(0))
    XCTAssertFalse(cache.contains(10))
    XCTAssertFalse(cache.contains(30))
    XCTAssertFalse(cache.contains(40))
  }

  func testDirectoryFilterCacheInvalidatesScopedCachesCorrectly() throws {
    var cache = DirectoryFilterCache(capacity: 2)
    let breakdown = DirectoryCategoryBreakdown(
      folders: 1, images: 2, videos: 1, others: 0, imageBytes: 20, videoBytes: 40, otherBytes: 0,
      hasUnknownSizes: false)
    let result = DirectoryFilterResult(
      entries: [], visibleIDs: [], hiddenCount: 0,
      yearOptions: [DirectoryYearOption(filter: .all, count: 3)],
      monthOptions: [DirectoryMonthOption(filter: .all, count: 3)],
      categoryBreakdown: breakdown)
    let key1 = FileFilterKey(year: .all, month: .all, media: .all, showHidden: false, query: "")
    let key2 = FileFilterKey(year: .all, month: .all, media: .images, showHidden: false, query: "")
    let key3 = FileFilterKey(year: .all, month: .all, media: .videos, showHidden: false, query: "")

    cache.record(result, for: key1, yearFilter: .all)
    cache.record(result, for: key2, yearFilter: .all)
    cache.record(result, for: key3, yearFilter: .all)

    XCTAssertNil(cache.result(for: key1), "LRU capacity 2 must evict oldest key")
    XCTAssertNotNil(cache.result(for: key2))
    XCTAssertNotNil(cache.result(for: key3))
    XCTAssertEqual(cache.cachedCategoryBreakdown, breakdown)

    cache.invalidateOptionsForMediaChange()
    XCTAssertNil(cache.cachedYearOptions)
    XCTAssertTrue(cache.cachedMonthOptions.isEmpty)
    XCTAssertEqual(
      cache.cachedCategoryBreakdown, breakdown,
      "Media filter change preserves full directory category breakdown")

    cache.invalidateOptionsForHiddenChange()
    XCTAssertNil(cache.cachedCategoryBreakdown)
  }

  func testWorkspaceScreensRenderCleanlyInLightAndDark() throws {
    let domain = "ferry-workspace-snapshots-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let model = AppModel(
      runner: WorkspaceStubEngine(), preferences: preferences, destinationIsAvailable: { _ in true })
    defer { model.shutdown() }
    model.setDestination(
      URL(fileURLWithPath: "/Volumes/wxx_4T/家庭相册备份/2026/11月/已经整理过的照片", isDirectory: true))
    model.setLanguage(.simplifiedChinese)
    defer { L10n.resetRuntimeLanguage() }

    _ = NSApplication.shared
    let snapshotDir = ProcessInfo.processInfo.environment["FERRY_WORKSPACE_SNAPSHOTS"]

    func capture<V: View>(_ view: V, name: String, width: CGFloat = 1120, height: CGFloat = 780, appearances: [NSAppearance.Name] = [.aqua, .darkAqua]) throws {
      for appearanceName in appearances {
        let appearance = NSAppearance(named: appearanceName)
        let previous = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previous }
        let window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: width, height: height),
          styleMask: [.titled, .closable, .miniaturizable, .resizable],
          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let host = NSHostingView(rootView: view.environment(\.locale, model.activeLocale))
        window.contentView = host
        defer {
          window.contentView = nil
          window.close()
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.bounds.width, 400)
        XCTAssertGreaterThan(host.bounds.height, 400)
        if let snapshotDir {
          let folder = URL(fileURLWithPath: snapshotDir)
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
          let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
          host.cacheDisplay(in: host.bounds, to: bitmap)
          let suffix = appearanceName == .darkAqua ? "dark" : "light"
          try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
            to: folder.appendingPathComponent("\(name)-\(suffix).png"))
        }
      }
    }

    // 1. Welcome page
    model.selectPage(.browser)
    try capture(ContentView(model: model), name: "01-welcome")

    // 2. Standalone BrowserPageView at 720x640
    try capture(
      BrowserPageView(model: model), name: "02-browser-standalone-720", width: 720, height: 640,
      appearances: [.aqua])

    // 3. Connected Browser view with categories & entries
    let sampleEntries = try JSONDecoder().decode(
      [RemoteEntry].self,
      from: Data(
        """
        [
          {"id":10,"storageID":65537,"name":"Camera","isDirectory":true,"size":0,"modified":1760000000},
          {"id":11,"storageID":65537,"name":"IMG_20261108_102344.jpg","isDirectory":false,"size":4285120,"modified":1762597424},
          {"id":12,"storageID":65537,"name":"IMG_20261109_181205.heic","isDirectory":false,"size":3124000,"modified":1762711925},
          {"id":13,"storageID":65537,"name":"VID_20261110_203011.mp4","isDirectory":false,"size":58420100,"modified":1762806611},
          {"id":14,"storageID":65537,"name":"notes.txt","isDirectory":false,"size":2048,"modified":1762809000}
        ]
        """.utf8))
    model.demo = true
    model.deviceName = "演示 Android 手机"
    model.storages = [
      DeviceStorage(id: 65537, name: "内部存储（演示）", capacity: 128_000_000_000, free: 64_000_000_000)
    ]
    model.storageID = 65537
    model.entries = sampleEntries
    model.selection = [11, 13]
    try capture(ContentView(model: model), name: "03-browser-connected")

    // Verify live in-place language switch updates Picker popups and demo labels in the same window.
    do {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .aqua)
      let host = NSHostingView(
        rootView: ContentView(model: model).environment(\.locale, model.activeLocale))
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      host.layoutSubtreeIfNeeded()
      model.setLanguage(.english)
      host.rootView = ContentView(model: model).environment(\.locale, model.activeLocale)
      host.layoutSubtreeIfNeeded()
      var popupTitles: [String] = []
      func findPopups(_ view: NSView) {
        if let popup = view as? NSPopUpButton, let title = popup.titleOfSelectedItem {
          popupTitles.append(title)
        }
        for sub in view.subviews { findPopups(sub) }
      }
      findPopups(host)
      XCTAssertTrue(popupTitles.contains("All years"), "Year picker must update live: \(popupTitles)")
      XCTAssertTrue(popupTitles.contains("All months"), "Month picker must update live: \(popupTitles)")
      XCTAssertFalse(
        popupTitles.contains(where: { $0.contains("全部") }),
        "No stale Chinese picker titles may remain after switching to English: \(popupTitles)")
      XCTAssertFalse(
        popupTitles.contains("All types"),
        "Redundant Type picker is hidden while category filter pills are active: \(popupTitles)")
      if let snapshotDir {
        let folder = URL(fileURLWithPath: snapshotDir)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
          to: folder.appendingPathComponent("03-browser-live-switch-en-light.png"))
      }
    }
    model.setLanguage(.simplifiedChinese)
    model.demo = false

    // 4. Local Tools Home & Date Repair Hero
    model.selectPage(.tools)
    model.selectLocalTool(nil)
    try capture(ContentView(model: model), name: "04-tools-home")
    model.selectLocalTool(.dates)
    try capture(ContentView(model: model), name: "05-tools-dates")

    // 5. Embedded Settings (Appearance, Transfers, About)
    model.selectPage(.settings)
    try capture(ContentView(model: model), name: "06-settings-appearance")
    try capture(
      SettingsView(model: model, initialSection: .transfers), name: "07-settings-transfers",
      width: 904, height: 780, appearances: [.aqua])
    try capture(
      SettingsView(model: model, initialSection: .about), name: "08-settings-about",
      width: 904, height: 780)

    // 6. Downloads empty state & Collapsed sidebar
    model.selectPage(.downloads)
    try capture(ContentView(model: model), name: "09-downloads-empty", appearances: [.aqua, .darkAqua])
    model.selectPage(.browser)
    model.setSidebarCollapsed(true)
    try capture(ContentView(model: model), name: "10-sidebar-collapsed", appearances: [.aqua])
  }
}
