import CoreGraphics
import FerryCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class ImageCompressToolTests: XCTestCase {
  private func makeTempDir(_ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-compress-\(name)-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  /// Creates a synthetic photographic JPEG with rich gradient/checker detail (compressible),
  /// Display P3 ICC profile, camera EXIF, GPS coordinates, and optional non-1 orientation.
  private func writeSyntheticPhoto(
    to url: URL,
    width: Int,
    height: Int,
    utType: String = UTType.jpeg.identifier,
    quality: Double = 0.98,
    orientation: Int = 1,
    includeEXIF: Bool = true,
    includeGPS: Bool = true,
    displayP3: Bool = true,
    hasAlpha: Bool = false,
    highDetail: Bool = false
  ) throws {
    let cs =
      displayP3
      ? (CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB())
      : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
    let alphaInfo: CGImageAlphaInfo = hasAlpha ? .premultipliedLast : .noneSkipLast
    var pixelStorage: [UInt8]? = nil
    let img: CGImage
    if highDetail {
      // Deterministic photographic-like gradient + fine grain so lossy compression shrinks reliably
      // across every macOS ImageIO encoder version (macOS 14 / 15 / 26).
      var pixels = [UInt8](repeating: 255, count: width * height * 4)
      var state: UInt64 = 0x9E37_79B9_7F4A_7C15
      for y in 0..<height {
        let fy = (y * 255) / max(1, height - 1)
        for x in 0..<width {
          state = state &* 6364136223846793005 &+ 1442695040888963407
          let grain = Int((state >> 58) & 0x3F) - 32
          let fx = (x * 255) / max(1, width - 1)
          let idx = (y * width + x) * 4
          pixels[idx] = UInt8(clamping: fx + grain)
          pixels[idx + 1] = UInt8(clamping: fy + grain)
          pixels[idx + 2] = UInt8(clamping: ((fx + fy) / 2) + grain)
          pixels[idx + 3] = hasAlpha ? 220 : 255
        }
      }
      pixelStorage = pixels
      let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
      img = try XCTUnwrap(
        CGImage(
          width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
          bytesPerRow: width * 4, space: cs,
          bitmapInfo: CGBitmapInfo(
            rawValue: CGBitmapInfo.byteOrder32Big.rawValue | alphaInfo.rawValue),
          provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
      _ = pixelStorage
    } else {
      guard
        let ctx = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: cs, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | alphaInfo.rawValue)
      else {
        XCTFail("Failed to allocate synthetic image context")
        return
      }
      // Paint smooth gradient + fine pattern so lossy compression produces meaningful savings.
      for row in stride(from: 0, to: height, by: 8) {
        let t = CGFloat(row) / CGFloat(max(1, height))
        ctx.setFillColor(
          red: 0.15 + 0.7 * t, green: 0.25 + 0.5 * (1 - t), blue: 0.65,
          alpha: hasAlpha ? 0.85 : 1.0)
        ctx.fill(CGRect(x: 0, y: row, width: width, height: 8))
      }
      ctx.setFillColor(red: 0.92, green: 0.32, blue: 0.18, alpha: 1)
      ctx.fill(CGRect(x: width / 5, y: height / 4, width: width / 3, height: height / 2))
      img = try XCTUnwrap(ctx.makeImage())
    }

    var props: [CFString: Any] = [
      kCGImagePropertyOrientation: orientation
    ]
    if utType != UTType.png.identifier {
      props[kCGImageDestinationLossyCompressionQuality] = quality
    }
    if includeEXIF {
      props[kCGImagePropertyTIFFDictionary] = [
        kCGImagePropertyTIFFMake: "FUJIFILM",
        kCGImagePropertyTIFFModel: "X-T5",
        kCGImagePropertyTIFFOrientation: orientation,
      ]
      props[kCGImagePropertyExifDictionary] = [
        kCGImagePropertyExifLensModel: "XF23mmF1.4 R LM WR",
        kCGImagePropertyExifFocalLenIn35mmFilm: 35,
        kCGImagePropertyExifFNumber: 2.0,
        kCGImagePropertyExifExposureTime: 1.0 / 250.0,
        kCGImagePropertyExifISOSpeedRatings: [160],
        kCGImagePropertyExifDateTimeOriginal: "2026:12:30 14:20:00",
      ]
      props[kCGImagePropertyIPTCDictionary] = [
        kCGImagePropertyIPTCCopyrightNotice: "Copyright Ferry Test",
        kCGImagePropertyIPTCCity: "Hong Kong",
        kCGImagePropertyIPTCCountryPrimaryLocationName: "China",
      ]
    }
    if includeGPS {
      props[kCGImagePropertyGPSDictionary] = [
        kCGImagePropertyGPSLatitude: 22.3193,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 114.1694,
        kCGImagePropertyGPSLongitudeRef: "E",
      ]
    }

    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType as CFString, 1, nil)
    else {
      XCTFail("Failed to create image destination for \(utType)")
      return
    }
    CGImageDestinationAddImage(dest, img, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
  }

  func testScenePresetsAndCustomDetection() {
    var opts = ImageCompressOptions()
    XCTAssertEqual(opts.matchingPreset, .blogGallery)
    XCTAssertEqual(opts.format, .avif)
    XCTAssertEqual(opts.qualityPercent, 88)
    XCTAssertEqual(opts.maxLongEdge, .px2560)
    XCTAssertEqual(opts.exifPolicy, .keepCameraStripGPS)

    opts.applyPreset(.blogPost)
    XCTAssertEqual(opts.matchingPreset, .blogPost)
    XCTAssertEqual(opts.format, .jpeg)
    XCTAssertEqual(opts.qualityPercent, 85)
    XCTAssertEqual(opts.maxLongEdge, .px1920)
    XCTAssertEqual(opts.exifPolicy, .stripAll)

    opts.applyPreset(.webUniversal)
    XCTAssertEqual(opts.matchingPreset, .webUniversal)
    XCTAssertEqual(opts.format, .webp)
    XCTAssertEqual(opts.qualityPercent, 82)

    opts.applyPreset(.highResArchive)
    XCTAssertEqual(opts.matchingPreset, .highResArchive)
    XCTAssertEqual(opts.format, .keepOriginal)
    XCTAssertEqual(opts.maxLongEdge, .unlimited)
    XCTAssertEqual(opts.exifPolicy, .keepAll)

    // Tweaking any parameter moves out of preset match into custom mode.
    opts.qualityPercent = 83
    XCTAssertNil(opts.matchingPreset)
  }

  func testWebPEncodingThreeTierExifOrientationBakingAndDisplayP3ICC() throws {
    let root = try makeTempDir("webp-exif")
    let sourceURL = root.appendingPathComponent("street_portrait.jpg")
    // Stored as 600x400 with Orientation=6 (rotated 90° CW -> upright portrait 400x600).
    try writeSyntheticPhoto(
      to: sourceURL, width: 600, height: 400, quality: 0.98, orientation: 6,
      includeEXIF: true, includeGPS: true, displayP3: true)
    let originalBytes = try Data(contentsOf: sourceURL)

    // 1) keepCameraStripGPS -> upright 400x600 WebP, retains camera EXIF & P3 ICC, strips GPS & IPTC City
    let out1 = try makeTempDir("webp-out-cam")
    let optsCam = ImageCompressOptions(
      format: .webp, qualityPercent: 82, maxLongEdge: .unlimited, exifPolicy: .keepCameraStripGPS,
      skipIfLarger: false, customOutputFolder: out1)
    let planCam = try ImageCompressTool.scan(
      folder: root, options: optsCam, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(planCam.items.count, 1)
    XCTAssertEqual(planCam.items[0].pixelWidth, 400)
    XCTAssertEqual(planCam.items[0].pixelHeight, 600)

    let resCam = try ImageCompressTool.apply(
      planCam, selectedIDs: Set(planCam.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(resCam.succeeded, 1)
    XCTAssertEqual(resCam.failed, 0)
    let webpCamURL = out1.appendingPathComponent("street_portrait.webp")
    let webpCamData = try Data(contentsOf: webpCamURL)
    XCTAssertEqual(String(data: webpCamData.prefix(4), encoding: .ascii), "RIFF")
    XCTAssertEqual(String(data: webpCamData[8..<12], encoding: .ascii), "WEBP")

    let camSrc = try XCTUnwrap(CGImageSourceCreateWithData(webpCamData as CFData, nil))
    let camProps = try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(camSrc, 0, nil) as? [CFString: Any])
    XCTAssertEqual(camProps[kCGImagePropertyPixelWidth] as? Int, 400)
    XCTAssertEqual(camProps[kCGImagePropertyPixelHeight] as? Int, 600)
    XCTAssertEqual((camProps[kCGImagePropertyOrientation] as? Int) ?? 1, 1)
    XCTAssertNil(camProps[kCGImagePropertyGPSDictionary], "GPS must be stripped")
    let camInspect = ImageCompressTool.inspectOutputMetadata(data: webpCamData)
    XCTAssertFalse(camInspect.hasGPS)
    XCTAssertTrue(camInspect.hasColorProfile, "Display P3 ICC must be retained in WebP")
    XCTAssertTrue(camInspect.badges.contains(where: { $0.contains("X-T5") }))
    XCTAssertTrue(camInspect.badges.contains("35mm"))
    XCTAssertTrue(camInspect.badges.contains("f/2"))
    XCTAssertTrue(camInspect.badges.contains("1/250s"))
    XCTAssertTrue(camInspect.badges.contains("ISO 160"))

    // 2) stripAll -> WebP has ZERO EXIF & ZERO GPS, still upright & retains ICC
    let out2 = try makeTempDir("webp-out-strip")
    let optsStrip = ImageCompressOptions(
      format: .webp, qualityPercent: 82, maxLongEdge: .unlimited, exifPolicy: .stripAll,
      skipIfLarger: false, customOutputFolder: out2)
    let planStrip = try ImageCompressTool.scan(
      folder: root, options: optsStrip, cancellation: PhotoRepairCancellation())
    let resStrip = try ImageCompressTool.apply(
      planStrip, selectedIDs: Set(planStrip.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(resStrip.succeeded, 1)
    let stripData = try Data(contentsOf: out2.appendingPathComponent("street_portrait.webp"))
    let stripInspect = ImageCompressTool.inspectOutputMetadata(data: stripData)
    XCTAssertTrue(stripInspect.badges.isEmpty, "stripAll must remove camera EXIF")
    XCTAssertFalse(stripInspect.hasGPS)
    XCTAssertTrue(stripInspect.hasColorProfile, "stripAll must still keep ICC color profile")

    // 3) keepAll -> WebP retains BOTH camera EXIF and GPS
    let out3 = try makeTempDir("webp-out-all")
    let optsAll = ImageCompressOptions(
      format: .webp, qualityPercent: 82, maxLongEdge: .unlimited, exifPolicy: .keepAll,
      skipIfLarger: false, customOutputFolder: out3)
    let planAll = try ImageCompressTool.scan(
      folder: root, options: optsAll, cancellation: PhotoRepairCancellation())
    let resAll = try ImageCompressTool.apply(
      planAll, selectedIDs: Set(planAll.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(resAll.succeeded, 1)
    let allData = try Data(contentsOf: out3.appendingPathComponent("street_portrait.webp"))
    let allInspect = ImageCompressTool.inspectOutputMetadata(data: allData)
    XCTAssertTrue(allInspect.hasGPS, "keepAll must preserve GPS")
    XCTAssertTrue(allInspect.badges.contains(where: { $0.contains("X-T5") }))

    // Original source file must remain byte-for-byte untouched
    XCTAssertEqual(try Data(contentsOf: sourceURL), originalBytes)
  }

  func testResizeDownOnlyPreservesHeaderExifStripsGPSAndIgnoresCompressedSubfolder() throws {
    let root = try makeTempDir("jpeg-resize")
    let bigURL = root.appendingPathComponent("landscape_big.jpg")
    let smallURL = root.appendingPathComponent("small_frame.jpg")
    try writeSyntheticPhoto(
      to: bigURL, width: 3200, height: 2000, quality: 0.98, includeEXIF: true, includeGPS: true,
      highDetail: true)
    try writeSyntheticPhoto(
      to: smallURL, width: 800, height: 600, quality: 0.98, includeEXIF: true, includeGPS: true,
      highDetail: true)

    let opts = ImageCompressOptions(
      format: .jpeg, qualityPercent: 85, maxLongEdge: .px2560, exifPolicy: .keepCameraStripGPS,
      skipIfLarger: false)
    let plan = try ImageCompressTool.scan(
      folder: root, options: opts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(plan.items.count, 2)
    let res = try ImageCompressTool.apply(
      plan, selectedIDs: Set(plan.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(res.succeeded, 2)
    XCTAssertEqual(res.failed, 0)
    XCTAssertLessThan(res.outputBytes, res.originalBytes)

    let bigJPG = try Data(contentsOf: root.appendingPathComponent("Compressed/landscape_big.jpg"))
    let smallJPG = try Data(contentsOf: root.appendingPathComponent("Compressed/small_frame.jpg"))

    // Verify downscale to 2560x1600 and NO upscale on 800x600
    let bigSrc = try XCTUnwrap(CGImageSourceCreateWithData(bigJPG as CFData, nil))
    let bigProps = try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(bigSrc, 0, nil) as? [CFString: Any])
    XCTAssertEqual(bigProps[kCGImagePropertyPixelWidth] as? Int, 2560)
    XCTAssertEqual(bigProps[kCGImagePropertyPixelHeight] as? Int, 1600)

    let smallSrc = try XCTUnwrap(CGImageSourceCreateWithData(smallJPG as CFData, nil))
    let smallProps = try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(smallSrc, 0, nil) as? [CFString: Any])
    XCTAssertEqual(smallProps[kCGImagePropertyPixelWidth] as? Int, 800)
    XCTAssertEqual(smallProps[kCGImagePropertyPixelHeight] as? Int, 600)

    // Verify EXIF preserved near header (within first 64 KiB for R2 Range reads) and GPS stripped
    let exifOffset = bigJPG.range(of: Data("Exif".utf8))?.lowerBound
    XCTAssertNotNil(exifOffset)
    XCTAssertLessThan(exifOffset ?? Int.max, 65536)
    let inspected = ImageCompressTool.inspectOutputMetadata(data: bigJPG)
    XCTAssertFalse(inspected.hasGPS)
    XCTAssertTrue(inspected.badges.contains(where: { $0.contains("X-T5") }))

    // Rescanning source folder must ignore Compressed/ output subfolder
    let rescan = try ImageCompressTool.scan(
      folder: root, options: opts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(rescan.items.count, 2)
  }

  func testAVIFBlogGalleryPresetResizesDownOnlyPreservesHeaderExifAndStripsGPS() throws {
    guard ImageCompressTool.isAVIFEncodingSupported else {
      throw XCTSkip("Current macOS host/VM does not support native ImageIO AVIF encoding")
    }
    let root = try makeTempDir("avif-gallery")
    let bigURL = root.appendingPathComponent("landscape_big.jpg")
    let smallURL = root.appendingPathComponent("small_frame.jpg")
    try writeSyntheticPhoto(
      to: bigURL, width: 3200, height: 2000, quality: 0.98, includeEXIF: true, includeGPS: true,
      highDetail: true)
    try writeSyntheticPhoto(
      to: smallURL, width: 800, height: 600, quality: 0.98, includeEXIF: true, includeGPS: true,
      highDetail: true)

    var opts = ImageCompressOptions()
    opts.applyPreset(.blogGallery)  // AVIF 88%, 2560px, keepCameraStripGPS
    opts.skipIfLarger = false

    let plan = try ImageCompressTool.scan(
      folder: root, options: opts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(plan.items.count, 2)
    let res = try ImageCompressTool.apply(
      plan, selectedIDs: Set(plan.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(res.succeeded, 2)
    XCTAssertEqual(res.failed, 0)
    XCTAssertLessThan(res.outputBytes, res.originalBytes)

    let bigAVIF = try Data(contentsOf: root.appendingPathComponent("Compressed/landscape_big.avif"))
    let smallAVIF = try Data(contentsOf: root.appendingPathComponent("Compressed/small_frame.avif"))

    // Verify downscale to 2560x1600 and NO upscale on 800x600
    let bigSrc = try XCTUnwrap(CGImageSourceCreateWithData(bigAVIF as CFData, nil))
    let bigProps = try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(bigSrc, 0, nil) as? [CFString: Any])
    XCTAssertEqual(bigProps[kCGImagePropertyPixelWidth] as? Int, 2560)
    XCTAssertEqual(bigProps[kCGImagePropertyPixelHeight] as? Int, 1600)

    let smallSrc = try XCTUnwrap(CGImageSourceCreateWithData(smallAVIF as CFData, nil))
    let smallProps = try XCTUnwrap(
      CGImageSourceCopyPropertiesAtIndex(smallSrc, 0, nil) as? [CFString: Any])
    XCTAssertEqual(smallProps[kCGImagePropertyPixelWidth] as? Int, 800)
    XCTAssertEqual(smallProps[kCGImagePropertyPixelHeight] as? Int, 600)

    // Verify EXIF preserved near header (within first 64 KiB for R2 Range reads) and GPS stripped
    let exifOffset = bigAVIF.range(of: Data("Exif".utf8))?.lowerBound
    XCTAssertNotNil(exifOffset)
    XCTAssertLessThan(exifOffset ?? Int.max, 65536)
    let inspected = ImageCompressTool.inspectOutputMetadata(data: bigAVIF)
    XCTAssertFalse(inspected.hasGPS)
    XCTAssertTrue(inspected.badges.contains(where: { $0.contains("X-T5") }))

    // Rescanning source folder must ignore Compressed/ output subfolder
    let rescan = try ImageCompressTool.scan(
      folder: root, options: opts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(rescan.items.count, 2)
  }

  func testSkipIfLargerCustomOutputValidationNumberingAndSecurityGuards() throws {
    let root = try makeTempDir("guards")
    let sub = root.appendingPathComponent("album", isDirectory: true)
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

    // A tiny pre-compressed low-quality JPG will grow if re-encoded at 95% JPG
    let tinyURL = sub.appendingPathComponent("tiny.jpg")
    try writeSyntheticPhoto(
      to: tinyURL, width: 200, height: 150, quality: 0.25, includeEXIF: false, includeGPS: false)
    // A hidden file & symlink must be skipped
    try writeSyntheticPhoto(
      to: root.appendingPathComponent(".hidden.jpg"), width: 100, height: 100)
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("link.jpg"), withDestinationURL: tinyURL)

    // Custom output equal to source folder must be rejected
    let sameOpts = ImageCompressOptions(format: .jpeg, customOutputFolder: root)
    XCTAssertThrowsError(
      try ImageCompressTool.scan(
        folder: root, options: sameOpts, cancellation: PhotoRepairCancellation()))

    // skipIfLarger = true skips when compressed size >= original size
    let customOut = try makeTempDir("custom-out")
    let skipOpts = ImageCompressOptions(
      format: .jpeg, qualityPercent: 95, maxLongEdge: .unlimited, exifPolicy: .stripAll,
      skipIfLarger: true, recursive: true, preserveSubfolders: true, customOutputFolder: customOut)
    let skipPlan = try ImageCompressTool.scan(
      folder: root, options: skipOpts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(skipPlan.items.count, 1)
    XCTAssertEqual(skipPlan.summary.linksOrContainers, 1)
    let skipRes = try ImageCompressTool.apply(
      skipPlan, selectedIDs: Set(skipPlan.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(skipRes.succeeded, 0)
    XCTAssertEqual(skipRes.skippedLarger, 1)
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: customOut.appendingPathComponent("album/tiny.jpg").path))

    // skipIfLarger = false writes cleanly and second run uses non-overwriting (1) numbering
    var forceOpts = skipOpts
    forceOpts.skipIfLarger = false
    let forcePlan = try ImageCompressTool.scan(
      folder: root, options: forceOpts, cancellation: PhotoRepairCancellation())
    let firstRes = try ImageCompressTool.apply(
      forcePlan, selectedIDs: Set(forcePlan.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(firstRes.succeeded, 1)
    let secondRes = try ImageCompressTool.apply(
      forcePlan, selectedIDs: Set(forcePlan.items.map(\.id)), cancellation: PhotoRepairCancellation())
    XCTAssertEqual(secondRes.succeeded, 1)
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: customOut.appendingPathComponent("album/tiny.jpg").path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: customOut.appendingPathComponent("album/tiny (1).jpg").path))
  }

  func testLiveSinglePhotoPreviewDoesNotWriteFilesAndVerifiesMetadata() throws {
    let root = try makeTempDir("live-preview")
    let pngAlphaURL = root.appendingPathComponent("overlay.png")
    try writeSyntheticPhoto(
      to: pngAlphaURL, width: 640, height: 480, utType: UTType.png.identifier,
      includeEXIF: true, includeGPS: true, hasAlpha: true)

    let opts = ImageCompressOptions(
      format: .webp, qualityPercent: 80, maxLongEdge: .px1600, exifPolicy: .keepCameraStripGPS,
      skipIfLarger: true)
    let plan = try ImageCompressTool.scan(
      folder: root, options: opts, cancellation: PhotoRepairCancellation())
    let item = try XCTUnwrap(plan.items.first)

    let preview = try ImageCompressTool.previewSingle(
      folder: root, item: item, options: opts, cancellation: PhotoRepairCancellation())
    XCTAssertEqual(preview.itemID, item.id)
    XCTAssertEqual(preview.outputExtension, "webp")
    XCTAssertEqual(preview.originalWidth, 640)
    XCTAssertEqual(preview.compressedWidth, 640)
    XCTAssertGreaterThan(preview.compressedBytes, 0)
    XCTAssertFalse(preview.hasGPS)
    XCTAssertTrue(preview.hasColorProfile)
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: root.appendingPathComponent("Compressed").path),
      "Live preview must be strictly read-only in memory")
  }
}
