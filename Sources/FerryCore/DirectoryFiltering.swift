import Foundation

public struct DirectoryCategoryBreakdown: Equatable, Sendable {
  public let folders: Int
  public let images: Int
  public let videos: Int
  public let others: Int
  public let imageBytes: Int64
  public let videoBytes: Int64
  public let otherBytes: Int64
  public let hasUnknownSizes: Bool

  public init(
    folders: Int = 0, images: Int = 0, videos: Int = 0, others: Int = 0,
    imageBytes: Int64 = 0, videoBytes: Int64 = 0, otherBytes: Int64 = 0,
    hasUnknownSizes: Bool = false
  ) {
    self.folders = folders
    self.images = images
    self.videos = videos
    self.others = others
    self.imageBytes = imageBytes
    self.videoBytes = videoBytes
    self.otherBytes = otherBytes
    self.hasUnknownSizes = hasUnknownSizes
  }

  public static let empty = DirectoryCategoryBreakdown()
  public var total: Int { folders + images + videos + others }
  public var fileCount: Int { images + videos + others }
  public var knownBytesTotal: Int64 { imageBytes + videoBytes + otherBytes }
}

public struct DirectoryFilterResult: Sendable {
  public let entries: [RemoteEntry]
  public let visibleIDs: Set<UInt32>
  public let hiddenCount: Int
  public let yearOptions: [DirectoryYearOption]
  public let monthOptions: [DirectoryMonthOption]
  public let categoryBreakdown: DirectoryCategoryBreakdown

  public init(
    entries: [RemoteEntry], visibleIDs: Set<UInt32>, hiddenCount: Int,
    yearOptions: [DirectoryYearOption], monthOptions: [DirectoryMonthOption],
    categoryBreakdown: DirectoryCategoryBreakdown = .empty
  ) {
    self.entries = entries
    self.visibleIDs = visibleIDs
    self.hiddenCount = hiddenCount
    self.yearOptions = yearOptions
    self.monthOptions = monthOptions
    self.categoryBreakdown = categoryBreakdown
  }
}

/// An immutable input snapshot, safe to evaluate away from the UI actor.
public struct DirectoryFilterInput: Sendable {
  public let entries: [RemoteEntry]
  public let yearIndex: DirectoryYearIndex
  public let yearFilter: DirectoryYearFilter
  public let monthFilter: DirectoryMonthFilter
  public let mediaFilter: DirectoryMediaFilter
  public let showHiddenFiles: Bool
  public let query: String
  public let cachedYearOptions: [DirectoryYearOption]?
  public let cachedMonthOptions: [DirectoryMonthOption]?
  public let cachedCategoryBreakdown: DirectoryCategoryBreakdown?

  public init(
    entries: [RemoteEntry], yearIndex: DirectoryYearIndex, yearFilter: DirectoryYearFilter,
    mediaFilter: DirectoryMediaFilter, showHiddenFiles: Bool, query: String,
    cachedYearOptions: [DirectoryYearOption]? = nil,
    monthFilter: DirectoryMonthFilter = .all,
    cachedMonthOptions: [DirectoryMonthOption]? = nil,
    cachedCategoryBreakdown: DirectoryCategoryBreakdown? = nil
  ) {
    self.entries = entries
    self.yearIndex = yearIndex
    self.yearFilter = yearFilter
    self.monthFilter = monthFilter
    self.mediaFilter = mediaFilter
    self.showHiddenFiles = showHiddenFiles
    self.query = query
    self.cachedYearOptions = cachedYearOptions
    self.cachedMonthOptions = cachedMonthOptions
    self.cachedCategoryBreakdown = cachedCategoryBreakdown
  }

  public func evaluate(checkCancellation: () throws -> Void) rethrows -> DirectoryFilterResult {
    var matching: [RemoteEntry] = []
    var visibleIDs = Set<UInt32>()
    if yearFilter == .all && monthFilter == .all && mediaFilter == .all && query.isEmpty {
      matching.reserveCapacity(entries.count)
      visibleIDs.reserveCapacity(entries.count)
    }
    var counts: [Int: Int] = [:]
    var unknown = 0
    var hiddenCount = 0
    var monthCounts: [Int: Int] = [:]
    var monthTotal = 0
    var folders = 0
    var images = 0
    var videos = 0
    var others = 0
    var imageBytes: Int64 = 0
    var videoBytes: Int64 = 0
    var otherBytes: Int64 = 0
    var hasUnknownSizes = false
    var anyUnloadedModified = false
    for (offset, entry) in entries.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      if !entry.hasKnownModified { anyUnloadedModified = true }
      let hidden = entry.isHidden
      if cachedCategoryBreakdown == nil && (showHiddenFiles || !hidden) {
        if entry.isDirectory {
          folders += 1
        } else if entry.isImage {
          images += 1
          if entry.size >= 0 { imageBytes += entry.size } else { hasUnknownSizes = true }
        } else if entry.isVideo {
          videos += 1
          if entry.size >= 0 { videoBytes += entry.size } else { hasUnknownSizes = true }
        } else {
          others += 1
          if entry.size >= 0 { otherBytes += entry.size } else { hasUnknownSizes = true }
        }
      }
      guard mediaFilter.matches(entry) else { continue }
      if cachedYearOptions == nil && !entry.isDirectory && (showHiddenFiles || !hidden) {
        if let year = yearIndex.year(for: entry) {
          counts[year, default: 0] += 1
        } else if entry.hasKnownModified {
          unknown += 1
        }
      }
      guard yearIndex.matches(entry, filter: yearFilter) else { continue }
      if cachedMonthOptions == nil && !entry.isDirectory && (showHiddenFiles || !hidden) {
        monthTotal += 1
        if let month = yearIndex.month(for: entry) { monthCounts[month, default: 0] += 1 }
      }
      guard yearIndex.matchesMonth(entry, filter: monthFilter) else { continue }
      if hidden && !showHiddenFiles {
        hiddenCount += 1
        continue
      }
      guard query.isEmpty || entry.name.localizedCaseInsensitiveContains(query) else { continue }
      matching.append(entry)
      visibleIDs.insert(entry.id)
    }
    // While full directory modified dates are still loading (e.g. only visible rows
    // have been inspected so far), suppress partial year/month options so counts never
    // appear misleadingly incomplete before the full folder dates arrive.
    if anyUnloadedModified {
      counts.removeAll()
      unknown = 0
      monthCounts.removeAll()
      monthTotal = 0
    }
    let breakdown =
      cachedCategoryBreakdown
      ?? DirectoryCategoryBreakdown(
        folders: folders, images: images, videos: videos, others: others,
        imageBytes: imageBytes, videoBytes: videoBytes, otherBytes: otherBytes,
        hasUnknownSizes: hasUnknownSizes)
    if let cachedYearOptions {
      for option in cachedYearOptions where option.count > 0 {
        switch option.filter {
        case .year(let year): counts[year] = option.count
        case .unknown: unknown = option.count
        case .all: break
        }
      }
    }
    // An empty active year must not silently broaden a filtered backup.
    if case .year(let selected) = yearFilter, counts[selected] == nil { counts[selected] = 0 }
    var options =
      [DirectoryYearOption(filter: .all, count: counts.values.reduce(unknown, +))]
      + counts.keys.sorted(by: >).map {
        DirectoryYearOption(filter: .year($0), count: counts[$0] ?? 0)
      }
    if unknown > 0 || yearFilter == .unknown {
      options.append(DirectoryYearOption(filter: .unknown, count: unknown))
    }
    if let cachedMonthOptions {
      for option in cachedMonthOptions {
        switch option.filter {
        case .all: monthTotal = option.count
        case .month(let month) where option.count > 0: monthCounts[month] = option.count
        default: break
        }
      }
    }
    // Refresh and year/type changes must preserve an empty active month.
    if case .month(let selected) = monthFilter, monthCounts[selected] == nil {
      monthCounts[selected] = 0
    }
    let months =
      [DirectoryMonthOption(filter: .all, count: monthTotal)]
      + monthCounts.keys.sorted().map {
        DirectoryMonthOption(filter: .month($0), count: monthCounts[$0] ?? 0)
      }
    return DirectoryFilterResult(
      entries: matching, visibleIDs: visibleIDs, hiddenCount: hiddenCount, yearOptions: options,
      monthOptions: months, categoryBreakdown: breakdown)
  }
}
