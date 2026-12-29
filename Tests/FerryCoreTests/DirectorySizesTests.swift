import Foundation
import XCTest

@testable import FerryCore

final class DirectorySizesTests: XCTestCase {
  private let entries = [
    RemoteEntry(id: 1, storageID: 1, name: "folder", isDirectory: true, size: 0, modified: 0),
    RemoteEntry(id: 2, storageID: 1, name: "file", isDirectory: false, size: -1, modified: 100),
  ]

  func testUnknownSizeAndValidatedMergeByID() throws {
    XCTAssertFalse(entries[1].hasKnownSize)
    XCTAssertEqual(entries[1].sizeDescription, L10n.text("未读取"))
    let merged = try DirectorySizes.applying(
      [
        RemoteObjectSize(id: 2, size: 8_589_934_592), RemoteObjectSize(id: 99, size: 10),
      ], to: entries)
    XCTAssertEqual(merged.map(\.id), [1, 2])
    XCTAssertEqual(merged[1].size, 8_589_934_592)
    XCTAssertEqual(merged[1].name, "file")
    XCTAssertEqual(merged[1].modified, 100)
    XCTAssertEqual(merged[0].size, 0)
    XCTAssertTrue(merged.allSatisfy(\.hasKnownSize))
    XCTAssertThrowsError(try DirectorySizes.applying([], to: entries))
    XCTAssertThrowsError(try DirectorySizes.applying([.init(id: 2, size: -1)], to: entries))
    XCTAssertThrowsError(
      try DirectorySizes.applying([.init(id: 2, size: 1), .init(id: 2, size: 2)], to: entries))
    XCTAssertThrowsError(
      try DirectorySizes.applying(
        [.init(id: 2, size: 10)], to: entries, checkCancellation: { throw CancellationError() }))
  }

  func testProtocolKeepsLegacyDefaultAndEncodesFastListing() throws {
    let legacy = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(EngineRequest(operation: "list")))
        as? [String: Any])
    XCTAssertNil(legacy["includeSizes"])
    for include in [false, true] {
      let request = EngineRequest(operation: "list", includeSizes: include)
      let object = try XCTUnwrap(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
      XCTAssertEqual(object["includeSizes"] as? Bool, include)
    }
    let event = try JSONDecoder().decode(
      EngineEvent.self,
      from: Data("{\"type\":\"sized\",\"sizes\":[{\"id\":2,\"size\":8589934592}]}".utf8))
    XCTAssertEqual(event.sizes?.first?.size, 8_589_934_592)
  }

  func testFramerRetainsPartialLineAfterCompleteEventsAcrossChunks() throws {
    var framer = EventFramer()
    let first = try framer.append(
      Data("\n{\"type\":\"status\"}\n{\"type\":\"listed\",\"message\":\"".utf8))
    XCTAssertEqual(first.map(\.type), ["status"])
    let text = String(repeating: "照片😀", count: 100_000)
    let payload = Data((text + "\"}\n{\"type\":\"ready\"}\n").utf8)
    var events: [EngineEvent] = []
    for offset in stride(from: 0, to: payload.count, by: 1023) {
      events += try framer.append(payload.subdata(in: offset..<min(offset + 1023, payload.count)))
    }
    try framer.finish()
    XCTAssertEqual(events.map(\.type), ["listed", "ready"])
    XCTAssertEqual(events[0].message, text)
  }

  func testUnknownModifiedAndValidatedDateMergeByID() throws {
    let staged = [
      RemoteEntry(id: 1, storageID: 1, name: "folder", isDirectory: true, size: 0, modified: 0),
      RemoteEntry(id: 2, storageID: 1, name: "photo.jpg", isDirectory: false, size: -1, modified: -1),
    ]
    XCTAssertTrue(staged[0].hasKnownModified)
    XCTAssertFalse(staged[1].hasKnownModified)
    let merged = try DirectoryDates.applying(
      [
        RemoteObjectDate(id: 1, modified: 1_700_000_000),
        RemoteObjectDate(id: 2, modified: 1_760_000_000),
        RemoteObjectDate(id: 99, modified: 1_750_000_000),
      ], to: staged)
    XCTAssertEqual(merged[0].modified, 1_700_000_000)
    XCTAssertEqual(merged[1].modified, 1_760_000_000)
    XCTAssertEqual(merged[1].size, -1)
    XCTAssertTrue(merged.allSatisfy(\.hasKnownModified))
    XCTAssertThrowsError(try DirectoryDates.applying([], to: staged))
    XCTAssertThrowsError(try DirectoryDates.applying([.init(id: 2, modified: -1)], to: staged))
    XCTAssertThrowsError(
      try DirectoryDates.applying(
        [.init(id: 2, modified: 10), .init(id: 2, modified: 20)], to: staged))
    XCTAssertThrowsError(
      try DirectoryDates.applying(
        [.init(id: 2, modified: 10)], to: staged, checkCancellation: { throw CancellationError() }))
  }

  func testProtocolEncodesIncludeModifiedAndDecodesDatedEvent() throws {
    let legacy = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(EngineRequest(operation: "list")))
        as? [String: Any])
    XCTAssertNil(legacy["includeModified"])
    for include in [false, true] {
      let request = EngineRequest(operation: "list", includeModified: include)
      let object = try XCTUnwrap(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
      XCTAssertEqual(object["includeModified"] as? Bool, include)
    }
    let event = try JSONDecoder().decode(
      EngineEvent.self,
      from: Data("{\"type\":\"dated\",\"dates\":[{\"id\":2,\"modified\":1760000000}]}".utf8))
    XCTAssertEqual(event.type, "dated")
    XCTAssertEqual(event.dates?.first?.id, 2)
    XCTAssertEqual(event.dates?.first?.modified, 1_760_000_000)
  }

  func testFastNaturalSortExtensionMatchingAndLargeDirectoryPipeline() throws {
    let samples = [
      "IMG_20250101_000001.jpg",
      "IMG_20250101_000002.JPG",
      "IMG_20250101_000010.jpg",
      "img_20250101_000002.jpg",
      "IMG_20250101_000002_1.jpg",
      "IMG_001.jpg",
      "IMG_1.jpg",
      "IMG_01.jpg",
      "VID_20261022_093000.mp4",
      "0dc2da281dce97288b739308b293771c1627560.jpg",
      "3a5f47479f22a5b50f829e5fb1a50883.mp4",
      "7eaef1dc858920595b3b3190a572cf40.mp4",
      "a-1.jpg",
      "a_1.jpg",
      "a 1.jpg",
      ".nomedia",
      "..foo",
      ".hidden.JPG",
      "照片1.jpg",
      "照片10.jpg",
      "照片2.jpg",
    ]
    let entries = samples.enumerated().map { idx, name in
      RemoteEntry(
        id: UInt32(idx + 1), storageID: 1, name: name, isDirectory: false, size: 10, modified: 100)
    }
    let fastSorted = DirectoryOrdering.sorted(entries, using: DirectoryOrdering.defaultOrder)
    let referenceSorted = entries.sorted { lhs, rhs in
      let cmp = lhs.name.localizedStandardCompare(rhs.name)
      if cmp != .orderedSame { return cmp == .orderedAscending }
      return lhs.id < rhs.id
    }
    XCTAssertEqual(fastSorted.map(\.name), referenceSorted.map(\.name))

    // Verify zero-bridging extension extraction matches NSString.pathExtension edge cases.
    XCTAssertFalse(RemoteEntry.isImageFilename(".nomedia"))
    XCTAssertFalse(RemoteEntry.isImageFilename("..jpg"))
    XCTAssertFalse(RemoteEntry.isImageFilename("foo."))
    XCTAssertTrue(RemoteEntry.isImageFilename(".hidden.JPG"))
    XCTAssertTrue(RemoteEntry.isImageFilename("照片.HEIC"))
    XCTAssertTrue(RemoteEntry.isVideoFilename("VID_2026.MP4"))

    // Verify unloaded modified dates (including partial visible-row inspection) do not
    // pollute year options with misleading partial or bogus "Unknown date" counts.
    let unloaded = [
      RemoteEntry(id: 1, storageID: 1, name: "a.jpg", isDirectory: false, size: -1, modified: -1),
      RemoteEntry(id: 2, storageID: 1, name: "b.mp4", isDirectory: false, size: -1, modified: -1),
    ]
    let partiallyInspected = try DirectoryMetadata.applying(
      [
        RemoteEntry(
          id: 1, storageID: 1, name: "a.jpg", isDirectory: false, size: 4096,
          modified: 1_760_000_000),
        RemoteEntry(
          id: 2, storageID: 99, name: "wrong-storage.mp4", isDirectory: false, size: 999,
          modified: 1_760_000_000),
      ], to: unloaded)
    XCTAssertEqual(partiallyInspected[0].size, 4096)
    XCTAssertEqual(partiallyInspected[0].modified, 1_760_000_000)
    XCTAssertEqual(partiallyInspected[1].size, -1)
    XCTAssertEqual(partiallyInspected[1].modified, -1)
    let phase1 = DirectoryFilterInput(
      entries: partiallyInspected, yearIndex: DirectoryYearIndex(partiallyInspected),
      yearFilter: .all, mediaFilter: .all, showHiddenFiles: false, query: ""
    ).evaluate(checkCancellation: {})
    XCTAssertEqual(phase1.yearOptions.map(\.filter), [.all])
    XCTAssertEqual(phase1.monthOptions.map(\.filter), [.all])

    // Verify 45,071-entry sort + yearIndex + initial filter stays fast.
    var large: [RemoteEntry] = []
    large.reserveCapacity(45_071)
    for i in 0..<45_071 {
      let yearOffset = Int64(i % 6) * 365 * 86_400
      let isVid = (i % 20) == 0
      let name = isVid
        ? "VID_202\(i % 6)0\((i % 9) + 1)15_\(100000 + i).mp4"
        : "IMG_202\(i % 6)0\((i % 9) + 1)15_\(100000 + i).jpg"
      large.append(
        RemoteEntry(
          id: UInt32(i + 1), storageID: 1, name: name, isDirectory: false, size: -1,
          modified: 1_577_836_800 + yearOffset))
    }
    let start = CFAbsoluteTimeGetCurrent()
    let sorted = DirectoryOrdering.sorted(large, using: DirectoryOrdering.defaultOrder)
    let index = DirectoryYearIndex(sorted)
    let filtered = DirectoryFilterInput(
      entries: sorted, yearIndex: index, yearFilter: .all, mediaFilter: .all,
      showHiddenFiles: false, query: ""
    ).evaluate(checkCancellation: {})
    let elapsed = CFAbsoluteTimeGetCurrent() - start
    XCTAssertEqual(filtered.entries.count, 45_071)
    XCTAssertGreaterThan(filtered.yearOptions.count, 1)
    #if DEBUG
      XCTAssertLessThan(elapsed, 10.0, "45k pipeline unexpectedly slow in debug: \(elapsed)s")
    #else
      XCTAssertLessThan(elapsed, 1.5, "45k pipeline unexpectedly slow in release: \(elapsed)s")
    #endif
  }
}
