import AppKit
import FerryCore
import SwiftUI

/// High-performance native AppKit `NSTableView` for the phone file browser.
///
/// Replacing SwiftUI's `Table` eliminates O(N×M) Myers diffing and main-thread
/// beachballs when filtering or clearing filters across 45,000+ entries with
/// active multi-selection: `reloadData()` and `selectRowIndexes(_:)` complete
/// in a few milliseconds while virtualizing only the ~25 visible rows.
struct FileListTableView: NSViewRepresentable {
  let entries: [RemoteEntry]
  let entriesRevision: UInt64
  let selection: Set<UInt32>
  let sortOrder: [KeyPathComparator<RemoteEntry>]
  let fileActionsBlocked: Bool
  let previewActionsBlocked: Bool
  let hasPendingDownloadTasks: Bool
  let loadingVisibleInfo: Bool
  let loadingModified: Bool
  let loadingSizes: Bool
  let localizationRevision: Int
  let onSelectionChange: (Set<UInt32>) -> Void
  let onToggleSelection: (UInt32, Bool) -> Void
  let onSortOrderChange: ([KeyPathComparator<RemoteEntry>]) -> Void
  let onOpenFolder: (RemoteEntry) -> Void
  let onPreview: (UInt32) -> Void
  let onDownload: (Set<UInt32>) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder
    scrollView.drawsBackground = false

    let tableView = FerryNativeFileTableView()
    tableView.style = .plain
    tableView.usesAlternatingRowBackgroundColors = false
    tableView.selectionHighlightStyle = .none
    tableView.allowsMultipleSelection = true
    tableView.allowsEmptySelection = true
    tableView.allowsColumnReordering = false
    tableView.allowsColumnResizing = true
    tableView.usesAutomaticRowHeights = false
    tableView.rowHeight = 36
    tableView.intercellSpacing = NSSize(width: 8, height: 0)
    tableView.backgroundColor = .clear
    tableView.gridStyleMask = []
    tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    tableView.focusRingType = .none

    let selectColumn = NSTableColumn(identifier: ColumnID.select)
    selectColumn.title = L10n.text("选择")
    selectColumn.width = 52
    selectColumn.minWidth = 52
    selectColumn.maxWidth = 52
    selectColumn.resizingMask = []

    let nameColumn = NSTableColumn(identifier: ColumnID.name)
    nameColumn.title = L10n.text("名称")
    nameColumn.width = 360
    nameColumn.minWidth = 220
    nameColumn.maxWidth = 10_000
    nameColumn.resizingMask = [.autoresizingMask, .userResizingMask]
    nameColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.name, ascending: true)

    let sizeColumn = NSTableColumn(identifier: ColumnID.size)
    sizeColumn.title = L10n.text("大小")
    sizeColumn.width = 96
    sizeColumn.minWidth = 76
    sizeColumn.maxWidth = 160
    sizeColumn.resizingMask = .userResizingMask
    sizeColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.sortSize, ascending: true)

    let kindColumn = NSTableColumn(identifier: ColumnID.kind)
    kindColumn.title = L10n.text("类型")
    kindColumn.width = 86
    kindColumn.minWidth = 64
    kindColumn.maxWidth = 150
    kindColumn.resizingMask = .userResizingMask
    kindColumn.sortDescriptorPrototype = NSSortDescriptor(key: SortKey.kind, ascending: true)

    let modifiedColumn = NSTableColumn(identifier: ColumnID.modified)
    modifiedColumn.title = L10n.text("修改日期")
    modifiedColumn.width = 164
    modifiedColumn.minWidth = 136
    modifiedColumn.maxWidth = 240
    modifiedColumn.resizingMask = .userResizingMask
    modifiedColumn.sortDescriptorPrototype = NSSortDescriptor(
      key: SortKey.modified, ascending: true)

    for column in [selectColumn, nameColumn, sizeColumn, kindColumn, modifiedColumn] {
      tableView.addTableColumn(column)
    }

    let coordinator = context.coordinator
    coordinator.tableView = tableView
    tableView.dataSource = coordinator
    tableView.delegate = coordinator
    tableView.target = coordinator
    tableView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))

    let menu = NSMenu()
    menu.delegate = coordinator
    tableView.menu = menu

    scrollView.documentView = tableView
    coordinator.apply(from: self, forceReload: true)
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.apply(from: self, forceReload: false)
  }

  // MARK: - Identifiers & Palette

  enum ColumnID {
    static let select = NSUserInterfaceItemIdentifier("ferry.col.select")
    static let name = NSUserInterfaceItemIdentifier("ferry.col.name")
    static let size = NSUserInterfaceItemIdentifier("ferry.col.size")
    static let kind = NSUserInterfaceItemIdentifier("ferry.col.kind")
    static let modified = NSUserInterfaceItemIdentifier("ferry.col.modified")
  }

  enum SortKey {
    static let name = "name"
    static let sortSize = "sortSize"
    static let kind = "kind"
    static let modified = "modified"
  }

  enum Palette {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
      NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
      }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
      NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    static let inkStrong = dynamic(light: rgb(14, 14, 17), dark: rgb(247, 247, 249))
    static let muted = dynamic(light: rgb(113, 113, 122), dark: rgb(138, 138, 148))
    static let mutedSoft = dynamic(light: rgb(142, 142, 150), dark: rgb(108, 108, 117))
    static let brand = dynamic(light: rgb(16, 148, 117), dark: rgb(52, 211, 153))
    static let brandBadgeBackground = dynamic(
      light: rgb(16, 148, 117, 0.12), dark: rgb(52, 211, 153, 0.15))
    static let primaryBackground = dynamic(light: rgb(24, 24, 27), dark: rgb(243, 243, 245))
    static let primaryInk = dynamic(light: rgb(255, 255, 255), dark: rgb(17, 17, 19))
    static let surface = dynamic(light: rgb(255, 255, 255), dark: rgb(26, 26, 29))
    static let strongBorder = dynamic(light: rgb(201, 201, 207), dark: rgb(67, 67, 76))
  }

  // MARK: - Coordinator

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var parent: FileListTableView
    weak var tableView: FerryNativeFileTableView?

    private var entries: [RemoteEntry] = []
    private var appliedEntriesRevision: UInt64 = .max
    private var appliedSelection = Set<UInt32>()
    private var appliedSortOrder: [KeyPathComparator<RemoteEntry>] = []
    private var appliedLocalizationRevision = -1
    private var appliedVisualState = VisualState()
    private var isApplyingModelUpdate = false
    private var dateFormatter = Coordinator.makeDateFormatter()
    private var contextMenuTargetIDs = Set<UInt32>()

    private struct VisualState: Equatable {
      var fileActionsBlocked = false
      var loadingVisibleInfo = false
      var loadingModified = false
      var loadingSizes = false
    }

    init(parent: FileListTableView) {
      self.parent = parent
    }

    private static func makeDateFormatter() -> DateFormatter {
      let formatter = DateFormatter()
      formatter.locale = L10n.locale
      formatter.dateStyle = .medium
      formatter.timeStyle = .none
      return formatter
    }

    func apply(from next: FileListTableView, forceReload: Bool) {
      parent = next
      guard let tableView else { return }

      let localizationChanged = appliedLocalizationRevision != next.localizationRevision
      if localizationChanged {
        appliedLocalizationRevision = next.localizationRevision
        dateFormatter = Self.makeDateFormatter()
        updateColumnTitles(on: tableView)
      }

      if appliedSortOrder != next.sortOrder || forceReload {
        appliedSortOrder = next.sortOrder
        isApplyingModelUpdate = true
        tableView.sortDescriptors = Self.sortDescriptors(for: next.sortOrder)
        isApplyingModelUpdate = false
      }

      let nextVisualState = VisualState(
        fileActionsBlocked: next.fileActionsBlocked,
        loadingVisibleInfo: next.loadingVisibleInfo,
        loadingModified: next.loadingModified,
        loadingSizes: next.loadingSizes)
      let visualStateChanged = appliedVisualState != nextVisualState
      appliedVisualState = nextVisualState
      tableView.isEnabled = !next.fileActionsBlocked

      let entriesChanged = forceReload || appliedEntriesRevision != next.entriesRevision
      let selectionChanged = forceReload || appliedSelection != next.selection

      if entriesChanged {
        let previousCount = entries.count
        let previousFirstID = entries.first?.id
        let previousLastID = entries.last?.id
        entries = next.entries
        appliedEntriesRevision = next.entriesRevision
        appliedSelection = next.selection

        let sameRowLayout =
          !forceReload && previousCount == entries.count && previousFirstID == entries.first?.id
          && previousLastID == entries.last?.id

        isApplyingModelUpdate = true
        tableView.reloadData()
        applySelectionToTable(next.selection, on: tableView)
        isApplyingModelUpdate = false

        if !sameRowLayout && !entries.isEmpty {
          tableView.scrollRowToVisible(0)
        }
        refreshVisibleRowStyles(on: tableView)
      } else if selectionChanged {
        appliedSelection = next.selection
        isApplyingModelUpdate = true
        applySelectionToTable(next.selection, on: tableView)
        isApplyingModelUpdate = false
        refreshVisibleCheckboxesAndHighlights(on: tableView)
      } else if localizationChanged || visualStateChanged {
        reloadVisibleRows(on: tableView)
      }
    }

    private func updateColumnTitles(on tableView: NSTableView) {
      tableView.tableColumn(withIdentifier: ColumnID.select)?.title = L10n.text("选择")
      tableView.tableColumn(withIdentifier: ColumnID.name)?.title = L10n.text("名称")
      tableView.tableColumn(withIdentifier: ColumnID.size)?.title = L10n.text("大小")
      tableView.tableColumn(withIdentifier: ColumnID.kind)?.title = L10n.text("类型")
      tableView.tableColumn(withIdentifier: ColumnID.modified)?.title = L10n.text("修改日期")
    }

    private func applySelectionToTable(_ selection: Set<UInt32>, on tableView: NSTableView) {
      guard !entries.isEmpty, !selection.isEmpty else {
        if !tableView.selectedRowIndexes.isEmpty {
          tableView.deselectAll(nil)
        }
        return
      }
      let indexes: IndexSet
      if selection.count >= entries.count, entries.allSatisfy({ selection.contains($0.id) }) {
        indexes = IndexSet(integersIn: 0..<entries.count)
      } else {
        var mutable = IndexSet()
        for (row, entry) in entries.enumerated() where selection.contains(entry.id) {
          mutable.insert(row)
        }
        indexes = mutable
      }
      if tableView.selectedRowIndexes != indexes {
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
      }
    }

    private func reloadVisibleRows(on tableView: NSTableView) {
      let range = tableView.rows(in: tableView.visibleRect)
      guard range.length > 0 else { return }
      let rowIndexes = IndexSet(integersIn: range.location..<(range.location + range.length))
      let colIndexes = IndexSet(integersIn: 0..<tableView.numberOfColumns)
      tableView.reloadData(forRowIndexes: rowIndexes, columnIndexes: colIndexes)
      refreshVisibleRowStyles(on: tableView)
    }

    private func refreshVisibleCheckboxesAndHighlights(on tableView: NSTableView) {
      let selectedRows = tableView.selectedRowIndexes
      let totalRows = entries.count
      let blocked = parent.fileActionsBlocked
      tableView.enumerateAvailableRowViews { rowView, row in
        guard row >= 0, row < totalRows else { return }
        let entry = self.entries[row]
        let isSelected = selectedRows.contains(row)
        if let fileRowView = rowView as? FerryFileTableRowView {
          let prevSelected = row > 0 && selectedRows.contains(row - 1)
          let nextSelected = row + 1 < totalRows && selectedRows.contains(row + 1)
          let showHairline = !isSelected && !nextSelected && row < totalRows - 1
          fileRowView.updateSelectionAppearance(
            selected: isSelected,
            roundTop: !prevSelected,
            roundBottom: !nextSelected,
            showHairline: showHairline)
        }
        if let cell = rowView.view(atColumn: 0) as? FerryCheckboxCellView {
          cell.configure(
            checked: self.appliedSelection.contains(entry.id),
            accessibilityLabel: L10n.text("选择 \(entry.name)"),
            disabled: blocked)
        }
      }
    }

    private func refreshVisibleRowStyles(on tableView: NSTableView) {
      let selectedRows = tableView.selectedRowIndexes
      let totalRows = entries.count
      tableView.enumerateAvailableRowViews { rowView, row in
        guard row >= 0, row < totalRows, let fileRowView = rowView as? FerryFileTableRowView else {
          return
        }
        let isSelected = selectedRows.contains(row)
        let prevSelected = row > 0 && selectedRows.contains(row - 1)
        let nextSelected = row + 1 < totalRows && selectedRows.contains(row + 1)
        let showHairline = !isSelected && !nextSelected && row < totalRows - 1
        fileRowView.updateSelectionAppearance(
          selected: isSelected,
          roundTop: !prevSelected,
          roundBottom: !nextSelected,
          showHairline: showHairline)
      }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
      entries.count
    }

    func tableView(
      _ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
    ) {
      guard !isApplyingModelUpdate else { return }
      guard let descriptor = tableView.sortDescriptors.first,
        let comparator = Self.comparator(for: descriptor)
      else { return }
      let nextOrder = [comparator]
      guard nextOrder != appliedSortOrder else { return }
      appliedSortOrder = nextOrder
      parent.onSortOrderChange(nextOrder)
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
      let id = NSUserInterfaceItemIdentifier("ferry.row")
      let rowView =
        (tableView.makeView(withIdentifier: id, owner: self) as? FerryFileTableRowView)
        ?? FerryFileTableRowView()
      rowView.identifier = id
      return rowView
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
      guard let fileRowView = rowView as? FerryFileTableRowView, row >= 0, row < entries.count
      else { return }
      let selectedRows = tableView.selectedRowIndexes
      let isSelected = selectedRows.contains(row)
      let prevSelected = row > 0 && selectedRows.contains(row - 1)
      let nextSelected = row + 1 < entries.count && selectedRows.contains(row + 1)
      let showHairline = !isSelected && !nextSelected && row < entries.count - 1
      fileRowView.updateSelectionAppearance(
        selected: isSelected,
        roundTop: !prevSelected,
        roundBottom: !nextSelected,
        showHairline: showHairline)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
      -> NSView?
    {
      guard let columnID = tableColumn?.identifier, row >= 0, row < entries.count else {
        return nil
      }
      let entry = entries[row]
      switch columnID {
      case ColumnID.select:
        let cell =
          (tableView.makeView(withIdentifier: columnID, owner: self) as? FerryCheckboxCellView)
          ?? FerryCheckboxCellView(identifier: columnID)
        let entryID = entry.id
        cell.configure(
          checked: appliedSelection.contains(entryID),
          accessibilityLabel: L10n.text("选择 \(entry.name)"),
          disabled: parent.fileActionsBlocked)
        cell.onToggle = { [weak self] in
          guard let self, !self.parent.fileActionsBlocked else { return }
          let currentlySelected = self.appliedSelection.contains(entryID)
          self.parent.onToggleSelection(entryID, !currentlySelected)
        }
        return cell

      case ColumnID.name:
        let cell =
          (tableView.makeView(withIdentifier: columnID, owner: self) as? FerryNameCellView)
          ?? FerryNameCellView(identifier: columnID)
        cell.configure(entry: entry, disabled: parent.fileActionsBlocked)
        cell.onOpenFolder = { [weak self] in
          guard let self, !self.parent.fileActionsBlocked else { return }
          self.parent.onOpenFolder(entry)
        }
        return cell

      case ColumnID.size:
        let cell =
          (tableView.makeView(withIdentifier: columnID, owner: self) as? FerryTextCellView)
          ?? FerryTextCellView(identifier: columnID, monospacedDigits: true)
        if entry.isDirectory {
          cell.configure(text: "—", color: Palette.muted)
        } else if entry.size < 0 {
          let loading = parent.loadingVisibleInfo || parent.loadingSizes
          cell.configure(
            text: loading ? L10n.text("读取中…") : entry.sizeDescription,
            color: loading ? Palette.mutedSoft : Palette.muted)
        } else {
          cell.configure(text: entry.sizeDescription, color: Palette.muted)
        }
        return cell

      case ColumnID.kind:
        let cell =
          (tableView.makeView(withIdentifier: columnID, owner: self) as? FerryTextCellView)
          ?? FerryTextCellView(identifier: columnID, monospacedDigits: false)
        cell.configure(text: entry.kind, color: Palette.muted)
        return cell

      case ColumnID.modified:
        let cell =
          (tableView.makeView(withIdentifier: columnID, owner: self) as? FerryTextCellView)
          ?? FerryTextCellView(identifier: columnID, monospacedDigits: false)
        if entry.modified > 0 {
          let date = Date(timeIntervalSince1970: Double(entry.modified))
          cell.configure(text: dateFormatter.string(from: date), color: Palette.muted)
        } else if entry.modified < 0 {
          let loading = parent.loadingVisibleInfo || parent.loadingModified
          cell.configure(
            text: loading ? L10n.text("读取中…") : L10n.text("未读取"),
            color: Palette.mutedSoft)
        } else {
          cell.configure(text: "—", color: Palette.muted)
        }
        return cell

      default:
        return nil
      }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
      guard !isApplyingModelUpdate, let tableView else { return }
      if parent.fileActionsBlocked {
        isApplyingModelUpdate = true
        applySelectionToTable(appliedSelection, on: tableView)
        isApplyingModelUpdate = false
        return
      }
      var next = Set<UInt32>()
      let selectedRows = tableView.selectedRowIndexes
      next.reserveCapacity(selectedRows.count)
      for row in selectedRows where row >= 0 && row < entries.count {
        next.insert(entries[row].id)
      }
      appliedSelection = next
      refreshVisibleCheckboxesAndHighlights(on: tableView)
      if parent.selection != next {
        parent.onSelectionChange(next)
      }
    }

    func tableViewSelectionIsChanging(_ notification: Notification) {
      guard !isApplyingModelUpdate, let tableView else { return }
      refreshVisibleRowStyles(on: tableView)
    }

    // MARK: - Actions & Context Menu

    @objc func handleDoubleClick(_ sender: Any?) {
      guard !parent.fileActionsBlocked, let tableView else { return }
      let row = tableView.clickedRow
      let col = tableView.clickedColumn
      guard row >= 0, row < entries.count, col != 0 else { return }
      let entry = entries[row]
      if entry.isDirectory {
        parent.onOpenFolder(entry)
      } else {
        parent.onPreview(entry.id)
      }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
      menu.removeAllItems()
      guard let tableView else { return }
      let clickedRow = tableView.clickedRow
      var ids = Set<UInt32>()
      if clickedRow >= 0, clickedRow < entries.count {
        let clickedID = entries[clickedRow].id
        if appliedSelection.contains(clickedID) {
          ids = appliedSelection
        } else {
          ids = [clickedID]
        }
      } else {
        ids = appliedSelection
      }
      contextMenuTargetIDs = ids
      guard !ids.isEmpty else { return }

      if ids.count == 1, let id = ids.first,
        let entry = entries.first(where: { $0.id == id })
      {
        if entry.isDirectory {
          let openItem = NSMenuItem(
            title: L10n.text("打开文件夹"), action: #selector(handleContextOpenFolder(_:)),
            keyEquivalent: "")
          openItem.target = self
          openItem.isEnabled = !parent.fileActionsBlocked
          menu.addItem(openItem)
        } else {
          let previewItem = NSMenuItem(
            title: L10n.text("预览"), action: #selector(handleContextPreview(_:)),
            keyEquivalent: "")
          previewItem.target = self
          previewItem.isEnabled = !parent.previewActionsBlocked
          menu.addItem(previewItem)
        }
      }

      let downloadTitle =
        parent.hasPendingDownloadTasks
        ? L10n.text("加入下载队列") : L10n.text("下载所选项目")
      let downloadItem = NSMenuItem(
        title: downloadTitle, action: #selector(handleContextDownload(_:)), keyEquivalent: "")
      downloadItem.target = self
      downloadItem.isEnabled = !parent.fileActionsBlocked
      menu.addItem(downloadItem)
    }

    @objc private func handleContextOpenFolder(_ sender: Any?) {
      guard !parent.fileActionsBlocked, contextMenuTargetIDs.count == 1,
        let id = contextMenuTargetIDs.first,
        let entry = entries.first(where: { $0.id == id && $0.isDirectory })
      else { return }
      parent.onOpenFolder(entry)
    }

    @objc private func handleContextPreview(_ sender: Any?) {
      guard !parent.previewActionsBlocked, contextMenuTargetIDs.count == 1,
        let id = contextMenuTargetIDs.first
      else { return }
      parent.onPreview(id)
    }

    @objc private func handleContextDownload(_ sender: Any?) {
      guard !parent.fileActionsBlocked, !contextMenuTargetIDs.isEmpty else { return }
      parent.onDownload(contextMenuTargetIDs)
    }

    // MARK: - Sort Descriptor Mapping

    private static func sortDescriptors(for order: [KeyPathComparator<RemoteEntry>])
      -> [NSSortDescriptor]
    {
      guard let first = order.first else {
        return [NSSortDescriptor(key: SortKey.name, ascending: true)]
      }
      let ascending = first.order == .forward
      if first.keyPath == \RemoteEntry.name {
        return [NSSortDescriptor(key: SortKey.name, ascending: ascending)]
      }
      if first.keyPath == \RemoteEntry.sortSize || first.keyPath == \RemoteEntry.size {
        return [NSSortDescriptor(key: SortKey.sortSize, ascending: ascending)]
      }
      if first.keyPath == \RemoteEntry.kind {
        return [NSSortDescriptor(key: SortKey.kind, ascending: ascending)]
      }
      if first.keyPath == \RemoteEntry.modified {
        return [NSSortDescriptor(key: SortKey.modified, ascending: ascending)]
      }
      return [NSSortDescriptor(key: SortKey.name, ascending: ascending)]
    }

    private static func comparator(for descriptor: NSSortDescriptor)
      -> KeyPathComparator<RemoteEntry>?
    {
      let order: SortOrder = descriptor.ascending ? .forward : .reverse
      switch descriptor.key {
      case SortKey.name:
        return KeyPathComparator(\RemoteEntry.name, order: order)
      case SortKey.sortSize:
        return KeyPathComparator(\RemoteEntry.sortSize, order: order)
      case SortKey.kind:
        return KeyPathComparator(\RemoteEntry.kind, order: order)
      case SortKey.modified:
        return KeyPathComparator(\RemoteEntry.modified, order: order)
      default:
        return nil
      }
    }
  }
}

// MARK: - Custom NSTableView & Row View

final class FerryNativeFileTableView: NSTableView {
  override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?)
    -> Bool
  {
    // Allow direct clicks on checkbox buttons and folder chevron buttons without
    // requiring a prior row-selection click.
    if responder is NSButton {
      return true
    }
    return super.validateProposedFirstResponder(responder, for: event)
  }
}

final class FerryFileTableRowView: NSTableRowView {
  private let selectionView = FerryTableRowSelectionView(frame: .zero)

  override var isEmphasized: Bool {
    get { false }
    set {}
  }

  override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
    get { .none }
    set {}
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    selectionView.frame = bounds
    selectionView.autoresizingMask = [.width, .height]
    addSubview(selectionView, positioned: .below, relativeTo: subviews.first)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    if selectionView.frame != bounds {
      selectionView.frame = bounds
    }
    if subviews.first !== selectionView {
      selectionView.removeFromSuperview()
      addSubview(selectionView, positioned: .below, relativeTo: subviews.first)
    }
  }

  override func drawSelection(in dirtyRect: NSRect) {
    // Monochrome Zinc selection fill is drawn by FerryTableRowSelectionView.
  }

  func updateSelectionAppearance(
    selected: Bool, roundTop: Bool, roundBottom: Bool, showHairline: Bool
  ) {
    selectionView.update(
      selected: selected, roundTop: roundTop, roundBottom: roundBottom, showHairline: showHairline)
  }
}

// MARK: - Cell Views

private final class FerryCheckboxButton: NSButton {
  var isChecked = false { didSet { if isChecked != oldValue { needsDisplay = true } } }
  override var isFlipped: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    isBordered = false
    title = ""
    setButtonType(.momentaryChange)
    focusRingType = .none
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    let boxSize: CGFloat = 15
    let boxRect = NSRect(
      x: (bounds.width - boxSize) / 2,
      y: (bounds.height - boxSize) / 2,
      width: boxSize,
      height: boxSize)
    let alpha: CGFloat = isEnabled ? 1.0 : 0.45
    let path = NSBezierPath(roundedRect: boxRect, xRadius: 4, yRadius: 4)
    if isChecked {
      FileListTableView.Palette.primaryBackground.withAlphaComponent(alpha).setFill()
      path.fill()
      let check = NSBezierPath()
      check.move(to: NSPoint(x: boxRect.minX + 3.6, y: boxRect.midY + 0.3))
      check.line(to: NSPoint(x: boxRect.minX + 6.3, y: boxRect.maxY - 3.8))
      check.line(to: NSPoint(x: boxRect.maxX - 3.3, y: boxRect.minY + 4.0))
      check.lineWidth = 1.7
      check.lineCapStyle = .round
      check.lineJoinStyle = .round
      FileListTableView.Palette.primaryInk.withAlphaComponent(alpha).setStroke()
      check.stroke()
    } else {
      FileListTableView.Palette.surface.withAlphaComponent(alpha).setFill()
      path.fill()
      FileListTableView.Palette.strongBorder.withAlphaComponent(alpha).setStroke()
      path.lineWidth = 1.2
      path.stroke()
    }
  }
}

private final class FerryCheckboxCellView: NSTableCellView {
  private let button = FerryCheckboxButton(frame: .zero)
  var onToggle: (() -> Void)?

  init(identifier: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    self.identifier = identifier
    button.translatesAutoresizingMaskIntoConstraints = false
    button.target = self
    button.action = #selector(handleClick(_:))
    addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      button.centerYAnchor.constraint(equalTo: centerYAnchor),
      button.widthAnchor.constraint(equalToConstant: 22),
      button.heightAnchor.constraint(equalToConstant: 22),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(checked: Bool, accessibilityLabel: String, disabled: Bool) {
    button.isChecked = checked
    button.isEnabled = !disabled
    button.setAccessibilityLabel(accessibilityLabel)
  }

  @objc private func handleClick(_ sender: Any?) {
    onToggle?()
  }
}

private final class FerryNameCellView: NSTableCellView {
  private let iconView = NSImageView()
  private let nameField = NSTextField(labelWithString: "")
  private let liveBadgeContainer = NSView()
  private let liveBadgeLabel = NSTextField(labelWithString: "")
  private let openButton = NSButton()
  private let stack = NSStackView()
  var onOpenFolder: (() -> Void)?

  private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
  private static let chevronConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)

  init(identifier: NSUserInterfaceItemIdentifier) {
    super.init(frame: .zero)
    self.identifier = identifier

    iconView.imageScaling = .scaleProportionallyDown
    iconView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      iconView.widthAnchor.constraint(equalToConstant: 22),
      iconView.heightAnchor.constraint(equalToConstant: 20),
    ])

    nameField.font = NSFont.systemFont(ofSize: 13)
    nameField.textColor = FileListTableView.Palette.inkStrong
    nameField.lineBreakMode = .byTruncatingTail
    nameField.maximumNumberOfLines = 1
    nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)

    liveBadgeContainer.wantsLayer = true
    liveBadgeContainer.layer?.cornerRadius = 8
    liveBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
    liveBadgeLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
    liveBadgeLabel.textColor = FileListTableView.Palette.brand
    liveBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
    liveBadgeContainer.addSubview(liveBadgeLabel)
    NSLayoutConstraint.activate([
      liveBadgeLabel.leadingAnchor.constraint(equalTo: liveBadgeContainer.leadingAnchor, constant: 6),
      liveBadgeLabel.trailingAnchor.constraint(equalTo: liveBadgeContainer.trailingAnchor, constant: -6),
      liveBadgeLabel.topAnchor.constraint(equalTo: liveBadgeContainer.topAnchor, constant: 2),
      liveBadgeLabel.bottomAnchor.constraint(equalTo: liveBadgeContainer.bottomAnchor, constant: -2),
    ])
    liveBadgeContainer.setContentHuggingPriority(.required, for: .horizontal)
    liveBadgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

    openButton.isBordered = false
    openButton.image = NSImage(
      systemSymbolName: "chevron.right", accessibilityDescription: nil)?
      .withSymbolConfiguration(Self.chevronConfig)
    openButton.contentTintColor = FileListTableView.Palette.muted
    openButton.target = self
    openButton.action = #selector(handleOpen(_:))
    openButton.setContentHuggingPriority(.required, for: .horizontal)
    openButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)

    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.addArrangedSubview(iconView)
    stack.addArrangedSubview(nameField)
    stack.addArrangedSubview(liveBadgeContainer)
    stack.addArrangedSubview(spacer)
    stack.addArrangedSubview(openButton)

    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateBadgeLayerColor()
  }

  private func updateBadgeLayerColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      liveBadgeContainer.layer?.backgroundColor =
        FileListTableView.Palette.brandBadgeBackground.cgColor
    }
  }

  func configure(entry: RemoteEntry, disabled: Bool) {
    iconView.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(Self.symbolConfig)
    iconView.contentTintColor =
      entry.isDirectory
      ? FileListTableView.Palette.inkStrong
      : (entry.livePhoto ? FileListTableView.Palette.brand : FileListTableView.Palette.muted)
    nameField.stringValue = entry.name
    nameField.textColor = FileListTableView.Palette.inkStrong
    liveBadgeContainer.isHidden = !entry.livePhoto
    if entry.livePhoto {
      liveBadgeLabel.stringValue = L10n.text("实况")
      updateBadgeLayerColor()
    }
    openButton.isHidden = !entry.isDirectory
    openButton.isEnabled = !disabled
    openButton.toolTip = entry.isDirectory ? L10n.text("打开 \(entry.name)") : nil
  }

  @objc private func handleOpen(_ sender: Any?) {
    onOpenFolder?()
  }
}

private final class FerryTextCellView: NSTableCellView {
  private let label = NSTextField(labelWithString: "")

  init(identifier: NSUserInterfaceItemIdentifier, monospacedDigits: Bool) {
    super.init(frame: .zero)
    self.identifier = identifier
    label.font =
      monospacedDigits
      ? NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
      : NSFont.systemFont(ofSize: 12.5, weight: .regular)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(text: String, color: NSColor) {
    label.stringValue = text
    label.textColor = color
  }
}
