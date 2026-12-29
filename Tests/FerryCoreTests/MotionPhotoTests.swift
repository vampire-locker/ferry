import AVFoundation
import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import XCTest

@testable import FerryCore

final class MotionPhotoTests: XCTestCase {
  private func makeTempDir(_ prefix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// Loads the repository's bundled synthetic MP4 fixture so AVFoundation
  /// passthrough remuxing and metadata validation work deterministically
  /// without requiring a VideoToolbox hardware encoder in headless CI or sandbox.
  private func loadBundledMP4() throws -> Data {
    let fixture = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("engine/internal/device/fixtures/demo.mp4")
    return try Data(contentsOf: fixture)
  }

  /// Generates a real synthetic JPEG with EXIF DateTimeOriginal and optional APP1 XMP segment.
  private func makeSyntheticJPEG(
    exifDateTimeOriginal: String = "2026:07:15 14:30:00",
    xmpXML: String? = nil
  ) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(red: 0.2, green: 0.6, blue: 0.5, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let cgImage = try XCTUnwrap(ctx.makeImage())
    let raw = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(raw, UTType.jpeg.identifier as CFString, 1, nil))
    let props: [CFString: Any] = [
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: exifDateTimeOriginal
      ]
    ]
    CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    let baseData = raw as Data
    guard let xmpXML else { return baseData }

    // Inject standard APP1 XMP segment right after JPEG SOI (0xFF 0xD8).
    var payload = Data("http://ns.adobe.com/xap/1.0/\0".utf8)
    payload.append(Data(xmpXML.utf8))
    let segLen = payload.count + 2
    XCTAssertLessThan(segLen, 65535)
    var out = Data()
    out.append(baseData.prefix(2))
    out.append(contentsOf: [0xFF, 0xE1, UInt8((segLen >> 8) & 0xFF), UInt8(segLen & 0xFF)])
    out.append(payload)
    out.append(baseData.dropFirst(2))
    return out
  }

  func testDetectsMotionPhotoV2MicroVideoV1SamsungAndIgnoresStaticJPEG() async throws {
    let root = try makeTempDir("ferry-motion-detect")
    defer { try? FileManager.default.removeItem(at: root) }

    let mp4 = try loadBundledMP4()
    XCTAssertGreaterThan(mp4.count, 512)

    // 1. Plain static JPEG must NOT trigger false positive.
    let staticURL = root.appendingPathComponent("static.jpg")
    try makeSyntheticJPEG().write(to: staticURL)
    XCTAssertNil(MotionPhotoDetector.inspect(url: staticURL))

    // 2. Google Motion Photo V2 (Xiaomi HyperOS / Ultra HDR with GainMap + MotionPhoto items).
    let gainMapBytes = Data(repeating: 0xAB, count: 128)
    let xmpV2 = """
      <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description Camera:MotionPhoto="1" Camera:MotionPhotoVersion="1"
            Camera:MotionPhotoPresentationTimestampUs="150000">
            <Container:Directory>
              <rdf:Seq>
                <rdf:li rdf:parseType="Resource">
                  <Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary" Item:Padding="0"/>
                </rdf:li>
                <rdf:li rdf:parseType="Resource">
                  <Container:Item Item:Mime="image/jpeg" Item:Semantic="GainMap" Item:Length="\(gainMapBytes.count)" Item:Padding="0"/>
                </rdf:li>
                <rdf:li rdf:parseType="Resource">
                  <Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" Item:Length="\(mp4.count)" Item:Padding="0"/>
                </rdf:li>
              </rdf:Seq>
            </Container:Directory>
          </rdf:Description>
        </rdf:RDF>
      </x:xmpmeta>
      """
    let jpegV2 = try makeSyntheticJPEG(xmpXML: xmpV2)
    var v2Bytes = jpegV2
    v2Bytes.append(gainMapBytes)
    v2Bytes.append(mp4)
    let v2URL = root.appendingPathComponent("xiaomi_v2.jpg")
    try v2Bytes.write(to: v2URL)

    let v2Info = try XCTUnwrap(MotionPhotoDetector.inspect(url: v2URL))
    XCTAssertEqual(v2Info.format, .motionPhotoV2)
    XCTAssertEqual(v2Info.videoOffset, Int64(jpegV2.count + gainMapBytes.count))
    XCTAssertEqual(v2Info.videoLength, Int64(mp4.count))
    XCTAssertEqual(v2Info.presentationTimestampUs, 150_000)

    let extractedV2 = root.appendingPathComponent("v2.mp4")
    try MotionPhotoConverter.extractVideo(from: v2URL, info: v2Info, to: extractedV2)
    XCTAssertEqual(try Data(contentsOf: extractedV2), mp4)

    // 3. Google MicroVideo V1 (`GCamera:MicroVideoOffset`).
    let xmpV1 = """
      <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description GCamera:MicroVideo="1" GCamera:MicroVideoVersion="1"
            GCamera:MicroVideoOffset="\(mp4.count)" GCamera:MicroVideoPresentationTimestampUs="50000"/>
        </rdf:RDF>
      </x:xmpmeta>
      """
    let jpegV1 = try makeSyntheticJPEG(xmpXML: xmpV1)
    var v1Bytes = jpegV1
    v1Bytes.append(mp4)
    let v1URL = root.appendingPathComponent("MVIMG_v1.jpg")
    try v1Bytes.write(to: v1URL)

    let v1Info = try XCTUnwrap(MotionPhotoDetector.inspect(url: v1URL))
    XCTAssertEqual(v1Info.format, .microVideoV1)
    XCTAssertEqual(v1Info.videoOffset, Int64(jpegV1.count))
    XCTAssertEqual(v1Info.videoLength, Int64(mp4.count))
    XCTAssertEqual(v1Info.stillImageLength, Int64(jpegV1.count))

    // 4. Samsung `MotionPhoto_Data` marker with trailing `SEFT` vendor footer.
    let jpegSamsung = try makeSyntheticJPEG()
    var samsungBytes = jpegSamsung
    samsungBytes.append(Data("MotionPhoto_Data".utf8))
    samsungBytes.append(mp4)
    samsungBytes.append(Data([0x00, 0x00, 0x00, 0x08]))
    samsungBytes.append(Data("SEFT".utf8))
    let samsungURL = root.appendingPathComponent("samsung.jpg")
    try samsungBytes.write(to: samsungURL)

    let samsungInfo = try XCTUnwrap(MotionPhotoDetector.inspect(url: samsungURL))
    XCTAssertEqual(samsungInfo.format, .samsungMarker)
    XCTAssertEqual(samsungInfo.stillImageLength, Int64(jpegSamsung.count))
    XCTAssertEqual(samsungInfo.videoLength, Int64(mp4.count))
    let extractedSamsung = root.appendingPathComponent("samsung.mp4")
    try MotionPhotoConverter.extractVideo(from: samsungURL, info: samsungInfo, to: extractedSamsung)
    XCTAssertEqual(try Data(contentsOf: extractedSamsung), mp4)
  }

  func testConvertAndroidMotionPhotoToAppleLivePhotoPairMetadataAndOriginalsUntouched() async throws {
    let root = try makeTempDir("ferry-motion-live-conv")
    defer { try? FileManager.default.removeItem(at: root) }

    let mp4 = try loadBundledMP4()
    let xmp = """
      <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description GCamera:MicroVideo="1" GCamera:MicroVideoOffset="\(mp4.count)"
            GCamera:MicroVideoPresentationTimestampUs="100000"/>
        </rdf:RDF>
      </x:xmpmeta>
      """
    let stillBytes = try makeSyntheticJPEG(exifDateTimeOriginal: "2026:08:20 09:15:30", xmpXML: xmp)
    var motionBytes = stillBytes
    motionBytes.append(mp4)

    let srcURL = root.appendingPathComponent("MVIMG_20260820_091530.jpg")
    try motionBytes.write(to: srcURL)
    let sourceHashBefore = SHA256.hash(data: try Data(contentsOf: srcURL))

    let info = try XCTUnwrap(MotionPhotoDetector.inspect(url: srcURL))
    let outStill = root.appendingPathComponent("converted.jpg")
    let outMovie = root.appendingPathComponent("converted.mov")
    try await MotionPhotoConverter.exportAppleLivePhoto(
      from: srcURL, info: info, stillOutputURL: outStill, movieOutputURL: outMovie)

    // 1. Original Motion Photo must be untouched byte-for-byte.
    XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: srcURL)), sourceHashBefore)

    // 2. Output still JPEG must contain Apple MakerNote AssetIdentifier ("17") + original EXIF.
    let imgSource = try XCTUnwrap(CGImageSourceCreateWithURL(outStill as CFURL, nil))
    let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imgSource, 0, nil) as? [CFString: Any])
    let makerApple = try XCTUnwrap(props[kCGImagePropertyMakerAppleDictionary] as? [String: Any])
    let stillAssetID = try XCTUnwrap(makerApple["17"] as? String)
    XCTAssertFalse(stillAssetID.isEmpty)
    let exif = try XCTUnwrap(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
    XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:08:20 09:15:30")
    // Output still JPEG must NOT carry the appended multi-KB MP4 payload.
    XCTAssertNil(MotionPhotoDetector.inspect(url: outStill))

    // 3. Output QuickTime .mov must share the exact same content.identifier + still-image-time track.
    let asset = AVURLAsset(url: outMovie)
    let metadata = try await asset.load(.metadata)
    let contentIDItems = AVMetadataItem.metadataItems(
      from: metadata,
      filteredByIdentifier: .quickTimeMetadataContentIdentifier)
    let movAssetID = try await contentIDItems.first?.load(.stringValue)
    XCTAssertEqual(movAssetID, stillAssetID)

    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    XCTAssertEqual(videoTracks.count, 1)
    let metadataTracks = try await asset.loadTracks(withMediaType: .metadata)
    XCTAssertEqual(metadataTracks.count, 1)

    // Verify timed metadata track actually holds the still-image-time sample.
    let metaReader = try AVAssetReader(asset: asset)
    let metaOutput = AVAssetReaderTrackOutput(track: metadataTracks[0], outputSettings: nil)
    let metaAdaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: metaOutput)
    metaReader.add(metaOutput)
    XCTAssertTrue(metaReader.startReading())
    var readMetaGroups: [String] = []
    while let group = metaAdaptor.nextTimedMetadataGroup() {
      for item in group.items {
        let val = try? await item.load(.value)
        readMetaGroups.append(
          "id=\(item.identifier?.rawValue ?? "nil") key=\(String(describing: item.key)) dt=\(item.dataType ?? "nil") val=\(String(describing: val)) range=\(group.timeRange.start.seconds)...\(group.timeRange.end.seconds)"
        )
      }
    }
    let dur = try await asset.load(.duration)
    let vidSize = try await videoTracks[0].load(.naturalSize)

    XCTAssertEqual(readMetaGroups.count, 1)
    XCTAssertTrue(
      readMetaGroups[0].contains("com.apple.quicktime.still-image-time"),
      "Unexpected metadata track group: \(readMetaGroups)")

    // 4. Verify Apple's own Photos framework assembles a native PHLivePhoto from our pair!
    let (assembledLivePhoto, livePhotoInfo, livePhotoErrorCode): (PHLivePhoto?, String, Int?) =
      await withCheckedContinuation { continuation in
        var done = false
        PHLivePhoto.request(
          withResourceFileURLs: [outStill, outMovie],
          placeholderImage: nil,
          targetSize: .zero,
          contentMode: .aspectFit
        ) { photo, info in
          let degraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
          if degraded { return }
          guard !done else { return }
          done = true
          let nsError = info[PHLivePhotoInfoErrorKey] as? NSError
          continuation.resume(returning: (photo, String(describing: info), nsError?.code))
        }
      }
    let isHeadlessCI = ProcessInfo.processInfo.environment["CI"] != nil
    if isHeadlessCI && assembledLivePhoto == nil && livePhotoErrorCode == 3302 {
      // Headless CI VMs may lack the desktop Photos XPC session required by
      // PHLivePhoto.request; structural MakerApple + QuickTime metadata checks above still enforced.
      return
    }
    XCTAssertNotNil(
      assembledLivePhoto,
      "Apple PHLivePhoto.request rejected pair: info=\(livePhotoInfo) dur=\(dur.seconds) vidSize=\(vidSize) metaGroups=\(readMetaGroups) maker=\(makerApple)")
  }

  func testMotionPhotoToolScanAndApplyForBothModesAndCountsIOSPairs() async throws {
    let root = try makeTempDir("ferry-motion-tool")
    defer { try? FileManager.default.removeItem(at: root) }

    let mp4 = try loadBundledMP4()
    let xmp = """
      <x:xmpmeta xmlns:x="adobe:ns:meta/">
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description GCamera:MicroVideo="1" GCamera:MicroVideoOffset="\(mp4.count)"/>
        </rdf:RDF>
      </x:xmpmeta>
      """
    var motionBytes = try makeSyntheticJPEG(xmpXML: xmp)
    motionBytes.append(mp4)

    let androidFile = root.appendingPathComponent("MVIMG_01.jpg")
    try motionBytes.write(to: androidFile)
    try makeSyntheticJPEG().write(to: root.appendingPathComponent("static_02.jpg"))
    // Paired iOS Live Photo (HEIC + MOV with same base stem).
    try Data("heic-placeholder".utf8).write(to: root.appendingPathComponent("IMG_9001.HEIC"))
    try mp4.write(to: root.appendingPathComponent("IMG_9001.MOV"))
    // Hidden file & symlink must be skipped.
    try motionBytes.write(to: root.appendingPathComponent(".MVIMG_hidden.jpg"))
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("link.jpg"), withDestinationURL: androidFile)

    let cancel = PhotoRepairCancellation()

    // 1. Scan is strictly read-only and counts Android Motion Photos + iOS Live Photo pairs.
    let livePlan = try MotionPhotoTool.scan(
      folder: root, recursive: true, mode: .appleLivePhoto, cancellation: cancel
    ) { _ in }
    XCTAssertEqual(livePlan.summary.scannedImages, 3)
    XCTAssertEqual(livePlan.summary.androidMotionPhotos, 1)
    XCTAssertEqual(livePlan.summary.iosLivePhotoPairs, 1)
    XCTAssertEqual(livePlan.summary.linksOrContainers, 1)
    XCTAssertEqual(livePlan.items.map(\.relativePath), ["MVIMG_01.jpg"])
    XCTAssertFalse(FileManager.default.fileExists(atPath: livePlan.outputFolder.path))

    // 2. Apply Apple Live Photo mode twice -> non-overwriting numbering, originals untouched.
    let res1 = try await MotionPhotoTool.apply(livePlan, cancellation: cancel) { _ in }
    XCTAssertEqual(res1.succeeded, 1)
    XCTAssertEqual(res1.failed, 0)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: livePlan.outputFolder.appendingPathComponent("MVIMG_01.jpg").path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: livePlan.outputFolder.appendingPathComponent("MVIMG_01.mov").path))

    let res2 = try await MotionPhotoTool.apply(livePlan, cancellation: cancel) { _ in }
    XCTAssertEqual(res2.succeeded, 1)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: livePlan.outputFolder.appendingPathComponent("MVIMG_01 (1).jpg").path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: livePlan.outputFolder.appendingPathComponent("MVIMG_01 (1).mov").path))

    // 3. Apply Extract MP4 mode -> lossless raw MP4 copy.
    let mp4Plan = try MotionPhotoTool.scan(
      folder: root, recursive: true, mode: .extractMP4, cancellation: cancel
    ) { _ in }
    XCTAssertEqual(mp4Plan.items.count, 1)
    let resMP4 = try await MotionPhotoTool.apply(mp4Plan, cancellation: cancel) { _ in }
    XCTAssertEqual(resMP4.succeeded, 1)
    let extractedURL = mp4Plan.outputFolder.appendingPathComponent("MVIMG_01.mp4")
    XCTAssertEqual(try Data(contentsOf: extractedURL), mp4)

    // Source Motion Photo still byte-exact.
    XCTAssertEqual(try Data(contentsOf: androidFile), motionBytes)
  }
}
