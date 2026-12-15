import XCTest
@testable import CarrelCore

func tempDir() -> URL {
  let u = FileManager.default.temporaryDirectory.appendingPathComponent("carrel-" + UUID().uuidString)
  try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
  return u
}

func json(_ s: String) -> Data { Data(s.utf8) }

/// A document as a dictionary, to compare without caring about key order.
func obj(_ d: Data?) -> NSDictionary? { d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } }

func t(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000 + seconds) }

final class DocStoreTests: XCTestCase {
  func testRoundTrip() throws {
    let s = DocStore(local: tempDir(), shared: nil)
    try s.set("concepts/c1", json(#"{"title": "Consumer surplus", "body": "$\\int_0^q (P(x) - p)\\,dx$ ü"}"#))
    let all = try s.list("concepts")
    XCTAssertEqual(Array(all.keys), ["c1"])
    XCTAssertEqual(obj(all["c1"]), ["title": "Consumer surplus", "body": "$\\int_0^q (P(x) - p)\\,dx$ ü"])
  }

  func testSubcollection() throws {
    let s = DocStore(local: tempDir(), shared: nil)
    try s.set("concepts/c1", json(#"{"title": "a"}"#))
    try s.set("concepts/c1/chat/k1", json(#"{"turns": []}"#))
    XCTAssertEqual(Array(try s.list("concepts").keys), ["c1"])
    XCTAssertEqual(Array(try s.list("concepts/c1/chat").keys), ["k1"])
  }

  func testUpdate() throws {
    let s = DocStore(local: tempDir(), shared: nil)
    try s.set("concepts/c1", json(#"{"title": "a", "status": "new"}"#), at: t(0))
    try s.update("concepts/c1", json(#"{"status": "got"}"#), at: t(1))
    XCTAssertEqual(obj(try s.list("concepts")["c1"]), ["title": "a", "status": "got"])
    XCTAssertThrowsError(try s.update("concepts/c2", json(#"{"status": "got"}"#))) { XCTAssertEqual($0 as? DocError, .missing) }
    try s.delete("concepts/c1", at: t(2))
    XCTAssertThrowsError(try s.update("concepts/c1", json(#"{"status": "got"}"#))) { XCTAssertEqual($0 as? DocError, .missing) }
  }

  func testTwoDevices() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"n": 1}"#), at: t(0))
    try b.set("concepts/y", json(#"{"n": 2}"#), at: t(1))
    a.sync(); b.sync()
    XCTAssertEqual(Set(try a.list("concepts").keys), ["x", "y"])
    XCTAssertEqual(Set(try b.list("concepts").keys), ["x", "y"])
  }

  func testNewerWins() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"v": "old"}"#), at: t(0))
    b.sync()
    try b.set("concepts/x", json(#"{"v": "new"}"#), at: t(5))
    a.sync()
    XCTAssertEqual(obj(try a.list("concepts")["x"]), ["v": "new"])
  }

  func testOlderNeverOverwrites() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"v": "app"}"#), at: t(0))
    try b.set("concepts/x", json(#"{"v": "import"}"#), at: Date(timeIntervalSince1970: 0.001))
    b.sync(); a.sync()
    XCTAssertEqual(obj(try a.list("concepts")["x"]), ["v": "app"])
    XCTAssertEqual(obj(try b.list("concepts")["x"]), ["v": "app"])
  }

  /// A write made here is never dropped, even when the clock has stepped back behind this device's copy.
  func testSetAfterClockStepsBack() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"v": 1}"#), at: t(10))
    try a.set("concepts/x", json(#"{"v": 2}"#), at: t(5))
    XCTAssertEqual(obj(try a.list("concepts")["x"]), ["v": 2])
    b.sync()
    XCTAssertEqual(obj(try b.list("concepts")["x"]), ["v": 2])   // and it is the later copy in the shared folder too
  }

  func testDeleteStaysDeleted() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"v": 1}"#), at: t(0))
    b.sync()
    XCTAssertEqual(try b.list("concepts").count, 1)
    try a.delete("concepts/x", at: t(1))
    b.sync(); a.sync(); b.sync()
    XCTAssertEqual(try a.list("concepts").count, 0)
    XCTAssertEqual(try b.list("concepts").count, 0)   // B's own copy did not bring it back
  }

  func testDeleteSameMillisecond() throws {
    let s = DocStore(local: tempDir(), shared: nil)
    try s.set("concepts/x", json(#"{"v": 1}"#), at: t(0))
    try s.delete("concepts/x", at: t(0))
    XCTAssertEqual(try s.list("concepts").count, 0)
  }

  func testSharedMissing() throws {
    let shared = tempDir().appendingPathComponent("later")
    let s = DocStore(local: tempDir(), shared: shared)
    XCTAssertNoThrow(try s.set("concepts/x", json(#"{"v": 1}"#)))
    s.sync()
    XCTAssertFalse(FileManager.default.fileExists(atPath: shared.path))   // not made
    try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
    s.sync()
    XCTAssertTrue(FileManager.default.fileExists(atPath: shared.appendingPathComponent("concepts/x.json").path))
  }

  func testDamagedFile() throws {
    let local = tempDir(), shared = tempDir()
    let s = DocStore(local: local, shared: shared)
    try s.set("concepts/x", json(#"{"v": 1}"#))
    let bad = local.appendingPathComponent("concepts/bad.json")
    try json(#"{"data": {"v"#).write(to: bad)
    try json(#"{"data": null, "updatedAt": 1}"#).write(to: local.appendingPathComponent("concepts/odd.json"))
    XCTAssertEqual(Array(try s.list("concepts").keys), ["x"])
    s.sync()
    XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: shared.appendingPathComponent("concepts/bad.json").path))
  }

  func testBadPath() throws {
    let s = DocStore(local: tempDir(), shared: nil)
    for p in ["../x", "a", "a/b/c", "a/.b", ""] {
      XCTAssertThrowsError(try s.set(p, json("{}")), p) { XCTAssertEqual($0 as? DocError, .badPath) }
      XCTAssertThrowsError(try s.update(p, json("{}")), p) { XCTAssertEqual($0 as? DocError, .badPath) }
      XCTAssertThrowsError(try s.delete(p), p) { XCTAssertEqual($0 as? DocError, .badPath) }
    }
    for c in ["a/b", "../x", ""] {
      XCTAssertThrowsError(try s.list(c), c) { XCTAssertEqual($0 as? DocError, .badPath) }
    }
  }

  func testSyncNamesCollections() throws {
    let shared = tempDir()
    let a = DocStore(local: tempDir(), shared: shared), b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/x", json(#"{"v": 1}"#), at: t(0))
    try a.set("concepts/x/chat/k1", json(#"{"turns": []}"#), at: t(0))
    XCTAssertEqual(b.sync(), ["concepts", "concepts/x/chat"])
    XCTAssertEqual(b.sync(), [])
    XCTAssertEqual(a.sync(), [])   // a's files did not change
  }

  func testPlaceholderSkipped() throws {
    let local = tempDir(), shared = tempDir()
    let s = DocStore(local: local, shared: shared)
    try s.set("concepts/c9", json(#"{"v": "here"}"#), at: t(0))
    // Another device's newer copy that iCloud has not brought down yet; the stale one beside it goes away.
    try FileManager.default.removeItem(at: shared.appendingPathComponent("concepts/c9.json"))
    try json("not json").write(to: shared.appendingPathComponent("concepts/.c9.json.icloud"))
    try s.set("concepts/c8", json(#"{"v": 8}"#), at: t(0))
    s.sync()
    XCTAssertFalse(FileManager.default.fileExists(atPath: shared.appendingPathComponent("concepts/c9.json").path))
    XCTAssertEqual(Set(try s.list("concepts").keys), ["c8", "c9"])
  }

  /// iPadOS lists a file iCloud has not brought down under its real name; reading it waits for the download. Such a
  /// file is left for the next round and counted, and the others still sync.
  func testNotDownloadedLeftForNextRound() throws {
    let a = DocStore(local: tempDir(), shared: tempDir()), shared = a.shared!
    let b = DocStore(local: tempDir(), shared: shared)
    try a.set("concepts/slow", json(#"{"v": 1}"#), at: t(0))
    try a.set("concepts/fast", json(#"{"v": 2}"#), at: t(0))
    let saved = awaitingDownload
    defer { awaitingDownload = saved }
    awaitingDownload = { $0.lastPathComponent == "slow.json" }
    XCTAssertEqual(b.sync(), ["concepts"])
    XCTAssertEqual(b.waiting, 1)
    XCTAssertEqual(Set(try b.list("concepts").keys), ["fast"])
    awaitingDownload = { _ in false }
    b.sync()
    XCTAssertEqual(b.waiting, 0)
    XCTAssertEqual(Set(try b.list("concepts").keys), ["fast", "slow"])
  }
}
