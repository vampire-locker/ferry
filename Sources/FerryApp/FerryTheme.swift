import AppKit
import FerryCore
import SwiftUI

let ferryAccent = Color(red: 0.05, green: 0.48, blue: 0.43)

/// Monochrome Zinc Studio design tokens driven solely by AppKit effectiveAppearance.
/// Brand teal is reserved strictly for logo marks, positive status dots, and the sailing progress bar.
enum FerryTheme {
  private static func dynamic(light: NSColor, dark: NSColor) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      })
  }

  private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
  }

  // Brand accent (sparingly used: app mark, healthy status dots, sailing bar)
  static let brand = dynamic(light: rgb(16, 148, 117), dark: rgb(52, 211, 153))
  static let brandTop = dynamic(light: rgb(39, 184, 159), dark: rgb(45, 200, 173))
  static let brandBottom = dynamic(light: rgb(8, 120, 112), dark: rgb(13, 138, 126))
  static let brandSoft = dynamic(light: rgb(236, 253, 245), dark: rgb(16, 50, 39))

  // Neutral studio canvas & surfaces (matches APKDev Zinc scale)
  static let canvasBackground = dynamic(light: rgb(251, 251, 251), dark: rgb(17, 17, 19))
  static let sidebarBackground = dynamic(light: rgb(244, 244, 245), dark: rgb(23, 23, 26))
  static let surface = dynamic(light: rgb(255, 255, 255), dark: rgb(26, 26, 29))
  static let surfaceSubtle = dynamic(light: rgb(245, 245, 246), dark: rgb(32, 32, 36))
  static let surfaceSoft = dynamic(light: rgb(248, 248, 249), dark: rgb(22, 22, 25))
  static let codeBackground = dynamic(light: rgb(250, 250, 250), dark: rgb(20, 20, 23))
  static let previewStageBackground = dynamic(light: rgb(241, 241, 244), dark: rgb(12, 12, 14))

  // Navigation & segmented controls
  static let navHover = dynamic(light: rgb(234, 234, 238), dark: rgb(33, 33, 38))
  static let navActiveBackground = dynamic(light: rgb(229, 229, 233), dark: rgb(42, 42, 48))
  static let navActiveInk = dynamic(light: rgb(17, 17, 20), dark: rgb(247, 247, 249))
  static let navIcon = dynamic(light: rgb(99, 99, 108), dark: rgb(142, 142, 152))

  static let segTrack = dynamic(light: rgb(237, 237, 240), dark: rgb(21, 21, 24))
  static let segActiveBackground = dynamic(light: rgb(255, 255, 255), dark: rgb(41, 41, 47))

  // Ink hierarchy
  static let inkStrong = dynamic(light: rgb(14, 14, 17), dark: rgb(247, 247, 249))
  static let ink = dynamic(light: rgb(23, 23, 26), dark: rgb(236, 236, 239))
  static let inkSecondary = dynamic(light: rgb(63, 63, 70), dark: rgb(196, 196, 204))
  static let muted = dynamic(light: rgb(113, 113, 122), dark: rgb(138, 138, 148))
  static let mutedSoft = dynamic(light: rgb(142, 142, 150), dark: rgb(108, 108, 117))

  // Primary & secondary button tokens (high-contrast monochrome)
  static let primaryBackground = dynamic(light: rgb(24, 24, 27), dark: rgb(243, 243, 245))
  static let primaryHover = dynamic(light: rgb(44, 44, 49), dark: rgb(255, 255, 255))
  static let primaryInk = dynamic(light: rgb(255, 255, 255), dark: rgb(17, 17, 19))
  static let primaryDisabledBackground = dynamic(light: rgb(228, 228, 232), dark: rgb(46, 46, 52))
  static let primaryDisabledInk = dynamic(light: rgb(146, 146, 155), dark: rgb(124, 124, 134))

  static let switchOffTrack = dynamic(light: rgb(224, 224, 230), dark: rgb(46, 46, 53))
  static let switchOffThumb = dynamic(light: rgb(255, 255, 255), dark: rgb(184, 184, 194))

  static let secondaryBackground = dynamic(light: rgb(255, 255, 255), dark: rgb(35, 35, 40))
  static let secondaryHover = dynamic(light: rgb(244, 244, 246), dark: rgb(44, 44, 50))
  static let secondaryBorder = dynamic(light: rgb(224, 224, 228), dark: rgb(50, 50, 57))
  static let secondaryInk = dynamic(light: rgb(39, 39, 42), dark: rgb(228, 228, 234))

  static let dangerBackground = dynamic(light: rgb(220, 60, 48), dark: rgb(217, 68, 54))
  static let dangerInk = Color.white

  // Lines & shadows
  static let border = dynamic(light: rgb(233, 233, 236), dark: rgb(38, 38, 43))
  static let subtleBorder = dynamic(light: rgb(240, 240, 242), dark: rgb(33, 33, 38))
  static let strongBorder = dynamic(light: rgb(201, 201, 207), dark: rgb(67, 67, 76))
  static let focusBorder = dynamic(light: rgb(24, 24, 27, 0.78), dark: rgb(232, 232, 240, 0.68))
  static let selectedSurface = dynamic(light: rgb(255, 255, 255), dark: rgb(36, 36, 42))
  static let shadowTiny = dynamic(light: rgb(0, 0, 0, 0.03), dark: rgb(0, 0, 0, 0.25))
  static let shadowPanel = dynamic(light: rgb(0, 0, 0, 0.045), dark: rgb(0, 0, 0, 0.36))

  // Semantic accents (restrained Studio palette harmonizing with monochrome Zinc)
  static let warningBackground = dynamic(light: rgb(255, 247, 237), dark: rgb(44, 28, 16))
  static let warningBorder = dynamic(
    light: rgb(234, 88, 12, 0.22), dark: rgb(251, 146, 60, 0.28))
  static let warningInk = dynamic(light: rgb(180, 83, 9), dark: rgb(245, 179, 102))

  static let categoryImage = dynamic(light: rgb(20, 148, 120), dark: rgb(62, 198, 158))
  static let categoryVideo = dynamic(light: rgb(88, 118, 168), dark: rgb(125, 158, 212))
  static let categoryFolder = dynamic(light: rgb(194, 134, 62), dark: rgb(224, 169, 98))
  static let categoryOther = dynamic(light: rgb(138, 138, 148), dark: rgb(148, 148, 160))

  static let statusConnected = dynamic(light: rgb(16, 148, 117), dark: rgb(52, 211, 153))
  static let statusDemo = dynamic(light: rgb(217, 119, 6), dark: rgb(245, 158, 11))
  static let statusConnecting = dynamic(light: rgb(59, 130, 246), dark: rgb(96, 165, 250))
  static let statusDisconnected = dynamic(light: rgb(161, 161, 170), dark: rgb(94, 94, 104))

  // Compatibility aliases
  static let accent = focusBorder
  static let accentSoft = navActiveBackground
  static let accentBorder = strongBorder

  static let cardRadius: CGFloat = 15
  static let controlRadius: CGFloat = 9
}

/// Crisp brand mark with subtle gradient (the sole chromatic anchor in the chrome).
struct FerryBrandMark: View {
  var size: CGFloat = 30

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        .fill(
          LinearGradient(
            colors: [FerryTheme.brandTop, FerryTheme.brandBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.14), radius: 4, y: 1.5)
      Image(systemName: "sailboat.fill")
        .font(.system(size: size * 0.52, weight: .semibold))
        .foregroundStyle(.white)
    }
  }
}

/// Sculpted square icon badge matching APKDev's DropArt emblem.
struct FerryEmblem: View {
  let symbol: String
  var compact: Bool = false

  private var boxSize: CGFloat { compact ? 42 : 56 }
  private var radius: CGFloat { compact ? 11 : 15 }
  private var iconSize: CGFloat { compact ? 18 : 24 }

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(
          LinearGradient(
            colors: [FerryTheme.surface, FerryTheme.surfaceSubtle],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .frame(width: boxSize, height: boxSize)
        .overlay {
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(FerryTheme.border, lineWidth: 1)
        }
        .shadow(color: FerryTheme.shadowTiny, radius: 3, y: 1.5)
      Image(systemName: symbol)
        .font(.system(size: iconSize, weight: .regular))
        .foregroundStyle(FerryTheme.ink)
    }
  }
}

struct FerryPrimaryButtonStyle: ButtonStyle {
  var compact: Bool = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .medium))
      .foregroundStyle(isEnabled ? FerryTheme.primaryInk : FerryTheme.primaryDisabledInk)
      .padding(.horizontal, compact ? 14 : 18)
      .frame(height: compact ? 32 : 36)
      .background(
        isEnabled
          ? (configuration.isPressed ? FerryTheme.primaryHover : FerryTheme.primaryBackground)
          : FerryTheme.primaryDisabledBackground,
        in: RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
      )
      .shadow(color: isEnabled ? FerryTheme.shadowTiny : .clear, radius: 3, y: 1)
      .scaleEffect(isEnabled && configuration.isPressed ? 0.99 : 1)
  }
}

struct FerryInlinePillButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 11.5, weight: .medium))
      .foregroundStyle(isEnabled ? FerryTheme.inkSecondary : FerryTheme.mutedSoft)
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(
        configuration.isPressed ? FerryTheme.navHover : FerryTheme.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(FerryTheme.border, lineWidth: 1)
      }
      .opacity(isEnabled ? 1 : 0.52)
  }
}

struct FerrySecondaryButtonStyle: ButtonStyle {
  var compact: Bool = false
  var fullWidth: Bool = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: compact ? 12.5 : 13, weight: .medium))
      .foregroundStyle(FerryTheme.secondaryInk)
      .padding(.horizontal, compact ? 10 : 14)
      .frame(maxWidth: fullWidth ? .infinity : nil)
      .frame(height: compact ? 30 : 34)
      .background(
        configuration.isPressed ? FerryTheme.secondaryHover : FerryTheme.secondaryBackground,
        in: RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
          .strokeBorder(FerryTheme.secondaryBorder, lineWidth: 1)
      }
      .shadow(color: FerryTheme.shadowTiny, radius: 2, y: 1)
      .opacity(isEnabled ? 1 : 0.45)
  }
}

struct FerryDangerButtonStyle: ButtonStyle {
  var compact: Bool = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .medium))
      .foregroundStyle(FerryTheme.dangerInk)
      .padding(.horizontal, compact ? 14 : 16)
      .frame(height: compact ? 32 : 36)
      .background(
        FerryTheme.dangerBackground.opacity(configuration.isPressed ? 0.88 : 1),
        in: RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
      )
      .opacity(isEnabled ? 1 : 0.42)
  }
}

struct FerrySegmentedOption<Value: Hashable>: Identifiable {
  let value: Value
  let title: String
  var symbol: String? = nil
  var id: Value { value }
}

/// Monochrome Zinc segmented control matching SettingsView tabs instead of macOS system blue.
struct FerrySegmentedControl<Value: Hashable>: View {
  let options: [FerrySegmentedOption<Value>]
  @Binding var selection: Value
  var accessibilityLabel: String = ""
  var disabled: Bool = false
  var compact: Bool = true

  var body: some View {
    HStack(spacing: 2) {
      ForEach(options) { option in
        let active = selection == option.value
        Button {
          selection = option.value
        } label: {
          HStack(spacing: 5) {
            if let symbol = option.symbol {
              Image(systemName: symbol)
                .font(.system(size: compact ? 11.5 : 12.5, weight: active ? .semibold : .regular))
            }
            Text(option.title)
              .font(.system(size: compact ? 12 : 12.5, weight: active ? .semibold : .medium))
              .lineLimit(1)
          }
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.muted)
          .padding(.horizontal, compact ? 10 : 12)
          .frame(height: compact ? 24 : 28)
          .background(
            active ? FerryTheme.segActiveBackground : .clear,
            in: RoundedRectangle(cornerRadius: compact ? 6.5 : 7, style: .continuous)
          )
          .shadow(color: active ? FerryTheme.shadowTiny : .clear, radius: 2, y: 1)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
    .padding(3)
    .background(FerryTheme.segTrack, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
        .allowsHitTesting(false)
    }
    .opacity(disabled ? 0.52 : 1)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(accessibilityLabel)
  }
}

/// Subtle monospaced keycap hint (e.g. Esc) for modal footers.
struct FerryKeycapHint: View {
  let key: String
  let label: String

  var body: some View {
    HStack(spacing: 5) {
      Text(key)
        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        .foregroundStyle(FerryTheme.inkSecondary)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background(
          FerryTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(FerryTheme.border, lineWidth: 1)
        }
      Text(label)
        .font(.system(size: 11))
        .foregroundStyle(FerryTheme.mutedSoft)
    }
  }
}

/// Compact icon-only crisp checkbox for table rows and tight cells.
struct FerryCheckmarkBox: View {
  let isOn: Bool
  let accessibilityLabel: String
  var disabled: Bool = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
          .fill(isOn ? FerryTheme.primaryBackground : FerryTheme.secondaryBackground)
          .frame(width: 15, height: 15)
          .overlay {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
              .strokeBorder(
                isOn ? FerryTheme.primaryBackground : FerryTheme.strongBorder,
                lineWidth: 1.15
              )
          }
        if isOn {
          Image(systemName: "checkmark")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(FerryTheme.primaryInk)
        }
      }
      .frame(width: 22, height: 22)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityValue(isOn ? "on" : "off")
  }
}

/// Crisp custom checkbox that stays high-contrast in both Light and Dark modes on macOS 14–26.
struct FerryCheckbox: View {
  let title: String
  @Binding var isOn: Bool
  var disabled: Bool = false

  var body: some View {
    Button {
      guard !disabled else { return }
      isOn.toggle()
    } label: {
      HStack(spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isOn ? FerryTheme.primaryBackground : FerryTheme.secondaryBackground)
            .frame(width: 16, height: 16)
            .overlay {
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                  isOn ? FerryTheme.primaryBackground : FerryTheme.strongBorder,
                  lineWidth: 1.2
                )
            }
          if isOn {
            Image(systemName: "checkmark")
              .font(.system(size: 10, weight: .bold))
              .foregroundStyle(FerryTheme.primaryInk)
          }
        }
        Text(title)
          .font(.system(size: 13))
          .foregroundStyle(FerryTheme.ink)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.48 : 1)
    .accessibilityAddTraits(.isButton)
    .accessibilityValue(isOn ? "on" : "off")
  }
}

/// Clean settings toggle row with crisp custom switch.
struct FerrySwitchRow: View {
  let title: String
  let subtitle: String?
  @Binding var isOn: Bool
  var disabled: Bool = false

  init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>, disabled: Bool = false) {
    self.title = title
    self.subtitle = subtitle
    self._isOn = isOn
    self.disabled = disabled
  }

  var body: some View {
    HStack(alignment: .center, spacing: 16) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(FerryTheme.inkStrong)
        if let subtitle {
          Text(subtitle)
            .font(.system(size: 12))
            .foregroundStyle(FerryTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 8)
      Button {
        guard !disabled else { return }
        isOn.toggle()
      } label: {
        ZStack(alignment: isOn ? .trailing : .leading) {
          Capsule()
            .fill(isOn ? FerryTheme.primaryBackground : FerryTheme.switchOffTrack)
            .frame(width: 38, height: 22)
            .overlay {
              Capsule()
                .strokeBorder(
                  isOn ? FerryTheme.primaryBackground : FerryTheme.strongBorder.opacity(0.65),
                  lineWidth: 1
                )
            }
          Circle()
            .fill(isOn ? FerryTheme.primaryInk : FerryTheme.switchOffThumb)
            .frame(width: 16, height: 16)
            .shadow(color: Color.black.opacity(0.18), radius: 1.5, y: 0.5)
            .padding(3)
        }
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .opacity(disabled ? 0.45 : 1)
      .accessibilityLabel(title)
      .accessibilityValue(isOn ? "on" : "off")
    }
  }
}

struct FerryCard<Content: View>: View {
  var padding: CGFloat = 20
  var highlighted: Bool = false
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        FerryTheme.surface,
        in: RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
          .strokeBorder(
            highlighted ? FerryTheme.strongBorder : FerryTheme.border,
            lineWidth: highlighted ? 1.15 : 1
          )
          .allowsHitTesting(false)
      }
      .shadow(color: FerryTheme.shadowTiny, radius: 2, y: 1)
      .shadow(color: FerryTheme.shadowPanel, radius: 12, y: 4)
  }
}

struct FerryNoticeBanner: View {
  let message: String
  var symbol: String = "exclamationmark.circle"
  var dismiss: (() -> Void)? = nil

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: symbol)
        .foregroundStyle(FerryTheme.warningInk)
        .padding(.top, 1)
      Text(message)
        .font(.system(size: 12.5))
        .foregroundStyle(FerryTheme.ink)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if let dismiss {
        Button(action: dismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FerryTheme.muted)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .background(FerryTheme.warningBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(FerryTheme.warningBorder, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }
}

struct FerryStatusDot: View {
  let color: Color
  var size: CGFloat = 6.5

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: size, height: size)
  }
}

/// Transparent drag-strip that enables dragging the hidden-titlebar window from its top edge.
struct WindowDragStrip: NSViewRepresentable {
  func makeNSView(context: Context) -> DragView { DragView() }
  func updateNSView(_ view: DragView, context: Context) {}

  final class DragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
      window?.performDrag(with: event)
    }
  }
}

/// Compact `?` help icon that presents a non-activating explanatory popover immediately on hover.
struct FerryHoverHelpIcon: NSViewRepresentable {
  let title: String
  let message: String

  func makeNSView(context: Context) -> HoverHelpView {
    let view = HoverHelpView()
    view.update(title: title, message: message)
    return view
  }

  func updateNSView(_ view: HoverHelpView, context: Context) {
    view.update(title: title, message: message)
  }

  final class HoverHelpView: NSView {
    private let iconView = NSImageView()
    private var popover: NSPopover?
    private var trackingArea: NSTrackingArea?
    private var helpTitle = ""
    private var helpMessage = ""
    private var hovered = false

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      wantsLayer = true
      let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
      iconView.image = NSImage(
        systemSymbolName: "questionmark.circle", accessibilityDescription: nil)?
        .withSymbolConfiguration(config)
      iconView.contentTintColor = .secondaryLabelColor
      iconView.translatesAutoresizingMaskIntoConstraints = false
      addSubview(iconView)
      NSLayoutConstraint.activate([
        iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
        iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
      ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }

    func update(title: String, message: String) {
      let changed = helpTitle != title || helpMessage != message
      helpTitle = title
      helpMessage = message
      setAccessibilityRole(.helpTag)
      setAccessibilityLabel(title)
      setAccessibilityHelp(message)
      if changed, let popover, popover.isShown {
        popover.contentViewController = makeContentController()
      }
    }

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let trackingArea { removeTrackingArea(trackingArea) }
      let area = NSTrackingArea(
        rect: .zero,
        options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
        owner: self,
        userInfo: nil)
      addTrackingArea(area)
      trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
      hovered = true
      iconView.contentTintColor = .labelColor
      showPopover()
    }

    override func mouseExited(with event: NSEvent) {
      hovered = false
      iconView.contentTintColor = .secondaryLabelColor
      closePopover()
    }

    override func mouseDown(with event: NSEvent) {
      if popover?.isShown == true {
        closePopover()
      } else {
        showPopover()
      }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      if newWindow == nil {
        hovered = false
        iconView.contentTintColor = .secondaryLabelColor
        closePopover()
      }
    }

    private func makeContentController() -> NSHostingController<AnyView> {
      let content = AnyView(
        VStack(alignment: .leading, spacing: 6) {
          Text(helpTitle)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(helpMessage)
            .font(.system(size: 12))
            .foregroundStyle(FerryTheme.inkSecondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
      )
      let controller = NSHostingController(rootView: content)
      controller.sizingOptions = [.preferredContentSize]
      return controller
    }

    private func showPopover() {
      guard window != nil else { return }
      let pop = popover ?? NSPopover()
      pop.behavior = .applicationDefined
      pop.animates = true
      pop.contentViewController = makeContentController()
      popover = pop
      if !pop.isShown {
        pop.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
      }
    }

    private func closePopover() {
      popover?.performClose(nil)
    }

    deinit {
      popover?.close()
    }
  }
}

/// Custom monochrome search field matching Ferry's toolbar height, radius, and Zinc palette
/// without AppKit's harsh dark-mode roundedBorder outline.
struct FerrySearchField: View {
  let placeholder: String
  @Binding var text: String
  var disabled: Bool = false
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(focused ? FerryTheme.inkSecondary : FerryTheme.mutedSoft)
      TextField(placeholder, text: $text)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .foregroundStyle(FerryTheme.inkStrong)
        .focused($focused)
        .disabled(disabled)
      if !text.isEmpty && !disabled {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("清除搜索"))
      }
    }
    .padding(.horizontal, 9)
    .frame(height: 29)
    .background(
      FerryTheme.surface,
      in: RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
    )
    .overlay {
      RoundedRectangle(cornerRadius: FerryTheme.controlRadius, style: .continuous)
        .strokeBorder(
          focused ? FerryTheme.strongBorder : FerryTheme.secondaryBorder,
          lineWidth: 1
        )
        .allowsHitTesting(false)
    }
    .opacity(disabled ? 0.5 : 1)
  }
}
