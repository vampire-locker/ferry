import AppKit
import CoreGraphics
import FerryCore
import ImageIO
import Photos
import PhotosUI
import SwiftUI

/// Observable zoom state shared between the AppKit zoom/pan canvas, floating zoom controls,
/// and lightbox keyboard shortcuts (+, -, 0).
@MainActor
final class PreviewZoomState: ObservableObject {
  static let minScale: CGFloat = 0.5
  static let maxScale: CGFloat = 8.0
  static let stepFactor: CGFloat = 1.25

  enum Command: Equatable {
    case zoomIn
    case zoomOut
    case reset
  }

  @Published var scale: CGFloat = 1.0
  @Published private(set) var commandRevision = 0
  private(set) var pendingCommand: Command?

  var zoomPercentText: String {
    "\(Int((scale * 100).rounded()))%"
  }

  var isDefaultZoom: Bool {
    abs(scale - 1.0) < 0.02
  }

  var canZoomIn: Bool { scale < Self.maxScale - 0.01 }
  var canZoomOut: Bool { scale > Self.minScale + 0.01 }

  func zoomIn() {
    pendingCommand = .zoomIn
    commandRevision += 1
  }

  func zoomOut() {
    pendingCommand = .zoomOut
    commandRevision += 1
  }

  func reset() {
    pendingCommand = .reset
    commandRevision += 1
  }

  func syncScale(_ value: CGFloat) {
    let clamped = min(max(value, Self.minScale), Self.maxScale)
    if abs(scale - clamped) >= 0.005 {
      scale = clamped
    }
  }
}

/// Pure AppKit zoom & pan stage supporting mouse scroll-wheel zoom, trackpad pinch zoom,
/// click-and-drag panning when zoomed, and double-click toggle (fit <-> 2.5x).
final class ZoomPanContainerNSView: NSView {
  var contentAspectSize: CGSize = CGSize(width: 1, height: 1) {
    didSet {
      if oldValue != contentAspectSize {
        updateContentFrame()
      }
    }
  }
  var onScaleChange: ((CGFloat) -> Void)?

  private(set) var zoomScale: CGFloat = 1.0
  private(set) var panOffset: CGPoint = .zero
  private var lastDragLocation: CGPoint?
  private var isDragging = false
  private let hostedView: NSView

  init(hostedView: NSView) {
    self.hostedView = hostedView
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = true
    hostedView.wantsLayer = true
    addSubview(hostedView)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    updateContentFrame()
  }

  private var fittedSize: CGSize {
    let bw = max(1, bounds.width)
    let bh = max(1, bounds.height)
    let aw = max(1, contentAspectSize.width)
    let ah = max(1, contentAspectSize.height)
    let ratio = min(bw / aw, bh / ah)
    return CGSize(width: aw * ratio, height: ah * ratio)
  }

  private func clampedPan(_ proposed: CGPoint, scale: CGFloat) -> CGPoint {
    let fit = fittedSize
    let scaledW = fit.width * scale
    let scaledH = fit.height * scale
    let maxX = max(0, (scaledW - bounds.width) / 2)
    let maxY = max(0, (scaledH - bounds.height) / 2)
    return CGPoint(
      x: min(max(proposed.x, -maxX), maxX),
      y: min(max(proposed.y, -maxY), maxY))
  }

  func updateContentFrame() {
    let fit = fittedSize
    panOffset = clampedPan(panOffset, scale: zoomScale)
    let w = fit.width * zoomScale
    let h = fit.height * zoomScale
    let x = (bounds.width - w) / 2 + panOffset.x
    let y = (bounds.height - h) / 2 + panOffset.y
    hostedView.frame = CGRect(x: x, y: y, width: w, height: h)
    window?.invalidateCursorRects(for: self)
  }

  func setZoom(_ proposed: CGFloat, anchorInView: CGPoint? = nil) {
    let oldScale = zoomScale
    var nextScale = min(max(proposed, PreviewZoomState.minScale), PreviewZoomState.maxScale)
    // Gentle magnetic snap back to exact 100% when crossing or stopping very close to 1.0.
    if abs(nextScale - 1.0) < 0.035 && ((oldScale > 1.0 && nextScale <= 1.035) || (oldScale < 1.0 && nextScale >= 0.965)) {
      nextScale = 1.0
    }
    guard abs(nextScale - oldScale) >= 0.0001 else { return }

    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    let anchor = anchorInView ?? center
    let dx = anchor.x - center.x
    let dy = anchor.y - center.y
    let ratio = nextScale / oldScale
    let nextPan = CGPoint(
      x: dx - (dx - panOffset.x) * ratio,
      y: dy - (dy - panOffset.y) * ratio)

    zoomScale = nextScale
    panOffset = clampedPan(nextPan, scale: nextScale)
    updateContentFrame()
    onScaleChange?(zoomScale)
  }

  func resetZoom() {
    zoomScale = 1.0
    panOffset = .zero
    updateContentFrame()
    onScaleChange?(zoomScale)
  }

  func applyCommand(_ command: PreviewZoomState.Command) {
    switch command {
    case .zoomIn:
      setZoom(zoomScale * PreviewZoomState.stepFactor)
    case .zoomOut:
      setZoom(zoomScale / PreviewZoomState.stepFactor)
    case .reset:
      resetZoom()
    }
  }

  // MARK: - Mouse Wheel, Trackpad Pinch, Drag Pan & Double-Click

  override func scrollWheel(with event: NSEvent) {
    let rawY = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
    guard abs(rawY) > 0.0001 else { return }
    let factor: CGFloat
    if event.hasPreciseScrollingDeltas {
      let clamped = min(max(rawY, -40), 40)
      factor = exp(clamped * 0.008)
    } else {
      let clamped = min(max(rawY, -6), 6)
      factor = exp(clamped * 0.14)
    }
    let anchor = convert(event.locationInWindow, from: nil)
    setZoom(zoomScale * factor, anchorInView: anchor)
  }

  override func magnify(with event: NSEvent) {
    let factor = max(0.25, 1.0 + event.magnification)
    let anchor = convert(event.locationInWindow, from: nil)
    setZoom(zoomScale * factor, anchorInView: anchor)
  }

  override func mouseDown(with event: NSEvent) {
    let location = convert(event.locationInWindow, from: nil)
    if event.clickCount == 2 {
      if zoomScale > 1.05 || zoomScale < 0.95 {
        resetZoom()
      } else {
        setZoom(2.5, anchorInView: location)
      }
      return
    }
    if zoomScale > 1.001 {
      lastDragLocation = location
      isDragging = true
      NSCursor.closedHand.set()
    } else {
      super.mouseDown(with: event)
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard isDragging, let previous = lastDragLocation else {
      super.mouseDragged(with: event)
      return
    }
    let current = convert(event.locationInWindow, from: nil)
    let nextPan = CGPoint(
      x: panOffset.x + (current.x - previous.x),
      y: panOffset.y + (current.y - previous.y))
    panOffset = clampedPan(nextPan, scale: zoomScale)
    lastDragLocation = current
    updateContentFrame()
  }

  override func mouseUp(with event: NSEvent) {
    if isDragging {
      isDragging = false
      lastDragLocation = nil
      window?.invalidateCursorRects(for: self)
    } else {
      super.mouseUp(with: event)
    }
  }

  override func resetCursorRects() {
    discardCursorRects()
    if zoomScale > 1.001 {
      addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }
  }
}

/// Crisp high-DPI CALayer-backed image view hosted inside `ZoomPanContainerNSView`.
final class LayerImageContentNSView: NSView {
  var cgImage: CGImage? {
    didSet {
      layer?.contents = cgImage
      layer?.contentsGravity = .resizeAspect
      layer?.magnificationFilter = .trilinear
      layer?.minificationFilter = .trilinear
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.contentsGravity = .resizeAspect
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    layer?.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
  }
}

struct ZoomableCGImageRepresentable: NSViewRepresentable {
  let image: CGImage
  @ObservedObject var zoom: PreviewZoomState
  var preserveZoomOnSwap: Bool = false

  final class Coordinator {
    let imageView = LayerImageContentNSView()
    var lastRevision = 0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> ZoomPanContainerNSView {
    context.coordinator.imageView.cgImage = image
    context.coordinator.lastRevision = zoom.commandRevision
    let container = ZoomPanContainerNSView(hostedView: context.coordinator.imageView)
    container.contentAspectSize = CGSize(width: image.width, height: image.height)
    container.onScaleChange = { [weak zoom] scale in
      Task { @MainActor in zoom?.syncScale(scale) }
    }
    return container
  }

  func updateNSView(_ container: ZoomPanContainerNSView, context: Context) {
    if context.coordinator.imageView.cgImage !== image {
      context.coordinator.imageView.cgImage = image
      let nextAspect = CGSize(width: image.width, height: image.height)
      if preserveZoomOnSwap {
        // Preserve exact zoom & pan across original <-> compressed comparison when aspect matches.
        let prev = container.contentAspectSize
        let prevRatio = prev.height > 0 ? prev.width / prev.height : 0
        let nextRatio = nextAspect.height > 0 ? nextAspect.width / nextAspect.height : 0
        container.contentAspectSize = nextAspect
        if abs(prevRatio - nextRatio) > 0.05 {
          container.resetZoom()
        }
      } else {
        container.contentAspectSize = nextAspect
        container.resetZoom()
      }
    }
    if context.coordinator.lastRevision != zoom.commandRevision {
      context.coordinator.lastRevision = zoom.commandRevision
      if let command = zoom.pendingCommand {
        container.applyCommand(command)
      }
    }
  }
}

/// Decodes a local image file at full oriented resolution (capped safely at 8192 px) off the
/// main thread and renders it in an interactive scroll-to-zoom & drag-to-pan canvas.
/// Falls back to Quick Look (`NativeMediaPreview`) for formats ImageIO cannot decode.
struct ZoomableImageView: View {
  let url: URL
  @ObservedObject var zoom: PreviewZoomState
  @State private var decodedImage: CGImage?
  @State private var decodeFailed = false

  var body: some View {
    Group {
      if let decodedImage {
        ZoomableCGImageRepresentable(image: decodedImage, zoom: zoom)
      } else if decodeFailed {
        NativeMediaPreview(url: url)
      } else {
        VStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text(L10n.text("正在加载图片…"))
            .font(.system(size: 12))
            .foregroundStyle(FerryTheme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: url.path) {
      decodedImage = nil
      decodeFailed = false
      let loaded = await Task.detached(priority: .userInitiated) {
        Self.loadOrientedImage(at: url)
      }.value
      guard !Task.isCancelled else { return }
      if let loaded {
        decodedImage = loaded
      } else {
        decodeFailed = true
      }
    }
  }

  nonisolated static func loadOrientedImage(at url: URL) -> CGImage? {
    guard
      let source = CGImageSourceCreateWithURL(
        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(source) > 0
    else { return nil }
    // Animated GIF/WebP: let Quick Look handle animation natively.
    if CGImageSourceGetCount(source) > 1 {
      let type = (CGImageSourceGetType(source) as String?)?.lowercased() ?? ""
      if type.contains("gif") { return nil }
    }
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let width = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
    let height = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
    let maxSide = max(width, height)
    let targetMax = maxSide > 0 ? min(maxSide, 8192) : 4096
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: targetMax,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

/// Wraps Apple's `PHLivePhotoView` inside `ZoomPanContainerNSView` so iPhone Live Photos
/// also support smooth scroll-wheel zoom, pinch zoom, and click-drag panning.
struct ZoomableLivePhotoRepresentable: NSViewRepresentable {
  let livePhoto: PHLivePhoto
  let replayToken: Int
  @ObservedObject var zoom: PreviewZoomState

  final class Coordinator {
    let liveView = PHLivePhotoView()
    var lastReplayToken = -1
    var lastPhotoID: ObjectIdentifier?
    var lastZoomRevision = 0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> ZoomPanContainerNSView {
    let view = context.coordinator.liveView
    view.contentMode = .aspectFit
    view.livePhoto = livePhoto
    context.coordinator.lastPhotoID = ObjectIdentifier(livePhoto)
    context.coordinator.lastReplayToken = replayToken
    context.coordinator.lastZoomRevision = zoom.commandRevision

    let container = ZoomPanContainerNSView(hostedView: view)
    let size = livePhoto.size
    container.contentAspectSize =
      size.width > 0 && size.height > 0 ? size : CGSize(width: 4, height: 3)
    container.onScaleChange = { [weak zoom] scale in
      Task { @MainActor in zoom?.syncScale(scale) }
    }
    DispatchQueue.main.async {
      view.startPlayback(with: .full)
    }
    return container
  }

  func updateNSView(_ container: ZoomPanContainerNSView, context: Context) {
    let view = context.coordinator.liveView
    let currentID = ObjectIdentifier(livePhoto)
    if context.coordinator.lastPhotoID != currentID {
      view.livePhoto = livePhoto
      context.coordinator.lastPhotoID = currentID
      let size = livePhoto.size
      container.contentAspectSize =
        size.width > 0 && size.height > 0 ? size : CGSize(width: 4, height: 3)
      container.resetZoom()
      DispatchQueue.main.async {
        view.startPlayback(with: .full)
      }
    }
    if context.coordinator.lastReplayToken != replayToken {
      context.coordinator.lastReplayToken = replayToken
      view.stopPlayback()
      view.startPlayback(with: .full)
    }
    if context.coordinator.lastZoomRevision != zoom.commandRevision {
      context.coordinator.lastZoomRevision = zoom.commandRevision
      if let command = zoom.pendingCommand {
        container.applyCommand(command)
      }
    }
  }

  static func dismantleNSView(_ container: ZoomPanContainerNSView, coordinator: Coordinator) {
    coordinator.liveView.stopPlayback()
    coordinator.liveView.livePhoto = nil
  }
}

/// Floating monochrome zoom bar shown in the bottom-right corner of zoomable preview stages.
struct PreviewZoomControls: View {
  @ObservedObject var zoom: PreviewZoomState

  var body: some View {
    HStack(spacing: 2) {
      zoomIconButton(symbol: "minus", label: L10n.text("缩小"), enabled: zoom.canZoomOut) {
        zoom.zoomOut()
      }
      Button {
        zoom.reset()
      } label: {
        Text(zoom.zoomPercentText)
          .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
          .foregroundStyle(FerryTheme.inkStrong)
          .frame(minWidth: 44, minHeight: 24)
      }
      .buttonStyle(.plain)
      .help(L10n.text("重置为适合窗口（0）"))
      zoomIconButton(symbol: "plus", label: L10n.text("放大"), enabled: zoom.canZoomIn) {
        zoom.zoomIn()
      }
      if !zoom.isDefaultZoom {
        Rectangle().fill(FerryTheme.border).frame(width: 1, height: 14)
          .padding(.horizontal, 3)
        Button {
          zoom.reset()
        } label: {
          Text(L10n.text("适合窗口"))
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(FerryTheme.inkSecondary)
            .padding(.horizontal, 7)
            .frame(height: 24)
        }
        .buttonStyle(.plain)
        .help(L10n.text("重置为适合窗口（0）"))
      }
    }
    .padding(.horizontal, 5)
    .padding(.vertical, 3)
    .background(FerryTheme.surface.opacity(0.94), in: Capsule())
    .overlay {
      Capsule().strokeBorder(FerryTheme.border, lineWidth: 1)
    }
    .shadow(color: FerryTheme.shadowPanel, radius: 10, y: 3)
  }

  private func zoomIconButton(
    symbol: String, label: String, enabled: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(enabled ? FerryTheme.ink : FerryTheme.mutedSoft)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .help(label)
    .accessibilityLabel(label)
  }
}

/// Scoped keyboard handler active while a lightbox overlay is presented:
/// Esc / Space dismisses, while + / - / 0 optionally control image zoom.
struct LightboxKeyCapture: NSViewRepresentable {
  let onDismiss: () -> Void
  var dismissOnSpace: Bool = true
  var onZoomIn: (() -> Void)? = nil
  var onZoomOut: (() -> Void)? = nil
  var onZoomReset: (() -> Void)? = nil

  func makeNSView(context: Context) -> KeyView {
    let view = KeyView()
    view.onDismiss = onDismiss
    view.dismissOnSpace = dismissOnSpace
    view.onZoomIn = onZoomIn
    view.onZoomOut = onZoomOut
    view.onZoomReset = onZoomReset
    return view
  }

  func updateNSView(_ view: KeyView, context: Context) {
    view.onDismiss = onDismiss
    view.dismissOnSpace = dismissOnSpace
    view.onZoomIn = onZoomIn
    view.onZoomOut = onZoomOut
    view.onZoomReset = onZoomReset
  }

  final class KeyView: NSView {
    var onDismiss: (() -> Void)?
    var dismissOnSpace = true
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onZoomReset: (() -> Void)?
    private var monitor: Any?

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, event.window === window, window?.attachedSheet == nil, !event.isARepeat
        else { return event }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Esc (keyCode 53) always closes; bare Space closes non-video lightboxes cleanly.
        if event.keyCode == 53 && mods.isEmpty {
          onDismiss?()
          return nil
        }
        if dismissOnSpace && event.charactersIgnoringModifiers == " " && mods.isEmpty {
          onDismiss?()
          return nil
        }
        let char = event.charactersIgnoringModifiers ?? ""
        let zoomModsOK = mods.isEmpty || mods == [.command] || mods == [.shift] || mods == [.command, .shift]
        if zoomModsOK {
          if char == "+" || char == "=", let onZoomIn {
            onZoomIn()
            return nil
          }
          if char == "-", let onZoomOut {
            onZoomOut()
            return nil
          }
          if char == "0", let onZoomReset {
            onZoomReset()
            return nil
          }
        }
        return event
      }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
  }
}

/// Full-window translucent lightbox overlay replacing rigid macOS `.sheet` modals for media
/// previews: clicking anywhere on the dimmed backdrop outside the card dismisses immediately.
struct FerryLightboxOverlay<Item: Identifiable, LightboxContent: View>: ViewModifier {
  @Binding var item: Item?
  let onDismiss: () -> Void
  @ViewBuilder let lightboxContent: (Item) -> LightboxContent
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  func body(content: Content) -> some View {
    ZStack {
      content
      if let active = item {
        ZStack {
          // Click anywhere outside the preview card to dismiss.
          Color.black.opacity(colorScheme == .dark ? 0.64 : 0.44)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L10n.text("关闭预览"))

          lightboxContent(active)
            .frame(maxWidth: 980, maxHeight: 740)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
                .allowsHitTesting(false)
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.55 : 0.28), radius: 34, y: 12)
            .padding(28)
        }
        .zIndex(30)
        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.98)))
      }
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: item?.id)
  }

  private func dismiss() {
    item = nil
    onDismiss()
  }
}

extension View {
  func ferryLightbox<Item: Identifiable, LightboxContent: View>(
    item: Binding<Item?>,
    onDismiss: @escaping () -> Void = {},
    @ViewBuilder content: @escaping (Item) -> LightboxContent
  ) -> some View {
    modifier(FerryLightboxOverlay(item: item, onDismiss: onDismiss, lightboxContent: content))
  }
}
