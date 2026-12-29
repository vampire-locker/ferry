import AppKit
import FerryCore
import SwiftUI
import XCTest

@testable import FerryApp

@MainActor
final class TransferReportTests: XCTestCase {
  private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-report-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  func testParsesIOSTextReportAndRendersStructuredViewInLightAndDark() async throws {
    let root = try tempFolder()
    let outputDir = root.appendingPathComponent("My Photos (2026)/2026/11月", isDirectory: true)
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let heic = outputDir.appendingPathComponent("IMG_0030.HEIC")
    let mov = outputDir.appendingPathComponent("IMG_0030.MOV")
    try Data("heic".utf8).write(to: heic)
    try Data("mov".utf8).write(to: mov)

    let outputRoot = root.appendingPathComponent("My Photos (2026)")
    let reportText = """
      Ferry Transfer Report (iOS / ImageCaptureCore)
      Device: Test iPhone
      Status: completed
      Output: \(outputRoot.path)
      Completed: 1/1 (skipped: 0)
      Bytes: 4538252

      [ok] IMG_0030.HEIC -> \(heic.path) (1502173 B) [date:EXIF] sha256=8004de11a681b333be9b6556da4af098388c69cecda33596a139cdf91627c8ad
      [ok] IMG_0030.MOV -> \(mov.path) (3036079 B) [date:EXIF] sha256=2f3d7b540f2e2fad40a02a931aab58f6f5bd54fd121662fe0d1d7bfe99357574
      [skipped] IMG_0031.HEIC -> \(outputDir.appendingPathComponent("IMG_0031.HEIC").path) (0 B)
      """
    let reportURL = root.appendingPathComponent("Ferry-iOS-test.txt")
    try Data(reportText.utf8).write(to: reportURL)

    let doc = try TransferReportDocument.load(from: reportURL)
    XCTAssertTrue(doc.isStructured)
    XCTAssertEqual(doc.platform, .appleMedia)
    XCTAssertEqual(doc.deviceName, "Test iPhone")
    XCTAssertEqual(doc.state, .completed)
    XCTAssertEqual(doc.totalBytes, 4_538_252)
    XCTAssertEqual(doc.items.count, 3)
    XCTAssertEqual(doc.completedCount, 2)
    XCTAssertEqual(doc.skippedCount, 1)
    XCTAssertEqual(doc.items[0].filename, "IMG_0030.HEIC")
    XCTAssertEqual(doc.items[0].relativeDestinationPath, "2026/11月/IMG_0030.HEIC")
    XCTAssertEqual(doc.items[0].size, 1_502_173)
    XCTAssertEqual(doc.items[0].dateSource, "exif")
    XCTAssertEqual(
      doc.items[0].sha256, "8004de11a681b333be9b6556da4af098388c69cecda33596a139cdf91627c8ad")
    XCTAssertEqual(doc.items[2].state, .skipped)
    XCTAssertEqual(doc.items[2].conflictAction, "skip")

    // Render structured report view in Light and Dark appearances.
    _ = NSApplication.shared
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let resolved = NSAppearance(named: appearance)
      let prev = NSApp.appearance
      NSApp.appearance = resolved
      defer { NSApp.appearance = prev }

      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = resolved
      let host = NSHostingView(
        rootView: TransferReportView(url: reportURL, onClose: {})
          .environment(\.locale, L10n.locale))
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      try await Task.sleep(nanoseconds: 120_000_000)
      host.layoutSubtreeIfNeeded()
      let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      if let outDir = ProcessInfo.processInfo.environment["FERRY_REPORT_SNAPSHOT_DIR"] {
        let dir = URL(fileURLWithPath: outDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
          to: dir.appendingPathComponent("report-\(appearance.rawValue).png"))
      }
    }
  }

  func testParsesAndroidJSONReportAndFallsBackOnUnknownText() throws {
    let root = try tempFolder()
    let json = """
      {
        "version": 1,
        "started": "2026-12-29T06:00:00Z",
        "finished": "2026-12-29T06:00:18Z",
        "device": "Xiaomi 14",
        "output": "/Volumes/Photos",
        "state": "completed",
        "items": [
          {
            "sourcePath": "DCIM/Camera/MVIMG_001.jpg",
            "path": "/Volumes/Photos/2026/12月/MVIMG_001 (1).jpg",
            "state": "completed",
            "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "archiveDate": "2026-12-28",
            "archiveDateSource": "exif",
            "conflictAction": "keepBoth",
            "entry": { "id": 1, "name": "MVIMG_001.jpg", "size": 5242880 }
          },
          {
            "sourcePath": "DCIM/Camera/VID_002.mp4",
            "path": "/Volumes/Photos/2026/12月/VID_002.mp4",
            "state": "failed",
            "archiveDateSource": "video_metadata",
            "error": "read timeout",
            "entry": { "id": 2, "name": "VID_002.mp4", "size": 10485760 }
          }
        ]
      }
      """
    let jsonURL = root.appendingPathComponent("传输报告.json")
    try Data(json.utf8).write(to: jsonURL)

    let doc = try TransferReportDocument.load(from: jsonURL)
    XCTAssertTrue(doc.isStructured)
    XCTAssertEqual(doc.platform, .androidMTP)
    XCTAssertEqual(doc.deviceName, "Xiaomi 14")
    XCTAssertEqual(doc.completedCount, 1)
    XCTAssertEqual(doc.failedCount, 1)
    XCTAssertEqual(doc.totalBytes, 5_242_880)
    XCTAssertEqual(doc.items[0].relativeDestinationPath, "2026/12月/MVIMG_001 (1).jpg")
    XCTAssertEqual(doc.items[0].conflictAction, "keepBoth")
    XCTAssertEqual(doc.items[1].error, "read timeout")

    // Unknown plain text gracefully degrades to unstructured raw view.
    let plainURL = root.appendingPathComponent("notes.txt")
    try Data("random log output".utf8).write(to: plainURL)
    let fallback = try TransferReportDocument.load(from: plainURL)
    XCTAssertFalse(fallback.isStructured)
    XCTAssertEqual(fallback.rawText, "random log output")
  }
}
