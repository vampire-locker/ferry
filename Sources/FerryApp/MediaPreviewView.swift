import AVKit
import AppKit
import FerryCore
import Photos
import PhotosUI
import QuickLookUI
import SwiftUI

struct MediaPreviewPresentation: ViewModifier {
  @ObservedObject var media: MediaController
  func body(content: Content) -> some View {
    content.ferryLightbox(
      item: $media.previewEntry,
      onDismiss: { media.closePreview() }
    ) { entry in
      MediaPreviewView(media: media, entry: entry)
    }
  }
}

private enum DynamicPhotoDisplayMode: Hashable {
  case dynamic
  case still
}

struct MediaPreviewView: View {
  @ObservedObject var media: MediaController
  let entry: RemoteEntry
  @State private var dynamicMode: DynamicPhotoDisplayMode = .dynamic
  @State private var liveReplayToken = 0
  @StateObject private var zoom = PreviewZoomState()

  private var isLivePhotoPreview: Bool {
    media.previewURL != nil && media.previewCompanionURL != nil
  }

  private var isMotionPhotoPreview: Bool {
    media.previewURL != nil && media.previewMotionVideoURL != nil
  }

  private var isZoomableActive: Bool {
    guard media.previewURL != nil else { return false }
    if isLivePhotoPreview { return true }
    if isMotionPhotoPreview { return dynamicMode == .still }
    return entry.isImage
  }

  private var isVideoPlaybackActive: Bool {
    guard media.previewURL != nil else { return false }
    if isMotionPhotoPreview && dynamicMode == .dynamic { return true }
    return entry.isVideo || entry.isAudio
  }

  private var footerCaption: String {
    if isLivePhotoPreview {
      return L10n.text("临时预览 · iPhone 实况照片（原图 + 伴生视频）· 手机文件只读")
    }
    if let info = media.previewMotionInfo, isMotionPhotoPreview {
      return L10n.text("临时预览 · Android 动态照片（内嵌 \(Display.bytes(info.videoLength)) 视频）· 导出原样保留动态数据")
    }
    return L10n.text("临时预览 · 手机文件只读 · 无法预览的格式可下载后打开")
  }

  var body: some View {
    VStack(spacing: 0) {
      // Sculpted monochrome studio header
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(
              isLivePhotoPreview || isMotionPhotoPreview
                ? FerryTheme.brandSoft : FerryTheme.surfaceSubtle
            )
            .frame(width: 32, height: 32)
            .overlay {
              RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                  isLivePhotoPreview || isMotionPhotoPreview
                    ? FerryTheme.brand.opacity(0.25) : FerryTheme.border,
                  lineWidth: 1)
            }
          Image(systemName: isLivePhotoPreview || isMotionPhotoPreview ? "livephoto" : entry.symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(
              isLivePhotoPreview || isMotionPhotoPreview ? FerryTheme.brand : FerryTheme.ink)
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            Text(entry.name)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
              .lineLimit(1).truncationMode(.middle)
            if isLivePhotoPreview {
              dynamicBadge(L10n.text("实况照片"))
            } else if isMotionPhotoPreview {
              dynamicBadge(L10n.text("动态照片"))
            }
          }
          if !entry.sizeDescription.isEmpty {
            Text(entry.sizeDescription)
              .font(.system(size: 11.5))
              .foregroundStyle(FerryTheme.muted)
              .monospacedDigit()
          }
        }

        Spacer(minLength: 8)

        if isLivePhotoPreview || isMotionPhotoPreview {
          FerrySegmentedControl(
            options: [
              FerrySegmentedOption(
                value: DynamicPhotoDisplayMode.dynamic, title: L10n.text("动态"), symbol: "livephoto"
              ),
              FerrySegmentedOption(
                value: DynamicPhotoDisplayMode.still, title: L10n.text("静态"), symbol: "photo"),
            ],
            selection: $dynamicMode
          )
          if isLivePhotoPreview && dynamicMode == .dynamic {
            Button {
              liveReplayToken += 1
            } label: {
              HStack(spacing: 5) {
                Image(systemName: "arrow.counterclockwise")
                  .font(.system(size: 11.5, weight: .medium))
                Text(L10n.text("重播"))
              }
            }
            .buttonStyle(FerrySecondaryButtonStyle(compact: true))
          }
        }

        Button {
          media.closePreview()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "xmark")
              .font(.system(size: 11, weight: .semibold))
            Text(L10n.text("关闭"))
          }
        }
        .buttonStyle(FerrySecondaryButtonStyle(compact: true))
        .keyboardShortcut(.cancelAction)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 13)
      .background(FerryTheme.surface)

      Rectangle().fill(FerryTheme.border).frame(height: 1)

      // Gallery stage backdrop
      ZStack {
        FerryTheme.previewStageBackground
        Group {
          if let url = media.previewURL {
            if let companionURL = media.previewCompanionURL {
              if dynamicMode == .dynamic {
                LivePhotoPreviewContent(
                  imageURL: url, videoURL: companionURL, replayToken: liveReplayToken, zoom: zoom)
              } else {
                ZoomableImageView(url: url, zoom: zoom)
              }
            } else if let motionVideoURL = media.previewMotionVideoURL {
              if dynamicMode == .dynamic {
                PlaybackPreview(url: motionVideoURL, isVideo: true)
              } else {
                ZoomableImageView(url: url, zoom: zoom)
              }
            } else if entry.isVideo || entry.isAudio {
              PlaybackPreview(url: url, isVideo: entry.isVideo)
            } else if entry.isPlainText {
              FileTextPreview(url: url)
                .background(FerryTheme.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                  RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(FerryTheme.border, lineWidth: 1)
                }
            } else if entry.isImage {
              ZoomableImageView(url: url, zoom: zoom)
            } else {
              NativeMediaPreview(url: url)
            }
          } else if let error = media.previewError {
            VStack(spacing: 14) {
              FerryEmblem(symbol: "exclamationmark.triangle", compact: false)
              Text(L10n.text("无法预览"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text(error)
                .font(.system(size: 12.5))
                .foregroundStyle(FerryTheme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
              if entry.isPreviewable {
                Button(L10n.text("重试")) { media.openPreview(entry) }
                  .buttonStyle(FerrySecondaryButtonStyle(compact: true))
              }
            }
            .padding(28)
            .background(
              FerryTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
            }
          } else {
            VStack(spacing: 14) {
              ProgressView(
                value: Display.progress(bytes: media.previewBytes, total: media.previewTotal)
              )
              .frame(width: 280)
              Text(L10n.text("正在读取预览文件…"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text("\(Display.bytes(media.previewBytes)) / \(Display.bytes(media.previewTotal))")
                .font(.system(size: 12.5)).monospacedDigit().foregroundStyle(FerryTheme.muted)
              Text(L10n.text("文件读取完成后即可预览，较大的文件需要等待。"))
                .font(.system(size: 12)).foregroundStyle(FerryTheme.mutedSoft)
              Button(L10n.text("取消")) { media.closePreview() }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true))
                .padding(.top, 2)
            }
            .padding(28)
            .background(
              FerryTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FerryTheme.border, lineWidth: 1)
            }
            .shadow(color: FerryTheme.shadowPanel, radius: 12, y: 4)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(18)

        if isZoomableActive {
          VStack {
            Spacer()
            HStack {
              Spacer()
              PreviewZoomControls(zoom: zoom)
            }
          }
          .padding(18)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

      // Refined status footer
      HStack(spacing: 8) {
        Image(systemName: "lock.shield")
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.brand)
        Text(footerCaption)
          .font(.system(size: 11.5))
          .foregroundStyle(FerryTheme.muted)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 12)
        if isZoomableActive {
          Text(L10n.text("滚轮缩放 · 拖动平移"))
            .font(.system(size: 11))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        FerryKeycapHint(key: "Esc", label: L10n.text("点击外部或关闭"))
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 10)
      .background(FerryTheme.surface)
    }
    .background(FerryTheme.surface)
    .background(
      LightboxKeyCapture(
        onDismiss: { media.closePreview() },
        dismissOnSpace: !isVideoPlaybackActive,
        onZoomIn: isZoomableActive ? { zoom.zoomIn() } : nil,
        onZoomOut: isZoomableActive ? { zoom.zoomOut() } : nil,
        onZoomReset: isZoomableActive ? { zoom.reset() } : nil)
    )
    .frame(minWidth: 640, idealWidth: 900, minHeight: 460, idealHeight: 660)
    .onChange(of: entry.id) { _, _ in
      dynamicMode = .dynamic
      liveReplayToken = 0
      zoom.reset()
    }
    .onChange(of: dynamicMode) { _, _ in
      zoom.reset()
    }
  }

  private func dynamicBadge(_ title: String) -> some View {
    HStack(spacing: 3.5) {
      Image(systemName: "livephoto")
        .font(.system(size: 10, weight: .semibold))
      Text(title)
        .font(.system(size: 10.5, weight: .semibold))
    }
    .foregroundStyle(FerryTheme.brand)
    .padding(.horizontal, 7).padding(.vertical, 2.5)
    .background(FerryTheme.brandSoft, in: Capsule())
    .overlay {
      Capsule().strokeBorder(FerryTheme.brand.opacity(0.22), lineWidth: 1)
    }
  }
}

/// Renders an Apple Live Photo pair (.HEIC/.JPG + .MOV) natively via `PHLivePhotoView`.
/// Falls back cleanly to `PlaybackPreview` on the companion video if `PHLivePhoto`
/// rejects the file pair (e.g. edited/stripped metadata).
private struct LivePhotoPreviewContent: View {
  let imageURL: URL
  let videoURL: URL
  let replayToken: Int
  @ObservedObject var zoom: PreviewZoomState
  @State private var livePhoto: PHLivePhoto?
  @State private var failedToAssemble = false

  var body: some View {
    Group {
      if let livePhoto {
        ZoomableLivePhotoRepresentable(livePhoto: livePhoto, replayToken: replayToken, zoom: zoom)
      } else if failedToAssemble {
        PlaybackPreview(url: videoURL, isVideo: true)
      } else {
        VStack(spacing: 12) {
          ProgressView().controlSize(.small)
          Text(L10n.text("正在加载实况照片…"))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .task(id: "\(imageURL.path)|\(videoURL.path)") {
      livePhoto = nil
      failedToAssemble = false
      let assembled = await loadLivePhoto(imageURL: imageURL, videoURL: videoURL)
      if let assembled {
        livePhoto = assembled
      } else {
        failedToAssemble = true
      }
    }
  }

  private func loadLivePhoto(imageURL: URL, videoURL: URL) async -> PHLivePhoto? {
    await withCheckedContinuation { continuation in
      let placeholder = NSImage(contentsOf: imageURL)
      var resumed = false
      PHLivePhoto.request(
        withResourceFileURLs: [imageURL, videoURL],
        placeholderImage: placeholder,
        targetSize: .zero,
        contentMode: .aspectFit
      ) { photo, info in
        let isDegraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
        if isDegraded { return }
        guard !resumed else { return }
        resumed = true
        continuation.resume(returning: photo)
      }
    }
  }
}

@MainActor
private final class FilePlayback: ObservableObject {
  let player: AVPlayer
  @Published var error: String?
  private var observation: NSKeyValueObservation?

  init(url: URL, isVideo: Bool) {
    let item = AVPlayerItem(url: url)
    player = AVPlayer(playerItem: item)
    observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      if item.status == .failed {
        Task { @MainActor [weak self] in
          self?.error =
            isVideo
            ? L10n.text("macOS 无法播放此视频的格式或编码，可下载后使用其他播放器打开。")
            : L10n.text("macOS 无法播放此音频的格式或编码，可下载后使用其他播放器打开。")
        }
      }
    }
  }
}

struct PlaybackPreview: View {
  @StateObject private var playback: FilePlayback
  let isVideo: Bool
  init(url: URL, isVideo: Bool) {
    self.isVideo = isVideo
    _playback = StateObject(wrappedValue: FilePlayback(url: url, isVideo: isVideo))
  }

  var body: some View {
    Group {
      if let error = playback.error {
        ContentUnavailableView(
          isVideo ? L10n.text("无法播放此视频") : L10n.text("无法播放此音频"),
          systemImage: isVideo ? "film" : "music.note", description: Text(error))
      } else if !isVideo {
        VStack(spacing: 16) {
          Spacer()
          Image(systemName: "music.note").font(.system(size: 64)).foregroundStyle(.secondary)
          Text(L10n.text("音频预览")).font(.headline)
          Spacer()
          NativeFilePlayer(player: playback.player, isVideo: false).frame(height: 100)
        }
      } else {
        NativeFilePlayer(player: playback.player, isVideo: true)
      }
    }
    .onAppear { playback.player.play() }
    .onDisappear {
      playback.player.pause()
      playback.player.replaceCurrentItem(with: nil)
    }
  }
}

private struct NativeFilePlayer: NSViewRepresentable {
  let player: AVPlayer
  let isVideo: Bool
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.showsFullScreenToggleButton = isVideo
    view.player = player
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {
    view.showsFullScreenToggleButton = isVideo
    view.player = player
  }
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
    view.player?.pause()
    view.player = nil
  }
}

struct NativeMediaPreview: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> QLPreviewView {
    let view = QLPreviewView(frame: .zero, style: .normal)!
    view.shouldCloseWithWindow = false
    view.autostarts = true
    view.previewItem = url as NSURL
    return view
  }
  func updateNSView(_ view: QLPreviewView, context: Context) {
    if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
  }
  static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

/// Scoped to the browser window. Space in a text editor (including search) must
/// remain text input; Table's native mouse selection and primaryAction stay intact.
struct PreviewKeyboardCapture: NSViewRepresentable {
  let action: () -> Bool
  func makeNSView(context: Context) -> SpaceKeyView {
    let view = SpaceKeyView()
    view.action = action
    return view
  }
  func updateNSView(_ view: SpaceKeyView, context: Context) { view.action = action }

  final class SpaceKeyView: NSView {
    var action: (() -> Bool)?
    private var monitor: Any?
    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, event.window === window, window?.attachedSheet == nil,
          event.charactersIgnoringModifiers == " ", !event.isARepeat,
          event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
          !(window?.firstResponder is NSTextView), !(window?.firstResponder is NSTextField)
        else { return event }
        return action?() == true ? nil : event
      }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
  }
}
