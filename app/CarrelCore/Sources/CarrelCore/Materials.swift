import Foundation

/// The app's own copy of the course index and lectures, so the page never waits for iCloud. PDFs stay in the folder.
public struct Materials {
  public let local: URL
  public init(local: URL) { self.local = local }

  /// Copies `Carrel/materials/index.json` and every `.md` under `Carrel/materials/` of `folder` that is missing here
  /// or differs in size or modification date. Never copies a PDF, never deletes. True if anything was copied.
  @discardableResult public func refresh(from folder: URL) -> Bool { report(from: folder).copied }

  /// `refresh`, and how many files it left for next time because iCloud had not brought them down yet.
  public func report(from folder: URL) -> (copied: Bool, waiting: Int) {
    let fm = FileManager.default, src = folder.appendingPathComponent("Carrel/materials")
    var rels = Set<String>()
    for p in fm.subpaths(atPath: src.path) ?? [] {
      let name = (p as NSString).lastPathComponent
      let rel = placeholder(name).map { ((p as NSString).deletingLastPathComponent as NSString).appendingPathComponent($0) } ?? p
      if (rel == "index.json" || rel.hasSuffix(".md")), cleanParts(rel) != nil { rels.insert(rel) }
    }
    var copied = false, waiting = 0
    for rel in rels.sorted() {
      let dest = local.appendingPathComponent(rel)
      if awaitingDownload(src.appendingPathComponent(rel)) { waiting += 1; continue }
      coordinate(src.appendingPathComponent(rel), writing: false) { url in
        guard let a = try? fm.attributesOfItem(atPath: url.path), let date = a[.modificationDate] as? Date else { return }
        if let b = try? fm.attributesOfItem(atPath: dest.path), (b[.size] as? Int) == (a[.size] as? Int),
           let bd = b[.modificationDate] as? Date, abs(bd.timeIntervalSince(date)) < 1 { return }   // dates round-trip inexactly
        do {
          try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
          try? fm.removeItem(at: dest)
          try fm.copyItem(at: url, to: dest)
          try fm.setAttributes([.modificationDate: date], ofItemAtPath: dest.path)
          copied = true
        } catch { Diagnostics.note("material not copied", error: error) }
      }
    }
    return (copied, waiting)
  }

  /// "index.json", "<course>/<name>.md": the copy here, or nil for a path that is not clean or a file not copied.
  public func url(_ path: String) -> URL? {
    guard cleanParts(path) != nil else { return nil }
    let u = local.appendingPathComponent(path)
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
  }

  /// "materials/<id>.pdf" -> `<folder>/Carrel/materials/<id>.pdf`; nil for a path that is not clean or not a PDF.
  public static func pdf(_ file: String, in folder: URL) -> URL? {
    guard cleanParts(file) != nil, file.hasSuffix(".pdf") else { return nil }
    return folder.appendingPathComponent("Carrel").appendingPathComponent(file)
  }
}
