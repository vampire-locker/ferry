import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import XCTest

@testable import FerryCore

final class LocalToolsEnhancementsTests: XCTestCase {
  private func tempFolder(_ prefix: String = "ferry-local-enh") throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  private var demoMP4URL: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("engine/internal/device/fixtures/demo.mp4")
  }

  private func writeJPEG(
    _ root: URL, _ path: String, original: String? = nil, assetID: String? = nil
  ) throws -> URL {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let provider = try XCTUnwrap(CGDataProvider(data: Data([120, 180, 220, 255]) as CFData))
    let image = try XCTUnwrap(
      CGImage(
        width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
    var props: [CFString: Any] = [:]
    if let original {
      props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: original]
    }
    if let assetID {
      props[kCGImagePropertyMakerAppleDictionary] = ["17": assetID]
    }
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return url
  }

  private func writeMOV(
    _ root: URL, _ path: String, creationDate: String? = nil, contentID: String? = nil
  ) async throws -> URL {
    let outURL = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let asset = AVURLAsset(url: demoMP4URL)
    let export = try XCTUnwrap(
      AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough))
    var metadata: [AVMetadataItem] = []
    if let creationDate {
      let item = AVMutableMetadataItem()
      item.identifier = .quickTimeMetadataCreationDate
      item.value = creationDate as NSString
      item.dataType = "com.apple.metadata.datatype.UTF-8"
      metadata.append(item)
    }
    if let contentID {
      let item = AVMutableMetadataItem()
      item.identifier = .quickTimeMetadataContentIdentifier
      item.value = contentID as NSString
      item.dataType = "com.apple.metadata.datatype.UTF-8"
      metadata.append(item)
    }
    export.metadata = metadata
    export.outputURL = outURL
    export.outputFileType = .mov
    await withCheckedContinuation { continuation in
      export.exportAsynchronously { continuation.resume() }
    }
    XCTAssertEqual(export.status, .completed, export.error?.localizedDescription ?? "")
    return outURL
  }

  // MARK: - Feature 1: Live Photo Pair Protection in Archive & Rename

  func testRenameKeepsLivePhotoPairTogetherWithMatchingIMGNameAndSynchronizedNumbering() async throws {
    let root = try tempFolder("ferry-live-rename")
    let assetID = UUID().uuidString
    // Still has 2026:03:15 10:20:30, companion MOV has a slightly drifted timestamp (10:20:32)
    let still = try writeJPEG(
      root, "IMG_2041.jpg", original: "2026:03:15 10:20:30", assetID: assetID)
    let mov = try await writeMOV(
      root, "IMG_2041.MOV", creationDate: "2026-03-15T10:20:32+08:00", contentID: assetID)
    // Standalone video should still rename to VID_
    _ = try await writeMOV(root, "clip.MOV", creationDate: "2026-03-15T11:00:00+08:00")
    // Pre-existing colliding still forces synchronized (1) numbering for BOTH files in the pair!
    let existing = try writeJPEG(root, "IMG_20260315_102030.jpg", original: nil)
    let stillBytes = try Data(contentsOf: still)
    let movBytes = try Data(contentsOf: mov)
    let existingBytes = try Data(contentsOf: existing)

    let plan = try await LocalMediaArchive.scan(
      folder: root, recursive: true, images: true, videos: true,
      operation: .renameMedia, protectLivePhotos: true, cancellation: .init())
    XCTAssertEqual(plan.summary.livePhotoPairs, 1)
    let liveItem = try XCTUnwrap(plan.items.first { $0.relativePath == "IMG_2041.jpg" })
    XCTAssertTrue(liveItem.isLivePhotoPair)
    XCTAssertEqual(liveItem.targetName, "IMG_20260315_102030.jpg")
    XCTAssertEqual(liveItem.companion?.relativePath, "IMG_2041.MOV")
    XCTAssertEqual(liveItem.companion?.targetName, "IMG_20260315_102030.MOV")
    XCTAssertNil(
      plan.items.first { $0.relativePath == "IMG_2041.MOV" },
      "Companion MOV must be folded onto its still photo, not renamed independently as VID_")
    let standalone = try XCTUnwrap(plan.items.first { $0.relativePath == "clip.MOV" })
    XCTAssertEqual(standalone.targetName, "VID_20260315_110000.MOV")

    let result = try LocalMediaArchive.apply(
      plan, choices: [:], cancellation: .init(),
      resolveConflict: { .init(id: $0.id, choice: "keepBoth") })
    XCTAssertEqual(result.failed, 0, result.issues.map(\.message).joined(separator: "; "))
    XCTAssertEqual(result.moved, 3)

    let renamedStill = root.appendingPathComponent("IMG_20260315_102030 (1).jpg")
    let renamedMov = root.appendingPathComponent("IMG_20260315_102030 (1).MOV")
    let renamedClip = root.appendingPathComponent("VID_20260315_110000.MOV")
    XCTAssertEqual(try Data(contentsOf: existing), existingBytes)
    XCTAssertEqual(try Data(contentsOf: renamedStill), stillBytes)
    XCTAssertEqual(try Data(contentsOf: renamedMov), movBytes)
    XCTAssertTrue(FileManager.default.fileExists(atPath: renamedClip.path))

    let expectedDate = try XCTUnwrap(PhotoDateRepair.parseDate("2026:03:15 10:20:30"))
    for url in [renamedStill, renamedMov] {
      let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
      XCTAssertEqual(
        try XCTUnwrap(attrs[.creationDate] as? Date).timeIntervalSince1970,
        expectedDate.timeIntervalSince1970, accuracy: 0.01)
      XCTAssertEqual(
        try XCTUnwrap(attrs[.modificationDate] as? Date).timeIntervalSince1970,
        expectedDate.timeIntervalSince1970, accuracy: 0.01)
    }

    // Re-scanning must keep the synchronized (1) pair completely stable.
    let rescan = try await LocalMediaArchive.scan(
      folder: root, recursive: true, images: true, videos: true,
      operation: .renameMedia, protectLivePhotos: true, cancellation: .init())
    XCTAssertEqual(rescan.summary.livePhotoPairs, 1)
    let rescannedLive = try XCTUnwrap(
      rescan.items.first { $0.relativePath == "IMG_20260315_102030 (1).jpg" })
    XCTAssertFalse(rescan.needsProcessing(rescannedLive, choices: [:]))
  }

  func testArchiveMovesLivePhotoCompanionEvenWithVideosDisabledAndSkipKeepsPairIntact() async throws
  {
    let root = try tempFolder("ferry-live-archive")
    let assetID = UUID().uuidString
    let still = try writeJPEG(
      root, "IMG_3001.jpg", original: "2026:04:12 08:15:00", assetID: assetID)
    let mov = try await writeMOV(
      root, "IMG_3001.MOV", creationDate: "2026-04-12T08:15:01+08:00", contentID: assetID)
    let standalone = try await writeMOV(
      root, "VID_9001.MOV", creationDate: "2026-04-12T09:00:00+08:00")
    let stillBytes = try Data(contentsOf: still)
    let movBytes = try Data(contentsOf: mov)

    // Videos unchecked -> Live Photo companion is still protected alongside its still,
    // while unrelated standalone video stays untouched.
    let plan = try await LocalMediaArchive.scan(
      folder: root, recursive: true, images: true, videos: false,
      operation: .archive, protectLivePhotos: true, cancellation: .init())
    XCTAssertEqual(plan.summary.livePhotoPairs, 1)
    XCTAssertEqual(plan.items.count, 1)
    XCTAssertEqual(plan.items[0].companion?.relativePath, "IMG_3001.MOV")
    XCTAssertEqual(plan.companionDestination(plan.items[0], choices: [:]), "2026/04月/IMG_3001.MOV")

    // First test conflict + skip: neither still nor companion should move.
    _ = try writeJPEG(root, "2026/04月/IMG_3001.jpg", original: "2026:04:12 08:15:00")
    let skipped = try LocalMediaArchive.apply(
      plan, choices: [:], cancellation: .init(),
      resolveConflict: { .init(id: $0.id, choice: "skip") })
    XCTAssertEqual(skipped.moved, 0)
    XCTAssertEqual(skipped.skipped, 2)
    XCTAssertTrue(FileManager.default.fileExists(atPath: still.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: mov.path))

    // Now resolve with keepBoth -> both land as (1) in 2026/04月/.
    let moved = try LocalMediaArchive.apply(
      plan, choices: [:], cancellation: .init(),
      resolveConflict: { .init(id: $0.id, choice: "keepBoth") })
    XCTAssertEqual(moved.failed, 0, moved.issues.map(\.message).joined(separator: "; "))
    XCTAssertEqual(moved.moved, 2)
    XCTAssertEqual(
      try Data(contentsOf: root.appendingPathComponent("2026/04月/IMG_3001 (1).jpg")), stillBytes)
    XCTAssertEqual(
      try Data(contentsOf: root.appendingPathComponent("2026/04月/IMG_3001 (1).MOV")), movBytes)
    XCTAssertTrue(FileManager.default.fileExists(atPath: standalone.path))
  }

  func testMismatchedAssetIdentifiersAreNotFalselyPaired() async throws {
    let root = try tempFolder("ferry-live-mismatch")
    _ = try writeJPEG(root, "trip.jpg", original: "2026:05:01 12:00:00", assetID: UUID().uuidString)
    _ = try await writeMOV(
      root, "trip.MOV", creationDate: "2026-05-01T12:00:00+08:00", contentID: UUID().uuidString)

    let plan = try await LocalMediaArchive.scan(
      folder: root, recursive: true, images: true, videos: true,
      operation: .renameMedia, protectLivePhotos: true, cancellation: .init())
    XCTAssertEqual(plan.summary.livePhotoPairs, 0)
    XCTAssertEqual(plan.items.count, 2)
    XCTAssertNil(plan.items.first { $0.relativePath == "trip.jpg" }?.companion)
  }

  // MARK: - Feature 2: WeChat / QQ 13-Digit Unix Millisecond Timestamps

  func testWeChatUnixMillisecondTimestampsInDateRepairArchiveAndRename() async throws {
    // 1735021330123 ms -> 2024-12-24 06:22:10 UTC (14:22:10 UTC+8)
    let expectedInstant = Date(timeIntervalSince1970: 1_735_021_330)
    let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

    let wxPhoto = try XCTUnwrap(
      PhotoDateRepair.dateFromFilename(
        "mmexport1735021330123.jpg", allowDateOnly: false, allowUnixTimestamp: true, timeZone: utc))
    XCTAssertEqual(wxPhoto.date, expectedInstant)
    XCTAssertEqual(wxPhoto.source, .filenameTimestamp)

    let wxVideo = try XCTUnwrap(
      PhotoDateRepair.dateFromFilename(
        "wx_camera_1735021330123.mp4", allowDateOnly: false, allowUnixTimestamp: true, timeZone: utc))
    XCTAssertEqual(wxVideo.date, expectedInstant)
    XCTAssertEqual(wxVideo.source, .filenameTimestamp)

    let microMsg = try XCTUnwrap(
      PhotoDateRepair.dateFromFilename(
        "microMsg.1735021330123 (1).jpg", allowDateOnly: false, allowUnixTimestamp: true,
        timeZone: utc))
    XCTAssertEqual(microMsg.date, expectedInstant)
    XCTAssertEqual(microMsg.source, .filenameTimestamp)

    // Disabled flag must not match
    XCTAssertNil(
      PhotoDateRepair.dateFromFilename(
        "mmexport1735021330123.jpg", allowDateOnly: true, allowUnixTimestamp: false, timeZone: utc))
    // Conflicting timestamps or out-of-range numbers must be rejected
    XCTAssertNil(
      PhotoDateRepair.dateFromFilename(
        "1735021330123_1735021399456.jpg", allowDateOnly: true, allowUnixTimestamp: true,
        timeZone: utc))
    XCTAssertNil(
      PhotoDateRepair.dateFromFilename(
        "1000000000000.jpg", allowDateOnly: true, allowUnixTimestamp: true, timeZone: utc))
    XCTAssertNil(
      PhotoDateRepair.dateFromFilename(
        "9999999999999.jpg", allowDateOnly: true, allowUnixTimestamp: true, timeZone: utc))
    // 14-digit YYYYMMDDHHMMSS still uses filenameTime, not Unix ms
    let clock14 = try XCTUnwrap(
      PhotoDateRepair.dateFromFilename(
        "20241224142210.jpg", allowDateOnly: false, allowUnixTimestamp: true, timeZone: utc))
    XCTAssertEqual(clock14.source, .filenameTime)

    // End-to-end Date Repair
    let repairRoot = try tempFolder("ferry-wx-repair")
    let wxFile = try writeJPEG(repairRoot, "mmexport1735021330123.jpg", original: nil)
    try FileManager.default.setAttributes(
      [.creationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: wxFile.path)
    let repairPlan = try await PhotoDateRepair.scan(
      folder: repairRoot, recursive: true, allowFilename: true, allowDateOnly: false,
      allowUnixTimestamp: true, cancellation: .init())
    XCTAssertEqual(repairPlan.summary.fromFilenameTimestamp, 1)
    XCTAssertEqual(repairPlan.items.first?.source, .filenameTimestamp)
    let repairResult = try PhotoDateRepair.apply(repairPlan, cancellation: .init())
    XCTAssertEqual(repairResult.repaired, 1)

    // End-to-end Rename + idempotent rescan
    let renameRoot = try tempFolder("ferry-wx-rename")
    _ = try writeJPEG(renameRoot, "mmexport1735021330123.jpg", original: nil)
    let renamePlan = try await LocalMediaArchive.scan(
      folder: renameRoot, recursive: true, images: true, videos: true,
      operation: .renameMedia, allowUnixTimestamp: true, cancellation: .init())
    XCTAssertEqual(renamePlan.items.count, 1)
    XCTAssertEqual(renamePlan.items[0].source, .filenameTimestamp)
    let renamedResult = try LocalMediaArchive.apply(renamePlan, choices: [:], cancellation: .init())
    XCTAssertEqual(renamedResult.moved, 1)
    XCTAssertEqual(renamedResult.datesUpdated, 1)
    let rescanRename = try await LocalMediaArchive.scan(
      folder: renameRoot, recursive: true, images: true, videos: true,
      operation: .renameMedia, allowUnixTimestamp: true, cancellation: .init())
    XCTAssertEqual(rescanRename.items.count, 1)
    XCTAssertFalse(
      rescanRename.needsProcessing(rescanRename.items[0], choices: [:]),
      "Whole-second truncation must keep renamed WeChat files idempotent on rescan")

    // End-to-end Archive
    let archiveRoot = try tempFolder("ferry-wx-archive")
    _ = try writeJPEG(archiveRoot, "mmexport1735021330123.jpg", original: nil)
    let archivePlan = try await LocalMediaArchive.scan(
      folder: archiveRoot, recursive: true, images: true, videos: true,
      operation: .archive, allowUnixTimestamp: true, cancellation: .init())
    XCTAssertEqual(archivePlan.items.first?.source, .filenameTimestamp)
    XCTAssertEqual(archivePlan.items.first?.month.year, 2024)
    XCTAssertEqual(archivePlan.items.first?.month.month, 12)
  }

  // MARK: - Feature 3: Duplicate Videos, Large-File Quick Filter & Smart Keeper Strategies

  func testDuplicateVideosLargeFileFullHashVerificationAndSmartKeepStrategies() throws {
    let root = try tempFolder("ferry-dup-video")
    // 1. Real video duplicates (also tests AVAssetImageGenerator thumbnail)
    let videoBytes = try Data(contentsOf: demoMP4URL)
    let v1 = root.appendingPathComponent("VID_001.mp4")
    let v2 = root.appendingPathComponent("backup/VID_001 (1).mp4")
    try FileManager.default.createDirectory(
      at: v2.deletingLastPathComponent(), withIntermediateDirectories: true)
    try videoBytes.write(to: v1)
    try videoBytes.write(to: v2)

    // 2. Large (> 2 MiB) files with IDENTICAL head & tail (64 KiB each) but different middle byte:
    // Must pass quick filter and STILL be separated by full SHA-256!
    let largeSize = (2 << 20) + 4096
    let largeA = Data(repeating: 0x41, count: largeSize)
    var largeB = largeA
    largeB[largeSize / 2] = 0x42
    try largeA.write(to: root.appendingPathComponent("large_a.mp4"))
    try largeB.write(to: root.appendingPathComponent("large_b.mp4"))
    // Plus a true duplicate of largeA
    try largeA.write(to: root.appendingPathComponent("large_a_copy.mp4"))

    // 3. Duplicate images with varied paths, copy suffixes, and creation dates for keep strategy testing
    let imgBytes = Data("identical-photo-payload".utf8)
    let shallowCopy = root.appendingPathComponent("IMG_001 (1).jpg")
    let deepClean = root.appendingPathComponent("2026/03月/IMG_001.jpg")
    let deepOldest = root.appendingPathComponent("archive/2026/IMG_001 副本.jpg")
    for url in [shallowCopy, deepClean, deepOldest] {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try imgBytes.write(to: url)
    }
    try FileManager.default.setAttributes(
      [.creationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: deepOldest.path)
    try FileManager.default.setAttributes(
      [.creationDate: Date(timeIntervalSince1970: 1_720_000_000)], ofItemAtPath: shallowCopy.path)
    try FileManager.default.setAttributes(
      [.creationDate: Date(timeIntervalSince1970: 1_730_000_000)], ofItemAtPath: deepClean.path)

    // Images only -> ignores videos
    let imagesOnly = try DuplicatePhotos.scan(
      folder: root, recursive: true, images: true, videos: false, cancellation: .init())
    XCTAssertEqual(imagesOnly.summary.images, 3)
    XCTAssertEqual(imagesOnly.summary.videos, 0)
    XCTAssertEqual(imagesOnly.groups.count, 1)

    // Videos only -> finds real mp4 group + largeA group, excludes largeB!
    let videosOnly = try DuplicatePhotos.scan(
      folder: root, recursive: true, images: false, videos: true, cancellation: .init())
    XCTAssertEqual(videosOnly.summary.images, 0)
    XCTAssertEqual(videosOnly.summary.videos, 5)
    XCTAssertEqual(videosOnly.groups.count, 2)
    XCTAssertTrue(videosOnly.groups.allSatisfy(\.isVideo))
    let largeGroup = try XCTUnwrap(
      videosOnly.groups.first { $0.photos.contains { $0.relativePath == "large_a.mp4" } })
    XCTAssertEqual(
      Set(largeGroup.photos.map(\.relativePath)), ["large_a.mp4", "large_a_copy.mp4"],
      "Different middle byte must never be grouped even when head+tail match")

    // Verify video thumbnail extraction works cleanly on real MP4
    let demoGroup = try XCTUnwrap(
      videosOnly.groups.first { $0.photos.contains { $0.relativePath == "VID_001.mp4" } })
    let videoThumb = DuplicatePhotos.thumbnail(
      demoGroup.photos[0], plan: videosOnly, cancellation: .init())
    XCTAssertNotNil(videoThumb)
    XCTAssertLessThanOrEqual(videoThumb?.width ?? 0, 144)

    // Both images and videos -> all 3 groups
    let both = try DuplicatePhotos.scan(
      folder: root, recursive: true, images: true, videos: true, cancellation: .init())
    XCTAssertEqual(both.groups.count, 3)

    // Smart keeper strategies on the image group
    let imgGroup = try XCTUnwrap(both.groups.first { !$0.isVideo })
    XCTAssertEqual(
      DuplicatePhotos.chooseKeeper(in: imgGroup, strategy: .cleanestName).relativePath,
      "2026/03月/IMG_001.jpg")
    XCTAssertEqual(
      DuplicatePhotos.chooseKeeper(in: imgGroup, strategy: .shallowestPath).relativePath,
      "IMG_001 (1).jpg")
    XCTAssertEqual(
      DuplicatePhotos.chooseKeeper(in: imgGroup, strategy: .oldestCreation).relativePath,
      "archive/2026/IMG_001 副本.jpg")
  }
}
