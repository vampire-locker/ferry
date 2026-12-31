import Combine
import FerryCore
import Foundation

@MainActor
private final class ImageCompressProgressDelivery {
  weak var owner: ImageCompressToolController?
  let revision: Int
  init(_ owner: ImageCompressToolController, revision: Int) {
    self.owner = owner
    self.revision = revision
  }
  nonisolated func send(_ value: ImageCompressProgress) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      owner?.receive(value, revision: revision)
    }
  }
}

struct ImageCompressPreviewPresentation: Identifiable {
  let id: String
  let item: ImageCompressItem
}

@MainActor
final class ImageCompressToolController: ObservableObject {
  enum Phase { case idle, scanning, ready, applying, stopping, scanCancelled, finished }

  static let previewPageSize = 20

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var folder: URL?
  @Published private(set) var options = ImageCompressOptions()
  @Published private(set) var plan: ImageCompressPlan?
  @Published private(set) var result: ImageCompressResult?
  @Published private(set) var progress = ImageCompressProgress()
  @Published private(set) var error: String?
  @Published private(set) var selectedIDs: Set<String> = []
  @Published private(set) var previewPage = 0

  // Live single-photo trial compression preview state
  @Published var activePreview: ImageCompressPreviewPresentation?
  @Published private(set) var previewLoading = false
  @Published private(set) var previewResult: ImageCompressPreviewResult?
  @Published private(set) var previewError: String?

  var onSelectFolder: ((URL) -> Void)?

  private var cancellation: PhotoRepairCancellation?
  private var worker: Task<Void, Never>?
  private var revision = 0
  private var scanningOperation = false

  private var previewCancellation: PhotoRepairCancellation?
  private var previewWorker: Task<Void, Never>?
  private var previewRevision = 0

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

  var previewItems: ArraySlice<ImageCompressItem> {
    guard let plan else { return [] }
    return plan.items[previewRange]
  }

  var pageItemIDs: Set<String> { Set(previewItems.map(\.id)) }
  var isPageSelected: Bool { !pageItemIDs.isEmpty && pageItemIDs.isSubset(of: selectedIDs) }

  var resolvedOutputPath: String? {
    guard let folder else { return options.customOutputFolder?.path }
    return ImageCompressTool.resolvedOutputFolder(for: folder, options: options).path
  }

  func selectFolder(_ url: URL) {
    guard !isBusy, url.isFileURL else { return }
    dismissLivePreview()
    folder = url
    onSelectFolder?(url)
    scan()
  }

  func applyPreset(_ preset: ImageCompressPreset) {
    guard !isBusy else { return }
    options.applyPreset(preset)
    syncPlanForNonStructuralOptionChange()
  }

  func setOptions(
    format: ImageCompressFormat? = nil,
    qualityPercent: Int? = nil,
    maxLongEdge: ImageCompressMaxLongEdge? = nil,
    exifPolicy: ImageCompressExifPolicy? = nil,
    skipIfLarger: Bool? = nil,
    recursive: Bool? = nil,
    preserveSubfolders: Bool? = nil
  ) {
    guard !isBusy else { return }
    var structuralChange = false
    if let format { options.format = format }
    if let qualityPercent { options.qualityPercent = ImageCompressOptions.clampQuality(qualityPercent) }
    if let maxLongEdge { options.maxLongEdge = maxLongEdge }
    if let exifPolicy { options.exifPolicy = exifPolicy }
    if let skipIfLarger { options.skipIfLarger = skipIfLarger }
    if let preserveSubfolders { options.preserveSubfolders = preserveSubfolders }
    if let recursive, recursive != options.recursive {
      options.recursive = recursive
      structuralChange = true
    }

    if structuralChange {
      dismissLivePreview()
      resetPlan()
      phase = .idle
      if folder != nil { scan() }
    } else {
      syncPlanForNonStructuralOptionChange()
    }
  }

  func setCustomOutputFolder(_ url: URL?) {
    guard !isBusy else { return }
    if let url, !url.isFileURL { return }
    let normalized = url?.standardizedFileURL
    guard normalized != options.customOutputFolder?.standardizedFileURL else { return }
    options.customOutputFolder = normalized
    dismissLivePreview()
    resetPlan()
    phase = .idle
    if folder != nil { scan() }
  }

  private func syncPlanForNonStructuralOptionChange() {
    result = nil
    error = nil
    if phase == .ready, let existing = plan {
      plan = existing.updating(options: options)
      if let active = activePreview,
        let updatedItem = plan?.items.first(where: { $0.id == active.item.id })
      {
        startLivePreview(for: updatedItem)
      }
    } else if phase == .finished {
      phase = plan != nil ? .ready : .idle
      if let existing = plan {
        plan = existing.updating(options: options)
      }
    }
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
    guard !isBusy, let folder else { return }
    dismissLivePreview()
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let options = options
    scanningOperation = true
    let delivery = ImageCompressProgressDelivery(self, revision: currentRevision)
    resetPlan()
    progress = .init()
    phase = .scanning
    let work = Task.detached(priority: .utility) {
      try ImageCompressTool.scan(folder: folder, options: options, cancellation: token) { value in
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
    dismissLivePreview()
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let selectedIDs = selectedIDs
    scanningOperation = false
    let delivery = ImageCompressProgressDelivery(self, revision: currentRevision)
    error = nil
    result = nil
    progress = ImageCompressProgress(processed: 0, total: selectedIDs.count, currentPath: "")
    phase = .applying
    let work = Task.detached(priority: .utility) {
      try ImageCompressTool.apply(plan, selectedIDs: selectedIDs, cancellation: token) { value in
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

  func startLivePreview(for item: ImageCompressItem) {
    guard !isBusy, let folder else { return }
    previewCancellation?.cancel()
    previewWorker?.cancel()
    let token = PhotoRepairCancellation()
    previewCancellation = token
    previewRevision += 1
    let currentRevision = previewRevision
    let currentOptions = options

    activePreview = ImageCompressPreviewPresentation(id: item.id, item: item)
    previewLoading = true
    previewError = nil
    if previewResult?.itemID != item.id {
      previewResult = nil
    }

    let work = Task.detached(priority: .userInitiated) {
      try ImageCompressTool.previewSingle(
        folder: folder, item: item, options: currentOptions, cancellation: token)
    }
    previewWorker = Task { [weak self] in
      do {
        let rendered = try await work.value
        guard let self, self.previewRevision == currentRevision else { return }
        self.previewResult = rendered
        self.previewLoading = false
        self.previewWorker = nil
      } catch {
        guard let self, self.previewRevision == currentRevision else { return }
        if !(error is CancellationError) {
          self.previewError = error.localizedDescription
        }
        self.previewLoading = false
        self.previewWorker = nil
      }
    }
  }

  func dismissLivePreview() {
    previewCancellation?.cancel()
    previewWorker?.cancel()
    previewCancellation = nil
    previewWorker = nil
    previewRevision += 1
    activePreview = nil
    previewLoading = false
    previewResult = nil
    previewError = nil
  }

  fileprivate func receive(_ value: ImageCompressProgress, revision: Int) {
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
    previewCancellation?.cancel()
    previewWorker?.cancel()
    revision += 1
    previewRevision += 1
  }

  deinit {
    cancellation?.cancel()
    previewCancellation?.cancel()
  }
}
