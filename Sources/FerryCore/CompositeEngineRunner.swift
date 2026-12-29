import Foundation

/// Routes device requests between the isolated Android USB/MTP Go helper and
/// native Apple ImageCaptureCore sessions, enforcing a strict single-active-device
/// session invariant across both backends.
public final class CompositeEngineRunner: EngineRunning, @unchecked Sendable {
  private enum ActiveBackend {
    case android
    case apple
  }

  private let android: any EngineRunning
  private let apple: any EngineRunning
  private let lock = NSLock()
  private var activeBackend: ActiveBackend = .android

  public init(android: any EngineRunning, apple: any EngineRunning) {
    self.android = android
    self.apple = apple
  }

  public var usbCaptureSupported: Bool { android.usbCaptureSupported }
  public var usbCaptureRequiresAdministrator: Bool { android.usbCaptureRequiresAdministrator }

  public var sessionIdentifier: UUID? {
    lock.lock()
    let backend = activeBackend
    lock.unlock()
    switch backend {
    case .android: return android.sessionIdentifier
    case .apple: return apple.sessionIdentifier
    }
  }

  public func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<
    EngineEvent, Error
  > {
    let target: ActiveBackend = (!demo && AppleMediaRoute.isAppleRequest(request)) ? .apple : .android
    lock.lock()
    let previous = activeBackend
    activeBackend = target
    lock.unlock()

    // Guarantee only one active device session exists across Android and Apple.
    if previous != target {
      switch previous {
      case .android: android.disconnect()
      case .apple: apple.disconnect()
      }
    }

    switch target {
    case .android:
      return android.events(for: request, demo: demo)
    case .apple:
      return apple.events(for: request, demo: false)
    }
  }

  public func cancel() {
    android.cancel()
    apple.cancel()
  }

  public func disconnect() {
    android.disconnect()
    apple.disconnect()
  }

  public func shutdown() {
    android.shutdown()
    apple.shutdown()
  }
}
