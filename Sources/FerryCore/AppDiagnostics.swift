import Foundation

/// Strictly redacted diagnostic metadata for user bug reports.
/// Never include usernames, file paths, filenames, device names, or serials.
public struct AppDiagnosticsSnapshot: Equatable, Sendable {
  public let appVersion: String
  public let buildNumber: String
  public let osVersion: String
  public let architecture: String
  public let appearancePreference: String
  public let resolvedAppearance: String
  public let languagePreference: String
  public let resolvedLanguage: String
  public let demoMode: Bool
  public let deviceKind: DeviceKind
  public let connectionState: String
  public let detectedDeviceCount: Int
  public let usbCaptureSupported: Bool
  public let usbCaptureEnabled: Bool
  public let usbCaptureRequiresAdministrator: Bool
  public let passwordlessCameraReleaseEnabled: Bool
  public let pendingDownloadCount: Int
  public let activeLocalTool: String?

  public init(
    appVersion: String,
    buildNumber: String,
    osVersion: String,
    architecture: String,
    appearancePreference: String,
    resolvedAppearance: String,
    languagePreference: String,
    resolvedLanguage: String,
    demoMode: Bool,
    deviceKind: DeviceKind,
    connectionState: String,
    detectedDeviceCount: Int,
    usbCaptureSupported: Bool,
    usbCaptureEnabled: Bool,
    usbCaptureRequiresAdministrator: Bool,
    passwordlessCameraReleaseEnabled: Bool = true,
    pendingDownloadCount: Int,
    activeLocalTool: String?
  ) {
    self.appVersion = appVersion
    self.buildNumber = buildNumber
    self.osVersion = osVersion
    self.architecture = architecture
    self.appearancePreference = appearancePreference
    self.resolvedAppearance = resolvedAppearance
    self.languagePreference = languagePreference
    self.resolvedLanguage = resolvedLanguage
    self.demoMode = demoMode
    self.deviceKind = deviceKind
    self.connectionState = connectionState
    self.detectedDeviceCount = detectedDeviceCount
    self.usbCaptureSupported = usbCaptureSupported
    self.usbCaptureEnabled = usbCaptureEnabled
    self.usbCaptureRequiresAdministrator = usbCaptureRequiresAdministrator
    self.passwordlessCameraReleaseEnabled = passwordlessCameraReleaseEnabled
    self.pendingDownloadCount = pendingDownloadCount
    self.activeLocalTool = activeLocalTool
  }

  public static var currentArchitecture: String {
    #if arch(arm64)
      return "arm64"
    #elseif arch(x86_64)
      return "x86_64"
    #else
      return "unknown"
    #endif
  }

  public static var currentOSVersion: String {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
  }
}

public enum AppDiagnostics {
  public static func format(_ snapshot: AppDiagnosticsSnapshot) -> String {
    let captureSummary: String
    if !snapshot.usbCaptureSupported {
      captureSummary = "unavailable"
    } else if !snapshot.usbCaptureEnabled {
      captureSummary = "disabled"
    } else {
      captureSummary =
        snapshot.usbCaptureRequiresAdministrator ? "enabled (administrator)" : "enabled (system)"
    }
    let version =
      snapshot.buildNumber.isEmpty
      ? "v\(snapshot.appVersion)"
      : "v\(snapshot.appVersion) (\(snapshot.buildNumber))"
    let mode = snapshot.demoMode ? "demo" : snapshot.deviceKind.rawValue
    let localTool = snapshot.activeLocalTool ?? "idle"
    return [
      "Ferry: \(version)",
      "Platform: \(snapshot.osVersion) (\(snapshot.architecture))",
      "Appearance: \(snapshot.appearancePreference) (\(snapshot.resolvedAppearance))",
      "Language: \(snapshot.languagePreference) (\(snapshot.resolvedLanguage))",
      "Source: \(mode)",
      "Connection: \(snapshot.connectionState) (detected: \(snapshot.detectedDeviceCount))",
      "Passwordless Release: \(snapshot.passwordlessCameraReleaseEnabled ? "enabled" : "disabled")",
      "USB Capture: \(captureSummary)",
      "Downloads: \(snapshot.pendingDownloadCount) pending",
      "Local Tool: \(localTool)",
    ].joined(separator: "\n")
  }
}
