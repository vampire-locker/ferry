import Foundation

/// Combines Android USB/MTP monitoring (IOKit) and Apple iOS monitoring
/// (ImageCaptureCore) into a single unified device list for AppModel.
public final class CompositeDeviceMonitor: USBMonitoring {
  public var onChange: ((Set<UInt64>) -> Void)?
  public private(set) var devices: Set<UInt64> = []
  public private(set) var choices: [USBDeviceChoice] = []

  private let monitors: [any USBMonitoring]
  private var started = false

  public init(monitors: [any USBMonitoring]) {
    self.monitors = monitors
  }

  public func start() throws {
    guard !started else { return }
    started = true
    for monitor in monitors {
      monitor.onChange = { [weak self] _ in self?.recompute() }
    }
    var firstError: Error?
    var anyStarted = false
    for monitor in monitors {
      do {
        try monitor.start()
        anyStarted = true
      } catch {
        if firstError == nil { firstError = error }
      }
    }
    recompute()
    if !anyStarted, let firstError {
      started = false
      throw firstError
    }
  }

  public func stop() {
    guard started else { return }
    started = false
    for monitor in monitors {
      monitor.onChange = nil
      monitor.stop()
    }
    devices = []
    choices = []
  }

  private func recompute() {
    var byID: [UInt64: USBDeviceChoice] = [:]
    for monitor in monitors {
      for choice in monitor.choices {
        if byID[choice.id] == nil {
          byID[choice.id] = choice
        }
      }
    }
    let nextChoices = byID.values.sorted { lhs, rhs in
      if lhs.label == rhs.label { return lhs.id < rhs.id }
      return lhs.label < rhs.label
    }
    let nextDevices = Set(nextChoices.map(\.id))
    guard nextChoices != choices || nextDevices != devices else { return }
    choices = nextChoices
    devices = nextDevices
    onChange?(devices)
  }
}
