import Foundation

public enum DocError: Error { case badPath, missing }

/// The parts of a clean path: each matches `^[A-Za-z0-9_-][A-Za-z0-9_.-]*$` (so no `..`, no empty part); else nil.
func cleanParts(_ path: String) -> [String]? {
  let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
  return parts.allSatisfy { $0.range(of: #"^[A-Za-z0-9_-][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil } ? parts : nil
}

/// The real name behind iCloud's `.<name>.icloud`, a file it has not brought down yet; nil for any other name.
func placeholder(_ name: String) -> String? {
  name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : nil
}

/// True for a file iCloud has not brought down in its latest version; it is asked to, and the caller skips the file this
/// round (a coordinated read of it would wait for the download, however long that takes). False for any other file.
/// A variable, so a test can say which files are still in the cloud.
nonisolated(unsafe) var awaitingDownload: (URL) -> Bool = { url in
  guard let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus,
        status != .current else { return false }
  try? FileManager.default.startDownloadingUbiquitousItem(at: url)
  return true
}

/// ChatStore's helper (MarginCore): a coordinated read or write, done directly when coordination is refused.
func coordinate(_ url: URL, writing: Bool, _ body: (URL) -> Void) {
  var err: NSError?
  let c = NSFileCoordinator()
  if writing { c.coordinate(writingItemAt: url, options: .forReplacing, error: &err, byAccessor: body) }
  else { c.coordinate(readingItemAt: url, options: [], error: &err, byAccessor: body) }
  if err != nil { body(url) }   // coordination refused (e.g. nothing there yet): do it directly
}

/// The page's database as files, modelled on MarginCore's ChatStore. A document `concepts/c01` is
/// `<root>/concepts/c01.json`, holding `{"data": {…}, "updatedAt": <ms>}` or `{"deleted": true, "updatedAt": <ms>}`.
/// Every write goes to `local`, then to `shared`, and never over a copy there that is newer.
public final class DocStore {
  let local: URL
  public let shared: URL?
  let lock = NSLock()   // every read-compare-write of this device's copy, so a save during a sync on another thread is not lost
  /// How many documents the last `sync` left for next time because iCloud had not brought them down yet.
  public private(set) var waiting = 0
  public init(local: URL, shared: URL?) { self.local = local; self.shared = shared }

  /// id -> the document; deleted ones left out. Reads this device's copy only: `sync` brings the other one in.
  public func list(_ collection: String) throws -> [String: Data] {
    guard let parts = cleanParts(collection), parts.count % 2 == 1 else { throw DocError.badPath }
    let dir = local.appendingPathComponent(collection, isDirectory: true)
    lock.lock(); defer { lock.unlock() }
    var out: [String: Data] = [:]
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".json") {
      let id = String(name.dropLast(5))
      guard cleanParts(id) != nil, let f = read(dir.appendingPathComponent(name)), f.obj["deleted"] as? Bool != true,
            let data = f.obj["data"] as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: data, options: [.withoutEscapingSlashes])
      else { continue }
      out[id] = d
    }
    return out
  }

  public func set(_ path: String, _ json: Data, at: Date = Date()) throws {
    let file = try document(path)
    let data = try object(json)
    lock.lock(); defer { lock.unlock() }
    let old = read(local.appendingPathComponent(file))?.ms ?? -1
    try put(file, ["data": data, "updatedAt": max(ms(at), old + 1)])   // never dropped when the clock steps back
  }

  /// Top-level keys replaced. Throws `.missing` if this device has no such document.
  public func update(_ path: String, _ patch: Data, at: Date = Date()) throws {
    let file = try document(path)
    let patch = try object(patch)
    lock.lock(); defer { lock.unlock() }
    guard let old = read(local.appendingPathComponent(file)), old.obj["deleted"] as? Bool != true,
          var data = old.obj["data"] as? [String: Any] else { throw DocError.missing }
    data.merge(patch) { _, new in new }
    try put(file, ["data": data, "updatedAt": max(ms(at), old.ms + 1)])   // a change made here is never a tie
  }

  public func delete(_ path: String, at: Date = Date()) throws {
    let file = try document(path)
    lock.lock(); defer { lock.unlock() }
    let old = read(local.appendingPathComponent(file))?.ms ?? -1
    try put(file, ["deleted": true, "updatedAt": max(ms(at), old + 1)])
  }

  /// Copies each document's later copy over the other side's (or to the side that lacks it); a tie moves nothing.
  /// Returns the collections whose files here changed. A document iCloud has not brought down is left for the next
  /// round (`waiting`). The lock is held only while this device's copy is read and written, never while the shared
  /// folder is, so `list` and `set` do not wait for iCloud.
  @discardableResult public func sync() -> Set<String> {
    guard let shared = sharedReady else { return [] }
    let fm = FileManager.default
    var paths = Set<String>(), left = Set<String>()
    for root in [local, shared] {
      for p in fm.subpaths(atPath: root.path) ?? [] {
        if let real = placeholder((p as NSString).lastPathComponent) {
          let rel = ((p as NSString).deletingLastPathComponent as NSString).appendingPathComponent(real)
          try? fm.startDownloadingUbiquitousItem(at: root.appendingPathComponent(rel))
          left.insert(rel)   // skipped this round, so the older copy here is not written beside it
        } else if p.hasSuffix(".json"), let parts = cleanParts(String(p.dropLast(5))), parts.count % 2 == 0 {
          if root == shared && awaitingDownload(root.appendingPathComponent(p)) { left.insert(p) } else { paths.insert(p) }
        }
      }
    }
    var changed = Set<String>()
    for p in paths.subtracting(left) {
      let a = local.appendingPathComponent(p), b = shared.appendingPathComponent(p)
      let fb = read(b)   // may be slow: no lock
      var toShared: Data?
      lock.lock()
      let fa = read(a)
      // a file that does not parse is skipped and left
      if !((fa == nil && fm.fileExists(atPath: a.path)) || (fb == nil && fm.fileExists(atPath: b.path))) {
        if let fa, fb.map({ fa.ms > $0.ms }) ?? true {
          toShared = fa.bytes
        } else if let fb, fa.map({ fb.ms > $0.ms }) ?? true {
          do { try store(fb.bytes, a); changed.insert((p as NSString).deletingLastPathComponent) }
          catch { Diagnostics.note("sync: a document not written here", error: error) }
        }
      } else { Diagnostics.note("sync: a document skipped, it does not parse") }
      lock.unlock()
      if let toShared {
        do { try store(toShared, b) } catch { Diagnostics.note("sync: a document not written to the shared folder", error: error) }
      }
    }
    waiting = left.count
    return changed
  }

  // MARK: - files

  /// The shared folder, only if it is there (a folder that went away is not made here).
  var sharedReady: URL? {
    guard let shared else { return nil }
    var dir: ObjCBool = false
    return FileManager.default.fileExists(atPath: shared.path, isDirectory: &dir) && dir.boolValue ? shared : nil
  }

  func document(_ path: String) throws -> String {
    guard let parts = cleanParts(path), parts.count % 2 == 0 else { throw DocError.badPath }
    return path + ".json"
  }

  func object(_ json: Data) throws -> [String: Any] {
    guard let o = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
    return o
  }

  func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }

  /// A file that parses and has an `updatedAt`; nil when it is not there or does not parse.
  func read(_ url: URL) -> (bytes: Data, obj: [String: Any], ms: Int64)? {
    var out: (Data, [String: Any], Int64)?
    coordinate(url, writing: false) { url in
      guard let d = try? Data(contentsOf: url), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
            let t = o["updatedAt"] as? NSNumber else { return }
      out = (d, o, t.int64Value)
    }
    return out
  }

  /// Writes `file` to `local`, then to `shared` (a failure there is ignored: it is a copy), each only if the copy
  /// already there is not newer.
  func put(_ file: String, _ doc: [String: Any]) throws {
    let bytes = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes])
    let t = doc["updatedAt"] as! Int64
    for root in [local] + (sharedReady.map { [$0] } ?? []) {
      let url = root.appendingPathComponent(file)
      if let old = read(url), old.ms > t { continue }
      do { try store(bytes, url) } catch {
        if root == local { throw error }
        Diagnostics.note("a change not written to the shared folder", error: error)
      }
    }
  }

  func store(_ bytes: Data, _ url: URL) throws {
    var failure: Error?
    coordinate(url, writing: true) { url in
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
      } catch { failure = error }
    }
    if let failure { throw failure }
  }
}
