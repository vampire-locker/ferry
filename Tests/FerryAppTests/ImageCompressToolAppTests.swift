import AppKit
import CoreGraphics
import FerryCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import FerryApp

@MainActor
final class ImageCompressToolAppTests: XCTestCase {
  private func makeTempDir(_ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-compress-app-\(name)-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func writeTestJPEG(to url: URL, width: Int = 800, height: Int = 600) throws {
    let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(red: 0.25, green: 0.45, blue: 0.72, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let img = try XCTUnwrap(ctx.makeImage())
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    let props: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: 0.96,
      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Sony", kCGImagePropertyTIFFModel: "A7C II"],
      kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 31.23, kCGImagePropertyGPSLatitudeRef: "N"],
    ]
    CGImageDestinationAddImage(dest, img, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<400 {
      if condition() { return }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("ImageCompressToolAppTests timed out")
    throw EngineFailure("timeout")
  }

  func testControllerPresetsInPlacePlanSyncLivePreviewAndBatchApply() async throws {
    let root = try makeTempDir("controller")
    let f1 = root.appendingPathComponent("a.jpg")
    let f2 = root.appendingPathComponent("b.jpg")
    try writeTestJPEG(to: f1, width: 1200, height: 800)
    try writeTestJPEG(to: f2, width: 900, height: 600)

    let controller = ImageCompressToolController()
    defer { controller.shutdown() }

    controller.selectFolder(root)
    try await waitUntil { controller.phase == .ready }
    XCTAssertEqual(controller.plan?.items.count, 2)
    XCTAssertEqual(controller.selectedCount, 2)
    XCTAssertEqual(controller.plan?.items.first?.targetExtension, "avif")

    // Uncheck one item, then switch preset -> selection must stay preserved & target extension updates immediately
    let firstID = try XCTUnwrap(controller.plan?.items.first?.id)
    controller.selectItem(firstID, selected: false)
    XCTAssertEqual(controller.selectedCount, 1)

    controller.applyPreset(.webUniversal)
    XCTAssertEqual(controller.phase, .ready)
    XCTAssertEqual(controller.selectedCount, 1)
    XCTAssertEqual(controller.plan?.items.first?.targetExtension, "webp")

    // Live single-photo trial compression preview
    let secondItem = try XCTUnwrap(controller.plan?.items.last)
    controller.startLivePreview(for: secondItem)
    try await waitUntil { !controller.previewLoading && controller.previewResult != nil }
    XCTAssertEqual(controller.previewResult?.outputExtension, "webp")
    XCTAssertFalse(controller.previewResult?.hasGPS ?? true)

    // Render view with live comparison lightbox open in Light and Dark appearances
    _ = NSApplication.shared
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let resolved = NSAppearance(named: appearance)
      let prev = NSApp.appearance
      NSApp.appearance = resolved
      defer { NSApp.appearance = prev }
      let host = NSHostingView(rootView: ImageCompressToolView(controller: controller))
      host.frame = NSRect(x: 0, y: 0, width: 960, height: 760)
      host.layoutSubtreeIfNeeded()
      let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      XCTAssertGreaterThan(rep.pixelsWide, 0)
    }

    controller.dismissLivePreview()
    XCTAssertNil(controller.activePreview)

    // Apply compression only to the 1 selected item
    controller.setOptions(skipIfLarger: false)
    controller.apply()
    try await waitUntil { controller.phase == .finished }
    XCTAssertEqual(controller.result?.succeeded, 1)
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: root.appendingPathComponent("Compressed/b.webp").path))
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: root.appendingPathComponent("Compressed/a.webp").path))
  }
}
