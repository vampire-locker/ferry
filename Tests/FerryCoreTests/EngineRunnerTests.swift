import Foundation
import XCTest

@testable import FerryCore

final class EngineRunnerTests: XCTestCase {
  func testDemoVideoArchiveUsesSeparateOptionAndPreservesOtherMedia() async throws {
    guard let executable = ProcessInfo.processInfo.environment["FERRY_TEST_ENGINE"] else {
      throw XCTSkip("Run scripts/test.sh to provide the synthetic-device helper")
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ferry-video-archive-\(UUID().uuidString)")
    let destination = root.appendingPathComponent("output")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = EngineRunner(executable: URL(fileURLWithPath: executable))
    defer { runner.shutdown() }
    var key: String?
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: true) {
      if event.type == "connected" { key = event.deviceKey }
    }
    var request = EngineRequest(
      operation: "download", deviceKey: try XCTUnwrap(key), storageID: 1,
      objectIDs: [111, 112, 103],
      destination: destination.path, downloadID: UUID().uuidString, downloadAction: "begin",
      downloadLayout: "direct", reportDirectory: root.appendingPathComponent("reports").path,
      usePhotoCreationDate: true, archiveVideosByMonth: true)
    var reportURL: URL?
    var finished = false
    for _ in 0..<8 {
      for try await event in runner.events(for: request, demo: true) {
        XCTAssertNotEqual(event.type, "error", event.message ?? "")
        if let path = event.reportPath { reportURL = URL(fileURLWithPath: path) }
        if event.type == "completed" { finished = true }
      }
      if finished { break }
      request.downloadAction = "next"
    }
    XCTAssertTrue(finished)
    let report = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: try XCTUnwrap(reportURL)))
        as? [String: Any])
    let items = try XCTUnwrap(report["items"] as? [[String: Any]])
    XCTAssertEqual(items.count, 3)
    let video = try XCTUnwrap(items.first { ($0["entry"] as? [String: Any])?["id"] as? Int == 112 })
    // The bundled movie's valid container date differs from its phone modification date.
    XCTAssertEqual(video["archiveDateSource"] as? String, "container")
    XCTAssertEqual(video["sourcePath"] as? String, "演示视频.mp4")
    XCTAssertNil(video["photoCreationTime"])
    XCTAssertNil(video["creationDateWarning"])
    let date = try XCTUnwrap(
      ISO8601DateFormatter().date(from: try XCTUnwrap(video["archiveDate"] as? String)))
    let components = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
    let expected = String(
      format: "%04d/%02d月/演示视频.mp4", try XCTUnwrap(components.year), try XCTUnwrap(components.month)
    )
    XCTAssertEqual(video["path"] as? String, expected)
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: destination.appendingPathComponent(expected).path))
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: destination.appendingPathComponent("演示照片.png").path))
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: destination.appendingPathComponent("记录-103.txt").path))
    let attributes = try FileManager.default.attributesOfItem(
      atPath: destination.appendingPathComponent(expected).path)
    XCTAssertEqual((attributes[.modificationDate] as? Date)?.timeIntervalSince1970, 1_760_000_000)
  }
  func testRecoveryCannotLaunchANewHelper() async throws {
    let runner = EngineRunner(executable: URL(fileURLWithPath: "/nonexistent-ferry-resume-test"))
    defer { runner.shutdown() }
    for action in ["resume", "restart", "recover"] {
      do {
        for try await _ in runner.events(
          for: EngineRequest(operation: "download", downloadAction: action), demo: true)
        {}
        XCTFail("Recovery should reject a missing session")
      } catch {
        XCTAssertEqual(error.localizedDescription, L10n.text("恢复信息已失效，请在本次手机连接内继续，或重新选择未完成文件。"))
      }
    }
    XCTAssertNil(runner.sessionIdentifier)
  }
  func testSteppedDownloadAllowsBrowsingOnSameHelper() async throws {
    guard let path = ProcessInfo.processInfo.environment["FERRY_TEST_ENGINE"] else {
      throw XCTSkip("Run scripts/test.sh to include the helper integration test")
    }
    let runner = EngineRunner(executable: URL(fileURLWithPath: path))
    defer { runner.shutdown() }
    var key = ""
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: true) {
      key = event.deviceKey ?? key
    }
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: destination) }
    var request = EngineRequest(
      operation: "download", deviceKey: key, storageID: 1,
      objectIDs: [30], destination: destination.path, downloadID: "swift-job",
      downloadAction: "begin")
    var output: String?
    var types: [String] = []
    for try await event in runner.events(for: request, demo: true) {
      types.append(event.type)
      output = event.output ?? output
    }
    XCTAssertEqual(types.last, "yielded")
    var listed = false
    for try await event in runner.events(
      for: EngineRequest(operation: "list", deviceKey: key, storageID: 1), demo: true)
    {
      listed = listed || event.type == "listed"
    }
    XCTAssertTrue(listed)
    request.downloadAction = "next"
    types = []
    for try await event in runner.events(for: request, demo: true) { types.append(event.type) }
    XCTAssertEqual(types.last, "completed")
    XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(output)))
  }

  func testChangingUSBTargetWaitsForPreviousHelperCleanup() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let helper = directory.appendingPathComponent("target-helper")
    let script = """
      #!/bin/sh
      trap '' TERM
      trap 'sleep 0.1; touch "$0.cleaned"' EXIT
      while read request; do
        case "$request" in
          *'"operation":"finish"'*) printf '%s\\n' '{"type":"completed"}'; exit 0 ;;
        esac
        state=pending
        if [ -e "$0.cleaned" ]; then state=cleaned; fi
        printf '{"type":"connected","deviceName":"%s","message":"%s"}\\n' "$$" "$state"
        printf '%s\\n' '{"type":"ready"}'
      done
      """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let runner = EngineRunner(executable: helper)
    defer { runner.shutdown() }
    let first = try XCTUnwrap(
      USBDeviceTarget(
        locationID: 0x0210_0000,
        vendorID: 10, productID: 20, serialNumber: "first"))
    let second = try XCTUnwrap(
      USBDeviceTarget(
        locationID: 0x0220_0000,
        vendorID: 10, productID: 20, serialNumber: "second"))
    var pids: [String] = []
    for target in [first, second] {
      for try await event in runner.events(
        for: EngineRequest(operation: "list", usbTarget: target), demo: true)
      {
        if let pid = event.deviceName { pids.append(pid) }
        if target == second { XCTAssertEqual(event.message, "cleaned") }
      }
    }
    XCTAssertEqual(pids.count, 2)
    XCTAssertNotEqual(pids.first, pids.last)
    for try await _ in runner.events(
      for: EngineRequest(operation: "finish", usbTarget: second), demo: true)
    {}
  }

  func testStatusArrivesBeforeProcessFinishes() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let helper = directory.appendingPathComponent("status-helper")
    let script =
      "#!/bin/sh\nread request\nprintf '%s\\n' '{\"type\":\"status\",\"message\":\"正在读取文件名\"}'\nsleep 2\nprintf '%s\\n' '{\"type\":\"listed\"}'\n"
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let runner = EngineRunner(executable: helper)
    let start = Date()
    var receivedStatus = false
    for try await event in runner.events(for: EngineRequest(operation: "list"), demo: false) {
      if event.type == "status" {
        receivedStatus = true
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5, "状态提示必须在目录读取完成前到达")
      }
    }
    XCTAssertTrue(receivedStatus)
  }

  func testDiagnosticEventsDoNotCompleteOrLeakIntoUIRequests() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let helper = directory.appendingPathComponent("diagnostic-helper")
    let script = """
      #!/bin/sh
      while read request; do
        printf '%s\n' '{"type":"diagnostic","message":"directory property=dc0b elapsed=1s entries=50000"}'
        printf '%s\n' '{"type":"listed","entries":[]}'
        printf '%s\n' '{"type":"diagnostic","message":"directory bulk completed"}'
        printf '%s\n' '{"type":"ready"}'
      done
      """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let runner = EngineRunner(executable: helper)
    defer { runner.shutdown() }
    for _ in 0..<2 {
      var types: [String] = []
      for try await event in runner.events(for: EngineRequest(operation: "list"), demo: true) {
        types.append(event.type)
      }
      XCTAssertEqual(types, ["listed"])
    }
  }

  func testMissingHelperReportsFailure() async {
    let runner = EngineRunner(executable: URL(fileURLWithPath: "/no-such-ferry-helper"))
    do {
      for try await _ in runner.events(for: EngineRequest(operation: "connect"), demo: true) {}
      XCTFail("missing helper unexpectedly succeeded")
    } catch {
      XCTAssertEqual(
        error.localizedDescription, L10n.text("找不到传输引擎，请运行 scripts/build-app.sh 重新构建应用。"))
    }
  }

  func testRealHelperConnectAndList() async throws {
    guard let path = ProcessInfo.processInfo.environment["FERRY_TEST_ENGINE"] else {
      throw XCTSkip("Run scripts/test.sh to include the helper integration test")
    }
    let runner = EngineRunner(executable: URL(fileURLWithPath: path))
    var connected: EngineEvent?
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: true) {
      if event.type == "connected" { connected = event }
    }
    let key = try XCTUnwrap(connected?.deviceKey)
    XCTAssertEqual(connected?.storages?.count, 1)
    var entries: [RemoteEntry] = []
    for try await event in runner.events(
      for: EngineRequest(operation: "list", deviceKey: key, storageID: 1), demo: true)
    {
      if event.type == "listed" { entries = event.entries ?? [] }
    }
    XCTAssertEqual(entries.count, 3)
    XCTAssertEqual(entries.filter(\.isDirectory).count, 2)
  }

  func testPersistentFastListingThenSizesAndAnotherRequest() async throws {
    guard let path = ProcessInfo.processInfo.environment["FERRY_TEST_ENGINE"] else {
      throw XCTSkip("Run scripts/test.sh to include the helper integration test")
    }
    let runner = EngineRunner(executable: URL(fileURLWithPath: path))
    defer { runner.shutdown() }
    var key = ""
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: true) {
      key = event.deviceKey ?? key
    }
    var entries: [RemoteEntry] = []
    for try await event in runner.events(
      for: EngineRequest(
        operation: "list", deviceKey: key, storageID: 1, parentID: 10, includeSizes: false),
      demo: true)
    {
      if event.type == "listed" { entries = event.entries ?? [] }
    }
    XCTAssertEqual(entries.count, 12)
    XCTAssertTrue(entries.allSatisfy { !$0.hasKnownSize })
    var sizes: [RemoteObjectSize] = []
    for try await event in runner.events(
      for: EngineRequest(operation: "sizes", deviceKey: key, storageID: 1, parentID: 10), demo: true
    ) {
      if event.type == "sized" { sizes = event.sizes ?? [] }
    }
    XCTAssertEqual(sizes.count, 12)
    XCTAssertTrue(try DirectorySizes.applying(sizes, to: entries).allSatisfy(\.hasKnownSize))
    var complete = false
    for try await event in runner.events(
      for: EngineRequest(operation: "list", deviceKey: key, storageID: 1, includeSizes: true),
      demo: true)
    {
      if event.type == "listed" { complete = event.entries?.allSatisfy(\.hasKnownSize) == true }
    }
    XCTAssertTrue(complete, "sized must be followed by ready before session reuse")
  }

  func testCrashAfterTerminalEventStillFails() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let helper = directory.appendingPathComponent("crash-helper")
    let script = "#!/bin/sh\nread request\nprintf '%s\\n' '{\"type\":\"connected\"}'\nexit 7\n"
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    let runner = EngineRunner(executable: helper)
    do {
      for try await _ in runner.events(for: EngineRequest(operation: "connect"), demo: true) {}
      XCTFail("crashed process unexpectedly succeeded")
    } catch {
      XCTAssertEqual(error.localizedDescription, L10n.text("传输引擎意外退出（\(7)），请重新连接手机。"))
    }
  }

  func testPlainConnectionSucceedsWithoutReleasingCameraDaemonOrAuthorizing() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "ferry.test.plain.\(UUID().uuidString)"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set(true, forKey: EngineRunner.usbCapturePreferenceKey)
    prefs.set(true, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)

    let helper = directory.appendingPathComponent("plain-helper")
    let script = """
      #!/bin/sh
      args="$*"
      while read request; do
        case "$request" in
          *'"operation":"connect"'*)
            printf '{"type":"connected","deviceName":"%s","deviceKey":"k1","storages":[]}\\n' "$args"
            printf '%s\\n' '{"type":"ready"}'
            ;;
          *'"operation":"list"'*)
            printf '%s\\n' '{"type":"listed","entries":[]}'
            printf '%s\\n' '{"type":"ready"}'
            ;;
        esac
      done
      """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    let releaser = MockCameraDaemonReleaser(shouldRelease: true)
    let runner = EngineRunner(
      executable: helper, preferences: prefs, cameraDaemonReleaser: releaser)
    defer { runner.shutdown() }

    var connectedArgs = ""
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: false) {
      if event.type == "connected" { connectedArgs = event.deviceName ?? "" }
    }
    XCTAssertEqual(connectedArgs, "--serve")
    XCTAssertEqual(releaser.callCount, 0)
    let sessionID = try XCTUnwrap(runner.sessionIdentifier)

    var listed = false
    for try await event in runner.events(
      for: EngineRequest(operation: "list", deviceKey: "k1", storageID: 1), demo: false)
    {
      if event.type == "listed" { listed = true }
    }
    XCTAssertTrue(listed)
    XCTAssertEqual(runner.sessionIdentifier, sessionID)
    XCTAssertEqual(releaser.callCount, 0)
  }

  func testUSBBusyTriggersPasswordlessCameraReleaseAndReusesPlainSession() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "ferry.test.pwless.\(UUID().uuidString)"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set(true, forKey: EngineRunner.usbCapturePreferenceKey)
    prefs.set(true, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)

    let marker = directory.appendingPathComponent("released")
    let helper = directory.appendingPathComponent("busy-then-ok-helper")
    let script = """
      #!/bin/sh
      args="$*"
      while read request; do
        if [ ! -e "\(marker.path)" ]; then
          printf '%s\\n' '{"type":"error","state":"usb_busy","message":"USB busy"}'
          exit 1
        fi
        case "$request" in
          *'"operation":"connect"'*)
            printf '{"type":"connected","deviceName":"%s","deviceKey":"k1","storages":[]}\\n' "$args"
            printf '%s\\n' '{"type":"ready"}'
            ;;
          *'"operation":"list"'*)
            printf '%s\\n' '{"type":"listed","entries":[]}'
            printf '%s\\n' '{"type":"ready"}'
            ;;
        esac
      done
      """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    let releaser = MockCameraDaemonReleaser(shouldRelease: true) {
      FileManager.default.createFile(atPath: marker.path, contents: Data())
    }
    let runner = EngineRunner(
      executable: helper, preferences: prefs, cameraDaemonReleaser: releaser)
    defer { runner.shutdown() }

    var statuses: [String] = []
    var connectedArgs = ""
    for try await event in runner.events(for: EngineRequest(operation: "connect"), demo: false) {
      if event.type == "status", let msg = event.message { statuses.append(msg) }
      if event.type == "connected" { connectedArgs = event.deviceName ?? "" }
      XCTAssertNotEqual(event.type, "error")
    }
    XCTAssertEqual(releaser.callCount, 1)
    XCTAssertTrue(statuses.contains(L10n.text("检测到系统相机服务占用 USB，正在免密释放接口…")))
    XCTAssertEqual(connectedArgs, "--serve")
    let sessionID = try XCTUnwrap(runner.sessionIdentifier)

    var listed = false
    for try await event in runner.events(
      for: EngineRequest(operation: "list", deviceKey: "k1", storageID: 1), demo: false)
    {
      if event.type == "listed" { listed = true }
    }
    XCTAssertTrue(listed)
    XCTAssertEqual(runner.sessionIdentifier, sessionID)
    XCTAssertEqual(releaser.callCount, 1)
  }

  func testPasswordlessCameraReleaseRespectsIOSGuardAndPreferenceAndAbsence() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let invocations = directory.appendingPathComponent("invocations")
    let helper = directory.appendingPathComponent("always-busy-helper")
    let script = """
      #!/bin/sh
      echo x >> "\(invocations.path)"
      read request
      printf '%s\\n' '{"type":"error","state":"usb_busy","message":"USB busy"}'
      exit 1
      """
    try Data(script.utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

    // 1. Active iOS session guard blocks releasing ptpcamerad.
    let suiteA = "ferry.test.guard.\(UUID().uuidString)"
    let prefsA = try XCTUnwrap(UserDefaults(suiteName: suiteA))
    defer { prefsA.removePersistentDomain(forName: suiteA) }
    prefsA.set(false, forKey: EngineRunner.usbCapturePreferenceKey)
    prefsA.set(true, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)
    let releaserA = MockCameraDaemonReleaser(shouldRelease: true)
    let runnerA = EngineRunner(
      executable: helper, preferences: prefsA, cameraDaemonReleaser: releaserA,
      canReleaseCameraDaemon: { false })
    defer { runnerA.shutdown() }
    var statesA: [String] = []
    for try await event in runnerA.events(for: EngineRequest(operation: "connect"), demo: false) {
      if event.type == "error", let state = event.state { statesA.append(state) }
    }
    XCTAssertEqual(statesA, ["usb_busy"])
    XCTAssertEqual(releaserA.callCount, 0)

    // 2. User preference off blocks releasing ptpcamerad.
    let suiteB = "ferry.test.prefoff.\(UUID().uuidString)"
    let prefsB = try XCTUnwrap(UserDefaults(suiteName: suiteB))
    defer { prefsB.removePersistentDomain(forName: suiteB) }
    prefsB.set(false, forKey: EngineRunner.usbCapturePreferenceKey)
    prefsB.set(false, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)
    let releaserB = MockCameraDaemonReleaser(shouldRelease: true)
    let runnerB = EngineRunner(
      executable: helper, preferences: prefsB, cameraDaemonReleaser: releaserB)
    defer { runnerB.shutdown() }
    var statesB: [String] = []
    for try await event in runnerB.events(for: EngineRequest(operation: "connect"), demo: false) {
      if event.type == "error", let state = event.state { statesB.append(state) }
    }
    XCTAssertEqual(statesB, ["usb_busy"])
    XCTAssertEqual(releaserB.callCount, 0)

    // 3. When no ptpcamerad exists (e.g. another app holds USB), do not emit misleading status or loop.
    try? FileManager.default.removeItem(at: invocations)
    let suiteC = "ferry.test.absent.\(UUID().uuidString)"
    let prefsC = try XCTUnwrap(UserDefaults(suiteName: suiteC))
    defer { prefsC.removePersistentDomain(forName: suiteC) }
    prefsC.set(false, forKey: EngineRunner.usbCapturePreferenceKey)
    prefsC.set(true, forKey: EngineRunner.passwordlessCameraReleasePreferenceKey)
    let releaserC = MockCameraDaemonReleaser(shouldRelease: false)
    let runnerC = EngineRunner(
      executable: helper, preferences: prefsC, cameraDaemonReleaser: releaserC)
    defer { runnerC.shutdown() }
    var statusesC: [String] = []
    var statesC: [String] = []
    for try await event in runnerC.events(for: EngineRequest(operation: "connect"), demo: false) {
      if event.type == "status", let msg = event.message { statusesC.append(msg) }
      if event.type == "error", let state = event.state { statesC.append(state) }
    }
    XCTAssertEqual(statesC, ["usb_busy"])
    XCTAssertEqual(releaserC.callCount, 1)
    XCTAssertTrue(statusesC.isEmpty)
    let lines = try String(contentsOf: invocations, encoding: .utf8).split(separator: "\n")
    XCTAssertEqual(lines.count, 1)
  }
}

private final class MockCameraDaemonReleaser: CameraDaemonReleasing, @unchecked Sendable {
  private let lock = NSLock()
  private var _callCount = 0
  private let shouldRelease: Bool
  private let onRelease: (@Sendable () -> Void)?

  init(shouldRelease: Bool, onRelease: (@Sendable () -> Void)? = nil) {
    self.shouldRelease = shouldRelease
    self.onRelease = onRelease
  }

  var callCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return _callCount
  }

  @discardableResult
  func releaseCameraDaemon() -> Bool {
    lock.lock()
    _callCount += 1
    lock.unlock()
    if shouldRelease {
      onRelease?()
    }
    return shouldRelease
  }
}
