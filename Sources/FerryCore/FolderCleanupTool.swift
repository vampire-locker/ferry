import Darwin
import Foundation

/// Cleanup item category for the local Empty Folder & Junk Cleanup tool.
public enum FolderCleanupCategory: String, CaseIterable, Identifiable, Sendable {
  case emptyFolder
  case systemJunk
  case zeroByteFile

  public var id: Self { self }

  public var title: String {
    switch self {
    case .emptyFolder: return L10n.text("空文件夹")
    case .systemJunk: return L10n.text("系统残留文件")
    case .zeroByteFile: return L10n.text("0 字节空文件")
    }
  }

  public var symbol: String {
    switch self {
    case .emptyFolder: return "folder"
    case .systemJunk: return "doc.badge.gearshape"
    case .zeroByteFile: return "doc"
    }
  }
}

public struct FolderCleanupOptions: Equatable, Sendable {
  public var includeEmptyFolders: Bool
  public var includeSystemJunk: Bool
  public var includeZeroByteFiles: Bool

  public init(
    includeEmptyFolders: Bool = true,
    includeSystemJunk: Bool = true,
    includeZeroByteFiles: Bool = false
  ) {
    self.includeEmptyFolders = includeEmptyFolders
    self.includeSystemJunk = includeSystemJunk
    self.includeZeroByteFiles = includeZeroByteFiles
  }

  public var hasAnyCategory: Bool {
    includeEmptyFolders || includeSystemJunk || includeZeroByteFiles
  }
}

public struct FolderCleanupProgress: Sendable {
  public enum Stage: Sendable { case scanning, trashing }
  public var stage: Stage = .scanning
  public var processed = 0
  public var total = 0
  public var currentPath = ""
  public init(stage: Stage = .scanning, processed: Int = 0, total: Int = 0, currentPath: String = "")
  {
    self.stage = stage
    self.processed = processed
    self.total = total
    self.currentPath = currentPath
  }
}

public struct FolderCleanupSummary: Sendable {
  public var scannedFolders = 0
  public var scannedFiles = 0
  public var emptyFolders = 0
  public var systemJunkFiles = 0
  public var zeroByteFiles = 0
  public var totalBytes: Int64 = 0
  public var skippedProtected = 0
  public var failures = 0
  public init() {}
}

public struct FolderCleanupItem: Identifiable, Sendable {
  public let id: String
  public let relativePath: String
  public let category: FolderCleanupCategory
  public let fileSize: Int64
  public let depth: Int
  fileprivate let parts: [String]
  fileprivate let deviceID: Int32
  fileprivate let inode: UInt64
  fileprivate let modifiedSeconds: Int
  fileprivate let modifiedNanos: Int

  public var name: String { parts.last ?? relativePath }
}

public struct FolderCleanupPlan: Sendable {
  public let folder: URL
  public let options: FolderCleanupOptions
  public let items: [FolderCleanupItem]
  public let summary: FolderCleanupSummary
  fileprivate let rootDeviceID: Int32
  fileprivate let rootInode: UInt64
}

public struct FolderCleanupResult: Sendable {
  public var moved = 0
  public var skipped = 0
  public var failed = 0
  public var cancelled = false
  public var issues: [PhotoRepairIssue] = []
  public init() {}
}

/// Strictly read-only scanner + Trash-only cleanup tool for empty directories,
/// OS metadata junk (.DS_Store / Thumbs.db / desktop.ini / ._*), and optional 0-byte files.
/// Never deletes permanently, never touches the selected root folder, and re-verifies every
/// directory is genuinely empty right before moving it to macOS Trash.
public enum FolderCleanupTool {
  private enum CleanupSkipError: Error {
    case message(String)
  }

  private static let maxEntries = 1_000_000
  private static let maxIssues = 50
  private static let maxSystemJunkBytes: Int64 = 4 << 20  // 4 MiB safety ceiling
  private static let maxAppleDoubleBytes: Int64 = 1 << 20  // 1 MiB safety ceiling
  private static let knownSystemJunkLower: Set<String> = [
    ".ds_store",
    "thumbs.db",
    "ehthumbs.db",
    "ehthumbs_vista.db",
    "desktop.ini",
  ]
  private static let protectedDirectoryNames: Set<String> = [
    ".git", ".svn", ".hg", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd",
  ]

  public static func isSystemJunkFilename(_ name: String, size: Int64) -> Bool {
    let lower = name.lowercased()
    if knownSystemJunkLower.contains(lower) {
      return size >= 0 && size <= maxSystemJunkBytes
    }
    if name.hasPrefix("._") && name.count > 2 {
      return size >= 0 && size <= maxAppleDoubleBytes
    }
    return false
  }

  public static func scan(
    folder: URL,
    options: FolderCleanupOptions,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (FolderCleanupProgress) -> Void = { _ in }
  ) throws -> FolderCleanupPlan {
    let access = folder.startAccessingSecurityScopedResource()
    defer { if access { folder.stopAccessingSecurityScopedResource() } }
    guard options.hasAnyCategory else {
      throw EngineFailure(L10n.text("请至少选择一种要扫描的清理类型。"))
    }
    if try LocalImageFiles.isContainer(
      folder, flagged: folder.resourceValues(forKeys: [.isPackageKey]).isPackage)
    {
      throw EngineFailure(L10n.text("请选择普通文件夹，不处理照片资料库或应用包。"))
    }

    let rootFD = try LocalImageFiles.openRoot(folder)
    defer { close(rootFD) }
    let rootStat = try LocalImageFiles.checkedStat(rootFD)

    var summary = FolderCleanupSummary()
    var items: [FolderCleanupItem] = []
    var lastPublish = -Double.infinity

    /// Walks a directory bottom-up and returns `true` iff every single entry inside this
    /// directory is either an empty subdirectory or a matched cleanup file (so the directory
    /// itself becomes empty once its selected descendants are trashed).
    func walk(dirFD: Int32, dirURL: URL, prefix: [String]) throws -> Bool {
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
        if name == "." || name == ".." { continue }
        names.append(name)
      }
      names.sort { $0.localizedStandardCompare($1) == .orderedAscending }

      var allChildrenCleanable = true

      for name in names {
        if cancellation.isCancelled { throw CancellationError() }
        let parts = prefix + [name]
        let relPath = parts.joined(separator: "/")
        let childURL = dirURL.appendingPathComponent(name)

        var st = stat()
        guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
          summary.failures += 1
          allChildrenCleanable = false
          continue
        }

        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK || st.st_dev != rootStat.st_dev {
          summary.skippedProtected += 1
          allChildrenCleanable = false
          continue
        }

        if kind == S_IFDIR {
          if protectedDirectoryNames.contains(name)
            || LocalImageFiles.isContainer(
              childURL, flagged: try? childURL.resourceValues(forKeys: [.isPackageKey]).isPackage)
            || prefix.count >= 64
          {
            summary.skippedProtected += 1
            allChildrenCleanable = false
            continue
          }
          // Skip other hidden directories (e.g. .vscode, .cache) conservatively.
          if name.hasPrefix(".") {
            summary.skippedProtected += 1
            allChildrenCleanable = false
            continue
          }
          summary.scannedFolders += 1
          if summary.scannedFolders + summary.scannedFiles > maxEntries {
            throw EngineFailure(L10n.text("项目数量超过安全限制，请分批选择文件夹。"))
          }
          let now = ProcessInfo.processInfo.systemUptime
          if now - lastPublish >= 0.1 {
            onProgress(
              FolderCleanupProgress(
                stage: .scanning,
                processed: summary.scannedFolders + summary.scannedFiles,
                total: 0,
                currentPath: relPath))
            lastPublish = now
          }

          let subFD = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
          guard subFD >= 0 else {
            summary.failures += 1
            allChildrenCleanable = false
            continue
          }
          defer { close(subFD) }
          guard let subStat = try? LocalImageFiles.checkedStat(subFD),
            subStat.st_dev == rootStat.st_dev
          else {
            summary.skippedProtected += 1
            allChildrenCleanable = false
            continue
          }

          let subEmpty = try walk(dirFD: subFD, dirURL: childURL, prefix: parts)
          if subEmpty {
            if options.includeEmptyFolders {
              summary.emptyFolders += 1
              items.append(
                FolderCleanupItem(
                  id: "dir:\(relPath)",
                  relativePath: relPath,
                  category: .emptyFolder,
                  fileSize: 0,
                  depth: parts.count,
                  parts: parts,
                  deviceID: subStat.st_dev,
                  inode: subStat.st_ino,
                  modifiedSeconds: subStat.st_mtimespec.tv_sec,
                  modifiedNanos: subStat.st_mtimespec.tv_nsec))
            } else {
              allChildrenCleanable = false
            }
          } else {
            allChildrenCleanable = false
          }
          continue
        }

        // Regular files & special files
        summary.scannedFiles += 1
        if summary.scannedFolders + summary.scannedFiles > maxEntries {
          throw EngineFailure(L10n.text("项目数量超过安全限制，请分批选择文件夹。"))
        }
        guard kind == S_IFREG, st.st_nlink == 1 else {
          summary.skippedProtected += 1
          allChildrenCleanable = false
          continue
        }

        if options.includeSystemJunk && isSystemJunkFilename(name, size: st.st_size) {
          summary.systemJunkFiles += 1
          summary.totalBytes += st.st_size
          items.append(
            FolderCleanupItem(
              id: "junk:\(relPath)",
              relativePath: relPath,
              category: .systemJunk,
              fileSize: st.st_size,
              depth: parts.count,
              parts: parts,
              deviceID: st.st_dev,
              inode: st.st_ino,
              modifiedSeconds: st.st_mtimespec.tv_sec,
              modifiedNanos: st.st_mtimespec.tv_nsec))
        } else if options.includeZeroByteFiles && !name.hasPrefix(".") && st.st_size == 0 {
          summary.zeroByteFiles += 1
          items.append(
            FolderCleanupItem(
              id: "zero:\(relPath)",
              relativePath: relPath,
              category: .zeroByteFile,
              fileSize: 0,
              depth: parts.count,
              parts: parts,
              deviceID: st.st_dev,
              inode: st.st_ino,
              modifiedSeconds: st.st_mtimespec.tv_sec,
              modifiedNanos: st.st_mtimespec.tv_nsec))
        } else {
          allChildrenCleanable = false
        }
      }

      return allChildrenCleanable
    }

    _ = try walk(dirFD: rootFD, dirURL: folder, prefix: [])
    // Present neatly grouped: files first (alphabetical), then empty folders (alphabetical).
    items.sort { a, b in
      if a.category != b.category {
        let order: [FolderCleanupCategory] = [.emptyFolder, .systemJunk, .zeroByteFile]
        return (order.firstIndex(of: a.category) ?? 0) < (order.firstIndex(of: b.category) ?? 0)
      }
      return a.relativePath.localizedStandardCompare(b.relativePath) == .orderedAscending
    }
    onProgress(
      FolderCleanupProgress(
        stage: .scanning,
        processed: summary.scannedFolders + summary.scannedFiles,
        total: summary.scannedFolders + summary.scannedFiles,
        currentPath: ""))

    return FolderCleanupPlan(
      folder: folder,
      options: options,
      items: items,
      summary: summary,
      rootDeviceID: rootStat.st_dev,
      rootInode: rootStat.st_ino)
  }

  public static func moveToTrash(
    _ plan: FolderCleanupPlan,
    selectedIDs: Set<String>,
    cancellation: PhotoRepairCancellation,
    trash: (@Sendable (URL) throws -> Void)? = nil,
    onProgress: @escaping @Sendable (FolderCleanupProgress) -> Void = { _ in }
  ) throws -> FolderCleanupResult {
    let selected = plan.items.filter { selectedIDs.contains($0.id) }
    guard selected.count == selectedIDs.count else {
      throw EngineFailure(L10n.text("清理选择无效，请重新扫描后重试。"))
    }
    if selected.isEmpty { return FolderCleanupResult() }

    let access = plan.folder.startAccessingSecurityScopedResource()
    defer { if access { plan.folder.stopAccessingSecurityScopedResource() } }

    let rootFD = try checkedRoot(plan)
    defer { close(rootFD) }

    // Execution order: files first (deepest first), then empty directories strictly deepest-first
    // so parent directories become genuinely empty only after selected children are trashed.
    let ordered = selected.sorted { a, b in
      let aIsDir = a.category == .emptyFolder
      let bIsDir = b.category == .emptyFolder
      if aIsDir != bIsDir { return !aIsDir }
      if a.depth != b.depth { return a.depth > b.depth }
      return a.relativePath < b.relativePath
    }

    var result = FolderCleanupResult()
    var lastPublish = -Double.infinity

    func appendIssue(_ path: String, _ message: String) {
      guard result.issues.count < maxIssues else { return }
      result.issues.append(PhotoRepairIssue(path: path, message: message))
    }

    for (index, item) in ordered.enumerated() {
      if cancellation.isCancelled {
        result.cancelled = true
        break
      }
      let now = ProcessInfo.processInfo.systemUptime
      if now - lastPublish >= 0.1 || index == 0 {
        onProgress(
          FolderCleanupProgress(
            stage: .trashing, processed: index, total: ordered.count,
            currentPath: item.relativePath))
        lastPublish = now
      }

      do {
        let isDir = item.category == .emptyFolder
        let fd: Int32
        do {
          fd = try LocalImageFiles.openItem(rootFD, item.parts, directory: isDir)
        } catch {
          throw CleanupSkipError.message(L10n.text("扫描后项目已变化，已跳过。"))
        }
        defer { close(fd) }
        try validateItem(fd: fd, item: item)

        let url = plan.folder.appendingPathComponent(item.relativePath)
        let verifyInsideLock: () throws -> Void = {
          let currentRoot = try checkedRoot(plan)
          defer { close(currentRoot) }
          let currentFD: Int32
          do {
            currentFD = try LocalImageFiles.openItem(currentRoot, item.parts, directory: isDir)
          } catch {
            throw CleanupSkipError.message(L10n.text("扫描后项目已变化，已跳过。"))
          }
          defer { close(currentFD) }
          try validateItem(fd: currentFD, item: item)
          if isDir {
            guard try isDirectoryCurrentlyEmpty(fd: currentFD) else {
              throw CleanupSkipError.message(L10n.text("文件夹当前非空，已安全跳过。"))
            }
          }
          if cancellation.isCancelled { throw CancellationError() }
        }

        if let trash {
          try verifyInsideLock()
          try trash(url)
        } else {
          try systemTrash(url, check: verifyInsideLock)
        }
        result.moved += 1
      } catch is CancellationError {
        result.cancelled = true
        break
      } catch CleanupSkipError.message(let message) {
        result.skipped += 1
        appendIssue(item.relativePath, message)
      } catch let error as EngineFailure {
        // Root replacement or fatal integrity failure aborts the entire cleanup immediately.
        throw error
      } catch {
        result.failed += 1
        appendIssue(item.relativePath, error.localizedDescription)
      }
    }

    onProgress(
      FolderCleanupProgress(
        stage: .trashing,
        processed: result.moved + result.skipped + result.failed,
        total: ordered.count,
        currentPath: ""))

    return result
  }

  private static func checkedRoot(_ plan: FolderCleanupPlan) throws -> Int32 {
    let fd = try LocalImageFiles.openRoot(plan.folder)
    do {
      let info = try LocalImageFiles.checkedStat(fd)
      guard info.st_dev == plan.rootDeviceID, info.st_ino == plan.rootInode else {
        throw EngineFailure(L10n.text("所选文件夹已发生变化，请重新扫描后再执行。"))
      }
      return fd
    } catch {
      close(fd)
      throw error
    }
  }

  private static func validateItem(fd: Int32, item: FolderCleanupItem) throws {
    let info = try LocalImageFiles.checkedStat(fd)
    guard info.st_dev == item.deviceID, info.st_ino == item.inode else {
      throw CleanupSkipError.message(L10n.text("扫描后项目已变化，已跳过。"))
    }
    if item.category == .emptyFolder {
      guard (info.st_mode & S_IFMT) == S_IFDIR else {
        throw CleanupSkipError.message(L10n.text("扫描后项目已变化，已跳过。"))
      }
      guard try isDirectoryCurrentlyEmpty(fd: fd) else {
        throw CleanupSkipError.message(L10n.text("文件夹当前非空，已安全跳过。"))
      }
    } else {
      guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
        info.st_size == item.fileSize,
        info.st_mtimespec.tv_sec == item.modifiedSeconds,
        info.st_mtimespec.tv_nsec == item.modifiedNanos
      else {
        throw CleanupSkipError.message(L10n.text("扫描后文件已变化，已跳过。"))
      }
    }
  }

  private static func isDirectoryCurrentlyEmpty(fd: Int32) throws -> Bool {
    let dupFD = dup(fd)
    guard dupFD >= 0 else { throw LocalImageFiles.systemError() }
    guard let dir = fdopendir(dupFD) else {
      close(dupFD)
      throw LocalImageFiles.systemError()
    }
    defer { closedir(dir) }
    while let ent = readdir(dir) {
      let name = withUnsafePointer(to: &ent.pointee.d_name) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) {
          String(cString: $0)
        }
      }
      if name != "." && name != ".." {
        return false
      }
    }
    return true
  }

  private static func systemTrash(_ url: URL, check: @escaping () throws -> Void) throws {
    var coordinationError: NSError?
    var failure: Error?
    NSFileCoordinator(filePresenter: nil).coordinate(
      writingItemAt: url, options: .forDeleting, error: &coordinationError
    ) { coordinated in
      do {
        guard coordinated.standardizedFileURL == url.standardizedFileURL else {
          throw CleanupSkipError.message(L10n.text("扫描后项目已变化，已跳过。"))
        }
        try check()
        try FileManager.default.trashItem(at: coordinated, resultingItemURL: nil)
      } catch {
        failure = error
      }
    }
    if let failure { throw failure }
    if let coordinationError { throw coordinationError }
  }
}
