import FerryCore
import Foundation

/// Centralizes UserDefaults keys and persistence for FerryApp settings.
struct AppPreferencesStore {
  static let showHiddenFilesKey = "showHiddenFiles"
  static let viewModeKey = "browserViewMode"
  static let frequentDirectoriesKey = "frequentDirectories.v1"
  static let createDownloadFolderKey = "createDownloadFolder"
  static let usePhotoCreationDateKey = "usePhotoCreationDate"
  static let archivePhotosByMonthKey = "archivePhotosByMonth"
  static let archiveVideosByMonthKey = "archiveVideosByMonth"
  static let sidebarCollapsedKey = "sidebarCollapsed"
  static let recentLocalToolFoldersKey = "recentLocalToolFolders.v1"

  let defaults: UserDefaults

  init(_ defaults: UserDefaults) {
    self.defaults = defaults
  }

  var allowUSBCapture: Bool {
    get { defaults.object(forKey: EngineRunner.usbCapturePreferenceKey) as? Bool ?? true }
    nonmutating set { defaults.set(newValue, forKey: EngineRunner.usbCapturePreferenceKey) }
  }

  var allowPasswordlessCameraRelease: Bool {
    get {
      defaults.object(forKey: EngineRunner.passwordlessCameraReleasePreferenceKey) as? Bool ?? true
    }
    nonmutating set {
      defaults.set(newValue, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)
    }
  }

  var exportLivePhotoCompanion: Bool {
    get {
      defaults.object(forKey: AppleMediaEngineRunner.exportLivePhotoCompanionPreferenceKey) as? Bool
        ?? true
    }
    nonmutating set {
      defaults.set(newValue, forKey: AppleMediaEngineRunner.exportLivePhotoCompanionPreferenceKey)
    }
  }

  var languagePreference: AppLanguage {
    get {
      AppLanguage(rawValue: defaults.string(forKey: L10n.languagePreferenceKey) ?? "") ?? .system
    }
    nonmutating set {
      defaults.set(newValue.rawValue, forKey: L10n.languagePreferenceKey)
      if newValue == .system {
        defaults.removeObject(forKey: "AppleLanguages")
      } else {
        defaults.set([newValue.rawValue], forKey: "AppleLanguages")
      }
    }
  }

  var appearance: AppAppearance {
    get {
      AppAppearance(rawValue: defaults.string(forKey: AppAppearance.preferenceKey) ?? "") ?? .system
    }
    nonmutating set { defaults.set(newValue.rawValue, forKey: AppAppearance.preferenceKey) }
  }

  var showHiddenFiles: Bool {
    get { defaults.bool(forKey: Self.showHiddenFilesKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.showHiddenFilesKey) }
  }

  var createDownloadFolder: Bool {
    get { defaults.bool(forKey: Self.createDownloadFolderKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.createDownloadFolderKey) }
  }

  var usePhotoCreationDate: Bool {
    get { defaults.bool(forKey: Self.usePhotoCreationDateKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.usePhotoCreationDateKey) }
  }

  var archivePhotosByMonth: Bool {
    get { defaults.bool(forKey: Self.archivePhotosByMonthKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.archivePhotosByMonthKey) }
  }

  var archiveVideosByMonth: Bool {
    get { defaults.bool(forKey: Self.archiveVideosByMonthKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.archiveVideosByMonthKey) }
  }

  var viewMode: BrowserViewMode {
    get { BrowserViewMode(rawValue: defaults.string(forKey: Self.viewModeKey) ?? "") ?? .list }
    nonmutating set { defaults.set(newValue.rawValue, forKey: Self.viewModeKey) }
  }

  var sidebarCollapsed: Bool {
    get { defaults.bool(forKey: Self.sidebarCollapsedKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.sidebarCollapsedKey) }
  }

  var destination: URL {
    get { DownloadDestination.restore(from: defaults) }
    nonmutating set { defaults.set(newValue.path, forKey: DownloadDestination.preferenceKey) }
  }

  var frequentDirectoriesData: Data? {
    get { defaults.data(forKey: Self.frequentDirectoriesKey) }
    nonmutating set {
      if let newValue { defaults.set(newValue, forKey: Self.frequentDirectoriesKey) }
    }
  }

  var recentLocalToolFolderPaths: [String] {
    get { defaults.stringArray(forKey: Self.recentLocalToolFoldersKey) ?? [] }
    nonmutating set { defaults.set(newValue, forKey: Self.recentLocalToolFoldersKey) }
  }
}
