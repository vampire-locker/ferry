import Foundation
import XCTest

@testable import FerryCore

private final class StubEngine: EngineRunning, @unchecked Sendable {
  func events(for request: EngineRequest, demo: Bool) -> AsyncThrowingStream<EngineEvent, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func cancel() {}
  func shutdown() {}
}

private final class StubUSBMonitor: USBMonitoring {
  var onChange: ((Set<UInt64>) -> Void)?
  var devices: Set<UInt64> = []
  var choices: [USBDeviceChoice] = []
  func start() throws {}
  func stop() {}
}

final class DeviceSourceAndDiagnosticsTests: XCTestCase {
  func testDeviceCapabilitiesAndDescriptorsDifferentiateSources() throws {
    XCTAssertTrue(DeviceCapabilities.androidMTP.supportsFullFileSystem)
    XCTAssertTrue(DeviceCapabilities.androidMTP.requiresTemporaryUSBCapture)
    XCTAssertFalse(DeviceCapabilities.appleMedia.supportsFullFileSystem)
    XCTAssertFalse(DeviceCapabilities.appleMedia.requiresTemporaryUSBCapture)
    XCTAssertTrue(DeviceCapabilities.appleMedia.supportsDurableRecovery)

    let monitor = StubUSBMonitor()
    let target = try XCTUnwrap(
      USBDeviceTarget(locationID: 0x0213_0000, vendorID: 1, productID: 2, serialNumber: "abc"))
    monitor.choices = [USBDeviceChoice(id: 99, name: "Pixel", target: target)]
    let source = AndroidMTPDeviceSource(runner: StubEngine(), usbMonitor: monitor)

    let usbDevices = source.discoveredDevices(demo: false)
    XCTAssertEqual(usbDevices.count, 1)
    XCTAssertEqual(usbDevices[0].kind, .androidMTP)
    XCTAssertEqual(usbDevices[0].name, "Pixel")
    XCTAssertEqual(usbDevices[0].subtitle, "USB 2-1.3")

    let demoDevices = source.discoveredDevices(demo: true)
    XCTAssertEqual(demoDevices.count, 1)
    XCTAssertEqual(demoDevices[0].kind, .demo)
    XCTAssertFalse(demoDevices[0].capabilities.requiresTemporaryUSBCapture)
  }

  func testDiagnosticsSummaryFormattingIsRedactedAndStructured() {
    let snapshot = AppDiagnosticsSnapshot(
      appVersion: "0.0.2",
      buildNumber: "2",
      osVersion: "macOS 15.2.0",
      architecture: "arm64",
      appearancePreference: "system",
      resolvedAppearance: "dark",
      languagePreference: "en",
      resolvedLanguage: "en",
      demoMode: false,
      deviceKind: .androidMTP,
      connectionState: "connected",
      detectedDeviceCount: 1,
      usbCaptureSupported: true,
      usbCaptureEnabled: true,
      usbCaptureRequiresAdministrator: true,
      pendingDownloadCount: 2,
      activeLocalTool: "archive")
    let text = AppDiagnostics.format(snapshot)
    XCTAssertTrue(text.contains("Ferry: v0.0.2 (2)"))
    XCTAssertTrue(text.contains("Platform: macOS 15.2.0 (arm64)"))
    XCTAssertTrue(text.contains("Appearance: system (dark)"))
    XCTAssertTrue(text.contains("Language: en (en)"))
    XCTAssertTrue(text.contains("Source: androidMTP"))
    XCTAssertTrue(text.contains("Connection: connected (detected: 1)"))
    XCTAssertTrue(text.contains("Passwordless Release: enabled"))
    XCTAssertTrue(text.contains("USB Capture: enabled (administrator)"))
    XCTAssertTrue(text.contains("Downloads: 2 pending"))
    XCTAssertTrue(text.contains("Local Tool: archive"))
    XCTAssertFalse(text.contains("/Users/"))
  }

  func testDirectoryCategoryBreakdownCountsSinglePassIndependentlyOfMediaFilter() throws {
    let entries = try JSONDecoder().decode(
      [RemoteEntry].self,
      from: Data(
        """
        [
          {"id":1,"storageID":1,"name":"DCIM","isDirectory":true,"size":0,"modified":0},
          {"id":2,"storageID":1,"name":"IMG_001.jpg","isDirectory":false,"size":1000,"modified":1700000000},
          {"id":3,"storageID":1,"name":"VID_001.mp4","isDirectory":false,"size":4000,"modified":1700000000},
          {"id":4,"storageID":1,"name":"notes.txt","isDirectory":false,"size":-1,"modified":1700000000},
          {"id":5,"storageID":1,"name":".hidden.jpg","isDirectory":false,"size":500,"modified":1700000000}
        ]
        """.utf8))
    let input = DirectoryFilterInput(
      entries: entries, yearIndex: DirectoryYearIndex(entries), yearFilter: .all,
      mediaFilter: .images, showHiddenFiles: false, query: "")
    let result = input.evaluate(checkCancellation: {})
    XCTAssertEqual(result.entries.map(\.id), [2])
    XCTAssertEqual(result.categoryBreakdown.folders, 1)
    XCTAssertEqual(result.categoryBreakdown.images, 1)
    XCTAssertEqual(result.categoryBreakdown.videos, 1)
    XCTAssertEqual(result.categoryBreakdown.others, 1)
    XCTAssertEqual(result.categoryBreakdown.imageBytes, 1000)
    XCTAssertEqual(result.categoryBreakdown.videoBytes, 4000)
    XCTAssertEqual(result.categoryBreakdown.otherBytes, 0)
    XCTAssertTrue(result.categoryBreakdown.hasUnknownSizes)
    XCTAssertEqual(result.categoryBreakdown.total, 4)

    let withHidden = DirectoryFilterInput(
      entries: entries, yearIndex: DirectoryYearIndex(entries), yearFilter: .all,
      mediaFilter: .all, showHiddenFiles: true, query: ""
    ).evaluate(checkCancellation: {})
    XCTAssertEqual(withHidden.categoryBreakdown.images, 2)
    XCTAssertEqual(withHidden.categoryBreakdown.imageBytes, 1500)
  }

  func testRuntimeLanguageSwitchingUpdatesL10nImmediately() {
    defer { L10n.resetRuntimeLanguage() }
    L10n.setLanguage(.simplifiedChinese)
    XCTAssertEqual(L10n.languageIdentifier, "zh-Hans")
    XCTAssertEqual(L10n.text("手机文件"), "手机文件")

    L10n.setLanguage(.english)
    XCTAssertEqual(L10n.languageIdentifier, "en")
    XCTAssertEqual(L10n.text("手机文件"), "Phone Files")
    XCTAssertEqual(L10n.text("共 \(3) 项"), "3 items")

    L10n.setLanguage(.simplifiedChinese)
    XCTAssertEqual(L10n.languageIdentifier, "zh-Hans")
    XCTAssertEqual(L10n.text("手机文件"), "手机文件")
  }
}
