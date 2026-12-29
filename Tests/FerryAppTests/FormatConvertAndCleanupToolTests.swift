import AppKit
import CoreGraphics
import FerryCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import FerryApp

@MainActor
final class FormatConvertAndCleanupToolTests: XCTestCase {
  private func tempFolder(_ prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  private func writeHEIC(_ root: URL, _ name: String) throws -> URL {
    let url = root.appendingPathComponent(name)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(red: 0.24, green: 0.55, blue: 0.82, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let image = try XCTUnwrap(ctx.makeImage())
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return url
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<300 {
      if condition() { return }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("Controller timed out")
    throw EngineFailure("timeout")
  }

  func testFormatConvertControllerSelectionOptionsResetAndApply() async throws {
    let root = try tempFolder("ferry-format-ctrl")
    _ = try writeHEIC(root, "a.heic")
    _ = try writeHEIC(root, "b.heic")

    var recordedFolder: URL?
    let controller = FormatConvertToolController()
    controller.onSelectFolder = { recordedFolder = $0 }
    defer { controller.shutdown() }

    controller.selectFolder(root)
    XCTAssertEqual(recordedFolder, root)
    try await waitUntil { !controller.isBusy }
    XCTAssertEqual(controller.phase, .ready, controller.error ?? "")
    XCTAssertEqual(controller.plan?.items.count, 2)
    XCTAssertTrue(controller.isAllSelected)
    XCTAssertTrue(controller.canApply)

    // Deselect one item and convert only the remaining item.
    controller.selectItem("b.heic", selected: false)
    XCTAssertEqual(controller.selectedCount, 1)
    XCTAssertFalse(controller.isAllSelected)

    controller.apply()
    try await waitUntil { !controller.isBusy }
    XCTAssertEqual(controller.phase, .finished)
    XCTAssertEqual(controller.result?.succeeded, 1)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: root.appendingPathComponent("ConvertedJPG/a.jpg").path))
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: root.appendingPathComponent("ConvertedJPG/b.jpg").path))

    // Changing target format clears plan cleanly.
    controller.setOptions(target: .pngLossless)
    XCTAssertEqual(controller.phase, .idle)
    XCTAssertNil(controller.plan)
    XCTAssertTrue(controller.selectedIDs.isEmpty)

    // Render view in Light & Dark appearances without crashing.
    try renderLightAndDark(FormatConvertToolView(controller: controller, quickFolders: []))
  }

  func testFolderCleanupControllerDefaultsUncheckedAndRespectsCategorySelection() async throws {
    let container = try tempFolder("ferry-cleanup-ctrl")
    let root = container.appendingPathComponent("photos")
    let mockTrash = container.appendingPathComponent("test-trash")
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("empty_sub"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mockTrash, withIntermediateDirectories: true)
    try Data("junk".utf8).write(to: root.appendingPathComponent(".DS_Store"))

    var recordedFolder: URL?
    let controller = FolderCleanupToolController(trash: { url in
      try FileManager.default.moveItem(
        at: url, to: mockTrash.appendingPathComponent(url.lastPathComponent))
    })
    controller.onSelectFolder = { recordedFolder = $0 }
    defer { controller.shutdown() }

    controller.selectFolder(root)
    XCTAssertEqual(recordedFolder, root)
    try await waitUntil { !controller.isBusy }
    XCTAssertEqual(controller.phase, .ready, controller.error ?? "")
    XCTAssertEqual(controller.plan?.items.count, 2)

    // Safety invariant: nothing selected by default, clean() is a no-op!
    XCTAssertTrue(controller.selectedIDs.isEmpty)
    XCTAssertFalse(controller.canClean)
    controller.clean()
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: mockTrash.path).isEmpty)

    // Select only system junk, leaving empty_sub untouched.
    controller.selectCategory(.systemJunk, selected: true)
    XCTAssertEqual(controller.selectedCount, 1)
    XCTAssertTrue(controller.canClean)

    controller.clean()
    try await waitUntil { !controller.isBusy }
    XCTAssertEqual(controller.phase, .finished)
    XCTAssertEqual(controller.result?.moved, 1)
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: mockTrash.path), [".DS_Store"])
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: root.appendingPathComponent("empty_sub").path))

    // Render view in Light & Dark appearances without crashing.
    try renderLightAndDark(FolderCleanupToolView(controller: controller, quickFolders: []))
  }

  private func renderLightAndDark<V: View>(_ view: V) throws {
    _ = NSApplication.shared
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 760, height: 840),
        styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance)
      let host = NSHostingView(rootView: view.environment(\.locale, L10n.locale).tint(ferryAccent))
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      host.layoutSubtreeIfNeeded()
      let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
    }
  }
}
