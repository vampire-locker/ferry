import AVFoundation
import Darwin
import Foundation

public enum LocalMediaOperation: Sendable { case archive, renameMedia }

public struct MediaArchiveMonth: Hashable, Sendable {
  public let year: Int
  public let month: Int
  public var id: String { year > 0 ? String(format: "%04d/%02d月", year, month) : "日期未知" }
}

public enum MediaArchiveDateSource: Sendable {
  case exif, videoMetadata, embeddedCreation, filename, filenameTimestamp, creation, unknown
  public var title: String {
    switch self {
    case .exif: return L10n.text("EXIF 拍摄时间")
    case .videoMetadata: return L10n.text("视频拍摄元数据")
    case .embeddedCreation: return L10n.text("内嵌创建时间")
    case .filename: return L10n.text("文件名日期")
    case .filenameTimestamp: return L10n.text("文件名时间戳")
    case .creation: return L10n.text("文件创建日期")
    case .unknown: return L10n.text("日期未知")
    }
  }
}

private struct ArchiveStamp: Equatable, Sendable {
  let device: Int32
  let inode: UInt64
  let size: Int64
  let modifiedSeconds: Int
  let modifiedNanos: Int
  let createdSeconds: Int
  let createdNanos: Int
  let changedSeconds: Int
  let changedNanos: Int
  init(_ value: stat) {
    device = value.st_dev
    inode = value.st_ino
    size = value.st_size
    modifiedSeconds = value.st_mtimespec.tv_sec
    modifiedNanos = value.st_mtimespec.tv_nsec
    createdSeconds = value.st_birthtimespec.tv_sec
    createdNanos = value.st_birthtimespec.tv_nsec
    changedSeconds = value.st_ctimespec.tv_sec
    changedNanos = value.st_ctimespec.tv_nsec
  }
  func matchesDatesAndSize(_ other: Self, tolerance: Double) -> Bool {
    size == other.size
      && ArchiveFileMove.sameDate(
        timespec(tv_sec: modifiedSeconds, tv_nsec: modifiedNanos),
        timespec(tv_sec: other.modifiedSeconds, tv_nsec: other.modifiedNanos), tolerance: tolerance)
      && ArchiveFileMove.sameDate(
        timespec(tv_sec: createdSeconds, tv_nsec: createdNanos),
        timespec(tv_sec: other.createdSeconds, tv_nsec: other.createdNanos), tolerance: tolerance)
  }
}

public struct MediaArchiveCompanion: Sendable {
  public let relativePath: String
  public let targetName: String?
  public let needsDateRepair: Bool
  public var creationDate: Date {
    Date(timeIntervalSince1970: Double(stamp.createdSeconds) + Double(stamp.createdNanos) / 1e9)
  }
  public var modificationDate: Date {
    Date(timeIntervalSince1970: Double(stamp.modifiedSeconds) + Double(stamp.modifiedNanos) / 1e9)
  }
  fileprivate let parts: [String]
  fileprivate let stamp: ArchiveStamp
}

public struct MediaArchiveItem: Identifiable, Sendable {
  public let relativePath: String
  public let month: MediaArchiveMonth
  public let source: MediaArchiveDateSource
  public let isVideo: Bool
  public let targetName: String?
  public let captureDate: Date?
  public let needsDateRepair: Bool
  public let companion: MediaArchiveCompanion?
  public var isLivePhotoPair: Bool { companion != nil }
  public var creationDate: Date {
    Date(timeIntervalSince1970: Double(stamp.createdSeconds) + Double(stamp.createdNanos) / 1e9)
  }
  public var modificationDate: Date {
    Date(timeIntervalSince1970: Double(stamp.modifiedSeconds) + Double(stamp.modifiedNanos) / 1e9)
  }
  public var id: String { relativePath }
  fileprivate let parts: [String]
  fileprivate let stamp: ArchiveStamp
}

public struct MediaArchiveDirectory: Identifiable, Sendable {
  public let month: MediaArchiveMonth
  public let candidates: [String]
  public let proposedPath: String
  public var id: String { month.id }
  public var defaultPath: String? { candidates.count > 1 ? nil : candidates.first ?? proposedPath }
}

public struct MediaArchiveSummary: Sendable {
  public var images = 0
  public var videos = 0
  public var livePhotoPairs = 0
  public var skipped = 0
  public var otherYears = 0
  public var noDate = 0
  public var failed = 0
  public init() {}
}

public struct MediaArchivePlan: Sendable {
  public let operation: LocalMediaOperation
  public let folder: URL
  public let items: [MediaArchiveItem]
  public let directories: [MediaArchiveDirectory]
  public let summary: MediaArchiveSummary
  public let folderYear: Int?
  public let folderMonth: Int?
  public let skippedYearItems: [PhotoRepairIssue]
  fileprivate let device: Int32
  fileprivate let inode: UInt64
  fileprivate let byMonth: [String: MediaArchiveDirectory]
  public func destination(_ item: MediaArchiveItem, choices: [String: String]) -> String? {
    if operation == .renameMedia, let name = item.targetName {
      return (Array(item.parts.dropLast()) + [name]).joined(separator: "/")
    }
    let directory = byMonth[item.month.id]
    guard let path = choices[item.month.id] ?? directory?.defaultPath else { return nil }
    let name = item.parts.last!
    return path.isEmpty ? name : path + "/" + name
  }
  public func companionDestination(_ item: MediaArchiveItem, choices: [String: String]) -> String? {
    guard let companion = item.companion else { return nil }
    if operation == .renameMedia, let name = companion.targetName {
      return (Array(companion.parts.dropLast()) + [name]).joined(separator: "/")
    }
    let directory = byMonth[item.month.id]
    guard let path = choices[item.month.id] ?? directory?.defaultPath else { return nil }
    let name = companion.parts.last!
    return path.isEmpty ? name : path + "/" + name
  }
  public func needsProcessing(_ item: MediaArchiveItem, choices: [String: String]) -> Bool {
    if destination(item, choices: choices) != item.relativePath
      || (operation == .renameMedia && item.needsDateRepair)
    {
      return true
    }
    if let companion = item.companion {
      return companionDestination(item, choices: choices) != companion.relativePath
        || (operation == .renameMedia && companion.needsDateRepair)
    }
    return false
  }
}

public struct MediaArchiveProgress: Sendable {
  public var processed = 0
  public var total = 0
  public var currentPath = ""
  public var localCopyBytes: Int64 = 0
  public var localCopyTotal: Int64 = 0
  public var verifyingCopy = false
  public init() {}
}

public struct MediaArchiveConflict: Identifiable, Sendable {
  public let file: DownloadConflict
  public let sourcePath: String
  public let targetChanged: Bool
  public let replacementBlockedReason: String?
  public var id: String { file.id }
}

public struct MediaArchiveMove: Identifiable, Sendable {
  public let original: String
  public let destination: String
  public let replaced: Bool
  public var id: String { original }
}

public struct MediaArchiveResult: Sendable {
  public var moved = 0
  public var already = 0
  public var skipped = 0
  public var replaced = 0
  public var datesUpdated = 0
  public var failed = 0
  public var cancelled = false
  public var moves: [MediaArchiveMove] = []
  public var issues: [PhotoRepairIssue] = []
  public init() {}
}

public enum LocalMediaArchive {
  /// A selected year folder already supplies the year component of the archive path.
  public static func yearFolder(_ folder: URL) -> Int? {
    let name = folder.lastPathComponent
    guard name.utf8.count == 4, name.utf8.allSatisfy({ (48...57).contains($0) }),
      let year = Int(name), (1...9999).contains(year)
    else { return nil }
    return year
  }

  public static func monthDirectoryNames(_ month: Int) -> [String] {
    [
      String(format: "%02d月", month), "\(month)月",
      String(format: "%02d", month), "\(month)",
    ]
  }

  public static func parseMonthName(_ name: String) -> Int? {
    (1...12).first { monthDirectoryNames($0).contains(name) }
  }

  /// A selected month folder already supplies both year and month components.
  public static func monthFolder(_ folder: URL) -> (year: Int, month: Int)? {
    guard let month = parseMonthName(folder.lastPathComponent),
      let year = yearFolder(folder.deletingLastPathComponent())
    else { return nil }
    return (year, month)
  }

  private struct ScannedEntry {
    let url: URL
    let relativePath: String
    let parts: [String]
    let parentKey: String
    let stemLower: String
    let extLower: String
    let isVideo: Bool
    let stamp: ArchiveStamp
  }

  private struct DirStemKey: Hashable {
    let parentKey: String
    let stemLower: String
  }

  private static let livePhotoStillExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg"]

  private static func readVideoLivePhotoInfo(_ url: URL, cancellation: PhotoRepairCancellation)
    async -> (contentID: String?, durationSeconds: Double?)
  {
    guard !cancellation.isCancelled else { return (nil, nil) }
    let asset = AVURLAsset(url: url)
    var contentID: String?
    if let metadata = try? await asset.load(.metadata) {
      for item in metadata {
        if cancellation.isCancelled {
          asset.cancelLoading()
          return (nil, nil)
        }
        let rawID = item.identifier?.rawValue.lowercased() ?? ""
        if item.identifier == .quickTimeMetadataContentIdentifier
          || rawID.contains("content.identifier")
        {
          if let value = try? await item.load(.stringValue) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
              contentID = trimmed
              break
            }
          }
        }
      }
    }
    var durationSeconds: Double?
    if let duration = try? await asset.load(.duration) {
      let seconds = CMTimeGetSeconds(duration)
      if seconds.isFinite && seconds > 0 {
        durationSeconds = seconds
      }
    }
    return (contentID, durationSeconds)
  }

  private static func isLivePhotoCompanion(
    still: ScannedEntry, mov: ScannedEntry, root: Int32, cancellation: PhotoRepairCancellation
  ) async -> Bool {
    guard livePhotoStillExtensions.contains(still.extLower), mov.extLower == "mov" else {
      return false
    }
    guard let stillFD = try? LocalImageFiles.openItem(root, still.parts) else { return false }
    defer { close(stillFD) }
    let stillAssetID = PhotoDateRepair.readAssetIdentifier(stillFD, cancellation: cancellation)
    let movInfo = await readVideoLivePhotoInfo(mov.url, cancellation: cancellation)
    if let stillID = stillAssetID, let movID = movInfo.contentID {
      return stillID == movID
    }
    if movInfo.contentID != nil {
      return true
    }
    if let duration = movInfo.durationSeconds {
      return duration <= 6.0
    }
    if stillAssetID != nil {
      return mov.stamp.size <= 15 * 1024 * 1024
    }
    return (still.extLower == "heic" || still.extLower == "heif")
      && mov.stamp.size <= 15 * 1024 * 1024
  }

  public static func scan(
    folder: URL, recursive: Bool, images: Bool, videos: Bool,
    operation: LocalMediaOperation = .archive,
    allowUnixTimestamp: Bool = true,
    protectLivePhotos: Bool = true,
    cancellation: PhotoRepairCancellation,
    progress: @Sendable (MediaArchiveProgress) -> Void = { _ in }
  ) async throws -> MediaArchivePlan {
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    guard images || videos else { throw EngineFailure(L10n.text("请至少选择图片或视频。")) }
    let root = try LocalImageFiles.openRoot(folder)
    defer { close(root) }
    let rootInfo = try LocalImageFiles.checkedStat(root)
    let rootParts = folder.standardizedFileURL.pathComponents
    let folderMonthInfo = operation == .archive ? monthFolder(folder) : nil
    let folderYear = folderMonthInfo.map(\.year) ?? (operation == .archive ? yearFolder(folder) : nil)
    let folderMonth = folderMonthInfo.map(\.month)
    let dateTolerance = max(0.000001, try ArchiveFileMove.dateTolerance(root))
    // Existing month directories are already organized; only collect loose root files.
    let scanRecursively = recursive && folderYear == nil
    var skippedYearItems: [PhotoRepairIssue] = []
    let zone = TimeZone.current
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    var summary = MediaArchiveSummary()
    var items: [MediaArchiveItem] = []
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder,
        includingPropertiesForKeys: [
          .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
        ],
        options: [.skipsHiddenFiles],
        errorHandler: { _, _ in
          summary.failed += 1
          return true
        })
    else { throw EngineFailure(L10n.text("无法读取所选文件夹。")) }

    // Stage A: Enumerate eligible regular media files (and potential .mov Live Photo companions).
    var candidates: [ScannedEntry] = []
    var movByDirStem: [DirStemKey: [ScannedEntry]] = [:]
    var lastPublish = -Double.infinity
    while let url = enumerator.nextObject() as? URL {
      if cancellation.isCancelled { throw CancellationError() }
      let path = url.standardizedFileURL.pathComponents
      guard path.starts(with: rootParts) else { continue }
      let parts = Array(path.dropFirst(rootParts.count))
      do {
        let values = try url.resourceValues(forKeys: [
          .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
        ])
        if values.isSymbolicLink == true || values.isAliasFile == true
          || LocalImageFiles.isContainer(url, flagged: values.isPackage)
        {
          if values.isDirectory == true && values.isSymbolicLink != true
            && values.isAliasFile != true
          {
            enumerator.skipDescendants()
          }
          summary.skipped += 1
          continue
        }
        if values.isDirectory == true {
          if !scanRecursively {
            enumerator.skipDescendants()
            continue
          }
          let fd = try LocalImageFiles.openItem(root, parts, directory: true)
          defer { close(fd) }
          if try LocalImageFiles.checkedStat(fd).st_dev != rootInfo.st_dev {
            enumerator.skipDescendants()
            summary.skipped += 1
          }
          continue
        }
        let filename = url.lastPathComponent
        let extLower = (filename as NSString).pathExtension.lowercased()
        let video = RemoteEntry.isVideoFilename(filename)
        let image = !video && RemoteEntry.isImageFilename(filename)
        let isCompanionOnlyMov = !videos && images && protectLivePhotos && extLower == "mov"
        let includeInCandidates = (video && videos) || (image && images)
        guard includeInCandidates || isCompanionOnlyMov else { continue }
        if includeInCandidates {
          if video { summary.videos += 1 } else { summary.images += 1 }
          if summary.images + summary.videos > 1_000_000 {
            throw EngineFailure(L10n.text("媒体数量超过安全限制，请分批选择文件夹。"))
          }
        }
        let fd = try LocalImageFiles.openItem(root, parts)
        defer { close(fd) }
        let info = try LocalImageFiles.checkedStat(fd)
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_dev == rootInfo.st_dev
        else {
          if includeInCandidates { summary.skipped += 1 }
          continue
        }
        let entry = ScannedEntry(
          url: url,
          relativePath: parts.joined(separator: "/"),
          parts: parts,
          parentKey: parts.dropLast().joined(separator: "/"),
          stemLower: (filename as NSString).deletingPathExtension.lowercased(),
          extLower: extLower,
          isVideo: video,
          stamp: ArchiveStamp(info))
        if includeInCandidates {
          candidates.append(entry)
        }
        if protectLivePhotos && images && extLower == "mov" {
          movByDirStem[DirStemKey(parentKey: entry.parentKey, stemLower: entry.stemLower), default: []]
            .append(entry)
        }
      } catch {
        summary.failed += 1
        if parts.count > 128 { enumerator.skipDescendants() }
      }
      let now = ProcessInfo.processInfo.systemUptime
      if now - lastPublish >= 0.1 {
        var value = MediaArchiveProgress()
        value.processed = summary.images + summary.videos
        value.currentPath = parts.joined(separator: "/")
        progress(value)
        lastPublish = now
      }
    }
    if cancellation.isCancelled { throw CancellationError() }

    // Stage B: Pair Live Photo still images with their same-folder companion .MOV so they
    // are never split or misnamed as standalone VID_ videos.
    var pairedMovByStillPath: [String: ScannedEntry] = [:]
    var claimedMovPaths = Set<String>()
    if protectLivePhotos && images && !movByDirStem.isEmpty {
      for entry in candidates where !entry.isVideo && livePhotoStillExtensions.contains(entry.extLower) {
        if cancellation.isCancelled { throw CancellationError() }
        let key = DirStemKey(parentKey: entry.parentKey, stemLower: entry.stemLower)
        guard let movCandidates = movByDirStem[key], movCandidates.count == 1 else { continue }
        let mov = movCandidates[0]
        guard !claimedMovPaths.contains(mov.relativePath) else { continue }
        if await isLivePhotoCompanion(still: entry, mov: mov, root: root, cancellation: cancellation) {
          pairedMovByStillPath[entry.relativePath] = mov
          claimedMovPaths.insert(mov.relativePath)
        }
      }
    }

    // Stage C: Parse capture metadata and build archive/rename plan items.
    for (index, entry) in candidates.enumerated() {
      if cancellation.isCancelled { throw CancellationError() }
      if entry.isVideo && claimedMovPaths.contains(entry.relativePath) {
        continue
      }
      defer {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPublish >= 0.1 {
          var value = MediaArchiveProgress()
          value.processed = index + 1
          value.total = candidates.count
          value.currentPath = entry.relativePath
          progress(value)
          lastPublish = now
        }
      }
      do {
        let fd = try LocalImageFiles.openItem(root, entry.parts)
        defer { close(fd) }
        let info = try LocalImageFiles.checkedStat(fd)
        guard ArchiveStamp(info) == entry.stamp else {
          summary.failed += 1
          continue
        }
        let video = entry.isVideo
        var month: MediaArchiveMonth?
        var source: MediaArchiveDateSource = .unknown
        var capture: MediaCaptureTimestamp?
        var targetName: String?
        var needsDateRepair = false
        if video {
          capture = await MediaCaptureTimestamp.video(
            entry.url, timeZone: zone, cancellation: cancellation)
          if let capture {
            month = .init(year: capture.year, month: capture.month)
            source = .videoMetadata
          }
        } else if operation == .renameMedia {
          if let embedded = PhotoDateRepair.captureMetadata(
            fd, cancellation: cancellation, timeZone: zone)
          {
            capture = embedded.time
            source = embedded.source
            month = .init(year: embedded.time.year, month: embedded.time.month)
          }
        } else if let exif = PhotoDateRepair.archiveExifMonth(
          fd, cancellation: cancellation, timeZone: zone)
        {
          month = .init(year: exif.year, month: exif.month)
          source = .exif
        }
        if operation == .renameMedia {
          if capture == nil,
            let filename = PhotoDateRepair.dateFromFilename(
              entry.url.lastPathComponent, allowDateOnly: false,
              allowUnixTimestamp: allowUnixTimestamp, timeZone: zone),
            let time = MediaCaptureTimestamp.from(filename.date, timeZone: zone)
          {
            capture = time
            source = filename.source == .filenameTimestamp ? .filenameTimestamp : .filename
            month = .init(year: time.year, month: time.month)
          }
          guard let capture else {
            summary.noDate += 1
            summary.skipped += 1
            continue
          }
          targetName = capture.filename(original: entry.url.lastPathComponent, video: video)
          let created =
            Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
          let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
          needsDateRepair =
            abs(created - capture.date.timeIntervalSince1970) > dateTolerance
            || abs(modified - capture.date.timeIntervalSince1970) > dateTolerance
        }
        if operation == .archive, month == nil,
          let filename = PhotoDateRepair.dateFromFilename(
            entry.url.lastPathComponent, allowDateOnly: true,
            allowUnixTimestamp: allowUnixTimestamp, timeZone: zone)
        {
          month = .init(
            year: calendar.component(.year, from: filename.date),
            month: calendar.component(.month, from: filename.date))
          source = filename.source == .filenameTimestamp ? .filenameTimestamp : .filename
        }
        if operation == .archive, month == nil,
          info.st_birthtimespec.tv_sec != 0 || info.st_birthtimespec.tv_nsec != 0
        {
          let date = Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec))
          let year = calendar.component(.year, from: date)
          let number = calendar.component(.month, from: date)
          if (1...9999).contains(year), (1...12).contains(number) {
            month = .init(year: year, month: number)
            source = .creation
          }
        }
        guard entry.stamp == ArchiveStamp(try LocalImageFiles.checkedStat(fd)) else {
          summary.failed += 1
          continue
        }
        if let folderYear {
          let matchesYear = month.map { $0.year == folderYear } ?? false
          let matchesMonth = folderMonth.map { month?.month == $0 } ?? true
          if !matchesYear || !matchesMonth {
            summary.otherYears += 1
            summary.skipped += 1
            if skippedYearItems.count < 50 {
              let identified = month?.id ?? L10n.text("日期未知")
              let expected =
                folderMonth.map { String(format: "%04d/%02d月", folderYear, $0) } ?? "\(folderYear)"
              skippedYearItems.append(
                .init(
                  path: entry.relativePath,
                  message: folderMonth == nil
                    ? L10n.text("识别年月为 \(identified)，与目录年份 \(expected) 不符，保留原位。")
                    : L10n.text("识别年月为 \(identified)，与目录 \(expected) 不符，保留原位。")))
            }
            continue
          }
        }

        var companionItem: MediaArchiveCompanion?
        if let pairedMov = pairedMovByStillPath[entry.relativePath] {
          let compFD = try LocalImageFiles.openItem(root, pairedMov.parts)
          defer { close(compFD) }
          let compInfo = try LocalImageFiles.checkedStat(compFD)
          guard ArchiveStamp(compInfo) == pairedMov.stamp else {
            summary.failed += 1
            continue
          }
          var compTargetName: String?
          var compNeedsDateRepair = false
          if operation == .renameMedia, let stillTarget = targetName, let capture {
            let stillStem = (stillTarget as NSString).deletingPathExtension
            let compExt = (pairedMov.parts.last! as NSString).pathExtension
            compTargetName = stillStem + "." + compExt
            let compCreated =
              Double(compInfo.st_birthtimespec.tv_sec)
              + Double(compInfo.st_birthtimespec.tv_nsec) / 1e9
            let compModified =
              Double(compInfo.st_mtimespec.tv_sec) + Double(compInfo.st_mtimespec.tv_nsec) / 1e9
            compNeedsDateRepair =
              abs(compCreated - capture.date.timeIntervalSince1970) > dateTolerance
              || abs(compModified - capture.date.timeIntervalSince1970) > dateTolerance
          }
          companionItem = MediaArchiveCompanion(
            relativePath: pairedMov.relativePath,
            targetName: compTargetName,
            needsDateRepair: compNeedsDateRepair,
            parts: pairedMov.parts,
            stamp: pairedMov.stamp)
          summary.livePhotoPairs += 1
        }

        items.append(
          .init(
            relativePath: entry.relativePath, month: month ?? .init(year: 0, month: 0),
            source: source, isVideo: video, targetName: targetName,
            captureDate: operation == .renameMedia ? capture?.date : nil,
            needsDateRepair: needsDateRepair, companion: companionItem,
            parts: entry.parts, stamp: entry.stamp))
      } catch {
        summary.failed += 1
      }
    }
    if cancellation.isCancelled { throw CancellationError() }
    let months = operation == .archive ? Set(items.map(\.month)).sorted { $0.id < $1.id } : []
    let directories = try months.map { month -> MediaArchiveDirectory in
      guard month.year > 0 else {
        return .init(month: month, candidates: [], proposedPath: month.id)
      }
      let names = monthDirectoryNames(month.month)
      if folderMonth != nil {
        return .init(month: month, candidates: [], proposedPath: "")
      }
      let prefix = folderYear == month.year ? "" : String(format: "%04d/", month.year)
      var seen = Set<String>()
      var candidates: [String] = []
      for name in names {
        let relative = prefix + name
        guard seen.insert(relative).inserted else { continue }
        if let directory = try? LocalImageFiles.openItem(
          root, relative.split(separator: "/").map(String.init), directory: true)
        {
          defer { close(directory) }
          if try LocalImageFiles.checkedStat(directory).st_dev == rootInfo.st_dev {
            candidates.append(relative)
          }
        }
      }
      return .init(month: month, candidates: candidates, proposedPath: prefix + names[0])
    }
    return .init(
      operation: operation, folder: folder, items: items, directories: directories,
      summary: summary,
      folderYear: folderYear, folderMonth: folderMonth, skippedYearItems: skippedYearItems,
      device: rootInfo.st_dev, inode: rootInfo.st_ino,
      byMonth: Dictionary(uniqueKeysWithValues: directories.map { ($0.id, $0) }))
  }

  public static func apply(
    _ plan: MediaArchivePlan, choices: [String: String], selectedIDs: Set<String>? = nil,
    cancellation: PhotoRepairCancellation,
    resolveConflict: @Sendable (MediaArchiveConflict) throws -> DownloadConflictDecision = {
      .init(id: $0.id, choice: "keepBoth")
    },
    progress: @Sendable (MediaArchiveProgress) -> Void = { _ in }
  ) throws -> MediaArchiveResult {
    let items: [MediaArchiveItem]
    if let selectedIDs {
      items = plan.items.filter { selectedIDs.contains($0.id) }
      guard items.count == selectedIDs.count else {
        throw EngineFailure(L10n.text("所选文件不在当前扫描计划中，请重新扫描。"))
      }
    } else {
      items = plan.items
    }
    let neededMonths = Set(items.map { $0.month.id })
    let allowed = Dictionary(uniqueKeysWithValues: plan.directories.map { ($0.id, $0) })
    guard choices.allSatisfy({ id, path in allowed[id]?.candidates.contains(path) == true }),
      plan.directories.filter({ neededMonths.contains($0.id) })
        .allSatisfy({ choices[$0.id] != nil || $0.defaultPath != nil })
    else { throw EngineFailure(L10n.text("请先选择每个月份的归档目录。")) }
    if items.isEmpty { return MediaArchiveResult() }
    let access = plan.folder.startAccessingSecurityScopedResource()
    defer { if access { plan.folder.stopAccessingSecurityScopedResource() } }
    let root = try checkedRoot(plan)
    defer { close(root) }
    let dateTolerance = try ArchiveFileMove.dateTolerance(root)
    var result = MediaArchiveResult()
    let protectedSources: Set<UInt64> = {
      guard plan.operation == .renameMedia else { return [] }
      var inodes = Set<UInt64>()
      for item in items {
        if plan.destination(item, choices: choices) != item.relativePath {
          inodes.insert(item.stamp.inode)
        }
        if let companion = item.companion,
          plan.companionDestination(item, choices: choices) != companion.relativePath
        {
          inodes.insert(companion.stamp.inode)
        }
      }
      return inodes
    }()
    var supersededSources: Set<UInt64> = []
    var allConflicts: String?
    var lastPublish = -Double.infinity
    for (index, item) in items.enumerated() {
      if cancellation.isCancelled {
        result.cancelled = true
        break
      }
      defer {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPublish >= 0.1 || index == items.count - 1 {
          var value = MediaArchiveProgress()
          value.processed = index + 1
          value.total = items.count
          value.currentPath = item.relativePath
          progress(value)
          lastPublish = now
        }
      }
      if supersededSources.contains(item.stamp.inode) {
        result.skipped += 1
        continue
      }
      if let companion = item.companion {
        if supersededSources.contains(companion.stamp.inode) {
          result.skipped += 1
          continue
        }
        do {
          try applyLivePhotoPair(
            plan, item: item, companion: companion, choices: choices, root: root,
            dateTolerance: dateTolerance, protectedSources: protectedSources,
            supersededSources: &supersededSources, allConflicts: &allConflicts,
            result: &result, index: index, total: items.count, lastPublish: &lastPublish,
            cancellation: cancellation, resolveConflict: resolveConflict, progress: progress)
        } catch is CancellationError {
          result.cancelled = true
          break
        } catch {
          result.cancelled = result.cancelled || cancellation.isCancelled
          result.failed += 1
          if result.issues.count < 50 {
            result.issues.append(.init(path: item.relativePath, message: error.localizedDescription))
          }
        }
        if result.cancelled { break }
        continue
      }
      do {
        let base = plan.destination(item, choices: choices)!
        if !plan.needsProcessing(item, choices: choices) {
          result.already += 1
          continue
        }
        let fd = try LocalImageFiles.openItem(root, item.parts)
        defer { close(fd) }
        try validate(fd, item)
        if base == item.relativePath, let date = item.captureDate {
          try PhotoDateRepair.synchronizeDates(fd, date: date, tolerance: dateTolerance)
          result.datesUpdated += 1
          if result.moves.count < 100 {
            result.moves.append(
              .init(original: item.relativePath, destination: base, replaced: false))
          }
          continue
        }
        let parent = Array(base.split(separator: "/").dropLast()).map(String.init)
        let destinationRoot =
          plan.operation == .renameMedia
          ? (parent.isEmpty
            ? dup(root) : try LocalImageFiles.openItem(root, parent, directory: true))
          : try ensureDirectory(root, parts: parent, device: plan.device)
        guard destinationRoot >= 0 else { throw LocalImageFiles.systemError() }
        defer { close(destinationRoot) }
        let name = (base as NSString).lastPathComponent
        var actual: String?
        var committed: ArchiveStamp?
        var numberedNames = false
        var number = 0
        var didSkip = false
        var didReplace = false
        var targetChanged = false
        attempts: for _ in 0..<1_000_000 {
          if cancellation.isCancelled {
            result.cancelled = true
            break
          }
          let filename = numbered(name, number)
          let target = (parent + [filename]).joined(separator: "/")
          var existing = stat()
          let occupied = fstatat(destinationRoot, filename, &existing, AT_SYMLINK_NOFOLLOW) == 0
          guard occupied || errno == ENOENT else { throw LocalImageFiles.systemError() }
          var replacement: ArchiveStamp?
          let sameSource =
            occupied && plan.operation == .renameMedia
            && existing.st_dev == item.stamp.device && existing.st_ino == item.stamp.inode
            && existing.st_nlink == 1
          if sameSource {
            replacement = ArchiveStamp(existing)
          } else if occupied {
            if numberedNames {
              number += 1
              continue
            }
            let canReplace =
              existing.st_mode & S_IFMT == S_IFREG && existing.st_nlink == 1
              && existing.st_dev == plan.device && existing.st_ino != item.stamp.inode
              && !protectedSources.contains(existing.st_ino)
            let prompt = MediaArchiveConflict(
              file: .init(
                id: UUID().uuidString, kind: "file",
                targetPath: plan.folder.appendingPathComponent(target).path, name: name,
                existingSize: existing.st_size,
                existingModified: Int64(existing.st_mtimespec.tv_sec),
                incomingSize: item.stamp.size, incomingModified: Int64(item.stamp.modifiedSeconds),
                canReplace: canReplace, candidates: nil),
              sourcePath: plan.folder.appendingPathComponent(item.relativePath).path,
              targetChanged: targetChanged,
              replacementBlockedReason: protectedSources.contains(existing.st_ino)
                ? L10n.text("目标也是本次待重命名文件，请选择保留两者或跳过。") : nil)
            let decision: DownloadConflictDecision
            if !targetChanged, let policy = allConflicts, policy != "replace" || canReplace {
              decision = .init(id: prompt.id, choice: policy)
            } else {
              decision = try resolveConflict(prompt)
            }
            if cancellation.isCancelled {
              result.cancelled = true
              break
            }
            guard decision.id == prompt.id,
              ["keepBoth", "skip", "replace"].contains(decision.choice)
            else {
              throw EngineFailure(L10n.text("同名处理选择已失效，未移动文件，请重新扫描。"))
            }
            if decision.applyToAll { allConflicts = decision.choice }
            switch decision.choice {
            case "skip":
              result.skipped += 1
              didSkip = true
              break attempts
            case "keepBoth":
              numberedNames = true
              number = 1
              continue
            default:
              guard canReplace else {
                throw EngineFailure(L10n.text("目标是文件夹、链接或特殊文件，不能替换。"))
              }
              replacement = ArchiveStamp(existing)
            }
          }
          do {
            committed = try coordinatedMove(
              plan, item: item, target: target, sourceFD: fd, destinationFD: destinationRoot,
              replacement: replacement, cancellation: cancellation,
              copyProgress: { bytes, total, verifying in
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastPublish >= 0.1 || bytes == 0 || bytes == total {
                  var value = MediaArchiveProgress()
                  value.processed = index
                  value.total = items.count
                  value.currentPath = item.relativePath
                  value.localCopyBytes = bytes
                  value.localCopyTotal = total
                  value.verifyingCopy = verifying
                  progress(value)
                  lastPublish = now
                }
              })
            actual = target
            didReplace = replacement != nil && !sameSource
            if plan.operation == .renameMedia, didReplace, let replacement {
              supersededSources.insert(replacement.inode)
            }
            break
          } catch MoveFailure.targetChanged {
            targetChanged = true
          } catch let error as NSError
            where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError
          {
            targetChanged = true
            if numberedNames { number += 1 }
          }
        }
        if result.cancelled { break }
        if didSkip { continue }
        guard let actual else { throw EngineFailure(L10n.text("同名文件过多，无法生成归档名称。")) }
        result.moved += 1
        if didReplace { result.replaced += 1 }
        if result.moves.count < 100 {
          result.moves.append(
            .init(original: item.relativePath, destination: actual, replaced: didReplace))
        }
        let finalFD = try LocalImageFiles.openItem(
          root, actual.split(separator: "/").map(String.init))
        defer { close(finalFD) }
        if !item.stamp.matchesDatesAndSize(
          ArchiveStamp(try LocalImageFiles.checkedStat(finalFD)), tolerance: dateTolerance)
        {
          if result.issues.count < 50 {
            result.issues.append(
              .init(path: actual, message: L10n.text("文件已归档，但文件系统报告的日期发生变化，请检查。")))
          }
        }
        if let date = item.captureDate {
          do {
            let current = try LocalImageFiles.checkedStat(finalFD)
            guard let committed, ArchiveStamp(current) == committed,
              current.st_mode & S_IFMT == S_IFREG, current.st_nlink == 1
            else {
              throw EngineFailure(L10n.text("目标在重命名后发生变化，未同步日期，请重新扫描。"))
            }
            try PhotoDateRepair.synchronizeDates(finalFD, date: date, tolerance: dateTolerance)
            result.datesUpdated += 1
          } catch {
            result.failed += 1
            if result.issues.count < 50 {
              result.issues.append(
                .init(path: actual, message: L10n.text("文件已重命名，但\(error.localizedDescription)")))
            }
          }
        }
      } catch is CancellationError {
        result.cancelled = true
        break
      } catch {
        result.cancelled = result.cancelled || cancellation.isCancelled
        result.failed += 1
        if result.issues.count < 50 {
          result.issues.append(.init(path: item.relativePath, message: error.localizedDescription))
        }
      }
    }
    return result
  }

  private static func applyLivePhotoPair(
    _ plan: MediaArchivePlan,
    item: MediaArchiveItem,
    companion: MediaArchiveCompanion,
    choices: [String: String],
    root: Int32,
    dateTolerance: Double,
    protectedSources: Set<UInt64>,
    supersededSources: inout Set<UInt64>,
    allConflicts: inout String?,
    result: inout MediaArchiveResult,
    index: Int,
    total: Int,
    lastPublish: inout TimeInterval,
    cancellation: PhotoRepairCancellation,
    resolveConflict: @Sendable (MediaArchiveConflict) throws -> DownloadConflictDecision,
    progress: @Sendable (MediaArchiveProgress) -> Void
  ) throws {
    let stillBase = plan.destination(item, choices: choices)!
    let compBase = plan.companionDestination(item, choices: choices)!
    if !plan.needsProcessing(item, choices: choices) {
      result.already += 1
      return
    }

    let stillFD = try LocalImageFiles.openItem(root, item.parts)
    defer { close(stillFD) }
    try validate(stillFD, item)

    let compFD = try LocalImageFiles.openItem(root, companion.parts)
    defer { close(compFD) }
    try validateStamp(compFD, companion.stamp)

    if stillBase == item.relativePath && compBase == companion.relativePath {
      if let date = item.captureDate {
        if item.needsDateRepair {
          try PhotoDateRepair.synchronizeDates(stillFD, date: date, tolerance: dateTolerance)
          result.datesUpdated += 1
          if result.moves.count < 100 {
            result.moves.append(
              .init(original: item.relativePath, destination: stillBase, replaced: false))
          }
        }
        if companion.needsDateRepair {
          try PhotoDateRepair.synchronizeDates(compFD, date: date, tolerance: dateTolerance)
          result.datesUpdated += 1
          if result.moves.count < 100 {
            result.moves.append(
              .init(original: companion.relativePath, destination: compBase, replaced: false))
          }
        }
      }
      return
    }

    let parent = Array(stillBase.split(separator: "/").dropLast()).map(String.init)
    let destinationRoot =
      plan.operation == .renameMedia
      ? (parent.isEmpty
        ? dup(root) : try LocalImageFiles.openItem(root, parent, directory: true))
      : try ensureDirectory(root, parts: parent, device: plan.device)
    guard destinationRoot >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(destinationRoot) }

    let stillName = (stillBase as NSString).lastPathComponent
    let compName = (compBase as NSString).lastPathComponent

    var actualStill: String?
    var actualComp: String?
    var committedStill: ArchiveStamp?
    var committedComp: ArchiveStamp?
    var stillMoved = false
    var compMoved = false
    var stillDidReplace = false
    var compDidReplace = false
    var numberedNames = false
    var number = 0
    var didSkip = false
    var targetChanged = false

    attempts: for _ in 0..<1_000_000 {
      if cancellation.isCancelled {
        result.cancelled = true
        break
      }
      let stillFilename = numbered(stillName, number)
      let compFilename = numbered(compName, number)
      let stillTarget = (parent + [stillFilename]).joined(separator: "/")
      let compTarget = (parent + [compFilename]).joined(separator: "/")

      var stillExisting = stat()
      let stillOccupied =
        fstatat(destinationRoot, stillFilename, &stillExisting, AT_SYMLINK_NOFOLLOW) == 0
      guard stillOccupied || errno == ENOENT else { throw LocalImageFiles.systemError() }
      var compExisting = stat()
      let compOccupied =
        fstatat(destinationRoot, compFilename, &compExisting, AT_SYMLINK_NOFOLLOW) == 0
      guard compOccupied || errno == ENOENT else { throw LocalImageFiles.systemError() }

      let stillSameSource =
        stillOccupied && plan.operation == .renameMedia
        && stillExisting.st_dev == item.stamp.device && stillExisting.st_ino == item.stamp.inode
        && stillExisting.st_nlink == 1
      let compSameSource =
        compOccupied && plan.operation == .renameMedia
        && compExisting.st_dev == companion.stamp.device
        && compExisting.st_ino == companion.stamp.inode && compExisting.st_nlink == 1

      let stillConflict = stillOccupied && !stillSameSource
      let compConflict = compOccupied && !compSameSource

      var stillReplacement: ArchiveStamp? = stillSameSource ? ArchiveStamp(stillExisting) : nil
      var compReplacement: ArchiveStamp? = compSameSource ? ArchiveStamp(compExisting) : nil

      if stillConflict || compConflict {
        if numberedNames {
          number += 1
          continue
        }
        let stillBlocked = stillConflict && protectedSources.contains(stillExisting.st_ino)
        let compBlocked = compConflict && protectedSources.contains(compExisting.st_ino)
        let canReplaceStill =
          !stillConflict
          || (stillExisting.st_mode & S_IFMT == S_IFREG && stillExisting.st_nlink == 1
            && stillExisting.st_dev == plan.device && stillExisting.st_ino != item.stamp.inode
            && stillExisting.st_ino != companion.stamp.inode && !stillBlocked)
        let canReplaceComp =
          !compConflict
          || (compExisting.st_mode & S_IFMT == S_IFREG && compExisting.st_nlink == 1
            && compExisting.st_dev == plan.device && compExisting.st_ino != item.stamp.inode
            && compExisting.st_ino != companion.stamp.inode && !compBlocked)
        let canReplace = canReplaceStill && canReplaceComp
        let promptTarget = stillConflict ? stillTarget : compTarget
        let promptName = stillConflict ? stillName : compName
        let promptExisting = stillConflict ? stillExisting : compExisting
        let promptStamp = stillConflict ? item.stamp : companion.stamp
        let promptSource = stillConflict ? item.relativePath : companion.relativePath

        let prompt = MediaArchiveConflict(
          file: .init(
            id: UUID().uuidString, kind: "file",
            targetPath: plan.folder.appendingPathComponent(promptTarget).path, name: promptName,
            existingSize: promptExisting.st_size,
            existingModified: Int64(promptExisting.st_mtimespec.tv_sec),
            incomingSize: promptStamp.size,
            incomingModified: Int64(promptStamp.modifiedSeconds),
            canReplace: canReplace, candidates: nil),
          sourcePath: plan.folder.appendingPathComponent(promptSource).path,
          targetChanged: targetChanged,
          replacementBlockedReason: (stillBlocked || compBlocked)
            ? L10n.text("目标也是本次待重命名文件，请选择保留两者或跳过。") : nil)
        let decision: DownloadConflictDecision
        if !targetChanged, let policy = allConflicts, policy != "replace" || canReplace {
          decision = .init(id: prompt.id, choice: policy)
        } else {
          decision = try resolveConflict(prompt)
        }
        if cancellation.isCancelled {
          result.cancelled = true
          break
        }
        guard decision.id == prompt.id,
          ["keepBoth", "skip", "replace"].contains(decision.choice)
        else {
          throw EngineFailure(L10n.text("同名处理选择已失效，未移动文件，请重新扫描。"))
        }
        if decision.applyToAll { allConflicts = decision.choice }
        switch decision.choice {
        case "skip":
          result.skipped += 2
          didSkip = true
          break attempts
        case "keepBoth":
          numberedNames = true
          number = 1
          continue
        default:
          guard canReplace else {
            throw EngineFailure(L10n.text("目标是文件夹、链接或特殊文件，不能替换。"))
          }
          if stillConflict { stillReplacement = ArchiveStamp(stillExisting) }
          if compConflict { compReplacement = ArchiveStamp(compExisting) }
        }
      }

      let needsMoveStill = stillTarget != item.relativePath
      let needsMoveComp = compTarget != companion.relativePath

      do {
        if needsMoveStill {
          committedStill = try coordinatedMoveEntry(
            plan, relativePath: item.relativePath, parts: item.parts, stamp: item.stamp,
            target: stillTarget, sourceFD: stillFD, destinationFD: destinationRoot,
            replacement: stillReplacement, cancellation: cancellation,
            copyProgress: { bytes, copyTotal, verifying in
              let now = ProcessInfo.processInfo.systemUptime
              if now - lastPublish >= 0.1 || bytes == 0 || bytes == copyTotal {
                var value = MediaArchiveProgress()
                value.processed = index
                value.total = total
                value.currentPath = item.relativePath
                value.localCopyBytes = bytes
                value.localCopyTotal = copyTotal
                value.verifyingCopy = verifying
                progress(value)
                lastPublish = now
              }
            })
          stillMoved = true
          stillDidReplace = stillConflict && stillReplacement != nil
          if plan.operation == .renameMedia, stillDidReplace, let stillReplacement {
            supersededSources.insert(stillReplacement.inode)
          }
        }
        actualStill = stillTarget
      } catch MoveFailure.targetChanged {
        targetChanged = true
        continue
      } catch let error as NSError
        where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError
      {
        targetChanged = true
        if numberedNames { number += 1 }
        continue
      }

      // Still has reached its target (or didn't need moving). Now move companion without re-moving still.
      if needsMoveComp {
        do {
          committedComp = try coordinatedMoveEntry(
            plan, relativePath: companion.relativePath, parts: companion.parts,
            stamp: companion.stamp, target: compTarget, sourceFD: compFD,
            destinationFD: destinationRoot, replacement: compReplacement,
            cancellation: cancellation,
            copyProgress: { bytes, copyTotal, verifying in
              let now = ProcessInfo.processInfo.systemUptime
              if now - lastPublish >= 0.1 || bytes == 0 || bytes == copyTotal {
                var value = MediaArchiveProgress()
                value.processed = index
                value.total = total
                value.currentPath = companion.relativePath
                value.localCopyBytes = bytes
                value.localCopyTotal = copyTotal
                value.verifyingCopy = verifying
                progress(value)
                lastPublish = now
              }
            })
          compMoved = true
          compDidReplace = compConflict && compReplacement != nil
          if plan.operation == .renameMedia, compDidReplace, let compReplacement {
            supersededSources.insert(compReplacement.inode)
          }
          actualComp = compTarget
        } catch {
          result.failed += 1
          if result.issues.count < 50 {
            let reason =
              error is MoveFailure
              ? L10n.text("目标文件发生变化，请重新扫描。") : error.localizedDescription
            result.issues.append(
              .init(
                path: companion.relativePath,
                message: L10n.text("实况照片主图已处理，但伴生视频移动失败：\(reason)")))
          }
        }
      } else {
        actualComp = compTarget
      }
      break
    }

    if result.cancelled || didSkip { return }

    if let actualStill {
      if stillMoved {
        result.moved += 1
        if stillDidReplace { result.replaced += 1 }
        if result.moves.count < 100 {
          result.moves.append(
            .init(original: item.relativePath, destination: actualStill, replaced: stillDidReplace))
        }
      }
      let finalFD = try LocalImageFiles.openItem(
        root, actualStill.split(separator: "/").map(String.init))
      defer { close(finalFD) }
      if stillMoved,
        !item.stamp.matchesDatesAndSize(
          ArchiveStamp(try LocalImageFiles.checkedStat(finalFD)), tolerance: dateTolerance)
      {
        if result.issues.count < 50 {
          result.issues.append(
            .init(path: actualStill, message: L10n.text("文件已归档，但文件系统报告的日期发生变化，请检查。")))
        }
      }
      if let date = item.captureDate, stillMoved || item.needsDateRepair {
        do {
          let current = try LocalImageFiles.checkedStat(finalFD)
          if stillMoved {
            guard let committedStill, ArchiveStamp(current) == committedStill,
              current.st_mode & S_IFMT == S_IFREG, current.st_nlink == 1
            else {
              throw EngineFailure(L10n.text("目标在重命名后发生变化，未同步日期，请重新扫描。"))
            }
          }
          try PhotoDateRepair.synchronizeDates(finalFD, date: date, tolerance: dateTolerance)
          result.datesUpdated += 1
          if !stillMoved && result.moves.count < 100 {
            result.moves.append(
              .init(original: item.relativePath, destination: actualStill, replaced: false))
          }
        } catch {
          result.failed += 1
          if result.issues.count < 50 {
            result.issues.append(
              .init(path: actualStill, message: L10n.text("文件已重命名，但\(error.localizedDescription)")))
          }
        }
      }
    }

    if let actualComp {
      if compMoved {
        result.moved += 1
        if compDidReplace { result.replaced += 1 }
        if result.moves.count < 100 {
          result.moves.append(
            .init(
              original: companion.relativePath, destination: actualComp, replaced: compDidReplace))
        }
      }
      let finalCompFD = try LocalImageFiles.openItem(
        root, actualComp.split(separator: "/").map(String.init))
      defer { close(finalCompFD) }
      if compMoved,
        !companion.stamp.matchesDatesAndSize(
          ArchiveStamp(try LocalImageFiles.checkedStat(finalCompFD)), tolerance: dateTolerance)
      {
        if result.issues.count < 50 {
          result.issues.append(
            .init(path: actualComp, message: L10n.text("文件已归档，但文件系统报告的日期发生变化，请检查。")))
        }
      }
      if let date = item.captureDate, compMoved || companion.needsDateRepair {
        do {
          let current = try LocalImageFiles.checkedStat(finalCompFD)
          if compMoved {
            guard let committedComp, ArchiveStamp(current) == committedComp,
              current.st_mode & S_IFMT == S_IFREG, current.st_nlink == 1
            else {
              throw EngineFailure(L10n.text("目标在重命名后发生变化，未同步日期，请重新扫描。"))
            }
          }
          try PhotoDateRepair.synchronizeDates(finalCompFD, date: date, tolerance: dateTolerance)
          result.datesUpdated += 1
          if !compMoved && result.moves.count < 100 {
            result.moves.append(
              .init(original: companion.relativePath, destination: actualComp, replaced: false))
          }
        } catch {
          result.failed += 1
          if result.issues.count < 50 {
            result.issues.append(
              .init(path: actualComp, message: L10n.text("文件已重命名，但\(error.localizedDescription)")))
          }
        }
      }
    }
  }

  private static func checkedRoot(_ plan: MediaArchivePlan) throws -> Int32 {
    let fd = try LocalImageFiles.openRoot(plan.folder)
    do {
      let info = try LocalImageFiles.checkedStat(fd)
      guard info.st_dev == plan.device, info.st_ino == plan.inode else {
        throw EngineFailure(L10n.text("所选文件夹已变化，请重新扫描。"))
      }
      return fd
    } catch {
      close(fd)
      throw error
    }
  }
  private static func validate(_ fd: Int32, _ item: MediaArchiveItem) throws {
    try validateStamp(fd, item.stamp)
  }
  private static func validateStamp(_ fd: Int32, _ expected: ArchiveStamp) throws {
    let info = try LocalImageFiles.checkedStat(fd)
    guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, ArchiveStamp(info) == expected
    else { throw EngineFailure(L10n.text("扫描后文件已变化，已跳过。")) }
  }
  private static func ensureDirectory(_ root: Int32, parts: [String], device: Int32) throws -> Int32
  {
    var fd = dup(root)
    guard fd >= 0 else { throw LocalImageFiles.systemError() }
    for name in parts {
      if mkdirat(fd, name, 0o700) != 0 && errno != EEXIST {
        close(fd)
        throw LocalImageFiles.systemError()
      }
      let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      close(fd)
      guard next >= 0 else { throw LocalImageFiles.systemError() }
      fd = next
      do {
        guard try LocalImageFiles.checkedStat(fd).st_dev == device else {
          throw EngineFailure(L10n.text("归档目录不能跨越其他磁盘或链接。"))
        }
      } catch {
        close(fd)
        throw error
      }
    }
    return fd
  }
  private static func numbered(_ name: String, _ number: Int) -> String {
    guard number > 0 else { return name }
    let url = name as NSString
    let ext = url.pathExtension
    return url.deletingPathExtension + " (\(number))" + (ext.isEmpty ? "" : "." + ext)
  }
  private enum MoveFailure: Error { case targetChanged }

  private static func coordinatedMove(
    _ plan: MediaArchivePlan, item: MediaArchiveItem, target: String, sourceFD: Int32,
    destinationFD: Int32, replacement: ArchiveStamp?, cancellation: PhotoRepairCancellation,
    copyProgress: (Int64, Int64, Bool) -> Void
  ) throws -> ArchiveStamp? {
    try coordinatedMoveEntry(
      plan, relativePath: item.relativePath, parts: item.parts, stamp: item.stamp, target: target,
      sourceFD: sourceFD, destinationFD: destinationFD, replacement: replacement,
      cancellation: cancellation, copyProgress: copyProgress)
  }

  private static func coordinatedMoveEntry(
    _ plan: MediaArchivePlan, relativePath: String, parts: [String], stamp: ArchiveStamp,
    target: String, sourceFD: Int32,
    destinationFD: Int32, replacement: ArchiveStamp?, cancellation: PhotoRepairCancellation,
    copyProgress: (Int64, Int64, Bool) -> Void
  ) throws -> ArchiveStamp? {
    let source = plan.folder.appendingPathComponent(relativePath)
    let destination = plan.folder.appendingPathComponent(target)
    var coordinationError: NSError?
    var failure: Error?
    var committed: ArchiveStamp?
    let coordinator = NSFileCoordinator(filePresenter: nil)
    coordinator.coordinate(
      writingItemAt: source, options: .forMoving, writingItemAt: destination,
      options: replacement == nil ? [] : .forReplacing,
      error: &coordinationError
    ) { first, second in
      do {
        guard first.standardizedFileURL == source.standardizedFileURL,
          second.standardizedFileURL == destination.standardizedFileURL
        else { throw EngineFailure(L10n.text("所选文件夹已变化，请重新扫描。")) }
        let root = try checkedRoot(plan)
        defer { close(root) }
        let current = try LocalImageFiles.openItem(root, parts)
        defer { close(current) }
        try validateStamp(current, stamp)
        try validateStamp(sourceFD, stamp)
        let targetParts = Array(target.split(separator: "/").dropLast()).map(String.init)
        let parent =
          targetParts.isEmpty
          ? dup(root) : try LocalImageFiles.openItem(root, targetParts, directory: true)
        guard parent >= 0 else { throw LocalImageFiles.systemError() }
        defer { close(parent) }
        let currentParent = try LocalImageFiles.checkedStat(parent)
        let expectedParent = try LocalImageFiles.checkedStat(destinationFD)
        guard currentParent.st_dev == expectedParent.st_dev,
          currentParent.st_ino == expectedParent.st_ino
        else {
          throw EngineFailure(L10n.text("归档目录已变化，请重新扫描。"))
        }
        let sourceParts = Array(parts.dropLast())
        let sourceParent =
          sourceParts.isEmpty
          ? dup(root)
          : try LocalImageFiles.openItem(
            root, sourceParts, directory: true)
        guard sourceParent >= 0 else { throw LocalImageFiles.systemError() }
        defer { close(sourceParent) }
        var atPath = stat()
        guard fstatat(sourceParent, parts.last!, &atPath, AT_SYMLINK_NOFOLLOW) == 0,
          ArchiveStamp(atPath) == stamp,
          try LocalImageFiles.checkedStat(parent).st_dev == plan.device
        else { throw EngineFailure(L10n.text("扫描后文件已变化，已跳过。")) }
        var atTarget = stat()
        let targetExists =
          fstatat(parent, second.lastPathComponent, &atTarget, AT_SYMLINK_NOFOLLOW) == 0
        guard targetExists || errno == ENOENT else { throw LocalImageFiles.systemError() }
        if let replacement {
          guard targetExists, atTarget.st_mode & S_IFMT == S_IFREG, atTarget.st_nlink == 1,
            ArchiveStamp(atTarget) == replacement
          else { throw MoveFailure.targetChanged }
        } else if targetExists {
          throw MoveFailure.targetChanged
        }
        if cancellation.isCancelled { throw CancellationError() }
        coordinator.item(at: first, willMoveTo: second)
        if replacement == nil {
          try ArchiveFileMove.move(
            sourceParent: sourceParent, sourceName: parts.last!, sourceFD: sourceFD,
            destinationParent: parent, destinationName: second.lastPathComponent,
            cancellation: cancellation, allowReservedRename: true,
            validatePaths: {
              let checked = try checkedRoot(plan)
              defer { close(checked) }
              let source = try LocalImageFiles.openItem(checked, parts)
              defer { close(source) }
              try validateStamp(source, stamp)
              let directory =
                targetParts.isEmpty
                ? dup(checked) : try LocalImageFiles.openItem(checked, targetParts, directory: true)
              guard directory >= 0 else { throw LocalImageFiles.systemError() }
              defer { close(directory) }
              let info = try LocalImageFiles.checkedStat(directory)
              guard info.st_dev == currentParent.st_dev, info.st_ino == currentParent.st_ino else {
                throw EngineFailure(L10n.text("归档目录已变化，请重新扫描。"))
              }
            }, progress: copyProgress)
        } else {
          // Explicitly approved replacement stays an atomic same-volume rename.
          guard renameat(sourceParent, parts.last!, parent, second.lastPathComponent) == 0
          else {
            throw LocalImageFiles.systemError()
          }
        }
        var committedInfo = stat()
        if fstatat(parent, second.lastPathComponent, &committedInfo, AT_SYMLINK_NOFOLLOW) == 0,
          committedInfo.st_mode & S_IFMT == S_IFREG, committedInfo.st_nlink == 1
        {
          committed = ArchiveStamp(committedInfo)
        }
        coordinator.item(at: first, didMoveTo: second)
      } catch { failure = error }
    }
    if let failure { throw failure }
    if let coordinationError { throw coordinationError }
    return committed
  }

  static func monthFromMetadataString(_ string: String, timeZone: TimeZone) -> MediaArchiveMonth? {
    guard let time = MediaCaptureTimestamp.parse(string, timeZone: timeZone, minimumYear: 1970)
    else { return nil }
    return .init(year: time.year, month: time.month)
  }

}
