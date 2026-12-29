import CryptoKit
import FerryCore
import Foundation

/// Manages per-device frequent directory records, separating verified durable
/// devices from session-only devices without a reliable USB serial number.
struct FrequentDirectoriesCoordinator {
  private var persistentHistory: FrequentDirectoryHistory
  private var sessionHistory = FrequentDirectoryHistory()
  private(set) var deviceID: String?
  private(set) var persistVisits = false
  // Only valid for the active connection. Persistent records never store MTP handles.
  private var sessionPaths: [UUID: [FolderLocation]] = [:]

  init(data: Data?) {
    persistentHistory = FrequentDirectoryHistory(data: data)
  }

  mutating func resetConnection() {
    deviceID = nil
    persistVisits = false
    sessionHistory = FrequentDirectoryHistory()
    sessionPaths.removeAll()
  }

  mutating func configure(deviceKey: String, demo: Bool, usbTarget: USBDeviceTarget?) {
    if demo {
      deviceID = "demo:\(deviceKey)"
      persistVisits = true
    } else if let target = usbTarget, !target.serialNumber.isEmpty {
      let identity =
        "\(deviceKey)\u{0}\(target.vendorID)\u{0}\(target.productID)\u{0}\(target.serialNumber)"
      deviceID = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
      persistVisits = true
    } else {
      // Without a verified USB serial, identical models cannot be reliably
      // distinguished. Keep history within this connection rather than guessing.
      deviceID = "session:\(UUID().uuidString)"
      persistVisits = false
    }
  }

  mutating func visibleEntries(includeHidden: Bool) -> [FrequentDirectory] {
    guard let deviceID else { return [] }
    let history = persistVisits ? persistentHistory : sessionHistory
    let valid = Set(history.entries(for: deviceID, includeHidden: true, limit: 200).map(\.id))
    sessionPaths = sessionPaths.filter { valid.contains($0.key) }
    return history.entries(for: deviceID, includeHidden: includeHidden)
  }

  mutating func recordVisit(
    storageID: UInt32, storageName: String, folders: [FolderLocation],
    persist: (Data) -> Void
  ) {
    guard let deviceID, !folders.isEmpty else { return }
    let components = folders.map(\.name)
    if persistVisits {
      persistentHistory.record(
        deviceID: deviceID, storageID: storageID, storageName: storageName, components: components)
      if let data = persistentHistory.encoded() { persist(data) }
    } else {
      sessionHistory.record(
        deviceID: deviceID, storageID: storageID, storageName: storageName, components: components)
    }
    let history = persistVisits ? persistentHistory : sessionHistory
    if let entry = history.entries(for: deviceID, includeHidden: true, limit: 200)
      .first(where: { $0.storageID == storageID && Self.samePath($0.components, components) })
    {
      sessionPaths[entry.id] = folders
    }
  }

  mutating func remove(_ id: UUID, persist: (Data) -> Void) {
    if persistVisits {
      persistentHistory.remove(id: id)
      if let data = persistentHistory.encoded() { persist(data) }
    } else {
      sessionHistory.remove(id: id)
    }
    sessionPaths[id] = nil
  }

  func cachedSessionPath(for id: UUID) -> [FolderLocation]? {
    sessionPaths[id]
  }

  func isCurrent(_ entry: FrequentDirectory, storageID: UInt32, folders: [FolderLocation]) -> Bool {
    entry.deviceID == deviceID && entry.storageID == storageID
      && Self.samePath(entry.components, folders.map(\.name))
  }

  func isStorageAvailable(_ entry: FrequentDirectory, in storages: [DeviceStorage]) -> Bool {
    entry.deviceID == deviceID && storages.contains { $0.id == entry.storageID }
  }

  func belongsToCurrentDevice(_ entry: FrequentDirectory) -> Bool {
    entry.deviceID == deviceID
  }

  static func samePath(_ left: [String], _ right: [String]) -> Bool {
    left.count == right.count && zip(left, right).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
  }
}
