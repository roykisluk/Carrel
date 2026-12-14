import XCTest
@testable import CarrelCore

final class MaterialsTests: XCTestCase {
  let fm = FileManager.default

  /// A shared folder holding Carrel/materials with an index, one lecture and its PDF.
  func folder() throws -> URL {
    let f = tempDir(), m = f.appendingPathComponent("Carrel/materials")
    try fm.createDirectory(at: m.appendingPathComponent("econ1"), withIntermediateDirectories: true)
    try json(#"{"courses": ["econ1"]}"#).write(to: m.appendingPathComponent("index.json"))
    try json("# Lecture 1\nSupply and demand.").write(to: m.appendingPathComponent("econ1/lec01.md"))
    try json("%PDF-1.4").write(to: m.appendingPathComponent("lec01.pdf"))
    return f
  }

  func testCopiesNewFile() throws {
    let f = try folder(), m = Materials(local: tempDir())
    XCTAssertNil(m.url("econ1/lec01.md"))
    XCTAssertTrue(m.refresh(from: f))
    XCTAssertEqual(try String(contentsOf: XCTUnwrap(m.url("econ1/lec01.md")), encoding: .utf8), "# Lecture 1\nSupply and demand.")
    XCTAssertNotNil(m.url("index.json"))
  }

  func testLeavesUnchanged() throws {
    let f = try folder(), m = Materials(local: tempDir())
    XCTAssertTrue(m.refresh(from: f))
    XCTAssertFalse(m.refresh(from: f))
  }

  func testCopiesChanged() throws {
    let f = try folder(), m = Materials(local: tempDir())
    XCTAssertTrue(m.refresh(from: f))
    let src = f.appendingPathComponent("Carrel/materials/econ1/lec01.md")
    try json("# Lecture 1\nElasticity.").write(to: src)   // a new date, a different size
    try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: src.path)
    XCTAssertTrue(m.refresh(from: f))
    XCTAssertEqual(try String(contentsOf: XCTUnwrap(m.url("econ1/lec01.md")), encoding: .utf8), "# Lecture 1\nElasticity.")
    try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: src.path)   // same size, new date
    XCTAssertTrue(m.refresh(from: f))
  }

  func testIgnoresPDF() throws {
    let f = try folder(), local = tempDir(), m = Materials(local: local)
    m.refresh(from: f)
    XCTAssertFalse(fm.fileExists(atPath: local.appendingPathComponent("lec01.pdf").path))
    XCTAssertNil(m.url("lec01.pdf"))
  }

  func testCleanPathsOnly() throws {
    let f = try folder(), m = Materials(local: tempDir())
    m.refresh(from: f)
    XCTAssertNil(m.url("../x"))
    XCTAssertNil(m.url("econ1/../index.json"))
    XCTAssertNil(Materials.pdf("materials/../x.pdf", in: f))
    XCTAssertNil(Materials.pdf("materials/lec01.md", in: f))
    XCTAssertEqual(Materials.pdf("materials/lec01.pdf", in: f)?.standardizedFileURL,
                   f.appendingPathComponent("Carrel/materials/lec01.pdf").standardizedFileURL)
  }
}
