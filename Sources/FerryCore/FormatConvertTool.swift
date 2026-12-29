import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Output format for the local Format Compatibility Converter tool.
public enum FormatConvertTarget: String, CaseIterable, Identifiable, Sendable {
  case jpegHigh
  case pngLossless

  public var id: Self { self }

  public var title: String {
    switch self {
    case .jpegHigh: return L10n.text("转为 JPG（高质量兼容）")
    case .pngLossless: return L10n.text("转为 PNG（无损像素兼容）")
    }
  }

  public var subtitle: String {
    switch self {
    case .jpegHigh:
      return L10n.text("通用度最高（95% 质量），适配 Windows、U 盘、车载及网页上传；保留 EXIF、拍摄日期与色彩配置，原文件不变。")
    case .pngLossless:
      return L10n.text("无损像素编码并保留透明通道，适合需要无损归档或兼容旧软件的场景；保留元数据与拍摄日期，原文件不变。")
    }
  }

  public var fileExtension: String {
    switch self {
    case .jpegHigh: return "jpg"
    case .pngLossless: return "png"
    }
  }

  public var utTypeIdentifier: String {
    switch self {
    case .jpegHigh: return UTType.jpeg.identifier
    case .pngLossless: return UTType.png.identifier
    }
  }

  public var outputFolderName: String {
    switch self {
    case .jpegHigh: return "ConvertedJPG"
    case .pngLossless: return "ConvertedPNG"
    }
  }
}

public struct FormatConvertOptions: Equatable, Sendable {
  public var target: FormatConvertTarget
  public var recursive: Bool
  public var includeHEIC: Bool
  public var includeWebP: Bool
  public var includePNGAndOthers: Bool
  public var preserveSubfolders: Bool

  public init(
    target: FormatConvertTarget = .jpegHigh,
    recursive: Bool = true,
    includeHEIC: Bool = true,
    includeWebP: Bool = true,
    includePNGAndOthers: Bool = false,
    preserveSubfolders: Bool = true
  ) {
    self.target = target
    self.recursive = recursive
    self.includeHEIC = includeHEIC
    self.includeWebP = includeWebP
    self.includePNGAndOthers = includePNGAndOthers
    self.preserveSubfolders = preserveSubfolders
  }

  public var hasAnySourceType: Bool {
    includeHEIC || includeWebP || includePNGAndOthers
  }

  func matchesExtension(_ extLower: String) -> Bool {
    // Avoid redundant self-conversion (e.g. PNG -> PNG).
    if target == .pngLossless && extLower == "png" {
      return false
    }
    if includeHEIC && ["heic", "heif", "hif"].contains(extLower) {
      return true
    }
    if includeWebP && ["webp", "avif"].contains(extLower) {
      return true
    }
    if includePNGAndOthers && ["png", "tiff", "tif", "bmp"].contains(extLower) {
      return true
    }
    return false
  }
}

public struct FormatConvertProgress: Sendable {
  public var processed = 0
  public var total = 0
  public var currentPath = ""
  public init(processed: Int = 0, total: Int = 0, currentPath: String = "") {
    self.processed = processed
    self.total = total
    self.currentPath = currentPath
  }
}

public struct FormatConvertSummary: Sendable {
  public var scannedImages = 0
  public var matchedImages = 0
  public var totalBytes: Int64 = 0
  public var linksOrContainers = 0
  public var failures = 0
  public init() {}
}

public struct FormatConvertItem: Identifiable, Sendable {
  public let id: String
  public let relativePath: String
  public let parts: [String]
  public let sourceExtension: String
  public let fileSize: Int64
  public let destinationRelativePath: String
  fileprivate let deviceID: Int32
  fileprivate let inode: UInt64
  fileprivate let modifiedSeconds: Int
  fileprivate let modifiedNanos: Int
  fileprivate let createdSeconds: Int
  fileprivate let createdNanos: Int

  public var filename: String { parts.last ?? relativePath }
}

public struct FormatConvertPlan: Sendable {
  public let folder: URL
  public let options: FormatConvertOptions
  public let outputFolder: URL
  public let items: [FormatConvertItem]
  public let summary: FormatConvertSummary
  fileprivate let rootDeviceID: Int32
  fileprivate let rootInode: UInt64
}

public struct FormatConvertResult: Sendable {
  public let target: FormatConvertTarget
  public let outputFolder: URL
  public let succeeded: Int
  public let changed: Int
  public let failed: Int
  public let cancelled: Bool
  public let outputBytes: Int64
  public let issues: [PhotoRepairIssue]
}

/// Strictly read-only scanner + non-destructive local image format compatibility converter.
/// Originals are never modified, moved, or deleted. Preserves EXIF/metadata and file dates.
public enum FormatConvertTool {
  private static let maxImageBytes: Int64 = 256 << 20  // 256 MiB per image safety bound
  private static let maxItems = 200_000
  private static let maxIssues = 50
  private static let maxNumberedAttempts = 10_000

  public static func scan(
    folder: URL,
    options: FormatConvertOptions,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (FormatConvertProgress) -> Void = { _ in }
  ) throws -> FormatConvertPlan {
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    guard options.hasAnySourceType else {
      throw EngineFailure(L10n.text("请至少选择一种需要转换的图片格式。"))
    }
    if try LocalImageFiles.isContainer(
      folder, flagged: folder.resourceValues(forKeys: [.isPackageKey]).isPackage)
    {
      throw EngineFailure(L10n.text("请选择普通文件夹，不处理照片资料库或应用包。"))
    }
    let rootFD = try LocalImageFiles.openRoot(folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)
    let outputFolder = folder.appendingPathComponent(options.target.outputFolderName, isDirectory: true)
    let ownOutputDirs = Set(FormatConvertTarget.allCases.map(\.outputFolderName))

    var summary = FormatConvertSummary()
    var items: [FormatConvertItem] = []
    var lastPublish = -Double.infinity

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
      while let ent = readdir(dir) {
        let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
          ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) {
            String(cString: $0)
          }
        }
        if name == "." || name == ".." || name.hasPrefix(".") { continue }
        names.append(name)
      }
      names.sort { $0.localizedStandardCompare($1) == .orderedAscending }

      var childSubdirs: [(name: String, url: URL)] = []

      for name in names {
        if cancellation.isCancelled { throw CancellationError() }
        if prefix.isEmpty && ownOutputDirs.contains(name) { continue }

        let childURL = dirURL.appendingPathComponent(name)
        var st = stat()
        guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
          summary.failures += 1
          continue
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK || st.st_dev != rootStat.st_dev {
          summary.linksOrContainers += 1
          continue
        }
        if kind == S_IFDIR {
          let isPkg = (try? childURL.resourceValues(forKeys: [.isPackageKey]).isPackage)
          if LocalImageFiles.isContainer(childURL, flagged: isPkg) {
            summary.linksOrContainers += 1
            continue
          }
          if options.recursive && prefix.count < 64 {
            childSubdirs.append((name, childURL))
          }
          continue
        }
        guard kind == S_IFREG, st.st_nlink == 1, st.st_size > 0, st.st_size <= maxImageBytes else {
          if RemoteEntry.isImageFilename(name) { summary.linksOrContainers += 1 }
          continue
        }
        guard RemoteEntry.isImageFilename(name) else { continue }
        summary.scannedImages += 1
        if summary.scannedImages > maxItems {
          throw EngineFailure(L10n.text("图片数量超过安全限制，请分批选择文件夹。"))
        }

        let parts = prefix + [name]
        let relPath = parts.joined(separator: "/")
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPublish >= 0.1 || summary.scannedImages == 1 {
          onProgress(
            FormatConvertProgress(
              processed: summary.scannedImages, total: 0, currentPath: relPath))
          lastPublish = now
        }

        let extLower = (name as NSString).pathExtension.lowercased()
        guard options.matchesExtension(extLower) else { continue }

        let stem = (name as NSString).deletingPathExtension
        let outFilename = stem + "." + options.target.fileExtension
        let destRel: String
        if options.preserveSubfolders && !prefix.isEmpty {
          destRel =
            options.target.outputFolderName + "/" + prefix.joined(separator: "/") + "/"
            + outFilename
        } else {
          destRel = options.target.outputFolderName + "/" + outFilename
        }

        summary.matchedImages += 1
        summary.totalBytes += st.st_size
        items.append(
          FormatConvertItem(
            id: relPath,
            relativePath: relPath,
            parts: parts,
            sourceExtension: extLower.uppercased(),
            fileSize: st.st_size,
            destinationRelativePath: destRel,
            deviceID: st.st_dev,
            inode: st.st_ino,
            modifiedSeconds: st.st_mtimespec.tv_sec,
            modifiedNanos: st.st_mtimespec.tv_nsec,
            createdSeconds: st.st_birthtimespec.tv_sec,
            createdNanos: st.st_birthtimespec.tv_nsec))
      }

      for sub in childSubdirs {
        if cancellation.isCancelled { throw CancellationError() }
        let subFD = openat(dirFD, sub.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard subFD >= 0 else {
          summary.failures += 1
          continue
        }
        defer { close(subFD) }
        guard let subStat = try? LocalImageFiles.checkedStat(subFD),
          subStat.st_dev == rootStat.st_dev
        else {
          summary.linksOrContainers += 1
          continue
        }
        try walk(dirFD: subFD, dirURL: sub.url, prefix: prefix + [sub.name])
      }
    }

    try walk(dirFD: rootFD, dirURL: folder, prefix: [])
    onProgress(
      FormatConvertProgress(
        processed: summary.scannedImages, total: summary.scannedImages, currentPath: ""))

    return FormatConvertPlan(
      folder: folder,
      options: options,
      outputFolder: outputFolder,
      items: items,
      summary: summary,
      rootDeviceID: rootStat.st_dev,
      rootInode: rootStat.st_ino)
  }

  public static func apply(
    _ plan: FormatConvertPlan,
    selectedIDs: Set<String>? = nil,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (FormatConvertProgress) -> Void = { _ in }
  ) throws -> FormatConvertResult {
    let items: [FormatConvertItem]
    if let selectedIDs {
      items = plan.items.filter { selectedIDs.contains($0.id) }
      guard items.count == selectedIDs.count else {
        throw EngineFailure(L10n.text("所选文件不在当前扫描计划中，请重新扫描。"))
      }
    } else {
      items = plan.items
    }
    if items.isEmpty {
      return FormatConvertResult(
        target: plan.options.target, outputFolder: plan.outputFolder,
        succeeded: 0, changed: 0, failed: 0, cancelled: false, outputBytes: 0, issues: [])
    }

    let access = plan.folder.startAccessingSecurityScopedResource()
    defer { if access { plan.folder.stopAccessingSecurityScopedResource() } }

    let rootFD = try LocalImageFiles.openRoot(plan.folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)
    guard rootStat.st_dev == plan.rootDeviceID && rootStat.st_ino == plan.rootInode else {
      throw EngineFailure(L10n.text("所选文件夹已发生变化，请重新扫描后再执行。"))
    }

    // Refuse if root outputFolder path is occupied by a symlink or non-directory.
    let outputRootFD = try ensureDirectory(
      rootFD, parts: [plan.options.target.outputFolderName], device: plan.rootDeviceID)
    defer { close(outputRootFD) }

    var succeeded = 0
    var changed = 0
    var failed = 0
    var cancelled = false
    var outputBytes: Int64 = 0
    var issues: [PhotoRepairIssue] = []
    var lastPublish = -Double.infinity

    for (index, item) in items.enumerated() {
      if cancellation.isCancelled {
        cancelled = true
        break
      }
      let now = ProcessInfo.processInfo.systemUptime
      if now - lastPublish >= 0.1 || index == 0 {
        onProgress(
          FormatConvertProgress(processed: index, total: items.count, currentPath: item.relativePath))
        lastPublish = now
      }

      let srcFD: Int32
      do {
        srcFD = try LocalImageFiles.openItem(rootFD, item.parts, directory: false)
      } catch {
        changed += 1
        appendIssue(&issues, path: item.relativePath, message: L10n.text("源文件已移动或不可访问，已跳过"))
        continue
      }
      defer { close(srcFD) }

      guard let currentStat = try? LocalImageFiles.checkedStat(srcFD),
        (currentStat.st_mode & S_IFMT) == S_IFREG,
        currentStat.st_nlink == 1,
        currentStat.st_dev == item.deviceID,
        currentStat.st_ino == item.inode,
        currentStat.st_size == item.fileSize,
        currentStat.st_mtimespec.tv_sec == item.modifiedSeconds,
        currentStat.st_mtimespec.tv_nsec == item.modifiedNanos
      else {
        changed += 1
        appendIssue(&issues, path: item.relativePath, message: L10n.text("扫描后源文件已发生变化，已跳过"))
        continue
      }

      do {
        let subParts = plan.options.preserveSubfolders ? Array(item.parts.dropLast()) : []
        let targetDirFD =
          subParts.isEmpty
          ? dup(outputRootFD)
          : try ensureDirectory(outputRootFD, parts: subParts, device: plan.rootDeviceID)
        guard targetDirFD >= 0 else { throw LocalImageFiles.systemError() }
        defer { close(targetDirFD) }

        var targetDirURL = plan.outputFolder
        for part in subParts {
          targetDirURL = targetDirURL.appendingPathComponent(part, isDirectory: true)
        }

        let writtenBytes = try convertSingleImage(
          sourceFD: srcFD,
          sourceSize: currentStat.st_size,
          created: currentStat.st_birthtimespec,
          modified: currentStat.st_mtimespec,
          stem: (item.filename as NSString).deletingPathExtension,
          target: plan.options.target,
          targetDirFD: targetDirFD,
          targetDirURL: targetDirURL,
          cancellation: cancellation)
        succeeded += 1
        outputBytes += writtenBytes
      } catch is CancellationError {
        cancelled = true
        break
      } catch {
        failed += 1
        appendIssue(&issues, path: item.relativePath, message: error.localizedDescription)
      }
    }

    onProgress(
      FormatConvertProgress(
        processed: succeeded + changed + failed, total: items.count, currentPath: ""))

    return FormatConvertResult(
      target: plan.options.target,
      outputFolder: plan.outputFolder,
      succeeded: succeeded,
      changed: changed,
      failed: failed,
      cancelled: cancelled,
      outputBytes: outputBytes,
      issues: issues)
  }

  private static func convertSingleImage(
    sourceFD: Int32,
    sourceSize: Int64,
    created: timespec,
    modified: timespec,
    stem: String,
    target: FormatConvertTarget,
    targetDirFD: Int32,
    targetDirURL: URL,
    cancellation: PhotoRepairCancellation
  ) throws -> Int64 {
    if cancellation.isCancelled { throw CancellationError() }

    // Read source bytes strictly from the validated file descriptor.
    var data = Data(count: Int(sourceSize))
    let readOK: Bool = data.withUnsafeMutableBytes { buf in
      guard let base = buf.baseAddress else { return false }
      var total = 0
      while total < Int(sourceSize) {
        if cancellation.isCancelled { return false }
        var n: Int
        repeat {
          n = pread(sourceFD, base.advanced(by: total), Int(sourceSize) - total, off_t(total))
        } while n < 0 && errno == EINTR
        if n <= 0 { return false }
        total += n
      }
      return total == Int(sourceSize)
    }
    if cancellation.isCancelled { throw CancellationError() }
    guard readOK else { throw EngineFailure(L10n.text("读取源图片失败。")) }

    guard
      let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0,
      let cgImage = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    else {
      throw EngineFailure(L10n.text("无法解码该图片格式，跳过转换。"))
    }
    if cancellation.isCancelled { throw CancellationError() }

    // Preserve EXIF, GPS, TIFF/Orientation, IPTC, ICC profile metadata.
    var destProperties =
      (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
    if target == .jpegHigh {
      destProperties[kCGImageDestinationLossyCompressionQuality] = 0.95
    }

    // Write atomically to a hidden temp file in targetDir, sync dates, then commit without overwriting.
    let tempName = ".ferry-convert-\(UUID().uuidString).tmp"
    let tempURL = targetDirURL.appendingPathComponent(tempName)
    let tempFD = openat(
      targetDirFD, tempName, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard tempFD >= 0 else { throw LocalImageFiles.systemError() }
    close(tempFD)
    var tempCommitted = false
    defer {
      if !tempCommitted { unlinkat(targetDirFD, tempName, 0) }
    }

    guard
      let destination = CGImageDestinationCreateWithURL(
        tempURL as CFURL, target.utTypeIdentifier as CFString, 1, nil)
    else {
      throw EngineFailure(L10n.text("无法创建目标图片文件。"))
    }
    CGImageDestinationAddImage(destination, cgImage, destProperties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      throw EngineFailure(L10n.text("写入目标图片失败。"))
    }
    if cancellation.isCancelled { throw CancellationError() }

    let outFD = openat(targetDirFD, tempName, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
    guard outFD >= 0 else { throw LocalImageFiles.systemError() }
    let outSize: Int64
    do {
      if created.tv_sec > 0 && modified.tv_sec > 0 {
        try? PhotoDateRepair.setDates(outFD, created: created, modified: modified)
      }
      _ = fsync(outFD)
      outSize = try LocalImageFiles.checkedStat(outFD).st_size
      close(outFD)
    } catch {
      close(outFD)
      throw error
    }

    try commitNonOverwriting(
      tempName: tempName, stem: stem, ext: target.fileExtension, dirFD: targetDirFD)
    tempCommitted = true
    return outSize
  }

  private static func commitNonOverwriting(
    tempName: String, stem: String, ext: String, dirFD: Int32
  ) throws {
    for attempt in 0..<maxNumberedAttempts {
      let candidate = attempt == 0 ? "\(stem).\(ext)" : "\(stem) (\(attempt)).\(ext)"
      if renameatx_np(dirFD, tempName, dirFD, candidate, UInt32(RENAME_EXCL)) == 0 {
        return
      }
      if errno == EEXIST { continue }
      if errno == ENOTSUP || errno == EINVAL {
        // exFAT / FAT32 fallback: check non-existence and rename only when unoccupied.
        var existing = stat()
        if fstatat(dirFD, candidate, &existing, AT_SYMLINK_NOFOLLOW) == 0 {
          continue
        }
        guard errno == ENOENT else { throw LocalImageFiles.systemError() }
        if renameat(dirFD, tempName, dirFD, candidate) == 0 {
          return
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
