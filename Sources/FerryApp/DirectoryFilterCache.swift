import FerryCore
import Foundation

struct FileFilterKey: Hashable {
  let year: DirectoryYearFilter
  let month: DirectoryMonthFilter
  let media: DirectoryMediaFilter
  let showHidden: Bool
  let query: String
}

/// Bounded in-memory cache for recent directory filter results and reusable
/// year/month/category option statistics.
struct DirectoryFilterCache {
  let capacity: Int
  var cachedYearOptions: [DirectoryYearOption]?
  var cachedMonthOptions: [DirectoryYearFilter: [DirectoryMonthOption]] = [:]
  var cachedCategoryBreakdown: DirectoryCategoryBreakdown?
  private var results: [FileFilterKey: DirectoryFilterResult] = [:]
  private var order: [FileFilterKey] = []
  var appliedKey: FileFilterKey?

  init(capacity: Int = 8) {
    self.capacity = capacity
  }

  func result(for key: FileFilterKey) -> DirectoryFilterResult? {
    results[key]
  }

  mutating func record(
    _ result: DirectoryFilterResult, for key: FileFilterKey, yearFilter: DirectoryYearFilter
  ) {
    cachedYearOptions = result.yearOptions
    cachedMonthOptions[yearFilter] = result.monthOptions
    cachedCategoryBreakdown = result.categoryBreakdown
    results[key] = result
    order.removeAll { $0 == key }
    order.append(key)
    if order.count > capacity {
      results[order.removeFirst()] = nil
    }
  }

  mutating func invalidateOptionsForMediaChange() {
    cachedYearOptions = nil
    cachedMonthOptions.removeAll()
  }

  mutating func invalidateOptionsForHiddenChange() {
    cachedYearOptions = nil
    cachedMonthOptions.removeAll()
    cachedCategoryBreakdown = nil
  }

  mutating func invalidateAll() {
    cachedYearOptions = nil
    cachedMonthOptions.removeAll()
    cachedCategoryBreakdown = nil
    results.removeAll()
    order.removeAll()
    appliedKey = nil
  }
}
