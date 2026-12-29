import FerryCore
import Foundation

struct DirectorySnapshot {
  let entries: [RemoteEntry]
  let sortOrder: [KeyPathComparator<RemoteEntry>]
  let yearIndex: DirectoryYearIndex
  let hasUnloadedSizes: Bool
  let hasUnloadedModified: Bool

  init(
    entries: [RemoteEntry],
    sortOrder: [KeyPathComparator<RemoteEntry>],
    yearIndex: DirectoryYearIndex,
    hasUnloadedSizes: Bool,
    hasUnloadedModified: Bool = false
  ) {
    self.entries = entries
    self.sortOrder = sortOrder
    self.yearIndex = yearIndex
    self.hasUnloadedSizes = hasUnloadedSizes
    self.hasUnloadedModified = hasUnloadedModified
  }
}

/// Pins snapshots along the current navigation path and keeps a bounded LRU
/// of recently left folders so sibling/descendant jumps avoid extra phone scans.
struct DirectoryCacheStore {
  private var snapshots: [UInt32: DirectorySnapshot] = [:]
  private var recency: [UInt32] = []
  let recentDirectoryLimit: Int
  let recentEntryLimit: Int

  init(recentDirectoryLimit: Int = 4, recentEntryLimit: Int = 100_000) {
    self.recentDirectoryLimit = recentDirectoryLimit
    self.recentEntryLimit = recentEntryLimit
  }

  func snapshot(for id: UInt32) -> DirectorySnapshot? { snapshots[id] }
  func contains(_ id: UInt32) -> Bool { snapshots[id] != nil }
  func allSnapshots() -> [UInt32: DirectorySnapshot] { snapshots }

  mutating func touch(_ id: UInt32) {
    recency.removeAll { $0 == id }
    recency.append(id)
  }

  mutating func store(_ snapshot: DirectorySnapshot, for id: UInt32, pinnedIDs: Set<UInt32>) {
    snapshots[id] = snapshot
    touch(id)
    prune(pinnedIDs: pinnedIDs)
  }

  mutating func remove(_ id: UInt32) {
    snapshots[id] = nil
    recency.removeAll { $0 == id }
  }

  /// Explicit refresh invalidates recent folders outside the current path so
  /// refreshing a parent cannot restore an obsolete child snapshot.
  mutating func invalidateForRefresh(parentID: UInt32, pinnedIDs: Set<UInt32>) {
    snapshots = snapshots.filter { pinnedIDs.contains($0.key) && $0.key != parentID }
    prune(pinnedIDs: pinnedIDs)
  }

  mutating func prune(pinnedIDs: Set<UInt32>) {
    var retainedFolders = 0
    var retainedEntries = 0
    // Walks cached directory IDs/counts only, never the large entry lists.
    for id in recency.reversed() where !pinnedIDs.contains(id) {
      guard let snapshot = snapshots[id] else { continue }
      if retainedFolders < recentDirectoryLimit,
        snapshot.entries.count <= recentEntryLimit - retainedEntries
      {
        retainedFolders += 1
        retainedEntries += snapshot.entries.count
      } else {
        snapshots[id] = nil
      }
    }
    recency.removeAll { snapshots[$0] == nil }
  }

  mutating func removeAll() {
    snapshots.removeAll()
    recency.removeAll()
  }
}
