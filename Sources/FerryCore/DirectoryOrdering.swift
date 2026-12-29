import Foundation

public enum DirectoryOrdering {
  public static var defaultOrder: [KeyPathComparator<RemoteEntry>] {
    [KeyPathComparator(\RemoteEntry.name)]
  }

  /// Invoke off the main actor for large directories.
  public static func sorted(
    _ entries: [RemoteEntry], using order: [KeyPathComparator<RemoteEntry>] = defaultOrder
  ) -> [RemoteEntry] {
    sort(entries, using: order, checkCancellation: {})
  }

  public static func sortedCancellable(
    _ entries: [RemoteEntry], using order: [KeyPathComparator<RemoteEntry>]
  ) throws -> [RemoteEntry] {
    try Task.checkCancellation()
    return try sort(entries, using: order, checkCancellation: { try Task.checkCancellation() })
  }

  private static func sort(
    _ entries: [RemoteEntry], using order: [KeyPathComparator<RemoteEntry>],
    checkCancellation: () throws -> Void
  ) rethrows -> [RemoteEntry] {
    let comparators = order.isEmpty ? defaultOrder : order
    var comparisons = 0

    // Fast path for the default single-column natural name sort (eliminates comparator loop overhead).
    if comparators.count == 1, comparators[0].keyPath == \RemoteEntry.name {
      let forward = comparators[0].order == .forward
      return try entries.sorted { lhs, rhs in
        comparisons += 1
        if comparisons & 0xFF == 0 { try checkCancellation() }
        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
        let cmp = fastNaturalCompare(lhs.name, rhs.name)
        if cmp != .orderedSame {
          return forward ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
        return lhs.id < rhs.id
      }
    }

    return try entries.sorted {
      comparisons += 1
      if comparisons & 0xFF == 0 { try checkCancellation() }
      if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
      for comparator in comparators {
        let comparison: ComparisonResult
        if comparator.keyPath == \RemoteEntry.name || comparator.keyPath == \RemoteEntry.kind {
          let left = comparator.keyPath == \RemoteEntry.name ? $0.name : $0.kind
          let right = comparator.keyPath == \RemoteEntry.name ? $1.name : $1.kind
          let natural = fastNaturalCompare(left, right)
          comparison = comparator.order == .forward ? natural : natural.reversed
        } else {
          comparison = comparator.compare($0, $1)
        }
        if comparison != .orderedSame { return comparison == .orderedAscending }
      }
      // Equal primary values retain a deterministic natural-name/handle order.
      let comparison = fastNaturalCompare($0.name, $1.name)
      if comparison == .orderedSame { return $0.id < $1.id }
      return comparison == .orderedAscending
    }
  }

  /// Pure-Swift UTF-8 natural comparator that handles 99%+ of ASCII camera filenames
  /// without Objective-C bridging or ICU overhead, while delegating any non-ASCII or
  /// differing ASCII punctuation directly to `localizedStandardCompare` for exact parity.
  static func fastNaturalCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
    if let fast = asciiNaturalCompare(lhs, rhs) {
      return fast
    }
    return lhs.localizedStandardCompare(rhs)
  }

  private static func asciiNaturalCompare(_ lhs: String, _ rhs: String) -> ComparisonResult? {
    // Use non-mutating utf8.withContiguousStorageIfAvailable rather than
    // mutating String.withUTF8 so >15-byte filenames never trigger COW copies.
    return lhs.utf8.withContiguousStorageIfAvailable { a -> ComparisonResult? in
      rhs.utf8.withContiguousStorageIfAvailable { b -> ComparisonResult? in
        var i = 0
        var j = 0
        let n = a.count
        let m = b.count
        var firstCaseTieBreak: ComparisonResult = .orderedSame

        while i < n && j < m {
          let ca = a[i]
          let cb = b[j]
          if ca >= 0x80 || cb >= 0x80 { return nil }

          let aDigit = ca >= 0x30 && ca <= 0x39
          let bDigit = cb >= 0x30 && cb <= 0x39

          if aDigit && bDigit {
            // Compare contiguous numeric runs naturally (e.g. photo-2 < photo-10).
            let aStart = i
            while i < n && a[i] >= 0x30 && a[i] <= 0x39 { i += 1 }
            let bStart = j
            while j < m && b[j] >= 0x30 && b[j] <= 0x39 { j += 1 }

            var aSig = aStart
            while aSig < i && a[aSig] == 0x30 { aSig += 1 }
            var bSig = bStart
            while bSig < j && b[bSig] == 0x30 { bSig += 1 }

            let aLen = i - aSig
            let bLen = j - bSig
            if aLen != bLen {
              return aLen < bLen ? .orderedAscending : .orderedDescending
            }
            for k in 0..<aLen {
              let da = a[aSig + k]
              let db = b[bSig + k]
              if da != db {
                return da < db ? .orderedAscending : .orderedDescending
              }
            }
            // Numerically equal (e.g. "01" vs "1"): defer to localizedStandardCompare
            // if raw digit widths differ so leading-zero tie-break matches macOS Finder.
            if (i - aStart) != (j - bStart) {
              return nil
            }
            continue
          }

          if ca == cb {
            i += 1
            j += 1
            continue
          }

          let la = (ca >= 0x41 && ca <= 0x5A) ? (ca + 32) : ca
          let lb = (cb >= 0x41 && cb <= 0x5A) ? (cb + 32) : cb

          if la == lb {
            // Same letter differing only in case: record first tie-break (lowercase < uppercase
            // in Finder/ICU) and continue comparing remaining characters.
            if firstCaseTieBreak == .orderedSame {
              firstCaseTieBreak = ca > cb ? .orderedAscending : .orderedDescending
            }
            i += 1
            j += 1
            continue
          }

          let aAlphaNum = aDigit || (la >= 0x61 && la <= 0x7A)
          let bAlphaNum = bDigit || (lb >= 0x61 && lb <= 0x7A)
          if aAlphaNum && bAlphaNum {
            // In both ASCII and ICU/Finder collation, digits ('0'..'9') sort before letters ('a'..'z').
            return la < lb ? .orderedAscending : .orderedDescending
          }

          // Differing punctuation vs alphanumeric/punctuation: let ICU decide exact locale weight.
          return nil
        }

        if i < n {
          return .orderedDescending
        }
        if j < m {
          return .orderedAscending
        }
        return firstCaseTieBreak
      } ?? nil
    } ?? nil
  }
}

extension ComparisonResult {
  fileprivate var reversed: ComparisonResult {
    switch self {
    case .orderedAscending: return .orderedDescending
    case .orderedDescending: return .orderedAscending
    case .orderedSame: return .orderedSame
    }
  }
}
