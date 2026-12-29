import Combine
import FerryCore
import Foundation

@MainActor
private final class FolderCleanupProgressDelivery {
  weak var owner: FolderCleanupToolController?
  let revision: Int
  init(_ owner: FolderCleanupToolController, revision: Int) {
    self.owner = owner
    self.revision = revision
  }
  nonisolated func send(_ value: FolderCleanupProgress) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      owner?.receive(value, revision: revision)
    }
  }
}

@MainActor
final class FolderCleanupToolController: ObservableObject {
  enum Phase { case idle, scanning, ready, trashing, stopping, scanCancelled, finished }

  static let previewPageSize = 20

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var folder: URL?
  @Published private(set) var options = FolderCleanupOptions()
  @Published private(set) var plan: FolderCleanupPlan?
  @Published private(set) var result: FolderCleanupResult?
  @Published private(set) var progress = FolderCleanupProgress()
  @Published private(set) var error: String?
  @Published private(set) var selectedIDs: Set<String> = []
  @Published private(set) var previewPage = 0
  var onSelectFolder: ((URL) -> Void)?

  private var cancellation: PhotoRepairCancellation?
  private var worker: Task<Void, Never>?
  private var revision = 0
  private let trash: (@Sendable (URL) throws -> Void)?

  init(trash: (@Sendable (URL) throws -> Void)? = nil) { self.trash = trash }

  var isBusy: Bool { phase == .scanning || phase == .trashing || phase == .stopping }
  var canClean: Bool { phase == .ready && !selectedIDs.isEmpty }
  var selectedCount: Int { selectedIDs.count }
  var isAllSelected: Bool {
    guard let plan, !plan.items.isEmpty else { return false }
    return selectedIDs.count == plan.items.count
  }

  var previewPageCount: Int {
    max(1, ((plan?.items.count ?? 0) + Self.previewPageSize - 1) / Self.previewPageSize)
  }

  var previewRange: Range<Int> {
    let count = plan?.items.count ?? 0
    let start = min(previewPage * Self.previewPageSize, count)
    return start..<min(start + Self.previewPageSize, count)
  }

  var previewItems: ArraySlice<FolderCleanupItem> {
    guard let plan else { return [] }
    return plan.items[previewRange]
  }

  var pageItemIDs: Set<String> { Set(previewItems.map(\.id)) }
  var isPageSelected: Bool { !pageItemIDs.isEmpty && pageItemIDs.isSubset(of: selectedIDs) }

  func selectFolder(_ url: URL) {
    guard !isBusy, url.isFileURL else { return }
    folder = url
    onSelectFolder?(url)
    scan()
  }

  func setOptions(
    includeEmptyFolders: Bool? = nil,
    includeSystemJunk: Bool? = nil,
    includeZeroByteFiles: Bool? = nil
  ) {
    guard !isBusy else { return }
    if let includeEmptyFolders { options.includeEmptyFolders = includeEmptyFolders }
    if let includeSystemJunk { options.includeSystemJunk = includeSystemJunk }
    if let includeZeroByteFiles { options.includeZeroByteFiles = includeZeroByteFiles }
    resetPlan()
    phase = .idle
  }

  private func resetPlan() {
    plan = nil
    result = nil
    error = nil
    selectedIDs = []
    previewPage = 0
  }

  func showPreviewPage(_ page: Int) {
    guard phase == .ready, page >= 0, page < previewPageCount else { return }
    previewPage = page
  }

  func selectItem(_ id: String, selected: Bool) {
    guard phase == .ready, plan?.items.contains(where: { $0.id == id }) == true else { return }
    if selected { selectedIDs.insert(id) } else { selectedIDs.remove(id) }
  }

  func selectAll(_ selected: Bool) {
    guard phase == .ready, let plan else { return }
    selectedIDs = selected ? Set(plan.items.map(\.id)) : []
  }

  func selectCategory(_ category: FolderCleanupCategory, selected: Bool) {
    guard phase == .ready, let plan else { return }
    let ids = Set(plan.items.filter { $0.category == category }.map(\.id))
    if selected {
      selectedIDs.formUnion(ids)
    } else {
      selectedIDs.subtract(ids)
    }
  }

  func selectPage(_ selected: Bool) {
    guard phase == .ready else { return }
    if selected {
      selectedIDs.formUnion(pageItemIDs)
    } else {
      selectedIDs.subtract(pageItemIDs)
    }
  }

  func scan() {
    guard !isBusy, let folder, options.hasAnyCategory else { return }
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let options = options
    let delivery = FolderCleanupProgressDelivery(self, revision: currentRevision)
    resetPlan()
    progress = .init()
    phase = .scanning
    let work = Task.detached(priority: .utility) {
      try FolderCleanupTool.scan(folder: folder, options: options, cancellation: token) { value in
        delivery.send(value)
      }
    }
    worker = Task { [weak self] in
      do {
        let scanned = try await work.value
        guard let self, self.revision == currentRevision else { return }
        self.plan = scanned
        // Require explicit opt-in selection before moving anything to Trash.
        self.selectedIDs = []
        self.previewPage = 0
        self.phase = .ready
        self.worker = nil
      } catch {
        guard let self, self.revision == currentRevision else { return }
        self.error = error is CancellationError ? nil : error.localizedDescription
        self.phase = error is CancellationError ? .scanCancelled : .idle
        self.worker = nil
      }
    }
  }

  func clean() {
    guard canClean, let plan else { return }
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let selectedIDs = selectedIDs
    let trash = trash
    let delivery = FolderCleanupProgressDelivery(self, revision: currentRevision)
    error = nil
    result = nil
    progress = FolderCleanupProgress(
      stage: .trashing, processed: 0, total: selectedIDs.count, currentPath: "")
    phase = .trashing
    let work = Task.detached(priority: .utility) {
      try FolderCleanupTool.moveToTrash(
        plan, selectedIDs: selectedIDs, cancellation: token, trash: trash
      ) { value in
        delivery.send(value)
      }
    }
    worker = Task { [weak self] in
      do {
        let cleaned = try await work.value
        guard let self, self.revision == currentRevision else { return }
        self.result = cleaned
        self.phase = .finished
        self.worker = nil
      } catch {
        guard let self, self.revision == currentRevision else { return }
        self.error = error.localizedDescription
        self.phase = .finished
        self.worker = nil
      }
    }
  }

  fileprivate func receive(_ value: FolderCleanupProgress, revision: Int) {
    guard self.revision == revision, isBusy else { return }
    progress = value
  }

  func cancel() {
    guard isBusy else { return }
    cancellation?.cancel()
    phase = .stopping
  }

  func shutdown() {
    cancellation?.cancel()
    revision += 1
  }

  deinit { cancellation?.cancel() }
}
