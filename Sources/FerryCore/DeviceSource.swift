import Foundation

/// High-level source category for read-only device imports.
/// Adding iOS/camera media sources via ImageCaptureCore extends this enum
/// without changing the Android USB/MTP helper protocol.
public enum DeviceKind: String, Codable, Hashable, Sendable {
  case androidMTP
  case appleMedia
  case demo
}

/// Capabilities exposed by a read-only device source so the UI adapts without
/// hardcoding Android MTP assumptions across every view.
public struct DeviceCapabilities: Equatable, Hashable, Sendable {
  public let supportsDirectoryTree: Bool
  public let supportsFullFileSystem: Bool
  public let supportsOnDemandSizes: Bool
  public let requiresTemporaryUSBCapture: Bool
  public let supportsDurableRecovery: Bool

  public init(
    supportsDirectoryTree: Bool,
    supportsFullFileSystem: Bool,
    supportsOnDemandSizes: Bool,
    requiresTemporaryUSBCapture: Bool,
    supportsDurableRecovery: Bool
  ) {
    self.supportsDirectoryTree = supportsDirectoryTree
    self.supportsFullFileSystem = supportsFullFileSystem
    self.supportsOnDemandSizes = supportsOnDemandSizes
    self.requiresTemporaryUSBCapture = requiresTemporaryUSBCapture
    self.supportsDurableRecovery = supportsDurableRecovery
  }

  public static let androidMTP = DeviceCapabilities(
    supportsDirectoryTree: true,
    supportsFullFileSystem: true,
    supportsOnDemandSizes: true,
    requiresTemporaryUSBCapture: true,
    supportsDurableRecovery: true)

  public static let appleMedia = DeviceCapabilities(
    supportsDirectoryTree: false,
    supportsFullFileSystem: false,
    supportsOnDemandSizes: false,
    requiresTemporaryUSBCapture: false,
    supportsDurableRecovery: true)

  public static let demo = DeviceCapabilities(
    supportsDirectoryTree: true,
    supportsFullFileSystem: true,
    supportsOnDemandSizes: true,
    requiresTemporaryUSBCapture: false,
    supportsDurableRecovery: true)
}

/// Normalized device entry shown in the device selector across device kinds.
public struct DeviceDescriptor: Identifiable, Hashable, Sendable {
  public let id: String
  public let kind: DeviceKind
  public let name: String
  public let subtitle: String?
  public let capabilities: DeviceCapabilities
  public let usbChoice: USBDeviceChoice?

  public init(
    id: String, kind: DeviceKind, name: String, subtitle: String? = nil,
    capabilities: DeviceCapabilities, usbChoice: USBDeviceChoice? = nil
  ) {
    self.id = id
    self.kind = kind
    self.name = name
    self.subtitle = subtitle
    self.capabilities = capabilities
    self.usbChoice = usbChoice
  }

  public static func androidUSB(_ choice: USBDeviceChoice) -> DeviceDescriptor {
    DeviceDescriptor(
      id: "usb:\(choice.id)",
      kind: .androidMTP,
      name: choice.name,
      subtitle: choice.target.map { "USB \($0.routeDescription)" },
      capabilities: .androidMTP,
      usbChoice: choice)
  }

  public static func appleMedia(_ choice: USBDeviceChoice) -> DeviceDescriptor {
    DeviceDescriptor(
      id: "apple:\(choice.appleUUID ?? String(choice.id))",
      kind: .appleMedia,
      name: choice.name,
      subtitle: L10n.text("iOS 相册"),
      capabilities: .appleMedia,
      usbChoice: choice)
  }

  public static func from(_ choice: USBDeviceChoice) -> DeviceDescriptor {
    switch choice.kind {
    case .appleMedia: return .appleMedia(choice)
    case .androidMTP: return .androidUSB(choice)
    case .demo: return .demoDevice()
    }
  }

  public static func demoDevice() -> DeviceDescriptor {
    DeviceDescriptor(
      id: "demo",
      kind: .demo,
      name: L10n.text("演示 Android 手机"),
      subtitle: L10n.text("示例数据"),
      capabilities: .demo)
  }
}

/// Abstraction boundary for read-only device backends. Android MTP uses the
/// isolated ferry-engine helper + IOKit monitor; Apple iOS devices use native
/// ImageCaptureCore under the same capability contract.
public protocol ReadOnlyDeviceSource: AnyObject {
  var kind: DeviceKind { get }
  var capabilities: DeviceCapabilities { get }
  var runner: any EngineRunning { get }
  var usbMonitor: any USBMonitoring { get }
  func discoveredDevices(demo: Bool) -> [DeviceDescriptor]
}

public final class AndroidMTPDeviceSource: ReadOnlyDeviceSource {
  public let kind: DeviceKind = .androidMTP
  public let capabilities: DeviceCapabilities = .androidMTP
  public let runner: any EngineRunning
  public let usbMonitor: any USBMonitoring

  public init(runner: any EngineRunning, usbMonitor: any USBMonitoring) {
    self.runner = runner
    self.usbMonitor = usbMonitor
  }

  public func discoveredDevices(demo: Bool) -> [DeviceDescriptor] {
    if demo { return [.demoDevice()] }
    return usbMonitor.choices.map(DeviceDescriptor.from)
  }
}

/// Unified multi-source device provider coordinating Android USB/MTP and native
/// Apple ImageCaptureCore media devices under one serial session contract.
public final class HybridDeviceSource: ReadOnlyDeviceSource {
  public let kind: DeviceKind = .androidMTP
  public let capabilities: DeviceCapabilities = .androidMTP
  public let runner: any EngineRunning
  public let usbMonitor: any USBMonitoring

  public init(runner: any EngineRunning, usbMonitor: any USBMonitoring) {
    self.runner = runner
    self.usbMonitor = usbMonitor
  }

  public func discoveredDevices(demo: Bool) -> [DeviceDescriptor] {
    if demo { return [.demoDevice()] }
    return usbMonitor.choices.map(DeviceDescriptor.from)
  }
}
