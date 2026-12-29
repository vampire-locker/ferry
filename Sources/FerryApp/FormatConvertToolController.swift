import Combine
import FerryCore
import Foundation

@MainActor
private final class FormatConvertProgressDelivery {
  weak var owner: FormatConvertToolController?
  let revision: Int
  init(_ owner: FormatConvertToolController, revision: Int) {
    self.owner = owner
    self.revision = revision
  }
  nonisolated func send(_ value: FormatConvertProgress) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      owner?.receive(value, revision: revision)
    }
  }
}

@MainActor
final class FormatConvertToolController: ObservableObject {
  enum Phase { case idle, scanning, ready, applying, stopping, scanCancelled, finished }

  static let previewPageSize = 20

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var folder: URL?
  @Published private(set) var options = FormatConvertOptions()
  @Published private(set) var plan: FormatConvertPlan?
  @Published private(set) var result: FormatConvertResult?
  @Published private(set) var progress = FormatConvertProgress()
  @Published private(set) var error: String?
  @Published private(set) var selectedIDs: Set<String> = []
  @Published private(set) var previewPage = 0
  var onSelectFolder: ((URL) -> Void)?

  private var cancellation: PhotoRepairCancellation?
  private var worker: Task<Void, Never>?
  private var revision = 0
  private var scanningOperation = false

  var isBusy: Bool { phase == .scanning || phase == .applying || phase == .stopping }
  var isScanning: Bool { phase == .scanning || (phase == .stopping && scanningOperation) }
  var canApply: Bool { phase == .ready && !selectedIDs.isEmpty }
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

  var previewItems: ArraySlice<FormatConvertItem> {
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
    target: FormatConvertTarget? = nil,
    recursive: Bool? = nil,
    includeHEIC: Bool? = nil,
    includeWebP: Bool? = nil,
    includePNGAndOthers: Bool? = nil,
    preserveSubfolders: Bool? = nil
  ) {
    guard !isBusy else { return }
    if let target { options.target = target }
    if let recursive { options.recursive = recursive }
    if let includeHEIC { options.includeHEIC = includeHEIC }
    if let includeWebP { options.includeWebP = includeWebP }
    if let includePNGAndOthers { options.includePNGAndOthers = includePNGAndOthers }
    if let preserveSubfolders { options.preserveSubfolders = preserveSubfolders }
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

  func selectPage(_ selected: Bool) {
    guard phase == .ready else { return }
    if selected {
      selectedIDs.formUnion(pageItemIDs)
    } else {
      selectedIDs.subtract(pageItemIDs)
    }
  }

  func scan() {
    guard !isBusy, let folder, options.hasAnySourceType else { return }
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let options = options
    scanningOperation = true
    let delivery = FormatConvertProgressDelivery(self, revision: currentRevision)
    resetPlan()
    progress = .init()
    phase = .scanning
    let work = Task.detached(priority: .utility) {
      try FormatConvertTool.scan(folder: folder, options: options, cancellation: token) { value in
        delivery.send(value)
      }
    }
    worker = Task { [weak self] in
      do {
        let scanned = try await work.value
        guard let self, self.revision == currentRevision else { return }
        self.plan = scanned
        self.selectedIDs = Set(scanned.items.map(\.id))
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

  func apply() {
    guard canApply, let plan else { return }
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let selectedIDs = selectedIDs
    scanningOperation = false
    let delivery = FormatConvertProgressDelivery(self, revision: currentRevision)
    error = nil
    result = nil
    progress = FormatConvertProgress(processed: 0, total: selectedIDs.count, currentPath: "")
    phase = .applying
    let work = Task.detached(priority: .utility) {
      try FormatConvertTool.apply(plan, selectedIDs: selectedIDs, cancellation: token) { value in
        delivery.send(value)
      }
    }
    worker = Task { [weak self] in
      do {
        let applied = try await work.value
        guard let self, self.revision == currentRevision else { return }
        self.result = applied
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

  fileprivate func receive(_ value: FormatConvertProgress, revision: Int) {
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
