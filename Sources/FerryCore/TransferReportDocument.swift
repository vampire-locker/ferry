import Foundation

public struct TransferReportEntry: Identifiable, Equatable, Sendable {
  public enum State: String, Equatable, Sendable {
    case completed
    case skipped
    case failed
    case pending
  }

  public let id: String
  public let filename: String
  public let sourcePath: String
  public let destinationPath: String
  public let relativeDestinationPath: String
  public let size: Int64
  public let state: State
  public let sha256: String
  public let dateSource: String
  public let archiveDate: String
  public let conflictAction: String
  public let warning: String
  public let error: String
}

/// Unified parsed representation of both Android JSON transfer reports (`传输报告.json`)
/// and iOS ImageCaptureCore text reports (`Ferry-iOS-*.txt`).
public struct TransferReportDocument: Equatable, Sendable {
  public enum Platform: Equatable, Sendable {
    case androidMTP
    case appleMedia
    case unknown
  }

  public enum State: Equatable, Sendable {
    case completed
    case cancelled
    case failed
    case running
    case unknown(String)
  }

  public let fileURL: URL
  public let isStructured: Bool
  public let platform: Platform
  public let deviceName: String
  public let state: State
  public let outputPath: String
  public let startedAt: Date?
  public let finishedAt: Date?
  public let errorMessage: String?
  public let reportedBytes: Int64
  public let items: [TransferReportEntry]
  public let rawText: String
  public let truncated: Bool

  public var completedCount: Int { items.filter { $0.state == .completed }.count }
  public var skippedCount: Int { items.filter { $0.state == .skipped }.count }
  public var failedCount: Int { items.filter { $0.state == .failed }.count }
  public var totalBytes: Int64 {
    if reportedBytes > 0 { return reportedBytes }
    return items.reduce(into: Int64(0)) { sum, item in
      if item.state == .completed { sum += max(0, item.size) }
    }
  }

  private static let maxReadBytes = 8 << 20  // 8 MiB safety ceiling

  public static func load(from url: URL) throws -> TransferReportDocument {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let rawData = try handle.read(upToCount: maxReadBytes + 1) ?? Data()
    let truncated = rawData.count > maxReadBytes
    let slice = truncated ? rawData.prefix(maxReadBytes) : rawData
    let rawText = String(decoding: slice, as: UTF8.self)
    let fileDate =
      (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)

    if !truncated, let jsonDoc = parseJSON(data: Data(slice), rawText: rawText, url: url) {
      return jsonDoc
    }
    if let iosDoc = parseIOSText(rawText: rawText, url: url, fileDate: fileDate, truncated: truncated)
    {
      return iosDoc
    }
    return TransferReportDocument(
      fileURL: url,
      isStructured: false,
      platform: .unknown,
      deviceName: "",
      state: .unknown(""),
      outputPath: "",
      startedAt: nil,
      finishedAt: fileDate,
      errorMessage: nil,
      reportedBytes: 0,
      items: [],
      rawText: rawText,
      truncated: truncated)
  }

  // MARK: - Go JSON Report Parser

  private struct GoReportPayload: Decodable {
    let output: String?
    let version: Int?
    let started: String?
    let finished: String?
    let device: String?
    let state: String?
    let error: String?
    let items: [GoReportItem]?
  }

  private struct GoReportItem: Decodable {
    let sourcePath: String?
    let archiveDate: String?
    let archiveDateSource: String?
    let archiveDateWarning: String?
    let creationDateWarning: String?
    let entry: GoReportEntry?
    let path: String?
    let state: String?
    let sha256: String?
    let error: String?
    let conflictAction: String?
  }

  private struct GoReportEntry: Decodable {
    let name: String?
    let size: Int64?
  }

  private static func parseJSON(data: Data, rawText: String, url: URL) -> TransferReportDocument? {
    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("{"),
      let payload = try? JSONDecoder().decode(GoReportPayload.self, from: data),
      payload.items != nil || payload.device != nil || payload.state != nil
    else { return nil }

    let output = payload.output ?? ""
    let entries: [TransferReportEntry] = (payload.items ?? []).enumerated().map { idx, item in
      let dest = item.path ?? ""
      let filename: String
      if let entryName = item.entry?.name, !entryName.isEmpty {
        filename = entryName
      } else if !dest.isEmpty {
        filename = URL(fileURLWithPath: dest).lastPathComponent
      } else {
        filename = item.sourcePath ?? "file-\(idx + 1)"
      }
      let warnings = [item.archiveDateWarning, item.creationDateWarning]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

      return TransferReportEntry(
        id: "json-\(idx)-\(filename)",
        filename: filename,
        sourcePath: item.sourcePath ?? filename,
        destinationPath: dest,
        relativeDestinationPath: relativePath(dest, under: output),
        size: max(0, item.entry?.size ?? 0),
        state: mapItemState(item.state ?? ""),
        sha256: item.sha256 ?? "",
        dateSource: (item.archiveDateSource ?? "").lowercased(),
        archiveDate: item.archiveDate ?? "",
        conflictAction: item.conflictAction ?? "",
        warning: warnings,
        error: item.error ?? "")
    }

    return TransferReportDocument(
      fileURL: url,
      isStructured: true,
      platform: .androidMTP,
      deviceName: payload.device ?? "",
      state: mapReportState(payload.state ?? ""),
      outputPath: output,
      startedAt: parseISO8601(payload.started),
      finishedAt: parseISO8601(payload.finished),
      errorMessage: payload.error?.isEmpty == false ? payload.error : nil,
      reportedBytes: 0,
      items: entries,
      rawText: rawText,
      truncated: false)
  }

  // MARK: - iOS ImageCaptureCore Text Report Parser

  private static func parseIOSText(
    rawText: String, url: URL, fileDate: Date?, truncated: Bool
  ) -> TransferReportDocument? {
    let lines = rawText.components(separatedBy: .newlines)
    guard let first = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
      first.hasPrefix("Ferry Transfer Report")
    else { return nil }

    var deviceName = ""
    var statusRaw = ""
    var outputPath = ""
    var reportedBytes: Int64 = 0
    var items: [TransferReportEntry] = []

    for line in lines.dropFirst() {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { continue }
      if trimmed.hasPrefix("Device: ") {
        deviceName = String(trimmed.dropFirst("Device: ".count))
      } else if trimmed.hasPrefix("Status: ") {
        statusRaw = String(trimmed.dropFirst("Status: ".count))
      } else if trimmed.hasPrefix("Output: ") {
        outputPath = String(trimmed.dropFirst("Output: ".count))
      } else if trimmed.hasPrefix("Bytes: "),
        let value = Int64(trimmed.dropFirst("Bytes: ".count))
      {
        reportedBytes = value
      } else if trimmed.hasPrefix("["),
        let item = parseIOSEntryLine(trimmed, index: items.count, outputPath: outputPath)
      {
        items.append(item)
      }
    }

    return TransferReportDocument(
      fileURL: url,
      isStructured: true,
      platform: first.contains("iOS") ? .appleMedia : .unknown,
      deviceName: deviceName,
      state: mapReportState(statusRaw),
      outputPath: outputPath,
      startedAt: nil,
      finishedAt: fileDate,
      errorMessage: nil,
      reportedBytes: reportedBytes,
      items: items,
      rawText: rawText,
      truncated: truncated)
  }

  /// Parses lines shaped like:
  /// `[ok] IMG_0030.HEIC -> /path/to/IMG_0030.HEIC (1502173 B) [date:EXIF] sha256=<hex>`
  /// from right to left so filenames/paths containing spaces or parentheses parse losslessly.
  private static func parseIOSEntryLine(
    _ line: String, index: Int, outputPath: String
  ) -> TransferReportEntry? {
    guard line.hasPrefix("["), let closeBracket = line.firstIndex(of: "]") else { return nil }
    let statusRaw = String(line[line.index(after: line.startIndex)..<closeBracket])
    var rest = String(line[line.index(after: closeBracket)...]).trimmingCharacters(in: .whitespaces)
    guard let arrowRange = rest.range(of: " -> ") else { return nil }
    let filename = String(rest[..<arrowRange.lowerBound])
    rest = String(rest[arrowRange.upperBound...])

    var sha256 = ""
    if let hashRange = rest.range(of: " sha256=", options: .backwards) {
      sha256 = String(rest[hashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
      rest = String(rest[..<hashRange.lowerBound])
    }

    var dateSource = ""
    if rest.hasSuffix("]"), let dateRange = rest.range(of: " [date:", options: .backwards) {
      let start = dateRange.upperBound
      let end = rest.index(before: rest.endIndex)
      if start <= end {
        dateSource = String(rest[start..<end]).lowercased()
      }
      rest = String(rest[..<dateRange.lowerBound])
    }

    var size: Int64 = 0
    if rest.hasSuffix(" B)"), let parenRange = rest.range(of: " (", options: .backwards) {
      let numStart = parenRange.upperBound
      let numEnd = rest.index(rest.endIndex, offsetBy: -3)
      if numStart < numEnd, let parsed = Int64(rest[numStart..<numEnd]) {
        size = parsed
        rest = String(rest[..<parenRange.lowerBound])
      }
    }

    let destination = rest.trimmingCharacters(in: .whitespaces)
    let mappedState = mapItemState(statusRaw)
    let conflictAction: String
    switch statusRaw.lowercased() {
    case "skipped": conflictAction = "skip"
    case "replaced": conflictAction = "replace"
    default: conflictAction = ""
    }

    return TransferReportEntry(
      id: "ios-\(index)-\(filename)",
      filename: filename,
      sourcePath: filename,
      destinationPath: destination,
      relativeDestinationPath: relativePath(destination, under: outputPath),
      size: size,
      state: mappedState,
      sha256: sha256,
      dateSource: dateSource,
      archiveDate: "",
      conflictAction: conflictAction,
      warning: "",
      error: "")
  }

  // MARK: - Formatting Helpers

  private static func mapReportState(_ raw: String) -> State {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "completed", "ok", "done": return .completed
    case "cancelled", "canceled": return .cancelled
    case "failed", "error": return .failed
    case "running": return .running
    default: return .unknown(raw)
    }
  }

  private static func mapItemState(_ raw: String) -> TransferReportEntry.State {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "ok", "completed", "replaced": return .completed
    case "skipped": return .skipped
    case "failed", "error": return .failed
    default: return .pending
    }
  }

  private static func relativePath(_ fullPath: String, under root: String) -> String {
    guard !fullPath.isEmpty, !root.isEmpty else { return fullPath }
    let cleanRoot = root.hasSuffix("/") ? root : root + "/"
    if fullPath.hasPrefix(cleanRoot) {
      return String(fullPath.dropFirst(cleanRoot.count))
    }
    return fullPath
  }

  private static func parseISO8601(_ value: String?) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: value) { return date }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: value)
  }
}
