import CryptoKit
import Foundation

/// Companion QuickTime movie attached to an iOS Live Photo still image.
public struct AppleMediaCompanionVideo: Sendable, Hashable {
  public let id: UInt32
  public let name: String
  public let size: Int64
  public let modified: Int64
  public let creationDate: Date?
  public let modificationDate: Date?

  public init(
    id: UInt32,
    name: String,
    size: Int64,
    modified: Int64,
    creationDate: Date? = nil,
    modificationDate: Date? = nil
  ) {
    self.id = id
    self.name = name
    self.size = size
    self.modified = modified
    self.creationDate = creationDate
    self.modificationDate = modificationDate
  }
}

/// Immutable descriptor for one media file discovered on an Apple iOS device.
public struct AppleMediaItemMetadata: Sendable, Hashable {
  public let id: UInt32
  public let identifier: String
  public let name: String
  public let size: Int64
  public let modified: Int64
  public let creationDate: Date?
  public let modificationDate: Date?
  public let uti: String?
  public let groupUUID: String?
  public let sidecarIdentifiers: [String]
  public let companionVideo: AppleMediaCompanionVideo?

  public init(
    id: UInt32,
    identifier: String,
    name: String,
    size: Int64,
    modified: Int64,
    creationDate: Date? = nil,
    modificationDate: Date? = nil,
    uti: String? = nil,
    groupUUID: String? = nil,
    sidecarIdentifiers: [String] = [],
    companionVideo: AppleMediaCompanionVideo? = nil
  ) {
    self.id = id
    self.identifier = identifier
    self.name = name
    self.size = size
    self.modified = modified
    self.creationDate = creationDate
    self.modificationDate = modificationDate
    self.uti = uti
    self.groupUUID = groupUUID
    self.sidecarIdentifiers = sidecarIdentifiers
    self.companionVideo = companionVideo
  }

  public var isLivePhoto: Bool { companionVideo != nil }

  public func withCompanion(_ companion: AppleMediaCompanionVideo?) -> AppleMediaItemMetadata {
    AppleMediaItemMetadata(
      id: id,
      identifier: identifier,
      name: name,
      size: size,
      modified: modified,
      creationDate: creationDate,
      modificationDate: modificationDate,
      uti: uti,
      groupUUID: groupUUID,
      sidecarIdentifiers: sidecarIdentifiers,
      companionVideo: companion)
  }

  public func toRemoteEntry(storageID: UInt32 = 1) -> RemoteEntry {
    let combinedSize: Int64
    if let companion = companionVideo, size >= 0, companion.size >= 0 {
      combinedSize = size + companion.size
    } else {
      combinedSize = size
    }
    return RemoteEntry(
      id: id, storageID: storageID, name: name, isDirectory: false,
      size: combinedSize, modified: modified, isLivePhoto: isLivePhoto ? true : nil)
  }
}

/// Pairs iOS Live Photo still images (.HEIC/.JPG) with their companion .MOV
/// clips discovered through ImageCaptureCore (`sidecarFiles`, `groupUUID`, or
/// matching base filename & capture timestamp), folding the companion video
/// into the photo item so browsing, filtering, previewing, and exporting never
/// split a Live Photo apart.
public enum AppleMediaLivePhotoMatcher {
  public static func pair(_ rawItems: [AppleMediaItemMetadata]) -> [AppleMediaItemMetadata] {
    var images: [Int] = []
    var movs: [Int] = []
    for (index, item) in rawItems.enumerated() {
      if RemoteEntry.isImageFilename(item.name) {
        images.append(index)
      } else if isCompanionMovieCandidate(item) {
        movs.append(index)
      }
    }
    guard !images.isEmpty, !movs.isEmpty else { return rawItems }

    var movByIdentifier: [String: Int] = [:]
    var movsByGroup: [String: [Int]] = [:]
    var movsByStem: [String: [Int]] = [:]
    for idx in movs {
      let item = rawItems[idx]
      if !item.identifier.isEmpty { movByIdentifier[item.identifier] = idx }
      if let group = item.groupUUID, !group.isEmpty {
        movsByGroup[group, default: []].append(idx)
      }
      let stem = normalizedStem(item.name)
      if !stem.isEmpty {
        movsByStem[stem, default: []].append(idx)
      }
    }

    var pairedMovForImage: [Int: Int] = [:]
    var claimedMovs = Set<Int>()

    // Pass 1: Explicit ImageCaptureCore sidecarFiles relationship.
    for imgIdx in images {
      let img = rawItems[imgIdx]
      guard !img.sidecarIdentifiers.isEmpty else { continue }
      for sidecarID in img.sidecarIdentifiers {
        if let movIdx = movByIdentifier[sidecarID], !claimedMovs.contains(movIdx) {
          pairedMovForImage[imgIdx] = movIdx
          claimedMovs.insert(movIdx)
          break
        }
      }
    }

    // Pass 2: Shared ImageCaptureCore groupUUID (prefer matching stem first).
    for imgIdx in images where pairedMovForImage[imgIdx] == nil {
      let img = rawItems[imgIdx]
      guard let group = img.groupUUID, !group.isEmpty, let candidates = movsByGroup[group] else {
        continue
      }
      let available = candidates.filter { !claimedMovs.contains($0) }
      guard !available.isEmpty else { continue }
      let imgStem = normalizedStem(img.name)
      let chosen =
        available.first { normalizedStem(rawItems[$0].name) == imgStem }
        ?? (available.count == 1 ? available[0] : nil)
      if let movIdx = chosen {
        pairedMovForImage[imgIdx] = movIdx
        claimedMovs.insert(movIdx)
      }
    }

    // Pass 3: Identical base filename (e.g. IMG_1234.HEIC + IMG_1234.MOV) within 5 seconds.
    for imgIdx in images where pairedMovForImage[imgIdx] == nil {
      let img = rawItems[imgIdx]
      let stem = normalizedStem(img.name)
      guard !stem.isEmpty, let candidates = movsByStem[stem] else { continue }
      let available = candidates.filter { movIdx in
        guard !claimedMovs.contains(movIdx) else { return false }
        return timestampsCompatible(img, rawItems[movIdx])
      }
      if available.count == 1 {
        pairedMovForImage[imgIdx] = available[0]
        claimedMovs.insert(available[0])
      }
    }

    var result: [AppleMediaItemMetadata] = []
    result.reserveCapacity(rawItems.count - claimedMovs.count)
    for (index, item) in rawItems.enumerated() {
      if claimedMovs.contains(index) { continue }
      if let movIdx = pairedMovForImage[index] {
        let mov = rawItems[movIdx]
        let companion = AppleMediaCompanionVideo(
          id: mov.id,
          name: mov.name,
          size: mov.size,
          modified: mov.modified,
          creationDate: mov.creationDate,
          modificationDate: mov.modificationDate)
        result.append(item.withCompanion(companion))
      } else {
        result.append(item)
      }
    }
    return result
  }

  private static func isCompanionMovieCandidate(_ item: AppleMediaItemMetadata) -> Bool {
    let ext = (item.name as NSString).pathExtension.lowercased()
    if ext == "mov" { return true }
    if let uti = item.uti?.lowercased(), uti == "com.apple.quicktime-movie" { return true }
    return false
  }

  private static func normalizedStem(_ name: String) -> String {
    (name as NSString).deletingPathExtension.lowercased()
  }

  private static func timestampsCompatible(
    _ lhs: AppleMediaItemMetadata, _ rhs: AppleMediaItemMetadata
  ) -> Bool {
    if let d1 = lhs.creationDate ?? lhs.modificationDate,
      let d2 = rhs.creationDate ?? rhs.modificationDate
    {
      return abs(d1.timeIntervalSince(d2)) <= 5.0
    }
    if lhs.modified > 0 && rhs.modified > 0 {
      return abs(lhs.modified - rhs.modified) <= 5
    }
    return true
  }
}

/// Metadata for a discovered Apple iOS device (never opens a session during discovery).
public struct AppleMediaDeviceInfo: Sendable, Hashable {
  public let uuid: String
  public let token: UInt64
  public let name: String
  public let vendorID: UInt16
  public let productID: UInt16
  public let locationID: UInt32
  public let serialNumber: String
  public let isAccessRestricted: Bool
  public let iCloudPhotosEnabled: Bool

  public init(
    uuid: String,
    name: String,
    vendorID: UInt16 = USBDeviceTarget.appleVendorID,
    productID: UInt16 = 0,
    locationID: UInt32 = 0,
    serialNumber: String = "",
    isAccessRestricted: Bool = false,
    iCloudPhotosEnabled: Bool = false
  ) {
    self.uuid = uuid
    self.token = Self.stableToken(for: uuid)
    self.name = name
    self.vendorID = vendorID
    self.productID = productID
    self.locationID = locationID
    self.serialNumber = serialNumber
    self.isAccessRestricted = isAccessRestricted
    self.iCloudPhotosEnabled = iCloudPhotosEnabled
  }

  public static func stableToken(for uuid: String) -> UInt64 {
    let raw = "apple:\(uuid)"
    return SHA256.hash(data: Data(raw.utf8)).prefix(8).reduce(UInt64(0)) {
      ($0 << 8) | UInt64($1)
    }
  }

  public var deviceKey: String { "apple:\(uuid)" }

  public var recoveryIdentity: String {
    let serial = serialNumber.isEmpty ? uuid : serialNumber
    return "apple:\(serial)"
  }

  public func toChoice() -> USBDeviceChoice {
    let target = USBDeviceTarget(
      locationID: locationID, vendorID: vendorID, productID: productID,
      serialNumber: serialNumber.isEmpty ? uuid : serialNumber)
    return USBDeviceChoice(
      id: token,
      name: name.isEmpty ? L10n.text("iPhone / iPad") : name,
      target: target,
      kind: .appleMedia,
      appleUUID: uuid)
  }
}

/// Strictly read-only session abstraction for an Apple iOS device (backed by
/// ImageCaptureCore in production and synthetic fixtures in automated tests).
public protocol AppleMediaDeviceSession: AnyObject, Sendable {
  var info: AppleMediaDeviceInfo { get }

  func openAndLoadCatalog(
    cancellation: PhotoRepairCancellation,
    onStatus: @escaping @Sendable (String) -> Void
  ) async throws -> [AppleMediaItemMetadata]

  func requestThumbnailData(for itemID: UInt32, maxPixelSize: Int) async throws -> Data?

  func downloadFile(
    itemID: UInt32,
    into directory: URL,
    filename: String,
    cancellation: PhotoRepairCancellation,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> URL

  func close() async
}

/// Discovers Apple iOS devices and creates strictly read-only sessions on demand.
public protocol AppleMediaSessionProvider: AnyObject, Sendable {
  func allDiscoveredDevices() -> [AppleMediaDeviceInfo]
  func deviceInfo(forUUID uuid: String) -> AppleMediaDeviceInfo?
  func makeSession(forUUID uuid: String) -> (any AppleMediaDeviceSession)?
}

/// Recognizes Apple device routing keys across connect, browse, preview, and download requests.
public enum AppleMediaRoute {
  public static let keyPrefix = "apple:"
  public static let storageID: UInt32 = 1

  public static func isAppleRequest(_ request: EngineRequest) -> Bool {
    if request.deviceKey.hasPrefix(keyPrefix) { return true }
    if request.usbTarget?.isAppleDevice == true { return true }
    return false
  }

  public static func uuid(from request: EngineRequest) -> String? {
    if request.deviceKey.hasPrefix(keyPrefix) {
      let value = String(request.deviceKey.dropFirst(keyPrefix.count))
      return value.isEmpty ? nil : value
    }
    if let target = request.usbTarget, target.isAppleDevice, !target.serialNumber.isEmpty {
      return target.serialNumber
    }
    return nil
  }
}
