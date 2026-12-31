import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Output format for the local Batch Image Compression tool.
public enum ImageCompressFormat: String, CaseIterable, Identifiable, Sendable {
  case avif
  case webp
  case jpeg
  case keepOriginal

  public var id: Self { self }

  public var title: String {
    switch self {
    case .avif: return L10n.text("AVIF（体积最小）")
    case .webp: return L10n.text("WebP（图床通用）")
    case .jpeg: return L10n.text("JPG（全平台兼容）")
    case .keepOriginal: return L10n.text("保持原格式")
    }
  }

  public var shortLabel: String {
    switch self {
    case .avif: return "AVIF"
    case .webp: return "WebP"
    case .jpeg: return "JPG"
    case .keepOriginal: return L10n.text("原格式")
    }
  }

  public var subtitle: String {
    switch self {
    case .avif:
      return L10n.text("同等画质下体积最小，现代浏览器与博客 EXIF 自动提取（如 exifr）开箱即用。")
    case .webp:
      return L10n.text("兼顾压缩率与图床生态通用性，离线写入 EXIF 与 ICC 色彩配置。")
    case .jpeg:
      return L10n.text("兼容性 100%，适合文章封面、社交分享卡片（og:image）、RSS 与微信打开。")
    case .keepOriginal:
      return L10n.text("保持原文件格式与后缀瘦身；PNG 无损格式瘦身空间有限，建议配合缩图或改选 AVIF / WebP。")
    }
  }
}

/// EXIF privacy & photography metadata policy during image compression.
public enum ImageCompressExifPolicy: String, CaseIterable, Identifiable, Sendable {
  case stripAll
  case keepCameraStripGPS
  case keepAll

  public var id: Self { self }

  public var title: String {
    switch self {
    case .stripAll: return L10n.text("清除全部 EXIF")
    case .keepCameraStripGPS: return L10n.text("保留拍摄参数，仅清除 GPS")
    case .keepAll: return L10n.text("完整保留 EXIF")
    }
  }

  public var subtitle: String {
    switch self {
    case .stripAll:
      return L10n.text("移除相机、时间与定位等全部元数据，仅自动纠正方向并保留色彩配置，最适合文章配图与截图。")
    case .keepCameraStripGPS:
      return L10n.text("保留机身、镜头、焦段、光圈、快门、ISO 与拍摄时间，彻底清除 GPS 坐标与位置标签，最适合摄影博客相册。")
    case .keepAll:
      return L10n.text("保留包含拍摄参数与 GPS 在内的全部原始元数据，适合本地备份或私有归档。")
    }
  }
}

/// Optional maximum long-edge pixel bound (downscales only; never upscales).
public enum ImageCompressMaxLongEdge: Int, CaseIterable, Identifiable, Sendable {
  case unlimited = 0
  case px1600 = 1600
  case px1920 = 1920
  case px2560 = 2560
  case px3840 = 3840

  public var id: Int { rawValue }

  public var pixels: Int? { rawValue > 0 ? rawValue : nil }

  public var title: String {
    switch self {
    case .unlimited: return L10n.text("不限制（原尺寸）")
    case .px1600: return "1600 px"
    case .px1920: return "1920 px"
    case .px2560: return "2560 px"
    case .px3840: return "3840 px"
    }
  }
}

/// One-click curated presets for common photography blog & web workflows.
public enum ImageCompressPreset: String, CaseIterable, Identifiable, Sendable {
  case blogGallery
  case blogPost
  case webUniversal
  case highResArchive

  public var id: Self { self }

  public var title: String {
    switch self {
    case .blogGallery: return L10n.text("摄影博客相册")
    case .blogPost: return L10n.text("摄影博客配图")
    case .webUniversal: return L10n.text("网页图床通用")
    case .highResArchive: return L10n.text("高清原尺寸轻压")
    }
  }

  public var symbol: String {
    switch self {
    case .blogGallery: return "camera.aperture"
    case .blogPost: return "doc.richtext"
    case .webUniversal: return "globe"
    case .highResArchive: return "sparkles.rectangle.stack"
    }
  }

  public var badgeSummary: String {
    switch self {
    case .blogGallery: return L10n.text("AVIF · 88% · 2560px · 留参数清GPS")
    case .blogPost: return L10n.text("JPG · 85% · 1920px · 清全部EXIF")
    case .webUniversal: return L10n.text("WebP · 82% · 1920px · 清全部EXIF")
    case .highResArchive: return L10n.text("原格式 · 90% · 原尺寸 · 完整EXIF")
    }
  }

  public var format: ImageCompressFormat {
    switch self {
    case .blogGallery: return .avif
    case .blogPost: return .jpeg
    case .webUniversal: return .webp
    case .highResArchive: return .keepOriginal
    }
  }

  public var qualityPercent: Int {
    switch self {
    case .blogGallery: return 88
    case .blogPost: return 85
    case .webUniversal: return 82
    case .highResArchive: return 90
    }
  }

  public var maxLongEdge: ImageCompressMaxLongEdge {
    switch self {
    case .blogGallery: return .px2560
    case .blogPost: return .px1920
    case .webUniversal: return .px1920
    case .highResArchive: return .unlimited
    }
  }

  public var exifPolicy: ImageCompressExifPolicy {
    switch self {
    case .blogGallery: return .keepCameraStripGPS
    case .blogPost: return .stripAll
    case .webUniversal: return .stripAll
    case .highResArchive: return .keepAll
    }
  }

  public var skipIfLarger: Bool { true }
}

public struct ImageCompressOptions: Equatable, Sendable {
  public static let minQuality = 50
  public static let maxQuality = 95
  public static let defaultOutputFolderName = "Compressed"

  public var format: ImageCompressFormat
  public var qualityPercent: Int
  public var maxLongEdge: ImageCompressMaxLongEdge
  public var exifPolicy: ImageCompressExifPolicy
  public var skipIfLarger: Bool
  public var recursive: Bool
  public var preserveSubfolders: Bool
  public var customOutputFolder: URL?

  public init(
    format: ImageCompressFormat = ImageCompressPreset.blogGallery.format,
    qualityPercent: Int = ImageCompressPreset.blogGallery.qualityPercent,
    maxLongEdge: ImageCompressMaxLongEdge = ImageCompressPreset.blogGallery.maxLongEdge,
    exifPolicy: ImageCompressExifPolicy = ImageCompressPreset.blogGallery.exifPolicy,
    skipIfLarger: Bool = true,
    recursive: Bool = true,
    preserveSubfolders: Bool = true,
    customOutputFolder: URL? = nil
  ) {
    self.format = format
    self.qualityPercent = Self.clampQuality(qualityPercent)
    self.maxLongEdge = maxLongEdge
    self.exifPolicy = exifPolicy
    self.skipIfLarger = skipIfLarger
    self.recursive = recursive
    self.preserveSubfolders = preserveSubfolders
    self.customOutputFolder = customOutputFolder
  }

  public static func clampQuality(_ value: Int) -> Int {
    min(max(value, minQuality), maxQuality)
  }

  public mutating func applyPreset(_ preset: ImageCompressPreset) {
    format = preset.format
    qualityPercent = preset.qualityPercent
    maxLongEdge = preset.maxLongEdge
    exifPolicy = preset.exifPolicy
    skipIfLarger = preset.skipIfLarger
  }

  public var matchingPreset: ImageCompressPreset? {
    ImageCompressPreset.allCases.first { preset in
      format == preset.format
        && qualityPercent == preset.qualityPercent
        && maxLongEdge == preset.maxLongEdge
        && exifPolicy == preset.exifPolicy
        && skipIfLarger == preset.skipIfLarger
    }
  }
}

public struct ImageCompressProgress: Sendable {
  public var processed = 0
  public var total = 0
  public var currentPath = ""
  public init(processed: Int = 0, total: Int = 0, currentPath: String = "") {
    self.processed = processed
    self.total = total
    self.currentPath = currentPath
  }
}

public struct ImageCompressSummary: Sendable {
  public var scannedImages = 0
  public var matchedImages = 0
  public var totalBytes: Int64 = 0
  public var linksOrContainers = 0
  public var failures = 0
  public init() {}
}

public struct ImageCompressItem: Identifiable, Sendable {
  public let id: String
  public let relativePath: String
  public let parts: [String]
  public let sourceExtension: String
  public let targetExtension: String
  public let fileSize: Int64
  public let pixelWidth: Int
  public let pixelHeight: Int
  public let destinationRelativePath: String
  fileprivate let deviceID: Int32
  fileprivate let inode: UInt64
  fileprivate let modifiedSeconds: Int
  fileprivate let modifiedNanos: Int
  fileprivate let createdSeconds: Int
  fileprivate let createdNanos: Int

  public var filename: String { parts.last ?? relativePath }
  public var dimensionsText: String {
    guard pixelWidth > 0, pixelHeight > 0 else { return "" }
    return "\(pixelWidth) × \(pixelHeight)"
  }
}

public struct ImageCompressPlan: Sendable {
  public let folder: URL
  public let options: ImageCompressOptions
  public let outputFolder: URL
  public let items: [ImageCompressItem]
  public let summary: ImageCompressSummary
  fileprivate let rootDeviceID: Int32
  fileprivate let rootInode: UInt64

  /// Recomputes target extensions and destination relative paths without re-walking disk
  /// when non-structural options (format, quality, maxLongEdge, exifPolicy, skipIfLarger,
  /// preserveSubfolders) are adjusted after a scan.
  public func updating(options newOptions: ImageCompressOptions) -> ImageCompressPlan {
    let updatedOutput = ImageCompressTool.resolvedOutputFolder(for: folder, options: newOptions)
    let updatedItems = items.map { item in
      let targetExt = ImageCompressTool.targetExtension(
        for: item.sourceExtension, format: newOptions.format)
      let stem = (item.filename as NSString).deletingPathExtension
      let destName = "\(stem).\(targetExt)"
      let prefix = Array(item.parts.dropLast())
      let destParts =
        (newOptions.preserveSubfolders && !prefix.isEmpty) ? (prefix + [destName]) : [destName]
      let destRel: String
      if newOptions.customOutputFolder != nil {
        destRel = destParts.joined(separator: "/")
      } else {
        destRel = ([ImageCompressOptions.defaultOutputFolderName] + destParts).joined(
          separator: "/")
      }
      return ImageCompressItem(
        id: item.id,
        relativePath: item.relativePath,
        parts: item.parts,
        sourceExtension: item.sourceExtension,
        targetExtension: targetExt,
        fileSize: item.fileSize,
        pixelWidth: item.pixelWidth,
        pixelHeight: item.pixelHeight,
        destinationRelativePath: destRel,
        deviceID: item.deviceID,
        inode: item.inode,
        modifiedSeconds: item.modifiedSeconds,
        modifiedNanos: item.modifiedNanos,
        createdSeconds: item.createdSeconds,
        createdNanos: item.createdNanos)
    }
    return ImageCompressPlan(
      folder: folder,
      options: newOptions,
      outputFolder: updatedOutput,
      items: updatedItems,
      summary: summary,
      rootDeviceID: rootDeviceID,
      rootInode: rootInode)
  }
}

public struct ImageCompressItemOutcome: Identifiable, Sendable {
  public enum Status: Equatable, Sendable {
    case compressed
    case skippedLarger
  }
  public let id: String
  public let relativePath: String
  public let outputRelativePath: String
  public let originalBytes: Int64
  public let outputBytes: Int64
  public let status: Status
}

public struct ImageCompressResult: Sendable {
  public let outputFolder: URL
  public let succeeded: Int
  public let skippedLarger: Int
  public let failed: Int
  public let cancelled: Bool
  public let originalBytes: Int64
  public let outputBytes: Int64
  public let outcomes: [ImageCompressItemOutcome]
  public let issues: [PhotoRepairIssue]

  public var savedBytes: Int64 { max(0, originalBytes - outputBytes) }
  public var savedRatio: Double {
    guard originalBytes > 0 else { return 0 }
    return Double(savedBytes) / Double(originalBytes)
  }
}

/// Real-time single-photo compression inspection payload decoded directly from the encoded bytes.
public struct ImageCompressPreviewResult: @unchecked Sendable {
  public let itemID: String
  public let filename: String
  public let originalImage: CGImage
  public let compressedImage: CGImage
  public let originalBytes: Int64
  public let compressedBytes: Int64
  public let originalWidth: Int
  public let originalHeight: Int
  public let compressedWidth: Int
  public let compressedHeight: Int
  public let outputExtension: String
  public let wouldSkipLarger: Bool
  public let exifBadges: [String]
  public let hasGPS: Bool
  public let hasColorProfile: Bool

  public var savedBytes: Int64 { originalBytes - compressedBytes }
  public var savedPercent: Double {
    guard originalBytes > 0 else { return 0 }
    return Double(originalBytes - compressedBytes) * 100.0 / Double(originalBytes)
  }
}

/// Strictly read-only scanner + non-destructive local batch image compressor.
/// Supports AVIF, WebP (via statically linked libwebp + libwebpmux), JPG, and keep-original modes,
/// with 3-tier EXIF privacy controls, orientation baking, ICC color-profile preservation,
/// optional long-edge downscaling, skip-if-larger protection, and live single-photo comparison.
public enum ImageCompressTool {
  private static let maxImageBytes: Int64 = 256 << 20  // 256 MiB per image safety bound
  private static let maxItems = 200_000
  private static let maxIssues = 50
  private static let maxNumberedAttempts = 10_000
  private static let maxPreviewDimension = 4096

  /// Probes once per process whether this Mac's ImageIO can actually finalize a `public.avif`
  /// encode. macOS Virtualization.framework VMs (including GitHub Actions `macos-15` runners)
  /// and some Intel Macs advertise `public.avif` in `CGImageDestinationCopyTypeIdentifiers()`
  /// yet fail inside `CGImageDestinationFinalize` when AV1/IOSurface encoding is unavailable.
  public static let isAVIFEncodingSupported: Bool = {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard
      let ctx = CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: cs,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let img = ctx.makeImage()
    else { return false }
    let buffer = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(buffer, "public.avif" as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(
      dest, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(dest) && buffer.length > 0
  }()

  public static let supportedInputExtensions: Set<String> = [
    "jpg", "jpeg", "png", "heic", "heif", "hif", "webp", "avif", "tiff", "tif", "bmp",
  ]

  // IPTC location keys stripped in `keepCameraStripGPS` to avoid leaking shooting location.
  private static let iptcLocationKeys: [CFString] = [
    kCGImagePropertyIPTCCity,
    kCGImagePropertyIPTCSubLocation,
    kCGImagePropertyIPTCProvinceState,
    kCGImagePropertyIPTCCountryPrimaryLocationName,
    kCGImagePropertyIPTCCountryPrimaryLocationCode,
  ]

  public static func resolvedOutputFolder(for sourceFolder: URL, options: ImageCompressOptions)
    -> URL
  {
    if let custom = options.customOutputFolder {
      return custom.standardizedFileURL
    }
    return sourceFolder.standardizedFileURL.appendingPathComponent(
      ImageCompressOptions.defaultOutputFolderName, isDirectory: true)
  }

  public static func targetExtension(for sourceExtension: String, format: ImageCompressFormat)
    -> String
  {
    let ext = sourceExtension.lowercased()
    switch format {
    case .avif: return "avif"
    case .webp: return "webp"
    case .jpeg: return "jpg"
    case .keepOriginal:
      switch ext {
      case "jpg", "jpeg": return "jpg"
      case "avif": return "avif"
      case "webp": return "webp"
      case "heic", "heif", "hif": return "heic"
      case "png": return "png"
      default: return "jpg"
      }
    }
  }

  public static func scan(
    folder: URL,
    options: ImageCompressOptions,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (ImageCompressProgress) -> Void = { _ in }
  ) throws -> ImageCompressPlan {
    let sourceAccess = folder.startAccessingSecurityScopedResource()
    defer { if sourceAccess { folder.stopAccessingSecurityScopedResource() } }
    let customAccess = options.customOutputFolder?.startAccessingSecurityScopedResource() ?? false
    defer { if customAccess { options.customOutputFolder?.stopAccessingSecurityScopedResource() } }

    if try LocalImageFiles.isContainer(
      folder, flagged: folder.resourceValues(forKeys: [.isPackageKey]).isPackage)
    {
      throw EngineFailure(L10n.text("请选择普通文件夹，不处理照片资料库或应用包。"))
    }
    let rootFD = try LocalImageFiles.openRoot(folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)

    var excludedSubtreeIdentity: (dev: Int32, ino: UInt64)?
    let outputFolder = resolvedOutputFolder(for: folder, options: options)
    if let custom = options.customOutputFolder {
      if try LocalImageFiles.isContainer(
        custom, flagged: custom.resourceValues(forKeys: [.isPackageKey]).isPackage)
      {
        throw EngineFailure(L10n.text("自定义输出目录不能是照片资料库或应用包。"))
      }
      let outFD = try LocalImageFiles.openRoot(custom)
      defer { close(outFD) }
      let outStat = try LocalImageFiles.checkedStat(outFD)
      if outStat.st_dev == rootStat.st_dev && outStat.st_ino == rootStat.st_ino {
        throw EngineFailure(L10n.text("自定义输出目录不能与源文件夹相同，留空即可默认输出到源目录下的 Compressed 子文件夹。"))
      }
      excludedSubtreeIdentity = (outStat.st_dev, outStat.st_ino)
    }

    var items: [ImageCompressItem] = []
    var summary = ImageCompressSummary()
    var lastReport = Date.distantPast
    var scanned = 0

    func report(_ path: String, force: Bool = false) {
      let now = Date()
      guard force || now.timeIntervalSince(lastReport) >= 0.08 else { return }
      lastReport = now
      onProgress(ImageCompressProgress(processed: scanned, total: 0, currentPath: path))
    }

    func walk(dirFD: Int32, dirURL: URL, prefix: [String]) throws {
      if cancellation.isCancelled { throw CancellationError() }
      let dupFD = dup(dirFD)
      guard dupFD >= 0 else { throw LocalImageFiles.systemError() }
      guard let dir = fdopendir(dupFD) else {
        close(dupFD)
        throw LocalImageFiles.systemError()
      }
      defer { closedir(dir) }

      var names: [String] = []
      while let entry = readdir(dir) {
        let name = withUnsafePointer(to: entry.pointee.d_name) {
          $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
            String(cString: $0)
          }
        }
        if name == "." || name == ".." { continue }
        names.append(name)
      }
      names.sort { $0.localizedStandardCompare($1) == .orderedAscending }

      for name in names {
        if cancellation.isCancelled { throw CancellationError() }
        if name.hasPrefix(".") { continue }

        var st = stat()
        guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
          summary.failures += 1
          continue
        }
        let kind = st.st_mode & S_IFMT
        let childURL = dirURL.appendingPathComponent(name)
        let parts = prefix + [name]
        let rel = parts.joined(separator: "/")

        if kind == S_IFLNK {
          summary.linksOrContainers += 1
          continue
        }
        if kind == S_IFDIR {
          // Skip our own default output directory at root level and any nested custom output root.
          if prefix.isEmpty && name == ImageCompressOptions.defaultOutputFolderName {
            continue
          }
          if let excluded = excludedSubtreeIdentity,
            st.st_dev == excluded.dev && st.st_ino == excluded.ino
          {
            continue
          }
          guard options.recursive else { continue }
          let childIsPackage = try? childURL.resourceValues(forKeys: [.isPackageKey]).isPackage
          if LocalImageFiles.isContainer(childURL, flagged: childIsPackage) {
            summary.linksOrContainers += 1
            continue
          }
          guard st.st_dev == rootStat.st_dev else {
            summary.linksOrContainers += 1
            continue
          }
          let childFD = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
          guard childFD >= 0 else {
            summary.failures += 1
            continue
          }
          defer { close(childFD) }
          try walk(dirFD: childFD, dirURL: childURL, prefix: parts)
          continue
        }
        guard kind == S_IFREG else { continue }
        guard st.st_dev == rootStat.st_dev, st.st_nlink == 1 else {
          summary.linksOrContainers += 1
          continue
        }
        let ext = (name as NSString).pathExtension.lowercased()
        guard supportedInputExtensions.contains(ext) else { continue }

        scanned += 1
        summary.scannedImages += 1
        report(rel)

        guard st.st_size > 0, st.st_size <= maxImageBytes else {
          summary.failures += 1
          continue
        }
        guard items.count < maxItems else {
          throw EngineFailure(L10n.text("图片数量超过单次处理上限（\(maxItems) 张），请分批选择较小的文件夹。"))
        }

        let dims = probeOrientedPixelDimensions(dirFD: dirFD, name: name)
        let targetExt = targetExtension(for: ext, format: options.format)
        let stem = (name as NSString).deletingPathExtension
        let destName = "\(stem).\(targetExt)"
        let destParts =
          (options.preserveSubfolders && prefix.count > 0) ? (prefix + [destName]) : [destName]
        let destRel: String
        if options.customOutputFolder != nil {
          destRel = destParts.joined(separator: "/")
        } else {
          destRel = ([ImageCompressOptions.defaultOutputFolderName] + destParts).joined(
            separator: "/")
        }

        items.append(
          ImageCompressItem(
            id: rel,
            relativePath: rel,
            parts: parts,
            sourceExtension: ext,
            targetExtension: targetExt,
            fileSize: Int64(st.st_size),
            pixelWidth: dims.width,
            pixelHeight: dims.height,
            destinationRelativePath: destRel,
            deviceID: st.st_dev,
            inode: st.st_ino,
            modifiedSeconds: st.st_mtimespec.tv_sec,
            modifiedNanos: st.st_mtimespec.tv_nsec,
            createdSeconds: st.st_birthtimespec.tv_sec,
            createdNanos: st.st_birthtimespec.tv_nsec))
        summary.matchedImages += 1
        summary.totalBytes += Int64(st.st_size)
      }
    }

    try walk(dirFD: rootFD, dirURL: folder, prefix: [])
    report("", force: true)

    return ImageCompressPlan(
      folder: folder,
      options: options,
      outputFolder: outputFolder,
      items: items,
      summary: summary,
      rootDeviceID: rootStat.st_dev,
      rootInode: rootStat.st_ino)
  }

  /// Live single-photo trial compression in memory: returns oriented original CGImage,
  /// decoded compressed CGImage (from actual encoded bytes), exact byte counts, and
  /// re-parsed EXIF/GPS/ICC verification badges from the compressed output.
  public static func previewSingle(
    folder: URL,
    item: ImageCompressItem,
    options: ImageCompressOptions,
    cancellation: PhotoRepairCancellation
  ) throws -> ImageCompressPreviewResult {
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    if cancellation.isCancelled { throw CancellationError() }

    let rootFD = try LocalImageFiles.openRoot(folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)
    let srcFD = try LocalImageFiles.openItem(rootFD, item.parts, directory: false)
    defer { close(srcFD) }

    let st = try LocalImageFiles.checkedStat(srcFD)
    guard (st.st_mode & S_IFMT) == S_IFREG, st.st_dev == rootStat.st_dev, st.st_nlink == 1,
      st.st_size > 0, st.st_size <= maxImageBytes
    else {
      throw EngineFailure(L10n.text("无法读取该图片，文件大小超出支持范围。"))
    }
    let sourceData = try readAllBytes(
      fd: srcFD, size: Int(st.st_size), cancellation: cancellation)
    let encoded = try encodeImageData(
      sourceData: sourceData,
      sourceExtension: item.sourceExtension,
      options: options,
      cancellation: cancellation)
    if cancellation.isCancelled { throw CancellationError() }

    let originalImage = try decodeOrientedPreviewImage(
      from: sourceData, maxDimension: maxPreviewDimension)
    let compressedImage = try decodeOrientedPreviewImage(
      from: encoded.data, maxDimension: maxPreviewDimension)
    let inspection = inspectOutputMetadata(data: encoded.data)
    let compressedBytes = Int64(encoded.data.count)

    return ImageCompressPreviewResult(
      itemID: item.id,
      filename: item.filename,
      originalImage: originalImage,
      compressedImage: compressedImage,
      originalBytes: Int64(sourceData.count),
      compressedBytes: compressedBytes,
      originalWidth: encoded.originalWidth,
      originalHeight: encoded.originalHeight,
      compressedWidth: encoded.outputWidth,
      compressedHeight: encoded.outputHeight,
      outputExtension: encoded.fileExtension,
      wouldSkipLarger: options.skipIfLarger && compressedBytes >= Int64(sourceData.count),
      exifBadges: inspection.badges,
      hasGPS: inspection.hasGPS,
      hasColorProfile: inspection.hasColorProfile)
  }

  public static func apply(
    _ plan: ImageCompressPlan,
    selectedIDs: Set<String>,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (ImageCompressProgress) -> Void = { _ in }
  ) throws -> ImageCompressResult {
    let sourceAccess = plan.folder.startAccessingSecurityScopedResource()
    defer { if sourceAccess { plan.folder.stopAccessingSecurityScopedResource() } }
    let customAccess =
      plan.options.customOutputFolder?.startAccessingSecurityScopedResource() ?? false
    defer {
      if customAccess { plan.options.customOutputFolder?.stopAccessingSecurityScopedResource() }
    }

    let targets = plan.items.filter { selectedIDs.contains($0.id) }
    guard !targets.isEmpty else {
      throw EngineFailure(L10n.text("请至少选择一张要压缩的图片。"))
    }

    let sourceRootFD = try LocalImageFiles.openRoot(plan.folder)
    defer { close(sourceRootFD) }
    let sourceRootStat = try LocalImageFiles.checkedStat(sourceRootFD)
    guard sourceRootStat.st_dev == plan.rootDeviceID, sourceRootStat.st_ino == plan.rootInode else {
      throw EngineFailure(L10n.text("所选文件夹已改变，请重新扫描后再压缩。"))
    }

    let outputRootFD: Int32
    let outputRootDevice: Int32
    if let custom = plan.options.customOutputFolder {
      if try LocalImageFiles.isContainer(
        custom, flagged: custom.resourceValues(forKeys: [.isPackageKey]).isPackage)
      {
        throw EngineFailure(L10n.text("自定义输出目录不能是照片资料库或应用包。"))
      }
      let outFD = try LocalImageFiles.openRoot(custom)
      let outStat = try LocalImageFiles.checkedStat(outFD)
      if outStat.st_dev == sourceRootStat.st_dev && outStat.st_ino == sourceRootStat.st_ino {
        close(outFD)
        throw EngineFailure(L10n.text("自定义输出目录不能与源文件夹相同，留空即可默认输出到源目录下的 Compressed 子文件夹。"))
      }
      outputRootFD = outFD
      outputRootDevice = outStat.st_dev
    } else {
      outputRootFD = try ensureDirectory(
        sourceRootFD, parts: [ImageCompressOptions.defaultOutputFolderName],
        device: sourceRootStat.st_dev)
      outputRootDevice = sourceRootStat.st_dev
    }
    defer { close(outputRootFD) }

    var succeeded = 0
    var skippedLarger = 0
    var failed = 0
    var cancelled = false
    var originalBytesTotal: Int64 = 0
    var outputBytesTotal: Int64 = 0
    var outcomes: [ImageCompressItemOutcome] = []
    var issues: [PhotoRepairIssue] = []

    for (index, item) in targets.enumerated() {
      if cancellation.isCancelled {
        cancelled = true
        break
      }
      onProgress(
        ImageCompressProgress(
          processed: index, total: targets.count, currentPath: item.relativePath))

      let srcFD: Int32
      do {
        srcFD = try LocalImageFiles.openItem(sourceRootFD, item.parts, directory: false)
      } catch {
        failed += 1
        appendIssue(&issues, path: item.relativePath, message: error.localizedDescription)
        continue
      }
      defer { close(srcFD) }

      guard let currentStat = try? LocalImageFiles.checkedStat(srcFD),
        (currentStat.st_mode & S_IFMT) == S_IFREG,
        currentStat.st_dev == item.deviceID,
        currentStat.st_ino == item.inode,
        currentStat.st_size == item.fileSize,
        currentStat.st_mtimespec.tv_sec == item.modifiedSeconds,
        currentStat.st_mtimespec.tv_nsec == item.modifiedNanos,
        currentStat.st_nlink == 1
      else {
        failed += 1
        appendIssue(&issues, path: item.relativePath, message: L10n.text("原文件已变化，跳过压缩。"))
        continue
      }

      do {
        let sourceData = try readAllBytes(
          fd: srcFD, size: Int(item.fileSize), cancellation: cancellation)
        let encoded = try encodeImageData(
          sourceData: sourceData,
          sourceExtension: item.sourceExtension,
          options: plan.options,
          cancellation: cancellation)

        let outByteCount = Int64(encoded.data.count)
        if plan.options.skipIfLarger && outByteCount >= item.fileSize {
          skippedLarger += 1
          outcomes.append(
            ImageCompressItemOutcome(
              id: item.id,
              relativePath: item.relativePath,
              outputRelativePath: "",
              originalBytes: item.fileSize,
              outputBytes: outByteCount,
              status: .skippedLarger))
          continue
        }

        let relSubdirs =
          (plan.options.preserveSubfolders && item.parts.count > 1)
          ? Array(item.parts.dropLast()) : []
        let targetDirFD = try ensureDirectory(
          outputRootFD, parts: relSubdirs, device: outputRootDevice)
        defer { close(targetDirFD) }

        let stem = (item.filename as NSString).deletingPathExtension
        let committedName = try writeAndCommit(
          data: encoded.data,
          stem: stem,
          ext: encoded.fileExtension,
          created: timespec(tv_sec: item.createdSeconds, tv_nsec: item.createdNanos),
          modified: timespec(tv_sec: item.modifiedSeconds, tv_nsec: item.modifiedNanos),
          dirFD: targetDirFD,
          cancellation: cancellation)

        let outputRel: String
        if plan.options.customOutputFolder != nil {
          outputRel = (relSubdirs + [committedName]).joined(separator: "/")
        } else {
          outputRel = ([ImageCompressOptions.defaultOutputFolderName] + relSubdirs + [committedName])
            .joined(separator: "/")
        }

        succeeded += 1
        originalBytesTotal += item.fileSize
        outputBytesTotal += outByteCount
        outcomes.append(
          ImageCompressItemOutcome(
            id: item.id,
            relativePath: item.relativePath,
            outputRelativePath: outputRel,
            originalBytes: item.fileSize,
            outputBytes: outByteCount,
            status: .compressed))
      } catch is CancellationError {
        cancelled = true
        break
      } catch {
        failed += 1
        appendIssue(&issues, path: item.relativePath, message: error.localizedDescription)
      }
    }

    onProgress(
      ImageCompressProgress(
        processed: succeeded + skippedLarger + failed, total: targets.count, currentPath: ""))

    return ImageCompressResult(
      outputFolder: plan.outputFolder,
      succeeded: succeeded,
      skippedLarger: skippedLarger,
      failed: failed,
      cancelled: cancelled,
      originalBytes: originalBytesTotal,
      outputBytes: outputBytesTotal,
      outcomes: outcomes,
      issues: issues)
  }

  // MARK: - Core Image Encoding & Metadata Sanitization

  private struct EncodedOutput {
    let data: Data
    let fileExtension: String
    let originalWidth: Int
    let originalHeight: Int
    let outputWidth: Int
    let outputHeight: Int
  }

  private enum ConcreteEncoder {
    case avif
    case webp
    case jpeg
    case heic
    case png

    var fileExtension: String {
      switch self {
      case .avif: return "avif"
      case .webp: return "webp"
      case .jpeg: return "jpg"
      case .heic: return "heic"
      case .png: return "png"
      }
    }

    var utTypeIdentifier: String? {
      switch self {
      case .avif: return "public.avif"
      case .jpeg: return UTType.jpeg.identifier
      case .heic: return UTType.heic.identifier
      case .png: return UTType.png.identifier
      case .webp: return nil
      }
    }
  }

  private static func resolveConcreteEncoder(
    sourceExtension: String, format: ImageCompressFormat
  ) -> ConcreteEncoder {
    switch format {
    case .avif: return .avif
    case .webp: return .webp
    case .jpeg: return .jpeg
    case .keepOriginal:
      switch sourceExtension.lowercased() {
      case "avif": return .avif
      case "webp": return .webp
      case "heic", "heif", "hif": return .heic
      case "png": return .png
      default: return .jpeg
      }
    }
  }

  private static func encodeImageData(
    sourceData: Data,
    sourceExtension: String,
    options: ImageCompressOptions,
    cancellation: PhotoRepairCancellation
  ) throws -> EncodedOutput {
    if cancellation.isCancelled { throw CancellationError() }

    guard
      let source = CGImageSourceCreateWithData(
        sourceData as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0
    else {
      throw EngineFailure(L10n.text("无法解码该图片格式，跳过压缩。"))
    }

    let sourceProps =
      (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
    let rawWidth = (sourceProps[kCGImagePropertyPixelWidth] as? Int) ?? 0
    let rawHeight = (sourceProps[kCGImagePropertyPixelHeight] as? Int) ?? 0
    let orientation = (sourceProps[kCGImagePropertyOrientation] as? Int) ?? 1
    let swapped = (orientation >= 5 && orientation <= 8)
    let orientedWidth = swapped ? rawHeight : rawWidth
    let orientedHeight = swapped ? rawWidth : rawHeight
    let currentLongEdge = max(orientedWidth, orientedHeight)

    let targetMaxSide: Int?
    if let limit = options.maxLongEdge.pixels, currentLongEdge > limit {
      targetMaxSide = limit
    } else {
      targetMaxSide = nil
    }

    // Bake EXIF orientation into pixels whenever orientation != 1 or resizing is requested.
    let cgImage: CGImage
    let needsTransform = (orientation != 1) || (targetMaxSide != nil)
    if needsTransform {
      let maxPixel = targetMaxSide ?? max(1, currentLongEdge)
      let thumbOpts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
      ]
      guard let transformed = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
      else {
        throw EngineFailure(L10n.text("无法处理该图片尺寸或方向。"))
      }
      cgImage = transformed
    } else {
      guard
        let decoded = CGImageSourceCreateImageAtIndex(
          source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
      else {
        throw EngineFailure(L10n.text("无法解码该图片格式，跳过压缩。"))
      }
      cgImage = decoded
    }
    if cancellation.isCancelled { throw CancellationError() }

    let encoder = resolveConcreteEncoder(sourceExtension: sourceExtension, format: options.format)
    let qualityFraction = Double(ImageCompressOptions.clampQuality(options.qualityPercent)) / 100.0
    let metadataProps = buildMetadataProperties(
      sourceProperties: sourceProps,
      policy: options.exifPolicy,
      outputWidth: cgImage.width,
      outputHeight: cgImage.height)

    let outputData: Data
    switch encoder {
    case .webp:
      outputData = try WebPEncoder.encode(
        image: cgImage,
        quality: Float(ImageCompressOptions.clampQuality(options.qualityPercent)),
        exifProperties: options.exifPolicy == .stripAll ? nil : metadataProps)
    case .avif, .jpeg, .heic, .png:
      if encoder == .avif && !isAVIFEncodingSupported {
        throw EngineFailure(L10n.text("当前 Mac 或虚拟机不支持系统原生 AVIF 编码，请改选 WebP 或 JPG。"))
      }
      guard let utType = encoder.utTypeIdentifier else {
        throw EngineFailure(L10n.text("不支持的目标编码格式。"))
      }
      var destProps = metadataProps
      if encoder != .png {
        destProps[kCGImageDestinationLossyCompressionQuality] = qualityFraction
      }
      let outBuffer = NSMutableData()
      guard
        let destination = CGImageDestinationCreateWithData(outBuffer, utType as CFString, 1, nil)
      else {
        throw EngineFailure(L10n.text("当前系统不支持编码为 \(encoder.fileExtension.uppercased()) 格式。"))
      }
      CGImageDestinationAddImage(destination, cgImage, destProps as CFDictionary)
      guard CGImageDestinationFinalize(destination) else {
        throw EngineFailure(L10n.text("编码 \(encoder.fileExtension.uppercased()) 图片失败。"))
      }
      outputData = outBuffer as Data
    }

    return EncodedOutput(
      data: outputData,
      fileExtension: encoder.fileExtension,
      originalWidth: orientedWidth > 0 ? orientedWidth : cgImage.width,
      originalHeight: orientedHeight > 0 ? orientedHeight : cgImage.height,
      outputWidth: cgImage.width,
      outputHeight: cgImage.height)
  }

  /// Builds sanitized destination metadata according to the 3-tier EXIF privacy policy.
  /// Orientation is always normalized to `1` because pixels are baked upright prior to encoding.
  static func buildMetadataProperties(
    sourceProperties: [CFString: Any],
    policy: ImageCompressExifPolicy,
    outputWidth: Int,
    outputHeight: Int
  ) -> [CFString: Any] {
    switch policy {
    case .stripAll:
      return [
        kCGImagePropertyOrientation: 1
      ]

    case .keepCameraStripGPS:
      var result: [CFString: Any] = [
        kCGImagePropertyOrientation: 1
      ]
      if var tiff = sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
        tiff[kCGImagePropertyTIFFOrientation] = 1
        result[kCGImagePropertyTIFFDictionary] = tiff
      }
      if var exif = sourceProperties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
        exif[kCGImagePropertyExifPixelXDimension] = outputWidth
        exif[kCGImagePropertyExifPixelYDimension] = outputHeight
        result[kCGImagePropertyExifDictionary] = exif
      }
      if let exifAux = sourceProperties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] {
        result[kCGImagePropertyExifAuxDictionary] = exifAux
      }
      if var iptc = sourceProperties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
        for key in iptcLocationKeys { iptc.removeValue(forKey: key) }
        if !iptc.isEmpty {
          result[kCGImagePropertyIPTCDictionary] = iptc
        }
      }
      // Explicitly omit `{GPS}` and proprietary maker-note dictionaries.
      return result

    case .keepAll:
      var result = sourceProperties
      result.removeValue(forKey: kCGImagePropertyPixelWidth)
      result.removeValue(forKey: kCGImagePropertyPixelHeight)
      result[kCGImagePropertyOrientation] = 1
      if var tiff = result[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
        tiff[kCGImagePropertyTIFFOrientation] = 1
        result[kCGImagePropertyTIFFDictionary] = tiff
      }
      if var exif = result[kCGImagePropertyExifDictionary] as? [CFString: Any] {
        exif[kCGImagePropertyExifPixelXDimension] = outputWidth
        exif[kCGImagePropertyExifPixelYDimension] = outputHeight
        result[kCGImagePropertyExifDictionary] = exif
      }
      return result
    }
  }

  /// Re-parses encoded output bytes with ImageIO to report real preserved camera EXIF, GPS, and ICC status.
  public static func inspectOutputMetadata(data: Data) -> (
    badges: [String], hasGPS: Bool, hasColorProfile: Bool
  ) {
    guard
      let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0
    else {
      return ([], false, false)
    }
    let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
    let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
    let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
    let exifAux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
    let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any]
    let hasGPS = (gps?.isEmpty == false)
    let hasProfile =
      (props[kCGImagePropertyProfileName] as? String)?.isEmpty == false
      || (CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace?.copyICCData() != nil)

    var badges: [String] = []
    let make = (tiff?[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines)
    let model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(
      in: .whitespacesAndNewlines)
    if let model, !model.isEmpty {
      if let make, !make.isEmpty, !model.lowercased().hasPrefix(make.lowercased()) {
        badges.append("\(make) \(model)")
      } else {
        badges.append(model)
      }
    } else if let make, !make.isEmpty {
      badges.append(make)
    }

    let lens =
      (exif?[kCGImagePropertyExifLensModel] as? String)
      ?? (exifAux?[kCGImagePropertyExifAuxLensModel] as? String)
    if let lens = lens?.trimmingCharacters(in: .whitespacesAndNewlines), !lens.isEmpty {
      badges.append(lens)
    }

    if let focal35 = (exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue,
      focal35 > 0
    {
      badges.append("\(Int(focal35.rounded()))mm")
    } else if let focal = (exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue,
      focal > 0
    {
      badges.append("\(Int(focal.rounded()))mm")
    }

    if let fNumber = (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, fNumber > 0 {
      let rounded = (fNumber * 10).rounded() / 10
      let formatted =
        rounded.truncatingRemainder(dividingBy: 1) == 0
        ? String(format: "f/%.0f", rounded) : String(format: "f/%.1f", rounded)
      badges.append(formatted)
    }

    if let exposure = (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue,
      exposure > 0
    {
      if exposure >= 1 {
        badges.append(String(format: "%.1fs", exposure))
      } else {
        let denom = Int((1.0 / exposure).rounded())
        badges.append(denom > 1 ? "1/\(denom)s" : String(format: "%.2fs", exposure))
      }
    }

    if let isoArray = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber],
      let iso = isoArray.first?.intValue, iso > 0
    {
      badges.append("ISO \(iso)")
    }

    return (badges, hasGPS, hasProfile)
  }

  // MARK: - Low-level File & Image Helpers

  private static func probeOrientedPixelDimensions(dirFD: Int32, name: String) -> (
    width: Int, height: Int
  ) {
    let fd = openat(dirFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return (0, 0) }
    defer { close(fd) }
    // Read header prefix (up to 128 KiB) first; fallback to full read only if needed by TIFF/HEIC.
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_size > 0, st.st_size <= maxImageBytes else { return (0, 0) }
    let prefixLen = min(Int(st.st_size), 128 * 1024)
    if let dims = probeDimensionsFromPrefix(fd: fd, length: prefixLen) {
      return dims
    }
    if Int(st.st_size) > prefixLen, Int(st.st_size) <= (16 << 20),
      let dims = probeDimensionsFromPrefix(fd: fd, length: Int(st.st_size))
    {
      return dims
    }
    return (0, 0)
  }

  private static func probeDimensionsFromPrefix(fd: Int32, length: Int) -> (width: Int, height: Int)?
  {
    var buf = Data(count: length)
    let ok: Bool = buf.withUnsafeMutableBytes { raw in
      guard let base = raw.baseAddress else { return false }
      var total = 0
      while total < length {
        var n: Int
        repeat {
          n = pread(fd, base.advanced(by: total), length - total, off_t(total))
        } while n < 0 && errno == EINTR
        if n <= 0 { return false }
        total += n
      }
      return true
    }
    guard ok,
      let src = CGImageSourceCreateWithData(
        buf as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int,
      w > 0, h > 0
    else { return nil }
    let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
    let swapped = (orientation >= 5 && orientation <= 8)
    return swapped ? (h, w) : (w, h)
  }

  private static func decodeOrientedPreviewImage(from data: Data, maxDimension: Int) throws
    -> CGImage
  {
    guard
      let src = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(src) > 0
    else {
      throw EngineFailure(L10n.text("无法解码预览图片。"))
    }
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    let w = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
    let h = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
    let maxSide = max(w, h)
    let targetMax = maxSide > 0 ? min(maxSide, maxDimension) : maxDimension
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: targetMax,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
      throw EngineFailure(L10n.text("无法生成预览图像。"))
    }
    return image
  }

  private static func readAllBytes(
    fd: Int32, size: Int, cancellation: PhotoRepairCancellation
  ) throws -> Data {
    var data = Data(count: size)
    let readOK: Bool = data.withUnsafeMutableBytes { buf in
      guard let base = buf.baseAddress else { return false }
      var total = 0
      while total < size {
        if cancellation.isCancelled { return false }
        var n: Int
        repeat {
          n = pread(fd, base.advanced(by: total), size - total, off_t(total))
        } while n < 0 && errno == EINTR
        if n <= 0 { return false }
        total += n
      }
      return total == size
    }
    if cancellation.isCancelled { throw CancellationError() }
    guard readOK else { throw EngineFailure(L10n.text("读取源图片失败。")) }
    return data
  }

  private static func writeAndCommit(
    data: Data,
    stem: String,
    ext: String,
    created: timespec,
    modified: timespec,
    dirFD: Int32,
    cancellation: PhotoRepairCancellation
  ) throws -> String {
    let tempName = ".ferry-compress-\(UUID().uuidString).tmp"
    let tempFD = openat(
      dirFD, tempName, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard tempFD >= 0 else { throw LocalImageFiles.systemError() }

    var committed = false
    defer {
      if !committed { unlinkat(dirFD, tempName, 0) }
    }

    do {
      try data.withUnsafeBytes { buf in
        guard let base = buf.baseAddress else { return }
        var written = 0
        while written < data.count {
          if cancellation.isCancelled { throw CancellationError() }
          var n: Int
          repeat {
            n = Darwin.write(tempFD, base.advanced(by: written), data.count - written)
          } while n < 0 && errno == EINTR
          if n <= 0 { throw LocalImageFiles.systemError() }
          written += n
        }
      }
      if created.tv_sec > 0 && modified.tv_sec > 0 {
        try? PhotoDateRepair.setDates(tempFD, created: created, modified: modified)
      }
      _ = fsync(tempFD)
      close(tempFD)
    } catch {
      close(tempFD)
      throw error
    }

    if cancellation.isCancelled { throw CancellationError() }
    let finalName = try commitNonOverwriting(tempName: tempName, stem: stem, ext: ext, dirFD: dirFD)
    committed = true
    return finalName
  }

  private static func commitNonOverwriting(
    tempName: String, stem: String, ext: String, dirFD: Int32
  ) throws -> String {
    for attempt in 0..<maxNumberedAttempts {
      let candidate = attempt == 0 ? "\(stem).\(ext)" : "\(stem) (\(attempt)).\(ext)"
      if renameatx_np(dirFD, tempName, dirFD, candidate, UInt32(RENAME_EXCL)) == 0 {
        return candidate
      }
      if errno == EEXIST { continue }
      if errno == ENOTSUP || errno == EINVAL {
        var existing = stat()
        if fstatat(dirFD, candidate, &existing, AT_SYMLINK_NOFOLLOW) == 0 {
          continue
        }
        guard errno == ENOENT else { throw LocalImageFiles.systemError() }
        if renameat(dirFD, tempName, dirFD, candidate) == 0 {
          return candidate
        }
        throw LocalImageFiles.systemError()
      }
      throw LocalImageFiles.systemError()
    }
    throw EngineFailure(L10n.text("输出目录中同名文件过多，无法生成目标文件名。"))
  }

  private static func ensureDirectory(_ rootFD: Int32, parts: [String], device: Int32) throws
    -> Int32
  {
    var fd = dup(rootFD)
    guard fd >= 0 else { throw LocalImageFiles.systemError() }
    for name in parts {
      var st = stat()
      if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
          close(fd)
          throw EngineFailure(L10n.text("输出位置已被非文件夹项目占用，请更换文件夹或移开同名项目后重试。"))
        }
      } else if mkdirat(fd, name, 0o755) != 0 && errno != EEXIST {
        close(fd)
        throw LocalImageFiles.systemError()
      }
      let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      close(fd)
      guard next >= 0 else { throw LocalImageFiles.systemError() }
      fd = next
      do {
        guard try LocalImageFiles.checkedStat(fd).st_dev == device else {
          throw EngineFailure(L10n.text("输出目录不能跨越其他磁盘或链接。"))
        }
      } catch {
        close(fd)
        throw error
      }
    }
    return fd
  }

  private static func appendIssue(_ issues: inout [PhotoRepairIssue], path: String, message: String)
  {
    guard issues.count < maxIssues else { return }
    issues.append(PhotoRepairIssue(path: path, message: message))
  }
}
