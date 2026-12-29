import AVFoundation
import CoreMedia
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Classification of an Android Motion Photo / MicroVideo container format.
public enum MotionPhotoFormat: String, Sendable, Hashable {
  /// Google Motion Photo V2 (`Camera:MotionPhoto` + `Container:Directory` — Xiaomi HyperOS, Pixel, modern Android).
  case motionPhotoV2
  /// Google MicroVideo V1 (`GCamera:MicroVideo` + `GCamera:MicroVideoOffset` — MIUI MVIMG, older Pixel).
  case microVideoV1
  /// Samsung Motion Photo (`MotionPhoto_Data` sentinel before embedded MP4).
  case samsungMarker
  /// Generic JPEG with a validated trailing ISO BMFF MP4 box chain after JPEG EOI.
  case embeddedMP4

  public var label: String {
    switch self {
    case .motionPhotoV2: return "Motion Photo"
    case .microVideoV1: return "MicroVideo"
    case .samsungMarker: return "Samsung Motion Photo"
    case .embeddedMP4: return L10n.text("内嵌 MP4 动态照片")
    }
  }
}

/// Validated byte layout of an Android Motion Photo single-file JPEG.
public struct MotionPhotoInfo: Sendable, Hashable {
  public let fileSize: Int64
  public let stillImageLength: Int64
  public let videoOffset: Int64
  public let videoLength: Int64
  public let videoMIME: String
  public let format: MotionPhotoFormat
  public let presentationTimestampUs: Int64?

  public init(
    fileSize: Int64,
    stillImageLength: Int64,
    videoOffset: Int64,
    videoLength: Int64,
    videoMIME: String = "video/mp4",
    format: MotionPhotoFormat,
    presentationTimestampUs: Int64? = nil
  ) {
    self.fileSize = fileSize
    self.stillImageLength = stillImageLength
    self.videoOffset = videoOffset
    self.videoLength = videoLength
    self.videoMIME = videoMIME
    self.format = format
    self.presentationTimestampUs = presentationTimestampUs
  }
}

/// Read-only detector for single-file Android Motion Photos (JPEG + appended MP4).
/// Performs bounded reads and validates actual ISO BMFF (`ftyp` + box chain)
/// structure so ordinary static JPEGs never produce false positives.
public enum MotionPhotoDetector {
  private static let maxHeaderScanBytes = 512 * 1024
  private static let maxTailScanBytes = 64 * 1024 * 1024
  private static let minValidVideoBytes: Int64 = 512
  private static let samsungSentinel = Data("MotionPhoto_Data".utf8)
  private static let xmpPrefix = Data("http://ns.adobe.com/xap/1.0/\0".utf8)
  private static let knownBrands: Set<String> = [
    "mp41", "mp42", "isom", "iso2", "iso5", "iso6", "avc1", "hvc1", "hev1",
    "mp71", "mmp4", "M4V ", "M4A ", "qt  ", "3gp4", "3gp5", "3gp6", "3g2a",
    "dash", "msdh", "msix",
  ]
  private static let knownTopLevelBoxes: Set<String> = [
    "ftyp", "moov", "mdat", "free", "skip", "wide", "uuid", "meta", "pnot",
    "pdin", "moof", "mfra", "styp", "sidx", "ssix", "prft", "udta",
  ]

  public static func isCandidateJPEGFilename(_ name: String) -> Bool {
    let ext = (name as NSString).pathExtension.lowercased()
    return ["jpg", "jpeg", "jpe", "jfif"].contains(ext)
  }

  /// Read-only inspection by file URL. Never follows symlinks or modifies files.
  public static func inspect(url: URL) -> MotionPhotoInfo? {
    guard url.isFileURL else { return nil }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
    return inspect(fd: fd, fileSize: st.st_size)
  }

  /// Read-only inspection on an already-opened regular file descriptor.
  public static func inspect(fd: Int32, fileSize: Int64) -> MotionPhotoInfo? {
    guard fileSize >= minValidVideoBytes + 64 else { return nil }
    guard let magic = readBytes(fd: fd, offset: 0, length: 2), magic.count == 2,
      magic[0] == 0xFF, magic[1] == 0xD8
    else { return nil }

    // Stage 1: Parse JPEG APP1 XMP metadata (fast O(1) header scan).
    let xmpChunks = extractXMPPayloads(fd: fd, fileSize: fileSize)
    if !xmpChunks.isEmpty {
      let combinedXMP = xmpChunks.joined(separator: "\n")
      if let xmpMatch = resolveFromXMP(combinedXMP, fd: fd, fileSize: fileSize) {
        return xmpMatch
      }
    }

    // Stage 2: Bounded fallback for Samsung `MotionPhoto_Data` or headerless
    // embedded MP4 appended after JPEG EOI (`FF D9`).
    guard fileSize <= Int64(maxTailScanBytes) else { return nil }
    return scanFallbackEmbeddedMP4(fd: fd, fileSize: fileSize)
  }

  // MARK: - XMP Parsing

  private struct XMPDirectoryItem {
    let mime: String
    let semantic: String
    let length: Int64
    let padding: Int64
  }

  private static func extractXMPPayloads(fd: Int32, fileSize: Int64) -> [String] {
    let limit = min(fileSize, Int64(maxHeaderScanBytes))
    guard let header = readBytes(fd: fd, offset: 0, length: Int(limit)), header.count >= 4 else {
      return []
    }
    var payloads: [String] = []
    var pos = 2
    while pos + 4 <= header.count {
      if header[pos] != 0xFF { break }
      while pos < header.count && header[pos] == 0xFF { pos += 1 }
      guard pos < header.count else { break }
      let marker = header[pos]
      pos += 1
      // End of header scan at Start of Scan (0xDA) or End of Image (0xD9).
      if marker == 0xDA || marker == 0xD9 { break }
      // Standalone markers without length field.
      if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { continue }
      guard pos + 2 <= header.count else { break }
      let segLen = (Int(header[pos]) << 8) | Int(header[pos + 1])
      guard segLen >= 2 else { break }
      let payloadStart = pos + 2
      let payloadEnd = pos + segLen
      guard payloadEnd <= header.count else { break }
      if marker == 0xE1 {  // APP1
        let segment = header[payloadStart..<payloadEnd]
        if segment.count > xmpPrefix.count,
          segment.prefix(xmpPrefix.count).elementsEqual(xmpPrefix)
        {
          let xmlBytes = segment.dropFirst(xmpPrefix.count)
          if let xml = String(data: Data(xmlBytes), encoding: .utf8)
            ?? String(data: Data(xmlBytes), encoding: .isoLatin1)
          {
            payloads.append(xml)
          }
        }
      }
      pos = payloadEnd
    }
    return payloads
  }

  private static func resolveFromXMP(_ xml: String, fd: Int32, fileSize: Int64) -> MotionPhotoInfo? {
    let presentationUs =
      parseInt64Value(xml, key: "MotionPhotoPresentationTimestampUs")
      ?? parseInt64Value(xml, key: "MicroVideoPresentationTimestampUs")

    // 1. Google Motion Photo V2 (`Camera:MotionPhoto="1"` + `Container:Directory`)
    let items = parseDirectoryItems(xml)
    if let motionIndex = items.firstIndex(where: { item in
      item.semantic.caseInsensitiveCompare("MotionPhoto") == .orderedSame
        || item.mime.lowercased().hasPrefix("video/")
    }) {
      let item = items[motionIndex]
      if item.length >= minValidVideoBytes {
        var trailingBytes: Int64 = 0
        for idx in motionIndex..<items.count {
          trailingBytes += max(0, items[idx].length)
          if idx > motionIndex {
            trailingBytes += max(0, items[idx].padding)
          }
        }
        let candidates = [
          fileSize - trailingBytes,
          fileSize - item.length,
          fileSize - trailingBytes - max(0, item.padding),
        ]
        for candidate in candidates {
          if let validated = validateMP4Near(
            fd: fd, fileSize: fileSize, expectedOffset: candidate,
            expectedLength: item.length, window: 64)
          {
            let stillEnd = trimmedJPEGEnd(fd: fd, upperBound: validated.offset)
            return MotionPhotoInfo(
              fileSize: fileSize,
              stillImageLength: stillEnd,
              videoOffset: validated.offset,
              videoLength: validated.length,
              videoMIME: item.mime.isEmpty ? "video/mp4" : item.mime,
              format: .motionPhotoV2,
              presentationTimestampUs: presentationUs)
          }
        }
      }
    }

    // 2. Google MicroVideo V1 (`GCamera:MicroVideo="1"` + `GCamera:MicroVideoOffset`)
    if let microOffset = parseInt64Value(xml, key: "MicroVideoOffset"),
      microOffset >= minValidVideoBytes, microOffset < fileSize
    {
      let candidate = fileSize - microOffset
      if let validated = validateMP4Near(
        fd: fd, fileSize: fileSize, expectedOffset: candidate,
        expectedLength: microOffset, window: 64)
      {
        let stillEnd = trimmedJPEGEnd(fd: fd, upperBound: validated.offset)
        return MotionPhotoInfo(
          fileSize: fileSize,
          stillImageLength: stillEnd,
          videoOffset: validated.offset,
          videoLength: validated.length,
          videoMIME: "video/mp4",
          format: .microVideoV1,
          presentationTimestampUs: presentationUs)
      }
    }

    return nil
  }

  private static func parseDirectoryItems(_ xml: String) -> [XMPDirectoryItem] {
    // Match `<Container:Item .../>` or `<Container:Item>...</Container:Item>` blocks.
    let pattern = #"<[A-Za-z0-9_]+:Item\b([^>]*)(?:/>|>([\s\S]*?)</[A-Za-z0-9_]+:Item>)"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
    let range = NSRange(xml.startIndex..., in: xml)
    let matches = regex.matches(in: xml, options: [], range: range)
    var result: [XMPDirectoryItem] = []
    for match in matches {
      let attrs =
        Range(match.range(at: 1), in: xml).map { String(xml[$0]) } ?? ""
      let body =
        Range(match.range(at: 2), in: xml).map { String(xml[$0]) } ?? ""
      let combined = attrs + "\n" + body
      let mime = parseStringValue(combined, key: "Mime") ?? ""
      let semantic = parseStringValue(combined, key: "Semantic") ?? ""
      let length = parseInt64Value(combined, key: "Length") ?? 0
      let padding = parseInt64Value(combined, key: "Padding") ?? 0
      if !mime.isEmpty || !semantic.isEmpty || length > 0 {
        result.append(
          XMPDirectoryItem(mime: mime, semantic: semantic, length: length, padding: padding))
      }
    }
    return result
  }

  private static func parseStringValue(_ xml: String, key: String) -> String? {
    let escaped = NSRegularExpression.escapedPattern(for: key)
    let attrPattern = #"(?:[A-Za-z0-9_]+:)?\#(escaped)\s*=\s*"([^"]*)""#
    if let regex = try? NSRegularExpression(pattern: attrPattern),
      let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
      let r = Range(match.range(at: 1), in: xml)
    {
      return String(xml[r])
    }
    let elemPattern = #"<(?:[A-Za-z0-9_]+:)?\#(escaped)\b[^>]*>([^<]+)</(?:[A-Za-z0-9_]+:)?\#(escaped)>"#
    if let regex = try? NSRegularExpression(pattern: elemPattern),
      let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
      let r = Range(match.range(at: 1), in: xml)
    {
      return String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return nil
  }

  private static func parseInt64Value(_ xml: String, key: String) -> Int64? {
    guard let raw = parseStringValue(xml, key: key) else { return nil }
    return Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  // MARK: - Fallback Scanner (Samsung MotionPhoto_Data & Trailing MP4)

  private static func scanFallbackEmbeddedMP4(fd: Int32, fileSize: Int64) -> MotionPhotoInfo? {
    // Stream through the file in 1 MiB overlapping chunks looking for either
    // `MotionPhoto_Data` or an ISO BMFF `ftyp` header after the primary image.
    let chunkSize = 1 << 20
    let overlap = 64
    var offset: Int64 = 0

    while offset < fileSize {
      let toRead = Int(min(Int64(chunkSize + overlap), fileSize - offset))
      guard let data = readBytes(fd: fd, offset: offset, length: toRead), !data.isEmpty else {
        break
      }

      // Priority A: Samsung `MotionPhoto_Data` sentinel.
      if let sentinelRange = data.range(of: samsungSentinel) {
        let candidate = offset + Int64(sentinelRange.upperBound)
        if let validated = validateMP4At(fd: fd, fileSize: fileSize, offset: candidate) {
          let stillEnd = trimmedJPEGEnd(fd: fd, upperBound: offset + Int64(sentinelRange.lowerBound))
          return MotionPhotoInfo(
            fileSize: fileSize,
            stillImageLength: stillEnd,
            videoOffset: validated.offset,
            videoLength: validated.length,
            videoMIME: "video/mp4",
            format: .samsungMarker,
            presentationTimestampUs: nil)
        }
      }

      // Priority B: Scan for `"ftyp"` 4CC after first 4 KiB (avoiding JPEG headers).
      let ftypBytes = Data([0x66, 0x74, 0x79, 0x70])
      var searchStart = data.startIndex
      while let found = data.range(of: ftypBytes, in: searchStart..<data.endIndex) {
        let candidate = offset + Int64(found.lowerBound) - 4
        if candidate >= 4096,
          let validated = validateMP4At(fd: fd, fileSize: fileSize, offset: candidate)
        {
          // Confirm a JPEG EOI (`FF D9`) precedes the embedded MP4.
          let stillEnd = trimmedJPEGEnd(fd: fd, upperBound: validated.offset)
          if stillEnd >= 2,
            let eoi = readBytes(fd: fd, offset: stillEnd - 2, length: 2),
            eoi.count == 2, eoi[0] == 0xFF, eoi[1] == 0xD9
          {
            return MotionPhotoInfo(
              fileSize: fileSize,
              stillImageLength: stillEnd,
              videoOffset: validated.offset,
              videoLength: validated.length,
              videoMIME: "video/mp4",
              format: .embeddedMP4,
              presentationTimestampUs: nil)
          }
        }
        searchStart = found.upperBound
      }

      if offset + Int64(data.count) >= fileSize { break }
      offset += Int64(chunkSize)
    }
    return nil
  }

  // MARK: - ISO BMFF Structural Validation

  private static func validateMP4Near(
    fd: Int32, fileSize: Int64, expectedOffset: Int64, expectedLength: Int64?, window: Int64
  ) -> (offset: Int64, length: Int64)? {
    if let exact = validateMP4At(fd: fd, fileSize: fileSize, offset: expectedOffset) {
      return exact
    }
    let start = max(64, expectedOffset - window)
    let end = min(fileSize - 16, expectedOffset + window)
    guard end > start else { return nil }
    guard let probe = readBytes(fd: fd, offset: start, length: Int(end - start + 16)) else {
      return nil
    }
    let ftyp = Data([0x66, 0x74, 0x79, 0x70])
    var search = probe.startIndex
    while let match = probe.range(of: ftyp, in: search..<probe.endIndex) {
      let candidate = start + Int64(match.lowerBound) - 4
      if let valid = validateMP4At(fd: fd, fileSize: fileSize, offset: candidate) {
        if let expectedLength, abs(valid.length - expectedLength) > window + 1024 {
          search = match.upperBound
          continue
        }
        return valid
      }
      search = match.upperBound
    }
    return nil
  }

  /// Validates an ISO BMFF container starting at `offset`:
  /// - Starts with a well-formed `ftyp` box bearing a recognized MP4/QuickTime brand;
  /// - Subsequent top-level boxes parse cleanly without overflow;
  /// - Contains both `moov` and `mdat` boxes;
  /// - Reaches EOF (or cleanly terminates before a trailing vendor footer like Samsung `SEFT`).
  private static func validateMP4At(
    fd: Int32, fileSize: Int64, offset: Int64
  ) -> (offset: Int64, length: Int64)? {
    guard offset >= 64, offset + minValidVideoBytes <= fileSize else { return nil }
    guard let head = readBytes(fd: fd, offset: offset, length: 16), head.count == 16 else {
      return nil
    }
    let ftypSize = Int64(readBE32(head, at: 0))
    let ftypType = ascii4CC(head, at: 4)
    let majorBrand = ascii4CC(head, at: 8)
    guard ftypType == "ftyp", ftypSize >= 16, ftypSize <= 512, offset + ftypSize <= fileSize,
      knownBrands.contains(majorBrand)
    else { return nil }

    var cursor = offset + ftypSize
    var sawMoov = false
    var sawMdat = false
    var boxCount = 1
    let maxBoxes = 64

    while cursor + 8 <= fileSize && boxCount < maxBoxes {
      guard let boxHeader = readBytes(fd: fd, offset: cursor, length: 16), boxHeader.count >= 8
      else { break }
      let rawSize = UInt64(readBE32(boxHeader, at: 0))
      let boxType = ascii4CC(boxHeader, at: 4)
      guard knownTopLevelBoxes.contains(boxType) else { break }

      let boxSize: Int64
      if rawSize == 0 {
        boxSize = fileSize - cursor
      } else if rawSize == 1 {
        guard boxHeader.count == 16 else { break }
        let extSize = readBE64(boxHeader, at: 8)
        guard extSize >= 16, extSize <= UInt64(fileSize - cursor) else { break }
        boxSize = Int64(extSize)
      } else {
        guard rawSize >= 8, rawSize <= UInt64(fileSize - cursor) else { break }
        boxSize = Int64(rawSize)
      }

      if boxType == "moov" { sawMoov = true }
      if boxType == "mdat" { sawMdat = true }
      cursor += boxSize
      boxCount += 1
    }

    let length = cursor - offset
    guard sawMoov, sawMdat, length >= minValidVideoBytes else { return nil }
    // Allow either exact EOF match or a bounded trailing vendor footer (e.g. Samsung SEFT).
    let trailing = fileSize - cursor
    if trailing == 0 {
      return (offset, length)
    }
    if trailing > 0 && trailing <= 4096,
      let tail = readBytes(fd: fd, offset: fileSize - 4, length: 4),
      ascii4CC(tail, at: 0) == "SEFT"
    {
      return (offset, length)
    }
    return nil
  }

  /// Finds the JPEG End-Of-Image (`FF D9`) at or immediately before `upperBound`
  /// so exported still JPEGs exclude any padding/sentinels before the MP4.
  private static func trimmedJPEGEnd(fd: Int32, upperBound: Int64) -> Int64 {
    let probeLen = Int(min(upperBound, 256))
    guard probeLen >= 2,
      let tail = readBytes(fd: fd, offset: upperBound - Int64(probeLen), length: probeLen)
    else { return upperBound }
    for idx in stride(from: tail.count - 2, through: 0, by: -1) {
      if tail[idx] == 0xFF && tail[idx + 1] == 0xD9 {
        return (upperBound - Int64(probeLen)) + Int64(idx + 2)
      }
    }
    return upperBound
  }

  private static func readBytes(fd: Int32, offset: Int64, length: Int) -> Data? {
    guard offset >= 0, length > 0 else { return nil }
    var buffer = Data(count: length)
    var total = 0
    while total < length {
      let n = buffer.withUnsafeMutableBytes { raw -> ssize_t in
        pread(fd, raw.baseAddress!.advanced(by: total), length - total, off_t(offset) + off_t(total))
      }
      if n == 0 { break }
      if n < 0 {
        if errno == EINTR { continue }
        return nil
      }
      total += n
    }
    if total == 0 { return nil }
    if total < length { buffer.removeSubrange(total..<length) }
    return buffer
  }

  private static func readBE32(_ data: Data, at offset: Int) -> UInt32 {
    (UInt32(data[offset]) << 24)
      | (UInt32(data[offset + 1]) << 16)
      | (UInt32(data[offset + 2]) << 8)
      | UInt32(data[offset + 3])
  }

  private static func readBE64(_ data: Data, at offset: Int) -> UInt64 {
    (UInt64(readBE32(data, at: offset)) << 32) | UInt64(readBE32(data, at: offset + 4))
  }

  private static func ascii4CC(_ data: Data, at offset: Int) -> String {
    String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
  }
}

/// Lossless video extractor and Apple Live Photo pair generator for Android Motion Photos.
/// Never modifies or deletes the source JPEG file.
public enum MotionPhotoConverter {
  /// Losslessly copies the embedded MP4 byte range from an Android Motion Photo
  /// JPEG into `destinationURL` (atomically via temp file + rename, or direct
  /// write to an empty temp path). Zero re-encoding.
  public static func extractVideo(
    from sourceURL: URL,
    info: MotionPhotoInfo,
    to destinationURL: URL,
    cancellation: PhotoRepairCancellation? = nil
  ) throws {
    let srcFD = open(sourceURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard srcFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(srcFD) }
    try extractVideo(fromFD: srcFD, info: info, to: destinationURL, cancellation: cancellation)
  }

  public static func extractVideo(
    fromFD srcFD: Int32,
    info: MotionPhotoInfo,
    to destinationURL: URL,
    cancellation: PhotoRepairCancellation? = nil
  ) throws {
    let dstFD = open(
      destinationURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard dstFD >= 0 else { throw LocalImageFiles.systemError() }
    var succeeded = false
    defer {
      close(dstFD)
      if !succeeded { _ = unlink(destinationURL.path) }
    }

    var remaining = info.videoLength
    var cursor = info.videoOffset
    var buffer = [UInt8](repeating: 0, count: 1 << 20)
    while remaining > 0 {
      if cancellation?.isCancelled == true { throw CancellationError() }
      let chunk = Int(min(Int64(buffer.count), remaining))
      let n = buffer.withUnsafeMutableBytes { pread(srcFD, $0.baseAddress, chunk, off_t(cursor)) }
      if n == 0 {
        throw EngineFailure(L10n.text("读取动态照片内嵌视频时遇到文件意外截断。"))
      }
      if n < 0 {
        if errno == EINTR { continue }
        throw LocalImageFiles.systemError()
      }
      var written = 0
      while written < n {
        let w = buffer.withUnsafeBytes {
          write(dstFD, $0.baseAddress!.advanced(by: written), n - written)
        }
        if w < 0 {
          if errno == EINTR { continue }
          throw LocalImageFiles.systemError()
        }
        written += w
      }
      cursor += Int64(n)
      remaining -= Int64(n)
    }

    if let st = try? LocalImageFiles.checkedStat(srcFD) {
      try? PhotoDateRepair.setDates(dstFD, created: st.st_birthtimespec, modified: st.st_mtimespec)
    }
    guard fsync(dstFD) == 0 else { throw LocalImageFiles.systemError() }
    succeeded = true
  }

  /// Generates an Apple Photos / PHLivePhotoView compatible Live Photo pair
  /// (`stillOutputURL` .jpg + `movieOutputURL` .mov) sharing a fresh
  /// `AssetIdentifier` UUID, without modifying the source Android Motion Photo.
  /// Both image pixels and video/audio streams use lossless passthrough where supported.
  public static func exportAppleLivePhoto(
    from sourceURL: URL,
    info: MotionPhotoInfo,
    stillOutputURL: URL,
    movieOutputURL: URL,
    cancellation: PhotoRepairCancellation? = nil
  ) async throws {
    let srcFD = open(sourceURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard srcFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(srcFD) }
    try await exportAppleLivePhoto(
      fromFD: srcFD, info: info, stillOutputURL: stillOutputURL, movieOutputURL: movieOutputURL,
      cancellation: cancellation)
  }

  public static func exportAppleLivePhoto(
    fromFD srcFD: Int32,
    info: MotionPhotoInfo,
    stillOutputURL: URL,
    movieOutputURL: URL,
    cancellation: PhotoRepairCancellation? = nil
  ) async throws {
    if cancellation?.isCancelled == true { throw CancellationError() }
    let srcStat = try LocalImageFiles.checkedStat(srcFD)
    let assetID = UUID().uuidString.uppercased()

    // 1. Read clean still JPEG portion (excluding appended MP4) and inject
    // Apple MakerNote asset identifier ("17") losslessly via ImageIO.
    let stillData = try readExact(fd: srcFD, offset: 0, length: info.stillImageLength)
    try writeTaggedStillJPEG(
      stillData: stillData, assetID: assetID, to: stillOutputURL, sourceStat: srcStat)

    // 2. Extract embedded MP4 to a private temp file and remux into QuickTime .mov
    // with `com.apple.quicktime.content.identifier` + `still-image-time` metadata track.
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Ferry-liveconv-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: tempDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let tempMP4 = tempDir.appendingPathComponent("embedded.mp4")
    do {
      try extractVideo(fromFD: srcFD, info: info, to: tempMP4, cancellation: cancellation)
      try await remuxToLivePhotoMOV(
        sourceMP4: tempMP4,
        destinationMOV: movieOutputURL,
        assetID: assetID,
        presentationTimestampUs: info.presentationTimestampUs,
        cancellation: cancellation)
      applyStatDates(to: movieOutputURL, sourceStat: srcStat)
    } catch {
      try? FileManager.default.removeItem(at: stillOutputURL)
      try? FileManager.default.removeItem(at: movieOutputURL)
      throw error
    }
  }

  private static func writeTaggedStillJPEG(
    stillData: Data, assetID: String, to destinationURL: URL, sourceStat: stat
  ) throws {
    guard let source = CGImageSourceCreateWithData(stillData as CFData, nil) else {
      throw EngineFailure(L10n.text("无法读取动态照片的静态图像数据。"))
    }
    guard
      let destination = CGImageDestinationCreateWithURL(
        destinationURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else {
      throw EngineFailure(L10n.text("无法创建目标 JPEG 文件。"))
    }

    var existingMaker =
      (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[
        kCGImagePropertyMakerAppleDictionary
      ] as? [String: Any] ?? [:]
    existingMaker["17"] = assetID

    let copyOptions: [CFString: Any] = [
      kCGImageDestinationMergeMetadata: true,
      kCGImagePropertyMakerAppleDictionary: existingMaker,
    ]
    var cfError: Unmanaged<CFError>?
    if !CGImageDestinationCopyImageSource(destination, source, copyOptions as CFDictionary, &cfError)
    {
      // Fallback: preserve all metadata with standard add+finalize if raw copy fails.
      var props =
        (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
      props[kCGImagePropertyMakerAppleDictionary] = existingMaker
      CGImageDestinationAddImageFromSource(destination, source, 0, props as CFDictionary)
      guard CGImageDestinationFinalize(destination) else {
        let message =
          cfError?.takeRetainedValue().localizedDescription
          ?? L10n.text("写入实况照片静态图失败。")
        try? FileManager.default.removeItem(at: destinationURL)
        throw EngineFailure(message)
      }
    } else {
      _ = cfError?.takeRetainedValue()
    }
    applyStatDates(to: destinationURL, sourceStat: sourceStat)
  }

  private static func remuxToLivePhotoMOV(
    sourceMP4: URL,
    destinationMOV: URL,
    assetID: String,
    presentationTimestampUs: Int64?,
    cancellation: PhotoRepairCancellation?
  ) async throws {
    do {
      try await runLivePhotoWriter(
        sourceMP4: sourceMP4, destinationMOV: destinationMOV, assetID: assetID,
        presentationTimestampUs: presentationTimestampUs, passthrough: true,
        cancellation: cancellation)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      // Fallback to H.264/AAC re-encode only if passthrough rejects an unusual stream.
      try? FileManager.default.removeItem(at: destinationMOV)
      try await runLivePhotoWriter(
        sourceMP4: sourceMP4, destinationMOV: destinationMOV, assetID: assetID,
        presentationTimestampUs: presentationTimestampUs, passthrough: false,
        cancellation: cancellation)
    }
  }

  private static func runLivePhotoWriter(
    sourceMP4: URL,
    destinationMOV: URL,
    assetID: String,
    presentationTimestampUs: Int64?,
    passthrough: Bool,
    cancellation: PhotoRepairCancellation?
  ) async throws {
    let asset = AVURLAsset(url: sourceMP4)
    let duration = try await asset.load(.duration)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    guard let videoTrack = videoTracks.first else {
      throw EngineFailure(L10n.text("内嵌视频不包含有效视频轨道。"))
    }
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let audioTrack = audioTracks.first

    let reader = try AVAssetReader(asset: asset)
    let writer = try AVAssetWriter(outputURL: destinationMOV, fileType: .mov)

    // Container-level QuickTime content identifier tying .mov to .jpg MakerApple["17"].
    let contentIDItem = AVMutableMetadataItem()
    contentIDItem.keySpace = .quickTimeMetadata
    contentIDItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
    contentIDItem.value = assetID as NSString
    contentIDItem.dataType = kCMMetadataBaseDataType_UTF8 as String
    writer.metadata = [contentIDItem]

    // Video track
    let videoTransform = try await videoTrack.load(.preferredTransform)
    let naturalSize = try await videoTrack.load(.naturalSize)
    let videoFormatHints = try await videoTrack.load(.formatDescriptions)
    let readerVideoOutput: AVAssetReaderTrackOutput
    let writerVideoInput: AVAssetWriterInput
    if passthrough {
      readerVideoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
      writerVideoInput = AVAssetWriterInput(
        mediaType: .video, outputSettings: nil, sourceFormatHint: videoFormatHints.first)
    } else {
      readerVideoOutput = AVAssetReaderTrackOutput(
        track: videoTrack,
        outputSettings: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
      let width = max(2, Int(abs(naturalSize.width).rounded()))
      let height = max(2, Int(abs(naturalSize.height).rounded()))
      writerVideoInput = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264,
          AVVideoWidthKey: width,
          AVVideoHeightKey: height,
        ])
    }
    readerVideoOutput.alwaysCopiesSampleData = false
    writerVideoInput.expectsMediaDataInRealTime = false
    writerVideoInput.transform = videoTransform
    guard reader.canAdd(readerVideoOutput), writer.canAdd(writerVideoInput) else {
      throw EngineFailure(L10n.text("无法初始化实况视频编码管道。"))
    }
    reader.add(readerVideoOutput)
    writer.add(writerVideoInput)

    // Optional audio track
    var readerAudioOutput: AVAssetReaderTrackOutput?
    var writerAudioInput: AVAssetWriterInput?
    if let audioTrack {
      let audioHints = try await audioTrack.load(.formatDescriptions)
      let rAudio: AVAssetReaderTrackOutput
      let wAudio: AVAssetWriterInput
      if passthrough {
        rAudio = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        wAudio = AVAssetWriterInput(
          mediaType: .audio, outputSettings: nil, sourceFormatHint: audioHints.first)
      } else {
        rAudio = AVAssetReaderTrackOutput(
          track: audioTrack,
          outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        wAudio = AVAssetWriterInput(
          mediaType: .audio,
          outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 64_000,
          ])
      }
      rAudio.alwaysCopiesSampleData = false
      wAudio.expectsMediaDataInRealTime = false
      if reader.canAdd(rAudio) && writer.canAdd(wAudio) {
        reader.add(rAudio)
        writer.add(wAudio)
        readerAudioOutput = rAudio
        writerAudioInput = wAudio
      }
    }

    // Timed metadata track (`com.apple.quicktime.still-image-time`) required by Apple Photos.
    let stillImageTimeSpec: [String: Any] = [
      kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
        "mdta/com.apple.quicktime.still-image-time",
      kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
        kCMMetadataBaseDataType_SInt8 as String,
    ]
    var metaFormatDesc: CMFormatDescription?
    let metaStatus = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
      allocator: kCFAllocatorDefault,
      metadataType: kCMMetadataFormatType_Boxed,
      metadataSpecifications: [stillImageTimeSpec] as CFArray,
      formatDescriptionOut: &metaFormatDesc)
    guard metaStatus == noErr, let metaFormatDesc else {
      throw EngineFailure(L10n.text("无法创建实况照片时间元数据轨道。"))
    }
    let metaInput = AVAssetWriterInput(
      mediaType: .metadata, outputSettings: nil, sourceFormatHint: metaFormatDesc)
    metaInput.expectsMediaDataInRealTime = false
    let metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metaInput)
    guard writer.canAdd(metaInput) else {
      throw EngineFailure(L10n.text("无法附加实况照片时间元数据轨道。"))
    }
    writer.add(metaInput)

    guard reader.startReading(), writer.startWriting() else {
      throw reader.error ?? writer.error ?? EngineFailure(L10n.text("无法启动实况视频封装。"))
    }
    writer.startSession(atSourceTime: .zero)

    // Write the still-image-time marker once.
    let clampedStillSeconds: Double
    if let us = presentationTimestampUs, us >= 0 {
      let maxSec = duration.isNumeric && duration.seconds > 0 ? max(0, duration.seconds - 0.05) : 0
      clampedStillSeconds = min(Double(us) / 1_000_000.0, maxSec)
    } else {
      clampedStillSeconds = 0
    }
    let stillMarkerItem = AVMutableMetadataItem()
    stillMarkerItem.keySpace = .quickTimeMetadata
    stillMarkerItem.key = "com.apple.quicktime.still-image-time" as NSString
    stillMarkerItem.value = NSNumber(value: Int8(0))
    stillMarkerItem.dataType = kCMMetadataBaseDataType_SInt8 as String
    let stillTimeRange = CMTimeRange(
      start: CMTime(seconds: clampedStillSeconds, preferredTimescale: 600),
      duration: CMTime(value: 1, timescale: 600))
    metaAdaptor.append(AVTimedMetadataGroup(items: [stillMarkerItem], timeRange: stillTimeRange))
    metaInput.markAsFinished()

    // Interleave video and audio buffers until both reach EOF.
    var videoDone = false
    var audioDone = readerAudioOutput == nil
    while !videoDone || !audioDone {
      if cancellation?.isCancelled == true {
        reader.cancelReading()
        writer.cancelWriting()
        throw CancellationError()
      }
      var progressed = false
      if !videoDone && writerVideoInput.isReadyForMoreMediaData {
        if let sample = readerVideoOutput.copyNextSampleBuffer() {
          if !writerVideoInput.append(sample) {
            reader.cancelReading()
            writer.cancelWriting()
            throw writer.error ?? EngineFailure(L10n.text("写入实况视频帧失败。"))
          }
          progressed = true
        } else {
          writerVideoInput.markAsFinished()
          videoDone = true
          progressed = true
        }
      }
      if !audioDone, let rAudio = readerAudioOutput, let wAudio = writerAudioInput,
        wAudio.isReadyForMoreMediaData
      {
        if let sample = rAudio.copyNextSampleBuffer() {
          if !wAudio.append(sample) {
            reader.cancelReading()
            writer.cancelWriting()
            throw writer.error ?? EngineFailure(L10n.text("写入实况音频帧失败。"))
          }
          progressed = true
        } else {
          wAudio.markAsFinished()
          audioDone = true
          progressed = true
        }
      }
      if !progressed {
        try await Task.sleep(nanoseconds: 2_000_000)
      }
    }

    if reader.status == .failed {
      writer.cancelWriting()
      throw reader.error ?? EngineFailure(L10n.text("读取动态照片内嵌视频失败。"))
    }

    await writer.finishWriting()
    if writer.status != .completed {
      throw writer.error ?? EngineFailure(L10n.text("封装实况照片视频失败。"))
    }
  }

  private static func readExact(fd: Int32, offset: Int64, length: Int64) throws -> Data {
    guard offset >= 0, length > 0, length <= 128 * 1024 * 1024 else {
      throw EngineFailure(L10n.text("静态图像大小超出安全处理范围。"))
    }
    var data = Data(count: Int(length))
    var readTotal = 0
    while readTotal < Int(length) {
      let n = data.withUnsafeMutableBytes { raw -> ssize_t in
        pread(fd, raw.baseAddress!.advanced(by: readTotal), Int(length) - readTotal, off_t(offset) + off_t(readTotal))
      }
      if n == 0 { break }
      if n < 0 {
        if errno == EINTR { continue }
        throw LocalImageFiles.systemError()
      }
      readTotal += n
    }
    guard readTotal == Int(length) else {
      throw EngineFailure(L10n.text("读取动态照片静态图时文件长度不符。"))
    }
    return data
  }

  private static func applyStatDates(to url: URL, sourceStat: stat) {
    let fd = open(url.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return }
    defer { close(fd) }
    try? PhotoDateRepair.setDates(
      fd, created: sourceStat.st_birthtimespec, modified: sourceStat.st_mtimespec)
  }
}
