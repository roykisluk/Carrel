import XCTest
import CoreGraphics
import MarginCore
@testable import CarrelCore

/// A PDF of `pages` blank pages; a different page count gives a different key.
func pdf(pages: Int) -> Data {
  let out = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 612, height: 792)
  let ctx = CGContext(consumer: CGDataConsumer(data: out as CFMutableData)!, mediaBox: &box, nil)!
  for _ in 0..<pages { ctx.beginPDFPage(nil); ctx.endPDFPage() }
  ctx.closePDF()
  return out as Data
}

func key(_ d: Data) -> String { pdfID(CGPDFDocument(CGDataProvider(data: d as CFData)!)!, data: d) }

/// LaTeX, backslashes, non-ASCII letters, and an é written as e + combining accent (Swift's == would hide a change).
let explanation = "$h_i(p,u) = \\frac{\\partial e(p,u)}{\\partial p_i}$, so \\(\\lambda\\) — Slutsky, café, cafe\u{301}, ü 東 \"quoted\" \\\\ end"

/// Made-up course material and a made-up export, in a fresh folder with nothing in it yet.
struct Fixture {
  let folder = tempDir()
  let lecture = pdf(pages: 3), lecture2 = pdf(pages: 4), chapter = pdf(pages: 2)
  var export: [String: Any]

  init() {
    let m = folder.appendingPathComponent("Carrel/materials/demo")
    try! FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
    try! lecture.write(to: m.appendingPathComponent("lecture-1.pdf"))
    try! lecture2.write(to: m.appendingPathComponent("lecture-2.pdf"))
    let rect: [String: Any] = ["x": 0.1, "y": 0.25, "w": 0.3, "h": 0.05]
    export = ["carrelExport": 1, "exportedAt": 1_700_001_000_000, "assets": ["a1": ["type": "application/pdf", "base64": chapter.base64EncodedString()]],
      "docs": [
        "concepts/c1": ["title": "Envelope theorem", "status": "new", "createdAt": 1_700_000_000_000],
        "concepts/c1/chat/s-00": ["turns": [["role": "user", "content": "Why does $V'(a)$ ignore $x^*$?", "at": 1_700_000_100_000],
                                            ["role": "assistant", "content": "Because $\\partial f/\\partial x = 0$ there.", "at": 1_700_000_101_000]]],
        "concepts/c1/chat/t-00": ["turns": [["role": "user", "content": "And with constraints?", "at": 1_700_000_200_000]]],
        "concepts/c2": ["title": "Slutsky equation", "explanation": explanation, "updatedAt": 1_700_000_300_000],
        "papers/p1": ["name": "Lecture 1", "file": "materials/demo/lecture-1.pdf", "shelf": "course", "createdAt": 1_700_000_000_000],
        "papers/p2": ["name": "A textbook chapter", "assetId": "a1", "shelf": "paper", "section": "Consumer theory",
                      "lastPos": ["page": 2, "y": 0.4], "createdAt": 1_700_000_000_001],
        "papers/p4": ["name": "Lecture 2", "file": "materials/demo/lecture-2.pdf", "lastPos": ["page": 3], "createdAt": 1_700_000_000_002],
        "notes/n1": ["paperId": "p2", "page": 2, "rect": rect, "num": 1, "useHistory": false, "createdAt": 1_700_000_400_000, "updatedAt": 1_700_000_401_000,
                     "messages": [["role": "user", "content": "What is λ here?"], ["role": "assistant", "content": "The multiplier.", "model": "claude-x"]]],
        "notes/n2": ["paperId": "p1", "page": 1, "rect": rect, "num": 1, "createdAt": 1_700_000_500_000,
                     "messages": [["id": "u1", "role": "user", "content": "Why?", "quote": "the budget line", "parent": NSNull()],
                                  ["id": "a1", "role": "assistant", "content": "Prices.", "parent": "u1", "model": "claude-y"],
                                  ["id": "u2", "role": "user", "content": "And income?", "parent": "a1"]]],
        "margins/m1": ["paperId": "p2", "text": "ρ = 1/β − 1", "createdAt": 1_700_000_600_000],
      ] as [String: Any]]
  }

  var docs: [String: Any] { export["docs"] as! [String: Any] }
  var db: URL { folder.appendingPathComponent("Carrel/db") }

  @discardableResult func run(replace: Bool = false) throws -> ImportReport {
    try importExport(JSONSerialization.data(withJSONObject: export), into: folder,
                     materials: folder.appendingPathComponent("Carrel/materials"), replace: replace)
  }

  /// The app on another device: its own copy, the folder shared.
  func app() -> DocStore { let s = DocStore(local: tempDir(), shared: db); s.sync(); return s }

  /// Every file in the folder, its bytes and modification date.
  func snapshot() -> [String: String] {
    let fm = FileManager.default
    var out: [String: String] = [:]
    for p in fm.subpaths(atPath: folder.path) ?? [] {
      let u = folder.appendingPathComponent(p)
      guard let d = try? Data(contentsOf: u), let a = try? fm.attributesOfItem(atPath: u.path) else { continue }
      out[p] = d.base64EncodedString() + " \(a[.modificationDate]!)"
    }
    return out
  }
}

final class ImportTests: XCTestCase {
  func testEverythingArrives() throws {
    let f = Fixture()
    let r = try f.run()
    XCTAssertEqual(r.total(.written), f.docs.count)
    let s = f.app()
    for (path, doc) in f.docs {
      let i = path.lastIndex(of: "/")!
      let got = try s.list(String(path[..<i]))[String(path[path.index(after: i)...])]
      XCTAssertEqual(obj(got), doc as? NSDictionary, path)
    }
    let c2 = try JSONSerialization.jsonObject(with: s.list("concepts")["c2"]!) as! [String: Any]
    XCTAssertEqual(Array((c2["explanation"] as! String).unicodeScalars), Array(explanation.unicodeScalars))
  }

  func testRunTwice() throws {
    let f = Fixture()
    try f.run()
    let before = f.snapshot()
    let r = try f.run()
    XCTAssertEqual(f.snapshot(), before)
    XCTAssertEqual(r.total(.written), 0)
    XCTAssertEqual(r.total(.same), f.docs.count)
    XCTAssertEqual([r.pdfsCopied, r.papersAdded, r.notesPlaced], [0, 0, 0])
  }

  func testAppChangeSurvives() throws {
    var f = Fixture()
    try f.run()
    try f.app().update("concepts/c2", json(#"{"status": "got"}"#))
    var r = try f.run()
    XCTAssertEqual(obj(try f.app().list("concepts")["c2"])?["status"] as? String, "got")
    XCTAssertEqual(r.different, ["concepts/c2"])
    f.export["exportedAt"] = Int64(Date().timeIntervalSince1970 * 1000) + 60_000   // the move: exported after the change
    r = try f.run(replace: true)
    XCTAssertNil(obj(try f.app().list("concepts")["c2"])?["status"])
    XCTAssertEqual(r.total(.written), f.docs.count)   // every document is stamped exportedAt, later than all
  }

  func testDeletedStaysDeleted() throws {
    let f = Fixture()
    try f.run()
    try f.app().delete("concepts/c2")
    let r = try f.run()
    XCTAssertNil(try f.app().list("concepts")["c2"])
    XCTAssertEqual(r.counts["concepts"]?[.leftAlone], 1)
  }

  /// The page deleted c1 (and so its chat) after the first import: the next export lacks them.
  func dropC1(_ f: inout Fixture) {
    f.export["docs"] = f.docs.filter { !$0.key.hasPrefix("concepts/c1") }
  }
  let c1Paths = ["concepts/c1", "concepts/c1/chat/s-00", "concepts/c1/chat/t-00"]

  func testReplaceMarksDeletedOnPage() throws {
    var f = Fixture()
    try f.run()
    dropC1(&f)
    let r = try f.run(replace: true)
    let s = f.app()
    XCTAssertNil(try s.list("concepts")["c1"])
    XCTAssertEqual(try s.list("concepts/c1/chat"), [:])
    XCTAssertNotNil(try s.list("concepts")["c2"])
    XCTAssertEqual(r.marked, c1Paths)
    XCTAssertEqual(r.counts["concepts"]?[.markedDeleted], 1)
    XCTAssertEqual(r.counts["concepts/*/chat"]?[.markedDeleted], 2)
    let c1 = try JSONSerialization.jsonObject(with: Data(contentsOf: f.db.appendingPathComponent("concepts/c1.json"))) as! [String: Any]
    XCTAssertEqual(c1["deleted"] as? Bool, true)
    XCTAssertEqual(c1["updatedAt"] as? Int64, 1_700_001_000_000)   // the export's exportedAt
  }

  func testWithoutReplaceNothingMarked() throws {
    var f = Fixture()
    try f.run()
    dropC1(&f)
    let r = try f.run()
    let s = f.app()
    XCTAssertNotNil(try s.list("concepts")["c1"])
    XCTAssertEqual(try s.list("concepts/c1/chat").count, 2)
    XCTAssertEqual(r.marked, [])
  }

  func testReplaceKeepsAppChangeAfterExport() throws {
    var f = Fixture()
    try f.run()
    try f.app().update("concepts/c1", json(#"{"status": "got"}"#))   // now, after exportedAt
    dropC1(&f)
    let r = try f.run(replace: true)
    let s = f.app()
    XCTAssertEqual(obj(try s.list("concepts")["c1"])?["status"] as? String, "got")
    XCTAssertEqual(try s.list("concepts/c1/chat"), [:])   // its chat was not changed after the export
    XCTAssertEqual(r.marked, Array(c1Paths.dropFirst()))
  }

  func testReplaceTwiceWritesNothingNew() throws {
    var f = Fixture()
    try f.run()
    dropC1(&f)
    try f.run(replace: true)
    XCTAssertNil(try f.app().list("concepts")["c1"])
    let before = f.snapshot()
    let r = try f.run(replace: true)
    XCTAssertEqual(f.snapshot(), before)
    XCTAssertEqual(r.marked, [])
    XCTAssertEqual(r.total(.written), 0)
  }

  func testReplaceKeepsWhatWasNeverOnPage() throws {
    let f = Fixture()
    try f.run()
    let app = f.app(), before = date(1_700_000_900_000)   // older than exportedAt
    try app.set("concepts/c9", json(#"{"title": "Made in the app"}"#), at: before)
    try app.set("concepts/c2/chat/x-00", json(#"{"turns": []}"#), at: before)
    let r = try f.run(replace: true)
    let s = f.app()
    XCTAssertNotNil(try s.list("concepts")["c9"])
    XCTAssertNotNil(try s.list("concepts/c2/chat")["x-00"])
    XCTAssertEqual(r.marked, [])
  }

  func testManifestRecordsImportedPaths() throws {
    var f = Fixture()
    try f.run()
    let seen = try JSONSerialization.jsonObject(with: Data(contentsOf: f.folder.appendingPathComponent("Carrel/imported.json"))) as! [String]
    XCTAssertEqual(seen, f.docs.keys.sorted())
    dropC1(&f)
    let r = try f.run(replace: true)
    XCTAssertEqual(r.marked, c1Paths)
    XCTAssertNil(try f.app().list("concepts")["c1"])
  }

  func testNoManifestMarksNothing() throws {
    var f = Fixture()
    try f.run()
    try FileManager.default.removeItem(at: f.folder.appendingPathComponent("Carrel/imported.json"))   // imported before the manifest
    dropC1(&f)
    let r = try f.run(replace: true)
    XCTAssertNotNil(try f.app().list("concepts")["c1"])
    XCTAssertEqual(r.marked, [])
    XCTAssertTrue(r.text.contains("Nothing marked deleted: no record of an earlier import"), r.text)
  }

  func testNoteBecomesQuestion() throws {
    let f = Fixture()
    let r = try f.run()
    XCTAssertEqual(r.notesPlaced, 2)
    let old = ChatStore(local: tempDir(), shared: f.folder).load(key(f.chapter))
    XCTAssertEqual(old.count, 1)
    let q = old[0]
    XCTAssertEqual(q.id, "n1"); XCTAssertEqual(q.page, 1); XCTAssertEqual(q.text, "")
    XCTAssertEqual(q.rect, MarkRect(x: 0.1, y: 0.25, w: 0.3, h: 0.05))
    XCTAssertEqual(q.turns.map(\.id), ["L0", "L1"])
    XCTAssertEqual(q.turns.map(\.parent), [nil, "L0"])
    XCTAssertEqual(q.turns[1].model, "claude-x")
    XCTAssertEqual(q.createdAt, Date(timeIntervalSince1970: 1_700_000_400))
    XCTAssertEqual(q.updatedAt, Date(timeIntervalSince1970: 1_700_000_401))
    let tree = ChatStore(local: tempDir(), shared: f.folder).load(key(f.lecture))[0]
    XCTAssertEqual(tree.page, 0)
    XCTAssertEqual(tree.turns.map(\.id), ["u1", "a1", "u2"])
    XCTAssertEqual(tree.turns.map(\.parent), [nil, "u1", "a1"])
    XCTAssertEqual(tree.turns[0].quote, "the budget line")
    XCTAssertEqual(tree.turns.map(\.content), ["Why?", "Prices.", "And income?"])
  }

  func testLibraryEntry() throws {
    let f = Fixture()
    let mine = #"{"papers": [{"id": "\#(key(f.lecture))", "name": "Mine", "folder": "Kept", "page": 7, "y": 0, "scale": 0, "openedAt": 0}], "removed": {}}"#
    try json(mine).write(to: f.folder.appendingPathComponent("library.json"))
    let r = try f.run()
    XCTAssertEqual(r.papersAdded, 2)
    let lib = try JSONSerialization.jsonObject(with: Data(contentsOf: f.folder.appendingPathComponent("library.json"))) as! [String: Any]
    var byID: [String: [String: Any]] = [:]
    for p in lib["papers"] as! [[String: Any]] { byID[p["id"] as! String] = p }
    XCTAssertEqual(byID.count, 3)
    let kept = byID[key(f.lecture)]!, ch = byID[key(f.chapter)]!, l2 = byID[key(f.lecture2)]!
    XCTAssertEqual([kept["name"], kept["folder"], kept["page"]] as? [AnyHashable], ["Mine", "Kept", 7])
    XCTAssertEqual([ch["name"], ch["folder"], ch["page"]] as? [AnyHashable], ["A textbook chapter", "Consumer theory", 1])
    XCTAssertEqual([l2["name"], l2["folder"], l2["page"]] as? [AnyHashable], ["Lecture 2", "Course files", 2])
    for d in [f.lecture, f.lecture2, f.chapter] {
      XCTAssertEqual(try Data(contentsOf: f.folder.appendingPathComponent("PDFs/\(key(d)).pdf")), d)
    }
  }

  func testMissingPDF() throws {
    var f = Fixture()
    var docs = f.docs
    docs["papers/p3"] = ["name": "Gone", "file": "materials/demo/gone.pdf"]
    docs["notes/n3"] = ["paperId": "p3", "page": 1, "rect": ["x": 0, "y": 0, "w": 1, "h": 1], "messages": []]
    docs["notes/n4"] = ["paperId": "nope", "page": 1, "rect": ["x": 0, "y": 0, "w": 1, "h": 1], "messages": []]
    docs["concepts/bad id"] = ["title": "x"]
    f.export["docs"] = docs
    let r = try f.run()
    XCTAssertTrue(r.failed)
    XCTAssertEqual(r.missing.count, 2)
    XCTAssertTrue(r.missing[0].hasPrefix("notes/n4"), r.missing[0])
    XCTAssertTrue(r.missing[1].hasPrefix("papers/p3") && r.missing[1].contains("n3"), r.missing[1])
    XCTAssertEqual(r.notWritten, ["concepts/bad id"])
    let s = f.app()
    XCTAssertNotNil(try s.list("papers")["p3"])
    XCTAssertEqual(Set(try s.list("notes").keys), ["n1", "n2", "n3", "n4"])
  }

  func testQuestionChangedInReaderSurvives() throws {
    var f = Fixture()
    try f.run()
    let store = ChatStore(local: tempDir(), shared: f.folder)
    var q = store.load(key(f.chapter))[0]
    q.turns.append(Turn(id: "u9", role: "user", content: "Asked in the app", parent: "L1"))
    q.updatedAt = Date()
    try store.save(q, key(f.chapter))
    try f.run()
    XCTAssertEqual(ChatStore(local: tempDir(), shared: f.folder).load(key(f.chapter))[0].turns.count, 3)
    f.export["exportedAt"] = Int64(Date().timeIntervalSince1970 * 1000) + 60_000
    try f.run(replace: true)
    XCTAssertEqual(ChatStore(local: tempDir(), shared: f.folder).load(key(f.chapter))[0].turns.count, 3)
  }

  func testDamagedFileReported() throws {
    let f = Fixture()
    try FileManager.default.createDirectory(at: f.db.appendingPathComponent("concepts"), withIntermediateDirectories: true)
    try json("{").write(to: f.db.appendingPathComponent("concepts/c1.json"))
    let r = try f.run()
    XCTAssertTrue(r.failed)
    XCTAssertEqual(r.notWritten, ["concepts/c1"])
  }

  func testInCloudOnlyStops() throws {
    let f = Fixture()
    try FileManager.default.createDirectory(at: f.db.appendingPathComponent("concepts"), withIntermediateDirectories: true)
    try json("").write(to: f.db.appendingPathComponent("concepts/.c1.json.icloud"))
    XCTAssertThrowsError(try f.run())
    XCTAssertNil(try? f.app().list("concepts")["c2"])   // nothing written
  }
}
