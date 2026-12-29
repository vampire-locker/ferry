import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import FerryCore

final class FormatConvertAndCleanupTests: XCTestCase {
  private func tempFolder(_ prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  private func makeTestCGImage(width: Int = 32, height: Int = 32) throws -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(red: 0.25, green: 0.62, blue: 0.54, alpha: 0.9)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try XCTUnwrap(ctx.makeImage())
  }

  private func writeImage(
    _ root: URL,
    _ relativePath: String,
    utType: UTType,
    exifOriginal: String? = nil,
    fileDate: Date? = nil
  ) throws -> URL {
    let url = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let image = try makeTestCGImage()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil))
    var props: [CFString: Any] = [:]
    if let exifOriginal {
      props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: exifOriginal]
    }
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    if let fileDate {
      try FileManager.default.setAttributes(
        [.creationDate: fileDate, .modificationDate: fileDate], ofItemAtPath: url.path)
    }
    return url
  }

  private func readEXIFOriginal(at url: URL) -> String? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
    else { return nil }
    return exif[kCGImagePropertyExifDateTimeOriginal] as? String
  }

  // MARK: - FormatConvertTool Tests

  func testFormatConvertHEICAndTIFFToJPGAndPNGPreservesOriginalsEXIFAndDates() throws {
    let root = try tempFolder("ferry-format-convert")
    let outside = try tempFolder("ferry-format-outside")
    let targetDate = Date(timeIntervalSince1970: 1_723_702_953)  // 2024-08-15 06:22:33 UTC

    let heic1 = try writeImage(
      root, "photo.heic", utType: .heic, exifOriginal: "2024:08:15 14:22:33", fileDate: targetDate)
    let heic2 = try writeImage(
      root, "trip/sunset.HEIC", utType: .heic, exifOriginal: "2024:08:16 18:05:00",
      fileDate: targetDate)
    let png1 = try writeImage(
      root, "graphic.png", utType: .png, exifOriginal: "2024:08:17 09:00:00", fileDate: targetDate)
    let tiff1 = try writeImage(
      root, "scan.tiff", utType: .tiff, exifOriginal: "2024:08:18 11:30:00", fileDate: targetDate)
    _ = try writeImage(root, "already.jpg", utType: .jpeg)
    _ = try writeImage(root, ".hidden.heic", utType: .heic)
    _ = try writeImage(root, "Album.photoslibrary/inside.heic", utType: .heic)
    try Data().write(to: root.appendingPathComponent("empty.heic"))

    // Symlink & hardlink must be skipped safely.
    let outsideImage = try writeImage(outside, "ext.heic", utType: .heic)
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("link.heic"), withDestinationURL: outsideImage)
    let hardSrc = try writeImage(root, "hard_a.heic", utType: .heic)
    try FileManager.default.linkItem(at: hardSrc, to: root.appendingPathComponent("hard_b.heic"))

    let origHeic1Bytes = try Data(contentsOf: heic1)
    let origHeic2Bytes = try Data(contentsOf: heic2)

    // 1) Default options: HEIC/WebP -> JPG, preserving subfolders.
    let plan = try FormatConvertTool.scan(
      folder: root, options: FormatConvertOptions(), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(plan.items.map(\.relativePath), ["photo.heic", "trip/sunset.HEIC"])
    XCTAssertEqual(
      plan.items.map(\.destinationRelativePath),
      ["ConvertedJPG/photo.jpg", "ConvertedJPG/trip/sunset.jpg"])
    XCTAssertGreaterThanOrEqual(plan.summary.linksOrContainers, 3)

    let result = try FormatConvertTool.apply(plan, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(result.succeeded, 2)
    XCTAssertEqual(result.changed, 0)
    XCTAssertEqual(result.failed, 0)
    XCTAssertFalse(result.cancelled)
    XCTAssertGreaterThan(result.outputBytes, 0)

    // Originals remain untouched byte-for-byte.
    XCTAssertEqual(try Data(contentsOf: heic1), origHeic1Bytes)
    XCTAssertEqual(try Data(contentsOf: heic2), origHeic2Bytes)

    // Outputs are decodable JPEGs with EXIF & file dates preserved.
    let out1 = root.appendingPathComponent("ConvertedJPG/photo.jpg")
    let out2 = root.appendingPathComponent("ConvertedJPG/trip/sunset.jpg")
    XCTAssertTrue(FileManager.default.fileExists(atPath: out1.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: out2.path))
    XCTAssertEqual(readEXIFOriginal(at: out1), "2024:08:15 14:22:33")
    XCTAssertEqual(readEXIFOriginal(at: out2), "2024:08:16 18:05:00")

    let attrs1 = try FileManager.default.attributesOfItem(atPath: out1.path)
    let outCreated = try XCTUnwrap(attrs1[.creationDate] as? Date)
    let outModified = try XCTUnwrap(attrs1[.modificationDate] as? Date)
    XCTAssertLessThanOrEqual(abs(outCreated.timeIntervalSince(targetDate)), 2.0)
    XCTAssertLessThanOrEqual(abs(outModified.timeIntervalSince(targetDate)), 2.0)

    // 2) Re-applying creates non-overwriting "(1)" numbered copy and keeps first output intact.
    let firstOutBytes = try Data(contentsOf: out1)
    let repeatResult = try FormatConvertTool.apply(
      plan, selectedIDs: ["photo.heic"], cancellation: PhotoRepairCancellation())
    XCTAssertEqual(repeatResult.succeeded, 1)
    XCTAssertEqual(try Data(contentsOf: out1), firstOutBytes)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: root.appendingPathComponent("ConvertedJPG/photo (1).jpg").path))

    // 3) Rescanning skips own ConvertedJPG output directory.
    let rescan = try FormatConvertTool.scan(
      folder: root, options: FormatConvertOptions(), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(rescan.items.map(\.relativePath), ["photo.heic", "trip/sunset.HEIC"])

    // 4) Lossless PNG target with includePNGAndOthers=true, preserveSubfolders=false:
    //    Must convert HEIC and TIFF, and MUST skip PNG->PNG redundant self-conversion!
    let pngOpts = FormatConvertOptions(
      target: .pngLossless, recursive: true, includeHEIC: true, includeWebP: true,
      includePNGAndOthers: true, preserveSubfolders: false)
    let pngPlan = try FormatConvertTool.scan(
      folder: root, options: pngOpts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(
      pngPlan.items.map(\.relativePath), ["photo.heic", "scan.tiff", "trip/sunset.HEIC"])
    XCTAssertFalse(pngPlan.items.contains { $0.relativePath == "graphic.png" })

    let pngResult = try FormatConvertTool.apply(pngPlan, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(pngResult.succeeded, 3)
    XCTAssertEqual(pngResult.failed, 0)
    let outPNG = root.appendingPathComponent("ConvertedPNG/sunset.png")
    XCTAssertTrue(FileManager.default.fileExists(atPath: outPNG.path))
    let srcPNG = try XCTUnwrap(CGImageSourceCreateWithURL(outPNG as CFURL, nil))
    XCTAssertEqual(CGImageSourceGetType(srcPNG) as String?, UTType.png.identifier)
    XCTAssertTrue(FileManager.default.fileExists(atPath: png1.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: tiff1.path))
  }

  func testFormatConvertSelectionChangedSourceAndCancellation() throws {
    let root = try tempFolder("ferry-format-safety")
    let a = try writeImage(root, "a.heic", utType: .heic)
    _ = try writeImage(root, "b.heic", utType: .heic)

    let plan = try FormatConvertTool.scan(
      folder: root, options: FormatConvertOptions(), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(plan.items.count, 2)

    // Invalid selection IDs rejected.
    XCTAssertThrowsError(
      try FormatConvertTool.apply(
        plan, selectedIDs: ["nonexistent.heic"], cancellation: PhotoRepairCancellation()))

    // Pre-cancelled run writes nothing.
    let cancelledToken = PhotoRepairCancellation()
    cancelledToken.cancel()
    let cancelledResult = try FormatConvertTool.apply(plan, cancellation: cancelledToken)
    XCTAssertTrue(cancelledResult.cancelled)
    XCTAssertEqual(cancelledResult.succeeded, 0)

    // Modifying a.heic after scan causes it to be safely skipped while b.heic still succeeds.
    try Data("tampered".utf8).write(to: a)
    let partial = try FormatConvertTool.apply(plan, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(partial.succeeded, 1)
    XCTAssertEqual(partial.changed, 1)
    XCTAssertEqual(partial.failed, 0)
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: root.appendingPathComponent("ConvertedJPG/a.jpg").path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: root.appendingPathComponent("ConvertedJPG/b.jpg").path))
  }

  // MARK: - FolderCleanupTool Tests

  func testFolderCleanupScanProtectsRootDotfilesGitLibrariesAndSymlinks() throws {
    let root = try tempFolder("ferry-cleanup-scan")
    let outside = try tempFolder("ferry-cleanup-outside")
    try FileManager.default.createDirectory(
      at: outside.appendingPathComponent("keep"), withIntermediateDirectories: true)

    // 1) Purely empty folder & deeply nested empty folders.
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("empty_dir"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("nested/a/b"), withIntermediateDirectories: true)

    // 2) Folder containing ONLY system junk files.
    let onlyJunk = root.appendingPathComponent("only_junk")
    try FileManager.default.createDirectory(at: onlyJunk, withIntermediateDirectories: true)
    try Data(repeating: 0x01, count: 64).write(to: onlyJunk.appendingPathComponent(".DS_Store"))
    try Data(repeating: 0x02, count: 32).write(to: onlyJunk.appendingPathComponent("Thumbs.db"))
    try Data(repeating: 0x03, count: 128).write(to: onlyJunk.appendingPathComponent("._IMG_001.JPG"))

    // 3) Folder with real photo + .DS_Store (only .DS_Store matched, folder protected!).
    let hasReal = root.appendingPathComponent("has_real")
    try FileManager.default.createDirectory(at: hasReal, withIntermediateDirectories: true)
    try Data("real photo bytes".utf8).write(to: hasReal.appendingPathComponent("photo.jpg"))
    try Data(repeating: 0x04, count: 32).write(to: hasReal.appendingPathComponent(".DS_Store"))

    // 4) Zero-byte non-hidden file vs zero-byte hidden placeholder (.gitkeep must stay protected!).
    let brokenDir = root.appendingPathComponent("broken_dir")
    try FileManager.default.createDirectory(at: brokenDir, withIntermediateDirectories: true)
    try Data().write(to: brokenDir.appendingPathComponent("broken.jpg"))

    let dotKeepDir = root.appendingPathComponent("dotkeep_dir")
    try FileManager.default.createDirectory(at: dotKeepDir, withIntermediateDirectories: true)
    try Data().write(to: dotKeepDir.appendingPathComponent(".gitkeep"))

    // 5) Protected containers & hidden directories & symlinks.
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git/empty_sub"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("Album.photoslibrary/empty_sub"),
      withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("ext_link"), withDestinationURL: outside)

    // Default scan: includeEmptyFolders=true, includeSystemJunk=true, includeZeroByteFiles=false.
    let defaultPlan = try FolderCleanupTool.scan(
      folder: root, options: FolderCleanupOptions(), cancellation: PhotoRepairCancellation())
    let defaultEmpty = Set(
      defaultPlan.items.filter { $0.category == .emptyFolder }.map(\.relativePath))
    let defaultJunk = Set(
      defaultPlan.items.filter { $0.category == .systemJunk }.map(\.relativePath))
    let defaultZero = Set(
      defaultPlan.items.filter { $0.category == .zeroByteFile }.map(\.relativePath))

    XCTAssertEqual(defaultEmpty, ["empty_dir", "nested", "nested/a", "nested/a/b", "only_junk"])
    XCTAssertEqual(
      defaultJunk,
      [
        "has_real/.DS_Store", "only_junk/._IMG_001.JPG", "only_junk/.DS_Store",
        "only_junk/Thumbs.db",
      ])
    XCTAssertTrue(defaultZero.isEmpty)

    // Opt-in zero-byte scan finds broken.jpg and broken_dir, still protects .gitkeep & dotkeep_dir!
    let fullOpts = FolderCleanupOptions(
      includeEmptyFolders: true, includeSystemJunk: true, includeZeroByteFiles: true)
    let fullPlan = try FolderCleanupTool.scan(
      folder: root, options: fullOpts, cancellation: PhotoRepairCancellation())
    let fullZero = Set(fullPlan.items.filter { $0.category == .zeroByteFile }.map(\.relativePath))
    let fullEmpty = Set(fullPlan.items.filter { $0.category == .emptyFolder }.map(\.relativePath))
    XCTAssertEqual(fullZero, ["broken_dir/broken.jpg"])
    XCTAssertTrue(fullEmpty.contains("broken_dir"))
    XCTAssertFalse(fullEmpty.contains("dotkeep_dir"))
    XCTAssertFalse(fullEmpty.contains("has_real"))
    XCTAssertFalse(fullPlan.items.contains { $0.relativePath.contains(".git") })
    XCTAssertFalse(fullPlan.items.contains { $0.relativePath.contains("photoslibrary") })
    XCTAssertFalse(fullPlan.items.contains { $0.relativePath.contains("ext_link") })

    // Scan must be strictly read-only.
    XCTAssertTrue(FileManager.default.fileExists(atPath: brokenDir.appendingPathComponent("broken.jpg").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("keep").path))
  }

  func testFolderCleanupDeepestFirstReverifiesEmptinessAndSkipsNonEmptySafely() throws {
    let container = try tempFolder("ferry-cleanup-exec")
    let root = container.appendingPathComponent("workspace")
    let mockTrash = container.appendingPathComponent("mock-trash")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mockTrash, withIntermediateDirectories: true)

    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("empty_dir"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("nested/a/b"), withIntermediateDirectories: true)
    let onlyJunk = root.appendingPathComponent("only_junk")
    try FileManager.default.createDirectory(at: onlyJunk, withIntermediateDirectories: true)
    try Data(repeating: 1, count: 16).write(to: onlyJunk.appendingPathComponent(".DS_Store"))
    try Data(repeating: 2, count: 16).write(to: onlyJunk.appendingPathComponent("Thumbs.db"))

    let brokenDir = root.appendingPathComponent("broken_dir")
    try FileManager.default.createDirectory(at: brokenDir, withIntermediateDirectories: true)
    try Data().write(to: brokenDir.appendingPathComponent("broken.jpg"))

    let plan = try FolderCleanupTool.scan(
      folder: root,
      options: FolderCleanupOptions(
        includeEmptyFolders: true, includeSystemJunk: true, includeZeroByteFiles: true),
      cancellation: PhotoRepairCancellation())

    // Uncheck `only_junk/Thumbs.db` while keeping `only_junk` selected -> `only_junk` MUST be skipped!
    var selected = Set(plan.items.map(\.id))
    selected.remove("junk:only_junk/Thumbs.db")

    // Simulate a new file appearing inside `empty_dir` between scan and execution (TOCTOU guard!).
    let lateFile = root.appendingPathComponent("empty_dir/new.txt")
    try Data("important new file".utf8).write(to: lateFile)

    final class OrderLog: @unchecked Sendable {
      let lock = NSLock()
      var trashedPaths: [String] = []
    }
    let log = OrderLog()
    let result = try FolderCleanupTool.moveToTrash(
      plan,
      selectedIDs: selected,
      cancellation: PhotoRepairCancellation(),
      trash: { url in
        log.lock.lock()
        let seq = log.trashedPaths.count
        log.trashedPaths.append(url.path)
        log.lock.unlock()
        try FileManager.default.moveItem(
          at: url, to: mockTrash.appendingPathComponent("\(seq)-\(url.lastPathComponent)"))
      })

    // Expected moved:
    // Files: broken_dir/broken.jpg, only_junk/.DS_Store (2)
    // Empty dirs: nested/a/b, nested/a, nested, broken_dir (4)
    // Expected skipped: only_junk (still has Thumbs.db), empty_dir (has late new.txt) (2)
    XCTAssertEqual(result.moved, 6)
    XCTAssertEqual(result.skipped, 2)
    XCTAssertEqual(result.failed, 0)
    XCTAssertFalse(result.cancelled)

    // Verify files came before directories, and nested/a/b -> nested/a -> nested order.
    let relLog = log.trashedPaths.map { path in
      String(path.dropFirst(root.path.count + 1))
    }
    let idxB = try XCTUnwrap(relLog.firstIndex(of: "nested/a/b"))
    let idxA = try XCTUnwrap(relLog.firstIndex(of: "nested/a"))
    let idxNested = try XCTUnwrap(relLog.firstIndex(of: "nested"))
    let idxBrokenFile = try XCTUnwrap(relLog.firstIndex(of: "broken_dir/broken.jpg"))
    let idxBrokenDir = try XCTUnwrap(relLog.firstIndex(of: "broken_dir"))
    XCTAssertLessThan(idxB, idxA)
    XCTAssertLessThan(idxA, idxNested)
    XCTAssertLessThan(idxBrokenFile, idxBrokenDir)

    // Protected / skipped items remain completely intact!
    XCTAssertEqual(try Data(contentsOf: lateFile), Data("important new file".utf8))
    XCTAssertTrue(FileManager.default.fileExists(atPath: onlyJunk.appendingPathComponent("Thumbs.db").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("nested").path))
  }

  func testFolderCleanupTrashFailureNeverDeletesAndRootReplacementAborts() throws {
    let container = try tempFolder("ferry-cleanup-failure")
    let root = container.appendingPathComponent("workspace")
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
    let junk = root.appendingPathComponent(".DS_Store")
    try Data("ds".utf8).write(to: junk)

    let plan = try FolderCleanupTool.scan(
      folder: root, options: FolderCleanupOptions(), cancellation: PhotoRepairCancellation())
    let allIDs = Set(plan.items.map(\.id))

    // 1) If Trash fails, items MUST remain on disk (never permanently deleted).
    struct MockTrashUnavailable: Error {}
    let failed = try FolderCleanupTool.moveToTrash(
      plan, selectedIDs: allIDs, cancellation: PhotoRepairCancellation(),
      trash: { _ in throw MockTrashUnavailable() })
    XCTAssertEqual(failed.moved, 0)
    XCTAssertEqual(failed.failed, 2)
    XCTAssertTrue(FileManager.default.fileExists(atPath: junk.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("empty").path))

    // 2) Replacing root folder aborts with EngineFailure.
    let swapped = container.appendingPathComponent("swapped")
    try FileManager.default.moveItem(at: root, to: swapped)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    XCTAssertThrowsError(
      try FolderCleanupTool.moveToTrash(
        plan, selectedIDs: allIDs, cancellation: PhotoRepairCancellation(), trash: { _ in }))
  }
}
