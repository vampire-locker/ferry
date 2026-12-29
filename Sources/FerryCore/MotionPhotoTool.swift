import Darwin
import Foundation

/// Output action for the local Motion Photo tool.
public enum MotionPhotoToolMode: String, CaseIterable, Identifiable, Sendable {
  case appleLivePhoto
  case extractMP4

  public var id: Self { self }

  public var title: String {
    switch self {
    case .appleLivePhoto: return L10n.text("转为 Mac 实况照片（JPG + MOV）")
    case .extractMP4: return L10n.text("无损提取内嵌视频（.mp4）")
    }
  }

  public var subtitle: String {
    switch self {
    case .appleLivePhoto:
      return L10n.text("为每张 Android 动态照片生成可导入 macOS「照片」App 的成对文件，原文件保持不变。")
    case .extractMP4:
      return L10n.text("直接提取每张 Android 动态照片中的原始 MP4 片段（不重新编码），原文件保持不变。")
    }
  }

  public var outputFolderName: String {
    switch self {
    case .appleLivePhoto: return "LivePhotos"
    case .extractMP4: return "ExtractedVideos"
    }
  }
}

public struct MotionPhotoProgress: Sendable {
  public var processed = 0
  public var total = 0
  public var currentPath = ""
  public init(processed: Int = 0, total: Int = 0, currentPath: String = "") {
    self.processed = processed
    self.total = total
    self.currentPath = currentPath
  }
}

public struct MotionPhotoScanSummary: Sendable {
  public var scannedImages = 0
  public var androidMotionPhotos = 0
  public var iosLivePhotoPairs = 0
  public var linksOrContainers = 0
  public var failures = 0
  public init() {}
}

public struct MotionPhotoPlanItem: Identifiable, Sendable {
  public let id: String
  public let relativePath: String
  public let parts: [String]
  public let sourceURL: URL
  public let info: MotionPhotoInfo
  public let deviceID: Int32
  public let inode: UInt64
  public let modifiedSeconds: Int
  public let modifiedNanos: Int

  public var filename: String { parts.last ?? relativePath }
}

public struct MotionPhotoPlan: Sendable {
  public let folder: URL
  public let mode: MotionPhotoToolMode
  public let recursive: Bool
  public let rootDeviceID: Int32
  public let rootInode: UInt64
  public let outputFolder: URL
  public let items: [MotionPhotoPlanItem]
  public let summary: MotionPhotoScanSummary
}

public struct MotionPhotoIssue: Identifiable, Sendable {
  public let id = UUID()
  public let path: String
  public let message: String
}

public struct MotionPhotoResult: Sendable {
  public let mode: MotionPhotoToolMode
  public let outputFolder: URL
  public let succeeded: Int
  public let changed: Int
  public let failed: Int
  public let cancelled: Bool
  public let issues: [MotionPhotoIssue]
}

/// Strictly read-only scanner + non-destructive exporter/converter for local
/// Android Motion Photos. Never modifies, moves, or deletes any source file.
public enum MotionPhotoTool {
  private static let maxNumberedAttempts = 10_000
  private static let maxIssues = 50

  public static func scan(
    folder: URL,
    recursive: Bool,
    mode: MotionPhotoToolMode,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (MotionPhotoProgress) -> Void
  ) throws -> MotionPhotoPlan {
    let rootFD = try LocalImageFiles.openRoot(folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)
    let outputFolder = folder.appendingPathComponent(mode.outputFolderName, isDirectory: true)

    var summary = MotionPhotoScanSummary()
    var items: [MotionPhotoPlanItem] = []

    // Recursively walk normal subdirectories relative to rootFD without following symlinks.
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

      // Track same-directory stems to count existing iOS/Apple Live Photo pairs.
      var imageStems = Set<String>()
      var movStems = Set<String>()
      var childSubdirs: [(name: String, url: URL)] = []

      for name in names {
        if cancellation.isCancelled { throw CancellationError() }
        // Skip Ferry's own generated output directories at root level.
        if prefix.isEmpty
          && (name == MotionPhotoToolMode.appleLivePhoto.outputFolderName
            || name == MotionPhotoToolMode.extractMP4.outputFolderName)
        {
          continue
        }

        let childURL = dirURL.appendingPathComponent(name)
        var st = stat()
        guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
          summary.failures += 1
          continue
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK {
          summary.linksOrContainers += 1
          continue
        }
        if kind == S_IFDIR {
          let isPkg = (try? childURL.resourceValues(forKeys: [.isPackageKey]).isPackage)
          if LocalImageFiles.isContainer(childURL, flagged: isPkg) {
            summary.linksOrContainers += 1
            continue
          }
          if recursive {
            childSubdirs.append((name, childURL))
          }
          continue
        }
        guard kind == S_IFREG else {
          summary.linksOrContainers += 1
          continue
        }

        let ext = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension.lowercased()
        if ext == "mov" {
          movStems.insert(stem)
          continue
        }
        guard RemoteEntry.isImageFilename(name) else { continue }
        imageStems.insert(stem)
        summary.scannedImages += 1

        let parts = prefix + [name]
        let relPath = parts.joined(separator: "/")
        if summary.scannedImages == 1 || summary.scannedImages % 10 == 0 {
          onProgress(
            MotionPhotoProgress(
              processed: summary.scannedImages, total: 0, currentPath: relPath))
        }

        guard MotionPhotoDetector.isCandidateJPEGFilename(name) else { continue }
        let fileFD = openat(dirFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fileFD >= 0 else {
          summary.failures += 1
          continue
        }
        defer { close(fileFD) }
        guard let fileStat = try? LocalImageFiles.checkedStat(fileFD),
          (fileStat.st_mode & S_IFMT) == S_IFREG
        else {
          summary.linksOrContainers += 1
          continue
        }
        if let info = MotionPhotoDetector.inspect(fd: fileFD, fileSize: fileStat.st_size) {
          summary.androidMotionPhotos += 1
          items.append(
            MotionPhotoPlanItem(
              id: relPath,
              relativePath: relPath,
              parts: parts,
              sourceURL: childURL,
              info: info,
              deviceID: fileStat.st_dev,
              inode: fileStat.st_ino,
              modifiedSeconds: fileStat.st_mtimespec.tv_sec,
              modifiedNanos: fileStat.st_mtimespec.tv_nsec))
        }
      }

      summary.iosLivePhotoPairs += imageStems.intersection(movStems).count

      for sub in childSubdirs {
        if cancellation.isCancelled { throw CancellationError() }
        let subFD = openat(dirFD, sub.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard subFD >= 0 else {
          summary.failures += 1
          continue
        }
        defer { close(subFD) }
        try walk(dirFD: subFD, dirURL: sub.url, prefix: prefix + [sub.name])
      }
    }

    try walk(dirFD: rootFD, dirURL: folder, prefix: [])
    onProgress(
      MotionPhotoProgress(
        processed: summary.scannedImages, total: summary.scannedImages, currentPath: ""))

    return MotionPhotoPlan(
      folder: folder,
      mode: mode,
      recursive: recursive,
      rootDeviceID: rootStat.st_dev,
      rootInode: rootStat.st_ino,
      outputFolder: outputFolder,
      items: items,
      summary: summary)
  }

  public static func apply(
    _ plan: MotionPhotoPlan,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (MotionPhotoProgress) -> Void
  ) async throws -> MotionPhotoResult {
    let rootFD = try LocalImageFiles.openRoot(plan.folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)
    guard rootStat.st_dev == plan.rootDeviceID && rootStat.st_ino == plan.rootInode else {
      throw EngineFailure(L10n.text("所选文件夹已发生变化，请重新扫描后再执行。"))
    }

    // Refuse if outputFolder path is occupied by a symlink or non-directory.
    var outStat = stat()
    if lstat(plan.outputFolder.path, &outStat) == 0 {
      guard (outStat.st_mode & S_IFMT) == S_IFDIR else {
        throw EngineFailure(L10n.text("输出位置已被非文件夹项目占用，请更换文件夹或移开同名项目后重试。"))
      }
    } else {
      try FileManager.default.createDirectory(
        at: plan.outputFolder, withIntermediateDirectories: true)
    }

    var succeeded = 0
    var changed = 0
    var failed = 0
    var cancelled = false
    var issues: [MotionPhotoIssue] = []

    for (index, item) in plan.items.enumerated() {
      if cancellation.isCancelled {
        cancelled = true
        break
      }
      onProgress(
        MotionPhotoProgress(
          processed: index, total: plan.items.count, currentPath: item.relativePath))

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
        currentStat.st_dev == item.deviceID,
        currentStat.st_ino == item.inode,
        currentStat.st_size == item.info.fileSize,
        currentStat.st_mtimespec.tv_sec == item.modifiedSeconds,
        currentStat.st_mtimespec.tv_nsec == item.modifiedNanos
      else {
        changed += 1
        appendIssue(&issues, path: item.relativePath, message: L10n.text("扫描后源文件已发生变化，已跳过"))
        continue
      }

      // Preserve relative subdirectory structure under outputFolder.
      var targetDir = plan.outputFolder
      if item.parts.count > 1 {
        for component in item.parts.dropLast() {
          targetDir = targetDir.appendingPathComponent(component, isDirectory: true)
        }
      }
      do {
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let stem = (item.filename as NSString).deletingPathExtension

        switch plan.mode {
        case .extractMP4:
          let outputURL = try uniqueNonExistingURL(in: targetDir, stem: stem, ext: "mp4")
          try MotionPhotoConverter.extractVideo(
            fromFD: srcFD, info: item.info, to: outputURL, cancellation: cancellation)
          succeeded += 1

        case .appleLivePhoto:
          let pair = try uniqueNonExistingPairURLs(
            in: targetDir, stem: stem, imageExt: "jpg", movieExt: "mov")
          try await MotionPhotoConverter.exportAppleLivePhoto(
            fromFD: srcFD, info: item.info, stillOutputURL: pair.image, movieOutputURL: pair.movie,
            cancellation: cancellation)
          succeeded += 1
        }
      } catch is CancellationError {
        cancelled = true
        break
      } catch {
        failed += 1
        appendIssue(&issues, path: item.relativePath, message: error.localizedDescription)
      }
    }

    onProgress(
      MotionPhotoProgress(
        processed: succeeded + changed + failed, total: plan.items.count, currentPath: ""))

    return MotionPhotoResult(
      mode: plan.mode,
      outputFolder: plan.outputFolder,
      succeeded: succeeded,
      changed: changed,
      failed: failed,
      cancelled: cancelled,
      issues: issues)
  }

  private static func appendIssue(_ issues: inout [MotionPhotoIssue], path: String, message: String) {
    guard issues.count < maxIssues else { return }
    issues.append(MotionPhotoIssue(path: path, message: message))
  }

  private static func uniqueNonExistingURL(in dir: URL, stem: String, ext: String) throws -> URL {
    for attempt in 0...maxNumberedAttempts {
      let name = attempt == 0 ? "\(stem).\(ext)" : "\(stem) (\(attempt)).\(ext)"
      let candidate = dir.appendingPathComponent(name)
      var st = stat()
      if lstat(candidate.path, &st) != 0 && errno == ENOENT {
        return candidate
      }
    }
    throw EngineFailure(L10n.text("同名项目过多，请选择其他下载位置"))
  }

  private static func uniqueNonExistingPairURLs(
    in dir: URL, stem: String, imageExt: String, movieExt: String
  ) throws -> (image: URL, movie: URL) {
    for attempt in 0...maxNumberedAttempts {
      let base = attempt == 0 ? stem : "\(stem) (\(attempt))"
      let imgURL = dir.appendingPathComponent("\(base).\(imageExt)")
      let movURL = dir.appendingPathComponent("\(base).\(movieExt)")
      var st1 = stat()
      var st2 = stat()
      if lstat(imgURL.path, &st1) != 0 && errno == ENOENT
        && lstat(movURL.path, &st2) != 0 && errno == ENOENT
      {
        return (imgURL, movURL)
      }
    }
    throw EngineFailure(L10n.text("同名项目过多，请选择其他下载位置"))
  }
}
