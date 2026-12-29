import CryptoKit
import Darwin
import Foundation

/// Cooperative, file-boundary download transaction engine for Apple iOS devices.
/// Mirrors the Go transfer engine's safety invariants:
/// - Strictly read-only on device (never deletes or modifies source files)
/// - Downloads to an isolated staging directory before committing
/// - Free-space check (64 MiB reserve) before each transfer
/// - No-overwrite by default; interactive keepBoth / skip / replace prompts
/// - Atomic exclusive rename on APFS, verified O_EXCL copy fallback on exFAT
/// - Year/month archiving (EXIF / video metadata / existing year-month root detection)
/// - Optional photo creation date (EXIF DateTimeOriginal) while preserving modification date
/// - UTF-8 transfer report with SHA-256 verification
final class AppleMediaTransferSession {
  private static let minimumReserveBytes: Int64 = 64 * 1024 * 1024
  private static let maxNumberedAttempts = 10_000
  private static let maxCheckpoints = 16

  private struct TargetSnapshot: Equatable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let mode: UInt16
    let links: UInt16
    let modifiedSeconds: Int
    let modifiedNanos: Int

    init(_ st: stat) {
      device = st.st_dev
      inode = st.st_ino
      size = st.st_size
      mode = st.st_mode
      links = st.st_nlink
      modifiedSeconds = st.st_mtimespec.tv_sec
      modifiedNanos = st.st_mtimespec.tv_nsec
    }

    var isReplaceableRegularFile: Bool {
      (mode & S_IFMT) == S_IFREG && links == 1
    }
  }

  private struct PendingConflict {
    let id: String
    let kind: String  // "file" or "monthDirectory"
    let item: AppleMediaItemMetadata
    let stagedURL: URL?
    let stagedCompanionURL: URL?
    let targetDir: URL
    let targetPath: String
    let monthKey: String?
    let candidates: [String]?
    let expectedTarget: TargetSnapshot?
    let captureDate: Date?
    let dateSourceLabel: String?
  }

  private struct ReportEntry {
    let name: String
    let status: String
    let destination: String
    let size: Int64
    let sha256: String
    let dateSource: String
  }

  private struct Checkpoint {
    let token: String
    let deviceKey: String
    let request: EngineRequest
    let items: [AppleMediaItemMetadata]
    let exportLivePhotoCompanion: Bool
    let nextIndex: Int
    let completed: Int
    let skipped: Int
    let bytes: Int64
    let reusedBytes: Int64
    let totalBytes: Int64
    let outputRoot: URL
    let reportURL: URL?
    let reportEntries: [ReportEntry]
    let chosenMonthDirs: [String: URL]
  }

  private final class ActiveJob {
    let downloadID: String
    let deviceKey: String
    let deviceName: String
    let request: EngineRequest
    let items: [AppleMediaItemMetadata]
    let exportLivePhotoCompanion: Bool
    let outputRoot: URL
    let stagingDir: URL
    let reportURL: URL?
    var nextIndex: Int
    var completed: Int
    var skipped: Int
    var bytes: Int64
    var reusedBytes: Int64
    let totalBytes: Int64
    var cachedPolicy: String?  // "keepBoth", "skip", "replace"
    var chosenMonthDirs: [String: URL]
    var pendingConflict: PendingConflict?
    var reportEntries: [ReportEntry]

    init(
      downloadID: String, deviceKey: String, deviceName: String, request: EngineRequest,
      items: [AppleMediaItemMetadata], exportLivePhotoCompanion: Bool,
      outputRoot: URL, stagingDir: URL, reportURL: URL?,
      nextIndex: Int = 0, completed: Int = 0, skipped: Int = 0, bytes: Int64 = 0,
      reusedBytes: Int64 = 0, totalBytes: Int64, chosenMonthDirs: [String: URL] = [:],
      reportEntries: [ReportEntry] = []
    ) {
      self.downloadID = downloadID
      self.deviceKey = deviceKey
      self.deviceName = deviceName
      self.request = request
      self.items = items
      self.exportLivePhotoCompanion = exportLivePhotoCompanion
      self.outputRoot = outputRoot
      self.stagingDir = stagingDir
      self.reportURL = reportURL
      self.nextIndex = nextIndex
      self.completed = completed
      self.skipped = skipped
      self.bytes = bytes
      self.reusedBytes = reusedBytes
      self.totalBytes = totalBytes
      self.chosenMonthDirs = chosenMonthDirs
      self.reportEntries = reportEntries
    }

    func activeCompanion(for item: AppleMediaItemMetadata) -> AppleMediaCompanionVideo? {
      exportLivePhotoCompanion ? item.companionVideo : nil
    }

    func logicalBytes(for item: AppleMediaItemMetadata) -> Int64 {
      max(0, item.size) + max(0, activeCompanion(for: item)?.size ?? 0)
    }
  }

  private var activeJob: ActiveJob?
  private var checkpoints: [String: Checkpoint] = [:]
  private var checkpointOrder: [String] = []

  var hasActiveJob: Bool { activeJob != nil }

  func reset() {
    if let job = activeJob {
      cleanupStaging(job.stagingDir)
      activeJob = nil
    }
    checkpoints.removeAll()
    checkpointOrder.removeAll()
  }

  func handle(
    request: EngineRequest,
    session: any AppleMediaDeviceSession,
    catalog: [UInt32: AppleMediaItemMetadata],
    exportLivePhotoCompanion: Bool = true,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    let action = request.downloadAction ?? "begin"
    let downloadID = request.downloadID ?? UUID().uuidString

    switch action {
    case "begin", "restart", "recover":
      guard activeJob == nil else {
        throw EngineFailure(L10n.text("已有下载任务正在执行，请等待其结束。"))
      }
      let job = try createJob(
        downloadID: downloadID, request: request, session: session, catalog: catalog,
        exportLivePhotoCompanion: exportLivePhotoCompanion)
      activeJob = job
      emitProgress(job: job, currentFile: "", fileDownloaded: 0, emit: emit)
      emit(
        EngineEvent(
          type: "yielded",
          output: job.outputRoot.path,
          reportPath: job.reportURL?.path))

    case "resume":
      guard activeJob == nil else {
        throw EngineFailure(L10n.text("已有下载任务正在执行，请等待其结束。"))
      }
      guard let token = request.resumeToken, let checkpoint = checkpoints.removeValue(forKey: token),
        checkpoint.deviceKey == session.info.deviceKey
      else {
        throw EngineFailure(L10n.text("恢复信息已失效，请在本次手机连接内继续，或重新选择未完成文件。"))
      }
      checkpointOrder.removeAll { $0 == token }
      let stagingDir = try makeStagingDirectory(near: checkpoint.outputRoot)
      let job = ActiveJob(
        downloadID: downloadID,
        deviceKey: checkpoint.deviceKey,
        deviceName: session.info.name,
        request: request,
        items: checkpoint.items,
        exportLivePhotoCompanion: checkpoint.exportLivePhotoCompanion,
        outputRoot: checkpoint.outputRoot,
        stagingDir: stagingDir,
        reportURL: checkpoint.reportURL,
        nextIndex: checkpoint.nextIndex,
        completed: checkpoint.completed,
        skipped: checkpoint.skipped,
        bytes: checkpoint.bytes,
        reusedBytes: checkpoint.bytes,
        totalBytes: checkpoint.totalBytes,
        chosenMonthDirs: checkpoint.chosenMonthDirs,
        reportEntries: checkpoint.reportEntries)
      activeJob = job
      emitProgress(job: job, currentFile: "", fileDownloaded: 0, emit: emit)
      emit(
        EngineEvent(
          type: "yielded",
          output: job.outputRoot.path,
          reportPath: job.reportURL?.path))

    case "cancel":
      guard let job = activeJob, job.downloadID == downloadID else {
        emit(
          EngineEvent(
            type: "completed",
            message: L10n.text("已停止下载，已完成的文件保留在目标文件夹中。"),
            state: "cancelled"))
        return
      }
      if let staged = job.pendingConflict?.stagedURL {
        try? FileManager.default.removeItem(at: staged)
      }
      if let stagedCompanion = job.pendingConflict?.stagedCompanionURL {
        try? FileManager.default.removeItem(at: stagedCompanion)
      }
      job.pendingConflict = nil
      cleanupStaging(job.stagingDir)
      writeReport(job: job, status: "cancelled")
      let token = saveCheckpoint(for: job)
      activeJob = nil
      emit(
        EngineEvent(
          type: "completed",
          message: L10n.text("已停止下载，已完成的文件保留在目标文件夹中。"),
          completed: job.completed,
          total: job.items.count,
          bytes: job.bytes,
          totalBytes: job.totalBytes,
          output: job.outputRoot.path,
          reportPath: job.reportURL?.path,
          state: "cancelled",
          skipped: job.skipped,
          resumeToken: token,
          reusedBytes: job.reusedBytes))

    case "next":
      guard let job = activeJob, job.downloadID == downloadID else {
        throw EngineFailure(L10n.text("下载任务状态已失效，请重新发起下载。"))
      }
      guard job.pendingConflict == nil else {
        throw EngineFailure(L10n.text("请先处理当前同名冲突后再继续。"))
      }
      try await stepNext(
        job: job, session: session, cancellation: cancellation, emit: emit)

    case "resolve":
      guard let job = activeJob, job.downloadID == downloadID else {
        throw EngineFailure(L10n.text("下载任务状态已失效，请重新发起下载。"))
      }
      guard let decision = request.conflictDecision, let pending = job.pendingConflict,
        decision.id == pending.id
      else {
        throw EngineFailure(L10n.text("冲突已变化，请重新选择"))
      }
      job.pendingConflict = nil
      try await resolveConflict(
        job: job, pending: pending, decision: decision, session: session,
        cancellation: cancellation, emit: emit)

    default:
      throw EngineFailure(L10n.text("未知操作"))
    }
  }

  // MARK: - Job Initialization

  private func createJob(
    downloadID: String,
    request: EngineRequest,
    session: any AppleMediaDeviceSession,
    catalog: [UInt32: AppleMediaItemMetadata],
    exportLivePhotoCompanion: Bool
  ) throws -> ActiveJob {
    guard !request.destination.isEmpty else {
      throw EngineFailure(L10n.text("请选择下载位置"))
    }
    let destinationURL = URL(fileURLWithPath: request.destination, isDirectory: true)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &isDir),
      isDir.boolValue
    else {
      throw EngineFailure(L10n.text("下载位置不存在或不是文件夹"))
    }
    guard !request.objectIDs.isEmpty else {
      throw EngineFailure(L10n.text("请先选择文件或文件夹"))
    }

    var seen = Set<UInt32>()
    var selected: [AppleMediaItemMetadata] = []
    var skippedHidden = false
    for id in request.objectIDs {
      guard seen.insert(id).inserted else { continue }
      guard let item = catalog[id] else {
        throw EngineFailure(L10n.text("文件不属于当前存储，请刷新手机后重试"))
      }
      if !request.showHiddenFiles && item.name.hasPrefix(".") {
        skippedHidden = true
        continue
      }
      try validateSafeFilename(item.name)
      if exportLivePhotoCompanion, let companion = item.companionVideo {
        try validateSafeFilename(companion.name)
      }
      selected.append(item)
    }
    if selected.isEmpty {
      if skippedHidden {
        throw EngineFailure(L10n.text("所选项目均已隐藏，请开启显示隐藏文件后重试"))
      }
      throw EngineFailure(L10n.text("请先选择文件或文件夹"))
    }

    let layout = request.downloadLayout ?? "direct"
    guard layout == "direct" || layout == "folder" else {
      throw EngineFailure(L10n.text("下载保存方式无效"))
    }
    let outputRoot: URL
    if layout == "folder" {
      outputRoot = try createUniqueBatchFolder(inside: destinationURL)
    } else {
      outputRoot = destinationURL
    }

    let stagingDir = try makeStagingDirectory(near: outputRoot)
    let reportURL = makeReportURL(request: request)
    let totalBytes = selected.reduce(Int64(0)) { total, item in
      let extra = exportLivePhotoCompanion ? max(0, item.companionVideo?.size ?? 0) : 0
      return total + max(0, item.size) + extra
    }

    return ActiveJob(
      downloadID: downloadID,
      deviceKey: session.info.deviceKey,
      deviceName: session.info.name,
      request: request,
      items: selected,
      exportLivePhotoCompanion: exportLivePhotoCompanion,
      outputRoot: outputRoot,
      stagingDir: stagingDir,
      reportURL: reportURL,
      totalBytes: totalBytes)
  }

  // MARK: - Cooperative Per-File Step

  private func stepNext(
    job: ActiveJob,
    session: any AppleMediaDeviceSession,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    if job.nextIndex >= job.items.count {
      finishJob(job: job, emit: emit)
      return
    }
    let item = job.items[job.nextIndex]
    let needsArchive = shouldArchive(item: item, request: job.request)

    // Early conflict check when final destination directory is already deterministic.
    if !needsArchive {
      let targetURL = job.outputRoot.appendingPathComponent(item.name)
      if let existingStat = try lstatIfExists(targetURL) {
        let snapshot = TargetSnapshot(existingStat)
        if let policy = job.cachedPolicy {
          if policy == "skip" {
            recordSkipped(job: job, item: item, destination: targetURL.path, emit: emit)
            return
          } else if policy == "replace" && !snapshot.isReplaceableRegularFile {
            emitConflict(
              job: job,
              pending: makeFileConflict(
                item: item, stagedURL: nil, targetDir: job.outputRoot, targetURL: targetURL,
                snapshot: snapshot, captureDate: nil, dateSourceLabel: nil),
              emit: emit)
            return
          }
        } else if job.request.promptConflicts {
          emitConflict(
            job: job,
            pending: makeFileConflict(
              item: item, stagedURL: nil, targetDir: job.outputRoot, targetURL: targetURL,
              snapshot: snapshot, captureDate: nil, dateSourceLabel: nil),
            emit: emit)
          return
        }
      }
    }

    // Download into private staging directory and process archive/dates/commit.
    try await downloadAndProcess(
      job: job, item: item, explicitChoice: job.cachedPolicy,
      expectedReplaceSnapshot: nil, session: session, cancellation: cancellation, emit: emit)
  }

  private func resolveConflict(
    job: ActiveJob,
    pending: PendingConflict,
    decision: DownloadConflictDecision,
    session: any AppleMediaDeviceSession,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    if pending.kind == "monthDirectory" {
      guard decision.choice == "directory", let chosen = decision.directory,
        let candidates = pending.candidates, candidates.contains(chosen),
        let monthKey = pending.monthKey
      else {
        throw EngineFailure(L10n.text("文件夹选择无效"))
      }
      let resolvedDir = URL(fileURLWithPath: chosen, isDirectory: true)
      job.chosenMonthDirs[monthKey] = resolvedDir
      guard let stagedURL = pending.stagedURL else {
        throw EngineFailure(L10n.text("未能读取下载后的临时文件。"))
      }
      try commitStagedFile(
        job: job, item: pending.item, stagedURL: stagedURL,
        stagedCompanionURL: pending.stagedCompanionURL, targetDir: resolvedDir,
        explicitChoice: job.cachedPolicy, expectedReplaceSnapshot: nil,
        captureDate: pending.captureDate, dateSourceLabel: pending.dateSourceLabel,
        cancellation: cancellation, emit: emit)
      return
    }

    // File conflict resolution
    guard ["keepBoth", "skip", "replace"].contains(decision.choice) else {
      throw EngineFailure(L10n.text("同名文件处理方式无效"))
    }
    if decision.applyToAll {
      job.cachedPolicy = decision.choice
    }
    if decision.choice == "skip" {
      if let staged = pending.stagedURL {
        try? FileManager.default.removeItem(at: staged)
      }
      if let stagedCompanion = pending.stagedCompanionURL {
        try? FileManager.default.removeItem(at: stagedCompanion)
      }
      recordSkipped(job: job, item: pending.item, destination: pending.targetPath, emit: emit)
      return
    }
    if decision.choice == "replace" {
      guard pending.expectedTarget?.isReplaceableRegularFile == true else {
        throw EngineFailure(L10n.text("不能替换文件夹或符号链接"))
      }
    }

    if let stagedURL = pending.stagedURL {
      try commitStagedFile(
        job: job, item: pending.item, stagedURL: stagedURL,
        stagedCompanionURL: pending.stagedCompanionURL, targetDir: pending.targetDir,
        explicitChoice: decision.choice, expectedReplaceSnapshot: pending.expectedTarget,
        captureDate: pending.captureDate, dateSourceLabel: pending.dateSourceLabel,
        cancellation: cancellation, emit: emit)
    } else {
      // Early conflict resolved with keepBoth or replace — now download from iPhone.
      try await downloadAndProcess(
        job: job, item: pending.item, explicitChoice: decision.choice,
        expectedReplaceSnapshot: pending.expectedTarget, session: session,
        cancellation: cancellation, emit: emit)
    }
  }

  private func downloadAndProcess(
    job: ActiveJob,
    item: AppleMediaItemMetadata,
    explicitChoice: String?,
    expectedReplaceSnapshot: TargetSnapshot?,
    session: any AppleMediaDeviceSession,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) async throws {
    if cancellation.isCancelled { throw CancellationError() }
    let companion = job.activeCompanion(for: item)
    try checkDiskSpace(at: job.outputRoot, requiredBytes: job.logicalBytes(for: item))

    let stagedName = "ferry-\(UUID().uuidString)-\(item.name)"
    emitProgress(job: job, currentFile: item.name, fileDownloaded: 0, emit: emit)

    let stagedURL: URL
    do {
      stagedURL = try await session.downloadFile(
        itemID: item.id, into: job.stagingDir, filename: stagedName, cancellation: cancellation
      ) { [weak job] done, _ in
        guard let job else { return }
        self.emitProgress(job: job, currentFile: item.name, fileDownloaded: done, emit: emit)
      }
    } catch {
      let candidate = job.stagingDir.appendingPathComponent(stagedName)
      try? FileManager.default.removeItem(at: candidate)
      throw error
    }

    if cancellation.isCancelled {
      try? FileManager.default.removeItem(at: stagedURL)
      throw CancellationError()
    }

    // Verify downloaded file size when device reported a positive size.
    let actualStat = try statRegularFile(stagedURL)
    if item.size > 0 && actualStat.st_size != item.size {
      try? FileManager.default.removeItem(at: stagedURL)
      throw EngineFailure(
        L10n.text("文件长度不符，预期 \(item.size)，实际 \(actualStat.st_size)"))
    }

    // Download companion Live Photo .MOV clip into the same staging directory.
    var stagedCompanionURL: URL?
    if let companion {
      let companionStagedName = "ferry-\(UUID().uuidString)-\(companion.name)"
      let primaryBytes = actualStat.st_size
      do {
        let downloaded = try await session.downloadFile(
          itemID: companion.id, into: job.stagingDir, filename: companionStagedName,
          cancellation: cancellation
        ) { [weak job] done, _ in
          guard let job else { return }
          self.emitProgress(
            job: job, currentFile: companion.name, fileDownloaded: primaryBytes + done, emit: emit)
        }
        let compStat = try statRegularFile(downloaded)
        if companion.size > 0 && compStat.st_size != companion.size {
          try? FileManager.default.removeItem(at: downloaded)
          throw EngineFailure(
            L10n.text("文件长度不符，预期 \(companion.size)，实际 \(compStat.st_size)"))
        }
        stagedCompanionURL = downloaded
      } catch {
        try? FileManager.default.removeItem(at: stagedURL)
        try? FileManager.default.removeItem(
          at: job.stagingDir.appendingPathComponent(companionStagedName))
        throw error
      }
      if cancellation.isCancelled {
        try? FileManager.default.removeItem(at: stagedURL)
        if let stagedCompanionURL { try? FileManager.default.removeItem(at: stagedCompanionURL) }
        throw CancellationError()
      }
    }

    // Extract EXIF / video capture date if needed for archiving or creation date.
    let isImage = RemoteEntry.isImageFilename(item.name)
    let isVideo = RemoteEntry.isVideoFilename(item.name)
    let needsArchive = shouldArchive(item: item, request: job.request)
    let needsExifCreation = job.request.usePhotoCreationDate && isImage

    var exifDate: Date?
    var archiveYearMonth: (year: Int, month: Int)?
    var dateSourceLabel = ""

    if needsExifCreation || (needsArchive && isImage) {
      let fd = open(stagedURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      if fd >= 0 {
        defer { close(fd) }
        exifDate = PhotoDateRepair.readExif(fd, cancellation: cancellation, timeZone: .current)
        if let ym = PhotoDateRepair.archiveExifMonth(
          fd, cancellation: cancellation, timeZone: .current)
        {
          archiveYearMonth = ym
          dateSourceLabel = "EXIF"
        }
      }
    }
    if needsArchive && isVideo {
      if let captured = await MediaCaptureTimestamp.video(
        stagedURL, timeZone: .current, cancellation: cancellation)
      {
        archiveYearMonth = (captured.year, captured.month)
        dateSourceLabel = "video-metadata"
      }
    }
    if needsArchive && archiveYearMonth == nil {
      if let fallback = item.creationDate ?? item.modificationDate,
        let captured = MediaCaptureTimestamp.from(fallback, timeZone: .current, minimumYear: 1970)
      {
        archiveYearMonth = (captured.year, captured.month)
        dateSourceLabel = "device-date"
      } else if item.modified > 0,
        let captured = MediaCaptureTimestamp.from(
          Date(timeIntervalSince1970: Double(item.modified)), timeZone: .current, minimumYear: 1970)
      {
        archiveYearMonth = (captured.year, captured.month)
        dateSourceLabel = "device-date"
      } else {
        dateSourceLabel = "unknown"
      }
    }

    // Apply file timestamps on staged file(s) prior to atomic commit.
    applyTimestamps(
      stagedURL: stagedURL, item: item, exifCreationDate: needsExifCreation ? exifDate : nil)
    if let stagedCompanionURL, let companion {
      applyCompanionTimestamps(
        stagedURL: stagedCompanionURL, companion: companion, fallbackItem: item,
        exifCreationDate: needsExifCreation ? exifDate : nil)
    }

    // Determine target directory (resolving year/month archive structure & existing aliases).
    let targetDir: URL
    if needsArchive {
      switch try resolveArchiveDirectory(
        outputRoot: job.outputRoot, yearMonth: archiveYearMonth, chosen: job.chosenMonthDirs)
      {
      case .ready(let dir):
        targetDir = dir
      case .ambiguous(let monthKey, let candidates):
        let conflict = DownloadConflict(
          id: UUID().uuidString,
          kind: "monthDirectory",
          targetPath: job.outputRoot.path,
          name: item.name,
          existingSize: 0,
          existingModified: 0,
          incomingSize: actualStat.st_size,
          incomingModified: item.modified,
          canReplace: false,
          candidates: candidates)
        let pending = PendingConflict(
          id: conflict.id, kind: "monthDirectory", item: item, stagedURL: stagedURL,
          stagedCompanionURL: stagedCompanionURL, targetDir: job.outputRoot,
          targetPath: job.outputRoot.path, monthKey: monthKey, candidates: candidates,
          expectedTarget: nil, captureDate: exifDate, dateSourceLabel: dateSourceLabel)
        emitConflict(job: job, pending: pending, conflict: conflict, emit: emit)
        return
      }
    } else {
      targetDir = job.outputRoot
    }

    try commitStagedFile(
      job: job, item: item, stagedURL: stagedURL, stagedCompanionURL: stagedCompanionURL,
      targetDir: targetDir, explicitChoice: explicitChoice,
      expectedReplaceSnapshot: expectedReplaceSnapshot, captureDate: exifDate,
      dateSourceLabel: dateSourceLabel, cancellation: cancellation, emit: emit)
  }

  // MARK: - Safe Commit (Atomic APFS / Verified exFAT Copy)

  private func commitStagedFile(
    job: ActiveJob,
    item: AppleMediaItemMetadata,
    stagedURL: URL,
    stagedCompanionURL: URL?,
    targetDir: URL,
    explicitChoice: String?,
    expectedReplaceSnapshot: TargetSnapshot?,
    captureDate: Date?,
    dateSourceLabel: String?,
    cancellation: PhotoRepairCancellation,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) throws {
    try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
    let preferredURL = targetDir.appendingPathComponent(item.name)

    // Check target existence before committing.
    if let existingStat = try lstatIfExists(preferredURL) {
      let snapshot = TargetSnapshot(existingStat)
      let choice = explicitChoice ?? job.cachedPolicy
      if choice == "skip" {
        try? FileManager.default.removeItem(at: stagedURL)
        if let stagedCompanionURL { try? FileManager.default.removeItem(at: stagedCompanionURL) }
        recordSkipped(job: job, item: item, destination: preferredURL.path, emit: emit)
        return
      } else if choice == "replace" {
        // Re-verify target hasn't changed and is still a replaceable regular single-link file.
        if !snapshot.isReplaceableRegularFile
          || (expectedReplaceSnapshot != nil && expectedReplaceSnapshot != snapshot)
        {
          emitConflict(
            job: job,
            pending: makeFileConflict(
              item: item, stagedURL: stagedURL, stagedCompanionURL: stagedCompanionURL,
              targetDir: targetDir, targetURL: preferredURL, snapshot: snapshot,
              captureDate: captureDate, dateSourceLabel: dateSourceLabel),
            emit: emit)
          return
        }
        let digest = try sha256Hex(of: stagedURL)
        let size = try statRegularFile(stagedURL).st_size
        try atomicReplace(stagedURL: stagedURL, targetURL: preferredURL)
        let companionCommit = try commitCompanionIfNeeded(
          job: job, item: item, stagedCompanionURL: stagedCompanionURL,
          primaryFinalURL: preferredURL, targetDir: targetDir, allowReplace: true,
          dateSource: dateSourceLabel ?? "", cancellation: cancellation)
        recordCommitted(
          job: job, item: item, destination: preferredURL.path,
          size: size + companionCommit.bytes, sha256: digest,
          status: "replaced", dateSource: dateSourceLabel ?? "",
          companionReport: companionCommit.report, emit: emit)
        return
      } else if choice == nil && job.request.promptConflicts {
        emitConflict(
          job: job,
          pending: makeFileConflict(
            item: item, stagedURL: stagedURL, stagedCompanionURL: stagedCompanionURL,
            targetDir: targetDir, targetURL: preferredURL, snapshot: snapshot,
            captureDate: captureDate, dateSourceLabel: dateSourceLabel),
          emit: emit)
        return
      }
      // Fall through to keepBoth exclusive numbering.
    }

    // Exclusive commit (original name if free, otherwise numbered `name (1).ext`, `name (2).ext`).
    let digest = try sha256Hex(of: stagedURL)
    let size = try statRegularFile(stagedURL).st_size
    let finalURL = try commitExclusively(
      stagedURL: stagedURL, targetDir: targetDir, baseName: item.name,
      expectedDigest: digest, expectedSize: size, cancellation: cancellation)
    let companionCommit = try commitCompanionIfNeeded(
      job: job, item: item, stagedCompanionURL: stagedCompanionURL,
      primaryFinalURL: finalURL, targetDir: targetDir, allowReplace: false,
      dateSource: dateSourceLabel ?? "", cancellation: cancellation)
    recordCommitted(
      job: job, item: item, destination: finalURL.path,
      size: size + companionCommit.bytes, sha256: digest,
      status: "ok", dateSource: dateSourceLabel ?? "",
      companionReport: companionCommit.report, emit: emit)
  }

  private func commitCompanionIfNeeded(
    job: ActiveJob,
    item: AppleMediaItemMetadata,
    stagedCompanionURL: URL?,
    primaryFinalURL: URL,
    targetDir: URL,
    allowReplace: Bool,
    dateSource: String,
    cancellation: PhotoRepairCancellation
  ) throws -> (bytes: Int64, report: ReportEntry?) {
    guard let stagedCompanionURL, let companion = job.activeCompanion(for: item) else {
      return (0, nil)
    }
    // Keep the companion .MOV base stem aligned with the committed primary image
    // (including any keepBoth numbering suffix like `IMG_0001 (1).MOV`) so macOS
    // Photos recognizes the exported Live Photo pair automatically.
    let primaryStem = (primaryFinalURL.lastPathComponent as NSString).deletingPathExtension
    let companionExt = (companion.name as NSString).pathExtension
    let pairedName = companionExt.isEmpty ? primaryStem : "\(primaryStem).\(companionExt)"
    let preferredCompanionURL = targetDir.appendingPathComponent(pairedName)
    let digest = try sha256Hex(of: stagedCompanionURL)
    let size = try statRegularFile(stagedCompanionURL).st_size

    if allowReplace, let existing = try lstatIfExists(preferredCompanionURL),
      TargetSnapshot(existing).isReplaceableRegularFile
    {
      try atomicReplace(stagedURL: stagedCompanionURL, targetURL: preferredCompanionURL)
      return (
        size,
        ReportEntry(
          name: companion.name, status: "replaced", destination: preferredCompanionURL.path,
          size: size, sha256: digest, dateSource: dateSource)
      )
    }

    let finalCompanionURL = try commitExclusively(
      stagedURL: stagedCompanionURL, targetDir: targetDir, baseName: pairedName,
      expectedDigest: digest, expectedSize: size, cancellation: cancellation)
    return (
      size,
      ReportEntry(
        name: companion.name, status: "ok", destination: finalCompanionURL.path,
        size: size, sha256: digest, dateSource: dateSource)
    )
  }

  private func commitExclusively(
    stagedURL: URL, targetDir: URL, baseName: String,
    expectedDigest: String, expectedSize: Int64, cancellation: PhotoRepairCancellation
  ) throws -> URL {
    let sourceDirFD = open(stagedURL.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard sourceDirFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(sourceDirFD) }

    let targetDirFD = open(targetDir.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard targetDirFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(targetDirFD) }

    let sourceName = stagedURL.lastPathComponent
    for attempt in 0...Self.maxNumberedAttempts {
      if cancellation.isCancelled {
        try? FileManager.default.removeItem(at: stagedURL)
        throw CancellationError()
      }
      let candidateName = attempt == 0 ? baseName : numberedFilename(baseName, index: attempt)
      let candidateURL = targetDir.appendingPathComponent(candidateName)
      if renameatx_np(
        sourceDirFD, sourceName, targetDirFD, candidateName, UInt32(RENAME_EXCL)) == 0
      {
        return candidateURL
      }
      let code = errno
      if code == EEXIST || code == ENOTEMPTY { continue }
      if code == ENOTSUP || code == ENOSYS || code == EINVAL || code == EXDEV {
        // Fallback for exFAT or cross-volume: O_EXCL create + verified copy + fsync + dates.
        return try copyExclusivelyAndVerify(
          stagedURL: stagedURL, targetDir: targetDir, targetDirFD: targetDirFD,
          baseName: baseName, startingAttempt: attempt,
          expectedDigest: expectedDigest, expectedSize: expectedSize, cancellation: cancellation)
      }
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    throw EngineFailure(L10n.text("同名项目过多，请选择其他下载位置"))
  }

  private func copyExclusivelyAndVerify(
    stagedURL: URL, targetDir: URL, targetDirFD: Int32, baseName: String, startingAttempt: Int,
    expectedDigest: String, expectedSize: Int64, cancellation: PhotoRepairCancellation
  ) throws -> URL {
    let sourceStat = try statRegularFile(stagedURL)
    let sourceFD = open(stagedURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard sourceFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(sourceFD) }

    for attempt in startingAttempt...Self.maxNumberedAttempts {
      let candidateName = attempt == 0 ? baseName : numberedFilename(baseName, index: attempt)
      let dstFD = openat(
        targetDirFD, candidateName, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
      if dstFD < 0 {
        if errno == EEXIST { continue }
        throw LocalImageFiles.systemError()
      }
      let candidateURL = targetDir.appendingPathComponent(candidateName)
      do {
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var written: Int64 = 0
        while true {
          if cancellation.isCancelled { throw CancellationError() }
          let count = buffer.withUnsafeMutableBytes { read(sourceFD, $0.baseAddress, $0.count) }
          if count == 0 { break }
          if count < 0 {
            if errno == EINTR { continue }
            throw LocalImageFiles.systemError()
          }
          var offset = 0
          while offset < count {
            let n = buffer.withUnsafeBytes {
              write(dstFD, $0.baseAddress!.advanced(by: offset), count - offset)
            }
            if n < 0 {
              if errno == EINTR { continue }
              throw LocalImageFiles.systemError()
            }
            offset += n
            written += Int64(n)
          }
        }
        try? PhotoDateRepair.setDates(
          dstFD, created: sourceStat.st_birthtimespec, modified: sourceStat.st_mtimespec)
        guard fsync(dstFD) == 0 else { throw LocalImageFiles.systemError() }
        close(dstFD)
        let verifiedDigest = try sha256Hex(of: candidateURL)
        guard written == expectedSize, verifiedDigest == expectedDigest else {
          throw EngineFailure(L10n.text("本地文件复制校验失败"))
        }
        try? FileManager.default.removeItem(at: stagedURL)
        return candidateURL
      } catch {
        close(dstFD)
        _ = unlinkat(targetDirFD, candidateName, 0)
        throw error
      }
    }
    throw EngineFailure(L10n.text("同名项目过多，请选择其他下载位置"))
  }

  private func atomicReplace(stagedURL: URL, targetURL: URL) throws {
    let srcDirFD = open(stagedURL.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard srcDirFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(srcDirFD) }
    let dstDirFD = open(targetURL.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard dstDirFD >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(dstDirFD) }
    if renameat(srcDirFD, stagedURL.lastPathComponent, dstDirFD, targetURL.lastPathComponent) != 0 {
      throw LocalImageFiles.systemError()
    }
  }

  // MARK: - Year / Month Archive Resolution

  private enum ArchiveDirectoryResolution {
    case ready(URL)
    case ambiguous(monthKey: String, candidates: [String])
  }

  private func resolveArchiveDirectory(
    outputRoot: URL, yearMonth: (year: Int, month: Int)?, chosen: [String: URL]
  ) throws -> ArchiveDirectoryResolution {
    guard let ym = yearMonth else {
      return .ready(outputRoot.appendingPathComponent(L10n.text("日期未知"), isDirectory: true))
    }
    let monthKey = String(format: "%04d-%02d", ym.year, ym.month)
    if let existingChoice = chosen[monthKey] {
      return .ready(existingChoice)
    }

    // Recognize when outputRoot is already YYYY/MM (or YYYY/MM月) matching this file's month.
    let rootName = outputRoot.lastPathComponent
    let parentName = outputRoot.deletingLastPathComponent().lastPathComponent
    if let rootMonth = parseMonthAlias(rootName), let parentYear = parseFourDigitYear(parentName),
      parentYear == ym.year && rootMonth == ym.month
    {
      return .ready(outputRoot)
    }

    // Recognize when outputRoot is already a 4-digit year directory matching this file's year.
    let yearDir: URL
    if let rootYear = parseFourDigitYear(rootName), rootYear == ym.year {
      yearDir = outputRoot
    } else {
      yearDir = outputRoot.appendingPathComponent(String(format: "%04d", ym.year), isDirectory: true)
    }

    // Check existing month alias subdirectories inside yearDir (e.g. "11", "11月", "01", "1月").
    let aliases = existingMonthAliases(in: yearDir, month: ym.month)
    if aliases.count == 1 {
      return .ready(aliases[0])
    } else if aliases.count > 1 {
      return .ambiguous(monthKey: monthKey, candidates: aliases.map(\.path).sorted())
    }
    let defaultMonth = String(format: "%02d月", ym.month)
    return .ready(yearDir.appendingPathComponent(defaultMonth, isDirectory: true))
  }

  private func existingMonthAliases(in yearDir: URL, month: Int) -> [URL] {
    guard
      let contents = try? FileManager.default.contentsOfDirectory(
        at: yearDir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles])
    else { return [] }
    return contents.filter { url in
      guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
        values.isDirectory == true, values.isSymbolicLink != true
      else { return false }
      return parseMonthAlias(url.lastPathComponent) == month
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  private func parseFourDigitYear(_ name: String) -> Int? {
    guard name.count == 4, name.allSatisfy({ $0.isASCII && $0.isNumber }),
      let year = Int(name), (1900...2999).contains(year)
    else { return nil }
    return year
  }

  private func parseMonthAlias(_ name: String) -> Int? {
    let trimmed = name.hasSuffix("月") ? String(name.dropLast()) : name
    guard (1...2).contains(trimmed.count), trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
      let month = Int(trimmed), (1...12).contains(month)
    else { return nil }
    return month
  }

  // MARK: - Helpers & Reporting

  private func shouldArchive(item: AppleMediaItemMetadata, request: EngineRequest) -> Bool {
    if request.archivePhotosByMonth && RemoteEntry.isImageFilename(item.name) { return true }
    if request.archiveVideosByMonth && RemoteEntry.isVideoFilename(item.name) { return true }
    return false
  }

  private func applyTimestamps(
    stagedURL: URL, item: AppleMediaItemMetadata, exifCreationDate: Date?
  ) {
    let fd = open(stagedURL.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return }
    defer { close(fd) }
    guard let st = try? LocalImageFiles.checkedStat(fd) else { return }
    let modDate = item.modificationDate ?? item.creationDate
    let modSpec: timespec
    if let modDate {
      modSpec = timespecFromDate(modDate)
    } else if item.modified > 0 {
      modSpec = timespec(tv_sec: Int(item.modified), tv_nsec: 0)
    } else {
      modSpec = st.st_mtimespec
    }
    let createSpec = exifCreationDate.map(timespecFromDate) ?? st.st_birthtimespec
    try? PhotoDateRepair.setDates(fd, created: createSpec, modified: modSpec)
  }

  private func applyCompanionTimestamps(
    stagedURL: URL, companion: AppleMediaCompanionVideo, fallbackItem: AppleMediaItemMetadata,
    exifCreationDate: Date?
  ) {
    let fd = open(stagedURL.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return }
    defer { close(fd) }
    guard let st = try? LocalImageFiles.checkedStat(fd) else { return }
    let modDate =
      companion.modificationDate ?? companion.creationDate
      ?? fallbackItem.modificationDate ?? fallbackItem.creationDate
    let modSpec: timespec
    if let modDate {
      modSpec = timespecFromDate(modDate)
    } else if companion.modified > 0 {
      modSpec = timespec(tv_sec: Int(companion.modified), tv_nsec: 0)
    } else if fallbackItem.modified > 0 {
      modSpec = timespec(tv_sec: Int(fallbackItem.modified), tv_nsec: 0)
    } else {
      modSpec = st.st_mtimespec
    }
    let createSpec = exifCreationDate.map(timespecFromDate) ?? st.st_birthtimespec
    try? PhotoDateRepair.setDates(fd, created: createSpec, modified: modSpec)
  }

  private func timespecFromDate(_ date: Date) -> timespec {
    let seconds = floor(date.timeIntervalSince1970)
    let nanos = Int(((date.timeIntervalSince1970 - seconds) * 1_000_000_000).rounded())
    return timespec(tv_sec: Int(seconds), tv_nsec: max(0, min(999_999_999, nanos)))
  }

  private func makeFileConflict(
    item: AppleMediaItemMetadata,
    stagedURL: URL?,
    stagedCompanionURL: URL? = nil,
    targetDir: URL,
    targetURL: URL,
    snapshot: TargetSnapshot,
    captureDate: Date?,
    dateSourceLabel: String?
  ) -> PendingConflict {
    PendingConflict(
      id: UUID().uuidString,
      kind: "file",
      item: item,
      stagedURL: stagedURL,
      stagedCompanionURL: stagedCompanionURL,
      targetDir: targetDir,
      targetPath: targetURL.path,
      monthKey: nil,
      candidates: nil,
      expectedTarget: snapshot,
      captureDate: captureDate,
      dateSourceLabel: dateSourceLabel)
  }

  private func emitConflict(
    job: ActiveJob, pending: PendingConflict, conflict: DownloadConflict? = nil,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) {
    let payload =
      conflict
      ?? DownloadConflict(
        id: pending.id,
        kind: pending.kind,
        targetPath: pending.targetPath,
        name: pending.item.name,
        existingSize: pending.expectedTarget?.size ?? 0,
        existingModified: Int64(pending.expectedTarget?.modifiedSeconds ?? 0),
        incomingSize: pending.item.size,
        incomingModified: pending.item.modified,
        canReplace: pending.expectedTarget?.isReplaceableRegularFile ?? false,
        candidates: pending.candidates)
    job.pendingConflict = pending
    emit(
      EngineEvent(
        type: "yielded",
        output: job.outputRoot.path,
        reportPath: job.reportURL?.path,
        conflict: payload))
  }

  private func recordSkipped(
    job: ActiveJob, item: AppleMediaItemMetadata, destination: String,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) {
    job.nextIndex += 1
    job.completed += 1
    job.skipped += 1
    let size = job.logicalBytes(for: item)
    job.bytes += size
    job.reusedBytes += size
    job.reportEntries.append(
      ReportEntry(
        name: item.name, status: "skipped", destination: destination, size: size, sha256: "",
        dateSource: ""))
    emitProgress(job: job, currentFile: item.name, fileDownloaded: 0, emit: emit)
    if job.nextIndex >= job.items.count {
      finishJob(job: job, emit: emit)
    } else {
      emit(
        EngineEvent(
          type: "yielded",
          output: job.outputRoot.path,
          reportPath: job.reportURL?.path))
    }
  }

  private func recordCommitted(
    job: ActiveJob, item: AppleMediaItemMetadata, destination: String, size: Int64, sha256: String,
    status: String, dateSource: String, companionReport: ReportEntry? = nil,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) {
    job.nextIndex += 1
    job.completed += 1
    job.bytes += max(0, size)
    let primarySize = max(0, size - (companionReport?.size ?? 0))
    job.reportEntries.append(
      ReportEntry(
        name: item.name, status: status, destination: destination, size: primarySize,
        sha256: sha256, dateSource: dateSource))
    if let companionReport {
      job.reportEntries.append(companionReport)
    }
    emitProgress(job: job, currentFile: item.name, fileDownloaded: 0, emit: emit)
    if job.nextIndex >= job.items.count {
      finishJob(job: job, emit: emit)
    } else {
      emit(
        EngineEvent(
          type: "yielded",
          output: job.outputRoot.path,
          reportPath: job.reportURL?.path))
    }
  }

  private func finishJob(job: ActiveJob, emit: @escaping @Sendable (EngineEvent) -> Void) {
    cleanupStaging(job.stagingDir)
    writeReport(job: job, status: "completed")
    activeJob = nil
    emit(
      EngineEvent(
        type: "completed",
        message: L10n.text("下载完成"),
        completed: job.completed,
        total: job.items.count,
        bytes: job.bytes,
        totalBytes: job.totalBytes,
        output: job.outputRoot.path,
        reportPath: job.reportURL?.path,
        state: "completed",
        skipped: job.skipped,
        reusedBytes: job.reusedBytes))
  }

  private func emitProgress(
    job: ActiveJob, currentFile: String, fileDownloaded: Int64,
    emit: @escaping @Sendable (EngineEvent) -> Void
  ) {
    let totalBytes = max(job.totalBytes, job.bytes + max(0, fileDownloaded))
    emit(
      EngineEvent(
        type: "progress",
        currentFile: currentFile,
        completed: job.completed,
        total: job.items.count,
        bytes: job.bytes + max(0, fileDownloaded),
        totalBytes: totalBytes,
        output: job.outputRoot.path,
        reportPath: job.reportURL?.path,
        skipped: job.skipped,
        reusedBytes: job.reusedBytes))
  }

  private func saveCheckpoint(for job: ActiveJob) -> String {
    let token = UUID().uuidString
    let cp = Checkpoint(
      token: token,
      deviceKey: job.deviceKey,
      request: job.request,
      items: job.items,
      exportLivePhotoCompanion: job.exportLivePhotoCompanion,
      nextIndex: job.nextIndex,
      completed: job.completed,
      skipped: job.skipped,
      bytes: job.bytes,
      reusedBytes: job.reusedBytes,
      totalBytes: job.totalBytes,
      outputRoot: job.outputRoot,
      reportURL: job.reportURL,
      reportEntries: job.reportEntries,
      chosenMonthDirs: job.chosenMonthDirs)
    checkpoints[token] = cp
    checkpointOrder.append(token)
    while checkpointOrder.count > Self.maxCheckpoints {
      let oldest = checkpointOrder.removeFirst()
      checkpoints.removeValue(forKey: oldest)
    }
    return token
  }

  private func makeStagingDirectory(near outputRoot: URL) throws -> URL {
    let candidate = outputRoot.appendingPathComponent(
      ".ferry-ios-staging-\(UUID().uuidString)", isDirectory: true)
    if (try? FileManager.default.createDirectory(
      at: candidate, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])) != nil
    {
      return candidate
    }
    let fallback = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Ferry-ios-staging-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: fallback, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return fallback
  }

  private func cleanupStaging(_ dir: URL) {
    try? FileManager.default.removeItem(at: dir)
  }

  private func createUniqueBatchFolder(inside destination: URL) throws -> URL {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let base = "Ferry-\(formatter.string(from: Date()))"
    for attempt in 0...Self.maxNumberedAttempts {
      let name = attempt == 0 ? base : "\(base) (\(attempt))"
      let url = destination.appendingPathComponent(name, isDirectory: true)
      if mkdir(url.path, 0o755) == 0 {
        return url
      }
      if errno == EEXIST { continue }
      throw LocalImageFiles.systemError()
    }
    throw EngineFailure(L10n.text("同名项目过多，请选择其他下载位置"))
  }

  private func makeReportURL(request: EngineRequest) -> URL? {
    guard let dirPath = request.reportDirectory, !dirPath.isEmpty else { return nil }
    let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return dir.appendingPathComponent("Ferry-iOS-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).txt")
  }

  private func writeReport(job: ActiveJob, status: String) {
    guard let reportURL = job.reportURL else { return }
    var lines: [String] = [
      "Ferry Transfer Report (iOS / ImageCaptureCore)",
      "Device: \(job.deviceName)",
      "Status: \(status)",
      "Output: \(job.outputRoot.path)",
      "Completed: \(job.completed)/\(job.items.count) (skipped: \(job.skipped))",
      "Bytes: \(job.bytes)",
      "",
    ]
    for entry in job.reportEntries {
      let sourceNote = entry.dateSource.isEmpty ? "" : " [date:\(entry.dateSource)]"
      let hashNote = entry.sha256.isEmpty ? "" : " sha256=\(entry.sha256)"
      lines.append(
        "[\(entry.status)] \(entry.name) -> \(entry.destination) (\(entry.size) B)\(sourceNote)\(hashNote)"
      )
    }
    try? Data(lines.joined(separator: "\n").utf8).write(to: reportURL, options: .atomic)
  }

  private func checkDiskSpace(at url: URL, requiredBytes: Int64) throws {
    var fs = statfs()
    guard statfs(url.path, &fs) == 0 else {
      throw EngineFailure(L10n.text("无法检查目标磁盘空间：\(LocalImageFiles.systemError().localizedDescription)"))
    }
    let available = Int64(fs.f_bavail) * Int64(fs.f_bsize)
    let needed = requiredBytes + Self.minimumReserveBytes
    guard available >= needed else {
      throw EngineFailure(
        L10n.text("磁盘可用空间不足，需预留 64 MiB（剩余 \(available) 字节，需要 \(needed) 字节）"))
    }
  }

  private func validateSafeFilename(_ name: String) throws {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
      throw EngineFailure(L10n.text("无法安全保存文件名 \(name)"))
    }
  }

  private func numberedFilename(_ name: String, index: Int) -> String {
    let ns = name as NSString
    let ext = ns.pathExtension
    let stem = ns.deletingPathExtension
    return ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
  }

  private func lstatIfExists(_ url: URL) throws -> stat? {
    var st = stat()
    if lstat(url.path, &st) == 0 { return st }
    if errno == ENOENT { return nil }
    throw LocalImageFiles.systemError()
  }

  private func statRegularFile(_ url: URL) throws -> stat {
    var st = stat()
    guard lstat(url.path, &st) == 0 else { throw LocalImageFiles.systemError() }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
      throw EngineFailure(L10n.text("未能读取下载后的临时文件。"))
    }
    return st
  }

  private func sha256Hex(of url: URL) throws -> String {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw LocalImageFiles.systemError() }
    defer { close(fd) }
    var hasher = SHA256()
    var buffer = [UInt8](repeating: 0, count: 1 << 20)
    while true {
      let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
      if count == 0 { break }
      if count < 0 {
        if errno == EINTR { continue }
        throw LocalImageFiles.systemError()
      }
      hasher.update(data: buffer.prefix(count))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
