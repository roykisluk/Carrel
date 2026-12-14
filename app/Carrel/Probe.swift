// PROBE (Task 5, temporary). Step 7 removes it: delete this file and every line marked "// PROBE" in
// ItemsController.swift and ItemsBridge.swift (restoring the call each names), then run xcodegen.
// Each launch and each sync append to Documents/carrel-check.log: the raw names in the folder's Carrel/materials,
// how many begin with a dot, how long `materials.refresh` took and what it copied, how long a coordinated read of one
// PDF there took, and the seconds from viewDidLoad to the first `list concepts` answered (the page's first snapshot).
import Foundation
import MarginCore
import CarrelCore

extension ItemsController {
  nonisolated(unsafe) static var probeStart = Date(), probeSnapped = false

  static func probe(_ line: String) {
    let url = ReaderController.documents.appendingPathComponent("carrel-check.log")
    let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(line)\n".utf8)
    DispatchQueue.main.async {
      if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
      else { try? data.write(to: url) }
    }
  }

  static func probeSnapshot() {
    guard !probeSnapped else { return }
    probeSnapped = true
    probe(String(format: "first snapshot: %.3f s after viewDidLoad", Date().timeIntervalSince(probeStart)))
  }

  /// In place of `materials.refresh(from:)`, on the store's queue; same result.
  static func probeRefresh(_ materials: Materials, from folder: URL) -> Bool {
    let fm = FileManager.default, src = folder.appendingPathComponent("Carrel/materials")
    let raw = (fm.subpaths(atPath: src.path) ?? []).sorted()
    let dots = raw.filter { ($0 as NSString).lastPathComponent.hasPrefix(".") }.count
    probe("sync: \(raw.count) names in Carrel/materials, \(dots) begin with a dot: \(raw.joined(separator: " | "))")

    func copies() -> [String: String] {   // index.json and .md files here: size and date
      var r: [String: String] = [:]
      for p in fm.subpaths(atPath: materials.local.path) ?? [] where p == "index.json" || p.hasSuffix(".md") {
        let a = try? fm.attributesOfItem(atPath: materials.local.appendingPathComponent(p).path)
        r[p] = "\(a?[.size] ?? "") \(a?[.modificationDate] ?? "")"
      }
      return r
    }
    let before = copies(), t = Date()
    let fresh = materials.refresh(from: folder)
    let dt = Date().timeIntervalSince(t), copied = copies().filter { before[$0.key] != $0.value }.keys.sorted()
    probe(String(format: "refresh: %.3f s, copied %d: ", dt, copied.count) + copied.joined(separator: " | "))

    // off the store's queue: a PDF iCloud has not brought down would hold the page's first `list` back
    if let name = raw.first(where: { $0.hasSuffix(".pdf") || $0.hasSuffix(".pdf.icloud") }) { DispatchQueue.global(qos: .utility).async {
      var rel = name, last = (name as NSString).lastPathComponent
      if last.hasPrefix("."), last.hasSuffix(".icloud") {   // iCloud's placeholder for a file not brought down
        last = String(last.dropFirst().dropLast(".icloud".count))
        rel = ((name as NSString).deletingLastPathComponent as NSString).appendingPathComponent(last)
      }
      var err: NSError?, bytes = -1
      let t = Date()
      NSFileCoordinator().coordinate(readingItemAt: src.appendingPathComponent(rel), options: [], error: &err) {
        bytes = (try? Data(contentsOf: $0).count) ?? -1
      }
      probe(String(format: "pdf read: %.3f s, %d bytes, %@ (listed as %@)%@", Date().timeIntervalSince(t), bytes, rel, name,
                   err.map { ", error: \($0.localizedDescription)" } ?? ""))
    } } else { probe("pdf read: no PDF listed") }
    return fresh
  }
}
