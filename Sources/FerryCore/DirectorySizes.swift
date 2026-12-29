import Foundation

public enum DirectorySizes {
  /// Merge the complete size response by ID; never publish a partial update or
  /// treat missing/deleted files as zero-byte files. Run off the UI actor.
  public static func applying(
    _ sizes: [RemoteObjectSize], to entries: [RemoteEntry],
    checkCancellation: () throws -> Void = {}
  ) throws -> [RemoteEntry] {
    var values: [UInt32: Int64] = [:]
    values.reserveCapacity(sizes.count)
    for (offset, item) in sizes.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      guard item.size >= 0, values.updateValue(item.size, forKey: item.id) == nil else {
        throw EngineFailure(L10n.text("目录内容已变化或大小信息不完整，请刷新后重试。"))
      }
    }
    var result: [RemoteEntry] = []
    result.reserveCapacity(entries.count)
    for (offset, entry) in entries.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      if entry.isDirectory {
        result.append(entry.replacingSize(0))
      } else {
        guard let size = values[entry.id] else {
          throw EngineFailure(L10n.text("目录内容已变化或大小信息不完整，请刷新后重试。"))
        }
        result.append(entry.replacingSize(size))
      }
    }
    return result
  }
}

public enum DirectoryDates {
  /// Merge the complete modified-date response by ID; never publish a partial
  /// update or leave files with placeholder negative timestamps. Run off the UI actor.
  public static func applying(
    _ dates: [RemoteObjectDate], to entries: [RemoteEntry],
    checkCancellation: () throws -> Void = {}
  ) throws -> [RemoteEntry] {
    var values: [UInt32: Int64] = [:]
    values.reserveCapacity(dates.count)
    for (offset, item) in dates.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      guard item.modified >= 0, values.updateValue(item.modified, forKey: item.id) == nil else {
        throw EngineFailure(L10n.text("目录内容已变化或修改时间信息不完整，请刷新后重试。"))
      }
    }
    var result: [RemoteEntry] = []
    result.reserveCapacity(entries.count)
    for (offset, entry) in entries.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      if let modified = values[entry.id] {
        result.append(entry.replacingModified(modified))
      } else if entry.isDirectory {
        result.append(entry.replacingModified(max(0, entry.modified)))
      } else {
        throw EngineFailure(L10n.text("目录内容已变化或修改时间信息不完整，请刷新后重试。"))
      }
    }
    return result
  }
}

public enum DirectoryMetadata {
  /// Merge partial per-object `info` results (size + modified) by ID/storage/kind
  /// so visible rows display real sizes and dates immediately while full directory
  /// dates/sizes finish loading in the background. Run off the UI actor.
  public static func applying(
    _ inspected: [RemoteEntry], to entries: [RemoteEntry],
    checkCancellation: () throws -> Void = {}
  ) throws -> [RemoteEntry] {
    guard !inspected.isEmpty else { return entries }
    var lookup: [UInt32: RemoteEntry] = [:]
    lookup.reserveCapacity(inspected.count)
    for (offset, item) in inspected.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      if item.size >= 0 && item.modified >= 0 {
        lookup[item.id] = item
      }
    }
    guard !lookup.isEmpty else { return entries }
    var result: [RemoteEntry] = []
    result.reserveCapacity(entries.count)
    for (offset, entry) in entries.enumerated() {
      if offset % 256 == 0 { try checkCancellation() }
      if let info = lookup[entry.id],
        info.storageID == entry.storageID,
        info.isDirectory == entry.isDirectory
      {
        let updatedSize = entry.isDirectory ? 0 : info.size
        result.append(
          RemoteEntry(
            id: entry.id, storageID: entry.storageID, name: entry.name,
            isDirectory: entry.isDirectory, size: updatedSize, modified: info.modified,
            isLivePhoto: entry.isLivePhoto))
      } else {
        result.append(entry)
      }
    }
    return result
  }
}
