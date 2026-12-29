import AppKit

/// Draws Ferry's monochrome Zinc rounded selection fill (with contiguous corner
/// merging across adjacent selected rows) and subtle unselected row hairlines
/// inside `FerryFileTableRowView`.
final class FerryTableRowSelectionView: NSView {
  private static let selectionFillColor = NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
      return NSColor(srgbRed: 43.0 / 255.0, green: 43.0 / 255.0, blue: 50.0 / 255.0, alpha: 1.0)
    }
    return NSColor(srgbRed: 231.0 / 255.0, green: 231.0 / 255.0, blue: 236.0 / 255.0, alpha: 1.0)
  }

  private static let rowSeparatorColor = NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
      return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045)
    }
    return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.04)
  }

  private static let unselectedHairlineColor = NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
      return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04)
    }
    return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.045)
  }

  private(set) var isSelectedRow = false
  private(set) var roundTop = true
  private(set) var roundBottom = true
  private(set) var showHairline = false

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    needsDisplay = true
  }

  func update(selected: Bool, roundTop: Bool, roundBottom: Bool, showHairline: Bool) {
    let changed =
      isSelectedRow != selected || self.roundTop != roundTop
      || self.roundBottom != roundBottom || self.showHairline != showHairline
    isSelectedRow = selected
    self.roundTop = roundTop
    self.roundBottom = roundBottom
    self.showHairline = showHairline
    isHidden = !selected && !showHairline
    if changed && !isHidden {
      needsDisplay = true
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let horizontalInset: CGFloat = 10
    if !isSelectedRow {
      guard showHairline else { return }
      Self.unselectedHairlineColor.setFill()
      NSRect(
        x: horizontalInset + 4,
        y: bounds.maxY - 0.5,
        width: max(0, bounds.width - (horizontalInset + 4) * 2),
        height: 0.5
      ).fill()
      return
    }
    let topInset: CGFloat = roundTop ? 1 : 0
    let bottomInset: CGFloat = roundBottom ? 1 : 0
    let rect = NSRect(
      x: horizontalInset,
      y: topInset,
      width: max(0, bounds.width - horizontalInset * 2),
      height: max(0, bounds.height - topInset - bottomInset))
    guard rect.width > 0, rect.height > 0 else { return }

    let rTop: CGFloat = roundTop ? min(6, rect.height / 2) : 0
    let rBottom: CGFloat = roundBottom ? min(6, rect.height / 2) : 0
    let path = Self.roundedRectPath(rect, topRadius: rTop, bottomRadius: rBottom)
    Self.selectionFillColor.setFill()
    path.fill()

    if !roundBottom {
      Self.rowSeparatorColor.setFill()
      NSRect(x: rect.minX + 8, y: rect.maxY - 0.5, width: max(0, rect.width - 16), height: 0.5)
        .fill()
    }
  }

  private static func roundedRectPath(_ rect: NSRect, topRadius: CGFloat, bottomRadius: CGFloat)
    -> NSBezierPath
  {
    let path = NSBezierPath()
    let minX = rect.minX
    let maxX = rect.maxX
    let minY = rect.minY
    let maxY = rect.maxY

    path.move(to: NSPoint(x: minX + topRadius, y: minY))
    path.line(to: NSPoint(x: maxX - topRadius, y: minY))
    if topRadius > 0 {
      path.appendArc(
        withCenter: NSPoint(x: maxX - topRadius, y: minY + topRadius),
        radius: topRadius, startAngle: 270, endAngle: 0, clockwise: false)
    }
    path.line(to: NSPoint(x: maxX, y: maxY - bottomRadius))
    if bottomRadius > 0 {
      path.appendArc(
        withCenter: NSPoint(x: maxX - bottomRadius, y: maxY - bottomRadius),
        radius: bottomRadius, startAngle: 0, endAngle: 90, clockwise: false)
    }
    path.line(to: NSPoint(x: minX + bottomRadius, y: maxY))
    if bottomRadius > 0 {
      path.appendArc(
        withCenter: NSPoint(x: minX + bottomRadius, y: maxY - bottomRadius),
        radius: bottomRadius, startAngle: 90, endAngle: 180, clockwise: false)
    }
    path.line(to: NSPoint(x: minX, y: minY + topRadius))
    if topRadius > 0 {
      path.appendArc(
        withCenter: NSPoint(x: minX + topRadius, y: minY + topRadius),
        radius: topRadius, startAngle: 180, endAngle: 270, clockwise: false)
    }
    path.close()
    return path
  }
}
