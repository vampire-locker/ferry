import Darwin
import Foundation

/// Releases macOS's user-owned camera daemon (`ptpcamerad`) when it exclusively
/// holds an Android USB MTP interface. Abstracted behind a protocol so automated
/// tests never touch real host processes.
public protocol CameraDaemonReleasing: Sendable {
  @discardableResult
  func releaseCameraDaemon() -> Bool
}

/// Pure Darwin/libproc implementation that signals only `ptpcamerad` instances
/// owned by the current desktop user (`getuid()`). Never uses sudo or touches
/// root processes or any unrelated applications.
public struct DarwinCameraDaemonReleaser: CameraDaemonReleasing {
  public init() {}

  @discardableResult
  public func releaseCameraDaemon() -> Bool {
    let pids = Self.currentUserPTPCameraPIDs()
    guard !pids.isEmpty else { return false }

    // Try graceful SIGTERM first so ptpcamerad can drop USB handles cleanly.
    for pid in pids { _ = kill(pid, SIGTERM) }
    if waitForExit(pids, timeoutMilliseconds: 150) { return true }

    // If still blocked inside IOKit, send SIGKILL to release the USB interface
    // before launchd respawns the user agent.
    for pid in pids where Self.isStillPTPCameraDaemon(pid) {
      _ = kill(pid, SIGKILL)
    }
    _ = waitForExit(pids, timeoutMilliseconds: 100)
    return true
  }

  private func waitForExit(_ pids: [pid_t], timeoutMilliseconds: Int) -> Bool {
    let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000.0)
    while Date() < deadline {
      let alive = pids.contains { Self.isStillPTPCameraDaemon($0) }
      if !alive { return true }
      usleep(10_000)
    }
    return !pids.contains { Self.isStillPTPCameraDaemon($0) }
  }

  private static func currentUserPTPCameraPIDs() -> [pid_t] {
    let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
    guard byteCount > 0 else { return [] }
    let capacity = Int(byteCount) / MemoryLayout<pid_t>.stride + 32
    var pids = [pid_t](repeating: 0, count: capacity)
    let actualBytes = pids.withUnsafeMutableBufferPointer { buf in
      proc_listpids(
        UInt32(PROC_ALL_PIDS), 0, buf.baseAddress,
        Int32(buf.count * MemoryLayout<pid_t>.stride))
    }
    guard actualBytes > 0 else { return [] }
    let count = Int(actualBytes) / MemoryLayout<pid_t>.stride
    let me = getuid()
    var matches: [pid_t] = []
    for pid in pids.prefix(count) where pid > 0 {
      if isPTPCameraDaemon(pid: pid, expectedUID: me) {
        matches.append(pid)
      }
    }
    return matches
  }

  private static func isStillPTPCameraDaemon(_ pid: pid_t) -> Bool {
    guard kill(pid, 0) == 0 else { return false }
    return isPTPCameraDaemon(pid: pid, expectedUID: getuid())
  }

  private static func isPTPCameraDaemon(pid: pid_t, expectedUID: uid_t) -> Bool {
    var bsdInfo = proc_bsdinfo()
    let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
    let got = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, infoSize)
    guard got == infoSize, bsdInfo.pbi_uid == expectedUID else { return false }
    var nameBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    let nameLen = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
    if nameLen > 0 {
      let name = String(cString: nameBuffer)
      return name == "ptpcamerad"
    }
    let comm = withUnsafeBytes(of: bsdInfo.pbi_comm) { raw -> String in
      let bytes = raw.prefix { $0 != 0 }
      return String(decoding: bytes, as: UTF8.self)
    }
    return comm == "ptpcamerad"
  }
}
