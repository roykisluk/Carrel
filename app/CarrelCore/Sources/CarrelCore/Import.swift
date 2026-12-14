import Foundation
import CoreGraphics
import MarginCore

public enum ImportError: Error, CustomStringConvertible {
  case notAnExport, noFolder(URL), inCloudOnly([String]), badManifest(URL)
  public var description: String {
    switch self {
    case .badManifest(let u): return "\(u.path) is not a list of paths; it is never rewritten. Fix or move it, then run again."
    case .notAnExport: return "That file is not a Carrel export (no \"carrelExport\": 1)."
    case .noFolder(let u): return "There is no folder at \(u.path)."
    case .inCloudOnly(let p): return "\(p.count) files in the folder are in iCloud only, not downloaded (first: \(p[0])). "
      + "Download the folder (Finder: Download Now), then run again."
    }
  }
}

/// What an import did: each document of the export, by collection, and what the reader got.
public struct ImportReport {
  public enum Outcome: String, CaseIterable {
    case written                    // the folder had none, or an older copy
    case same                       // the folder has it as it is
    case different                  // the folder's copy differs and is not older: kept, listed in `different`
    case leftAlone = "left alone"   // deleted in the folder, not before this copy
    case markedDeleted = "marked deleted"   // --replace: in the folder, not in the export, not changed after it
  }
  public var counts: [String: [Outcome: Int]] = [:]   // "concepts", "concepts/*/chat", "papers", ...
  public var different: [String] = []                // paths
  public var marked: [String] = []                   // paths marked deleted by --replace
  public var noRecord = false                        // --replace with no `imported.json`: nothing marked
  public var notWritten: [String] = []               // paths not in the folder after: not a clean path, or a damaged file there
  public var missing: [String] = []                  // a paper with no PDF (with its notes), a note with no paper or box
  public var pdfsCopied = 0, papersAdded = 0, notesPlaced = 0
  public var failed: Bool { !missing.isEmpty || !notWritten.isEmpty }
  public func total(_ o: Outcome) -> Int { counts.values.reduce(0) { $0 + ($1[o] ?? 0) } }

  public var text: String {
    var out = ["Documents: " + Outcome.allCases.map(\.rawValue).joined(separator: ", ")]
    for (c, n) in counts.sorted(by: { $0.key < $1.key }) {
      out.append("  " + c.padding(toLength: 18, withPad: " ", startingAt: 0) + Outcome.allCases.map { String(n[$0] ?? 0) }.joined(separator: ", "))
    }
    if !different.isEmpty { out += ["Different in the folder, kept as they are (--replace takes the export's):"] + different.map { "  " + $0 } }
    if !marked.isEmpty { out += ["Marked deleted, imported before and not in this export (Library entries and reader questions are left as they are):"] + marked.map { "  " + $0 } }
    if noRecord { out.append("Nothing marked deleted: no record of an earlier import in this folder (Carrel/imported.json).") }
    out.append("Reader: papers added to the library \(papersAdded), PDFs copied \(pdfsCopied), notes placed as questions \(notesPlaced).")
    if !missing.isEmpty { out += ["Missing:"] + missing.map { "  " + $0 } }
    if !notWritten.isEmpty { out += ["Not in the folder after the import (not a clean path, or a damaged file there):"] + notWritten.map { "  " + $0 } }
    return out.joined(separator: "\n")
  }
}

func millis(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }
func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

/// The latest time found inside a document: `updatedAt`, `createdAt`, or the largest `at` of its turns; else 1 ms.
func latest(_ d: [String: Any]) -> Int64 {
  let turns = (d["turns"] as? [[String: Any]] ?? []).compactMap { millis($0["at"]) }
  return ([millis(d["updatedAt"]), millis(d["createdAt"])].compactMap { $0 } + turns).max() ?? 1
}

/// The page's chat turns as the reader's, by `readTurns` in reader/tree.js: a turn without an id gets `L<k>` and the
/// turn before it as parent.
func readTurns(_ messages: [[String: Any]]) -> [Turn] {
  var k = 0, prev: String?
  return messages.map { m in
    var t = Turn(id: m["id"] as? String ?? "", role: m["role"] as? String ?? "", content: m["content"] as? String ?? "",
                 parent: m["parent"] as? String, quote: m["quote"] as? String, model: m["model"] as? String)
    if t.id.isEmpty { t.id = "L\(k)"; k += 1; t.parent = prev }
    prev = t.id
    return t
  }
}

func readFile(_ url: URL) -> Data? {
  var d: Data?
  coordinate(url, writing: false) { d = try? Data(contentsOf: $0) }
  return d
}

/// Turns a Carrel export (`exportAll` in lib.js) into the app's files in `folder`: every document under
/// `Carrel/db`, each paper's PDF under `PDFs/` with a Library entry, each note as a question. A copy in the folder
/// that is not older is never overwritten; with `replace` every document is stamped `exportedAt`, so the export wins
/// over anything older, and a document of its collections that the export lacks is marked deleted, stamped the same.
public func importExport(_ export: Data, into folder: URL, materials: URL, replace: Bool) throws -> ImportReport {
  guard let e = try JSONSerialization.jsonObject(with: export) as? [String: Any], millis(e["carrelExport"]) == 1,
        let docs = e["docs"] as? [String: [String: Any]] else { throw ImportError.notAnExport }
  let assets = e["assets"] as? [String: [String: Any]] ?? [:]
  let fm = FileManager.default
  var isDir: ObjCBool = false
  guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { throw ImportError.noFolder(folder) }
  // a document, a question or library.json still in iCloud only would read as missing, and be written over
  let cloud = (fm.subpaths(atPath: folder.path) ?? []).filter { placeholder(($0 as NSString).lastPathComponent)?.hasSuffix(".json") == true }
  guard cloud.isEmpty else { throw ImportError.inCloudOnly(cloud.sorted()) }
  let db = folder.appendingPathComponent("Carrel/db")
  try fm.createDirectory(at: db, withIntermediateDirectories: true)
  let temp = fm.temporaryDirectory.appendingPathComponent("carrel-import-" + UUID().uuidString)
  defer { try? fm.removeItem(at: temp) }
  var r = ImportReport()

  // Documents: into a store of their own, then moved in by sync, which never moves an older copy over a newer one.
  let mine = DocStore(local: temp.appendingPathComponent("db"), shared: nil)
  var written: [String: Data?] = [:]   // path -> the folder's file before
  for (path, d) in docs {
    let stamp = replace ? millis(e["exportedAt"]) ?? 1 : latest(d)
    do { try mine.set(path, JSONSerialization.data(withJSONObject: d), at: date(stamp)) } catch { r.notWritten.append(path); continue }
    written[path] = readFile(db.appendingPathComponent(path + ".json"))
  }
  // --replace: a document an earlier export brought in (named in `imported.json`) that this export lacks was deleted
  // on the page; it gets the app's own deletion marker, stamped exportedAt, so a change made in the app after that
  // still wins. A document never in an export (made in the app) is never marked.
  let manifest = folder.appendingPathComponent("Carrel/imported.json")
  var seen: Set<String>?
  if let d = readFile(manifest) {
    guard let a = (try? JSONSerialization.jsonObject(with: d)) as? [String] else { throw ImportError.badManifest(manifest) }
    seen = Set(a)
  }
  r.noRecord = replace && seen == nil
  var marking: [String: Data] = [:]   // path -> the folder's file before
  if replace, let seen {
    let stamp = date(millis(e["exportedAt"]) ?? 1)
    for p in fm.subpaths(atPath: db.path) ?? [] where p.hasSuffix(".json") {
      let path = String(p.dropLast(5))
      guard docs[path] == nil, seen.contains(path), let parts = cleanParts(path),
            parts.count == 2 && ["concepts", "papers", "notes", "margins"].contains(parts[0])
              || parts.count == 4 && parts[0] == "concepts" && parts[2] == "chat",
            let old = mine.read(db.appendingPathComponent(p)), old.obj["deleted"] as? Bool != true else { continue }
      try mine.delete(path, at: stamp)
      marking[path] = old.bytes
    }
  }
  DocStore(local: temp.appendingPathComponent("db"), shared: db).sync()
  for (path, before) in marking {
    let now = mine.read(db.appendingPathComponent(path + ".json"))
    guard now?.bytes != before, now?.obj["deleted"] as? Bool == true else { continue }   // changed after the export: kept
    let parts = path.split(separator: "/")
    r.counts[parts.count == 2 ? String(parts[0]) : "concepts/*/chat", default: [:]][.markedDeleted, default: 0] += 1
    r.marked.append(path)
  }
  let all = (seen ?? []).union(docs.keys)   // added to on every run, never shrunk; unchanged = not written
  if all != seen {
    try mine.store(JSONSerialization.data(withJSONObject: all.sorted(), options: [.withoutEscapingSlashes]), manifest)
  }
  for (path, before) in written {
    let parts = path.split(separator: "/").map(String.init)
    let coll = parts.count == 2 ? parts[0] : parts[0] + "/*/" + parts[2...].dropLast().joined(separator: "/")
    let now = mine.read(db.appendingPathComponent(path + ".json"))
    let o: ImportReport.Outcome
    if now == nil { r.notWritten.append(path); continue }   // a damaged file there, which sync skips
    else if now?.bytes != before { o = .written }
    else if now?.obj["deleted"] as? Bool == true { o = .leftAlone }
    else if (now?.obj["data"] as? NSDictionary) == (docs[path]! as NSDictionary) { o = .same }
    else { o = .different; r.different.append(path) }
    r.counts[coll, default: [:]][o, default: 0] += 1
  }

  // The reader: each paper's PDF, its Library entry, its notes as questions.
  var named = Set<String>()
  if let d = readFile(folder.appendingPathComponent("library.json")),
     let lib = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
    named.formUnion((lib["papers"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
    named.formUnion((lib["removed"] as? [String: Any] ?? [:]).keys)
  }
  let suite = "carrel-import"   // one name: each suite leaves an (emptied) plist in ~/Library/Preferences
  let recents = Recents(UserDefaults(suiteName: suite)!)
  defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
  recents.forget()
  recents.mirror = folder
  let chats = temp.appendingPathComponent("chats")
  var notesOf: [String: [(id: String, note: [String: Any])]] = [:]
  for (path, d) in docs where path.hasPrefix("notes/") {
    let id = String(path.dropFirst(6))
    if let p = d["paperId"] as? String, docs["papers/" + p] != nil { notesOf[p, default: []].append((id, d)) }
    else { r.missing.append("\(path): its paper is not in the export") }
  }
  for (path, p) in docs where path.hasPrefix("papers/") {
    let id = String(path.dropFirst(7)), notes = (notesOf[id] ?? []).sorted { $0.id < $1.id }
    var data: Data?
    if let f = p["file"] as? String, f.hasPrefix("materials/"), f.hasSuffix(".pdf"), cleanParts(f) != nil {
      data = readFile(materials.appendingPathComponent(String(f.dropFirst(10))))
    }
    if data == nil, let a = p["assetId"] as? String, let b = assets[a]?["base64"] as? String { data = Data(base64Encoded: b) }
    guard let data, let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else {
      let what = p["file"] as? String ?? (p["assetId"] as? String).map { "upload " + $0 } ?? "no file named"
      r.missing.append("\(path) \"\(p["name"] as? String ?? "")\": no PDF (\(what))"
                       + (notes.isEmpty ? "" : "; notes " + notes.map(\.id).joined(separator: ", ")))
      continue
    }
    let key = pdfID(doc, data: data)
    let copy = folder.appendingPathComponent("PDFs/\(key).pdf")
    if !fm.fileExists(atPath: copy.path), !fm.fileExists(atPath: folder.appendingPathComponent("PDFs/.\(key).pdf.icloud").path) {
      var failure: Error?
      coordinate(copy, writing: true) { u in
        do {
          try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
          try data.write(to: u, options: .atomic)
        } catch { failure = error }
      }
      if let failure { throw failure }
      r.pdfsCopied += 1
    }
    if !named.contains(key) {
      named.insert(key)
      let shelf = p["shelf"] as? String, course = shelf == "course" || (shelf == nil && p["file"] != nil)
      let page = max(0, Int(millis((p["lastPos"] as? [String: Any])?["page"]) ?? 1) - 1)
      var entry = Recent(id: key, name: p["name"] as? String ?? id, bookmark: nil, ownFile: nil, page: page,
                         openedAt: millis(p["createdAt"]).map(date) ?? Date())
      entry.folder = course ? "Course files" : (p["section"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      recents.opened(entry)
      r.papersAdded += 1
    }
    var befores: [String: Data?] = [:]
    for (nid, n) in notes {
      guard let page = millis(n["page"]), page >= 1, let rc = n["rect"] as? [String: Any],
            let x = rc["x"] as? Double, let y = rc["y"] as? Double, let w = rc["w"] as? Double, let h = rc["h"] as? Double else {
        r.missing.append("notes/\(nid): no page or box to place it on"); continue
      }
      let created = millis(n["createdAt"]) ?? latest(n)
      let q = Question(id: nid, page: Int(page) - 1, rect: MarkRect(x: x, y: y, w: w, h: h), text: "",
                       turns: readTurns(n["messages"] as? [[String: Any]] ?? []),
                       createdAt: date(created), updatedAt: date(millis(n["updatedAt"]) ?? created))
      try ChatStore(local: chats, shared: nil).save(q, key)
      befores[nid] = readFile(folder.appendingPathComponent("\(key)/\(nid).json"))
    }
    if befores.isEmpty { continue }
    _ = ChatStore(local: chats, shared: folder).load(key)
    r.notesPlaced += befores.filter { readFile(folder.appendingPathComponent("\(key)/\($0.key).json")) != $0.value }.count
  }
  if r.papersAdded > 0 { recents.sync() }   // sync rewrites library.json: only when something was added
  r.missing.sort(); r.notWritten.sort(); r.different.sort(); r.marked.sort()
  return r
}
