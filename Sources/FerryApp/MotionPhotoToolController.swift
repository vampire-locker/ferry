import Combine
import FerryCore
import Foundation

@MainActor
private final class MotionPhotoProgressDelivery {
  weak var owner: MotionPhotoToolController?
  let revision: Int
  init(_ owner: MotionPhotoToolController, revision: Int) {
    self.owner = owner
    self.revision = revision
  }
  nonisolated func send(_ value: MotionPhotoProgress) {
    Task { @MainActor [weak self] in
      guard let self else { return }
      owner?.receive(value, revision: revision)
    }
  }
}

@MainActor
final class MotionPhotoToolController: ObservableObject {
  enum Phase { case idle, scanning, ready, applying, stopping, scanCancelled, finished }

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var folder: URL?
  @Published private(set) var plan: MotionPhotoPlan?
  @Published private(set) var result: MotionPhotoResult?
  @Published private(set) var progress = MotionPhotoProgress()
  @Published private(set) var error: String?
  @Published private(set) var recursive = true
  @Published private(set) var mode: MotionPhotoToolMode = .appleLivePhoto

  // Local inline dynamic preview for scanned Android Motion Photos.
  @Published var previewItem: MotionPhotoPlanItem?
  @Published private(set) var previewVideoURL: URL?
  @Published private(set) var previewError: String?
  var onSelectFolder: ((URL) -> Void)?

  private var cancellation: PhotoRepairCancellation?
  private var worker: Task<Void, Never>?
  private var previewTask: Task<Void, Never>?
  private var previewTempDir: URL?
  private var revision = 0
  private var scanningOperation = false

  var isBusy: Bool { phase == .scanning || phase == .applying || phase == .stopping }
  var canApply: Bool { phase == .ready && plan?.items.isEmpty == false }
  var isScanning: Bool { phase == .scanning || (phase == .stopping && scanningOperation) }

  func selectFolder(_ url: URL) {
    guard !isBusy, url.isFileURL else { return }
    closePreview()
    folder = url
    onSelectFolder?(url)
    scan()
  }

  func setOptions(recursive: Bool? = nil, mode: MotionPhotoToolMode? = nil) {
    guard !isBusy else { return }
    closePreview()
    if let recursive { self.recursive = recursive }
    if let mode { self.mode = mode }
    plan = nil
    result = nil
    error = nil
    phase = .idle
  }

  func scan() {
    guard !isBusy, let folder else { return }
    closePreview()
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    let recursive = recursive
    let mode = mode
    scanningOperation = true
    let delivery = MotionPhotoProgressDelivery(self, revision: currentRevision)
    plan = nil
    result = nil
    error = nil
    progress = .init()
    phase = .scanning
    let work = Task.detached(priority: .utility) {
      try MotionPhotoTool.scan(
        folder: folder, recursive: recursive, mode: mode, cancellation: token
      ) { value in
        delivery.send(value)
      }
    }
    worker = Task { [weak self] in
      do {
        let scanned = try await work.value
        guard let self, self.revision == currentRevision else { return }
        self.plan = scanned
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
    closePreview()
    let token = PhotoRepairCancellation()
    cancellation = token
    revision += 1
    let currentRevision = revision
    scanningOperation = false
    let delivery = MotionPhotoProgressDelivery(self, revision: currentRevision)
    error = nil
    result = nil
    progress = .init(processed: 0, total: plan.items.count, currentPath: "")
    phase = .applying
    let work = Task.detached(priority: .utility) {
      try await MotionPhotoTool.apply(plan, cancellation: token) { value in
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

  func openPreview(_ item: MotionPhotoPlanItem) {
    closePreview()
    previewItem = item
    previewVideoURL = nil
    previewError = nil

    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Ferry-local-motion-\(UUID().uuidString)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: tempDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    } catch {
      previewError = error.localizedDescription
      return
    }
    previewTempDir = tempDir
    let clipURL = tempDir.appendingPathComponent("clip.mp4")

    previewTask = Task { [weak self] in
      let outcome: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
        do {
          try MotionPhotoConverter.extractVideo(
            from: item.sourceURL, info: item.info, to: clipURL)
          return .success(clipURL)
        } catch {
          return .failure(error)
        }
      }.value
      guard let self, !Task.isCancelled, self.previewItem?.id == item.id else { return }
      switch outcome {
      case .success(let url):
        self.previewVideoURL = url
      case .failure(let err):
        self.previewError = err.localizedDescription
      }
    }
  }

  func closePreview() {
    previewTask?.cancel()
    previewTask = nil
    previewItem = nil
    previewVideoURL = nil
    previewError = nil
    if let dir = previewTempDir {
      try? FileManager.default.removeItem(at: dir)
      previewTempDir = nil
    }
  }

  fileprivate func receive(_ value: MotionPhotoProgress, revision: Int) {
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
    closePreview()
  }

  deinit {
    cancellation?.cancel()
    if let dir = previewTempDir {
      try? FileManager.default.removeItem(at: dir)
    }
  }
}
