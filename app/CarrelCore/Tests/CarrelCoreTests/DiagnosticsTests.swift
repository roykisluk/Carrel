import XCTest
@testable import CarrelCore

final class DiagnosticsTests: XCTestCase {
  let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/diagnostics.log")
  override func setUp() { Diagnostics.open(file) }
  override func tearDown() { Diagnostics.open(nil); Diagnostics.flush() }
  var text: String { Diagnostics.flush(); return (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

  func testAnErrorsTextStaysOut() {
    let secret = "Dentist, token abc123, /private/letter.pdf"
    Diagnostics.note("save failed", ["status": 500], error: NSError(domain: "Test", code: 7, userInfo: [
      NSLocalizedDescriptionKey: secret, NSFilePathErrorKey: secret, NSURLErrorFailingURLStringErrorKey: secret]))
    enum Odd: Error { case with(String) }
    Diagnostics.note("odd", error: Odd.with(secret))
    XCTAssertTrue(text.contains(" save failed status=500 error=Test:7\n"), text)
    XCTAssertEqual(text.split(separator: "\n").count, 2)
    for word in ["Dentist", "abc123", "letter"] { XCTAssertFalse(text.contains(word), text) }
  }

  func testOldLinesAreDropped() throws {
    for i in 0..<100 { Diagnostics.append(Data("line \(i)\n".utf8), to: file, cap: 200) }
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    XCTAssertLessThanOrEqual(lines.joined(separator: "\n").utf8.count, 200)
    XCTAssertEqual(lines.last, "line 99")
    XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("line ") }, "a cut line was kept")
  }

  func testCrashFrames() {
    let json = #"{"callStacks":[{"threadAttributed":false,"callStackRootFrames":[{"binaryName":"no"}]},{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"App","offsetIntoBinaryTextSegment":12,"subFrames":[{"binaryName":"UIKit","offsetIntoBinaryTextSegment":34}]}]}]}"#
    XCTAssertEqual(Diagnostics.frames(Data(json.utf8)), "App+0xc UIKit+0x22")
    XCTAssertEqual(Diagnostics.frames(Data("{}".utf8)), "")
  }
}

extension DiagnosticsTests {
  /// A sync that skips or cannot write a document says so, without the document's name or text.
  func testSyncFailuresAreLogged() throws {
    let here = tempDir(), shared = tempDir()
    try DocStore(local: here, shared: nil).set("concepts/dentist", json(#"{"title": "Root canal"}"#))
    try FileManager.default.createDirectory(at: shared.appending(path: "notes"), withIntermediateDirectories: true)
    try json("Root canal, not JSON").write(to: shared.appending(path: "notes/dentist.json"))
    try json("").write(to: shared.appending(path: "concepts"))   // a file where the folder should be
    DocStore(local: here, shared: shared).sync()
    XCTAssertTrue(text.contains("sync: a document skipped, it does not parse\n"), text)
    XCTAssertTrue(text.contains("sync: a document not written to the shared folder error=NSCocoaErrorDomain:"), text)
    for word in ["dentist", "Root", here.lastPathComponent] { XCTAssertFalse(text.contains(word), text) }
  }
}
