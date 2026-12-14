import UIKit
import WebKit
import MarginCore
import CarrelCore

/// What the page asks the app for (`shim.js`: `webkit.messageHandlers.carrel`), and the files it loads under
/// `carrel://app/`.
extension ItemsController: WKScriptMessageHandlerWithReply, WKURLSchemeHandler {
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                             replyHandler reply: @escaping (Any?, String?) -> Void) {
    guard let b = m.body as? [String: Any], let op = b["op"] as? String else { return reply(nil, "failed") }
    let path = b["path"] as? String ?? "", json = Data((b["json"] as? String ?? "").utf8), store = store
    /// A database call, in order on `queue`; the answer goes back on the main thread.
    func docs(_ work: @escaping () throws -> Any?) {
      queue.async {
        do {
          let r = try work()
          DispatchQueue.main.async { reply(r, nil) }
        } catch {
          DispatchQueue.main.async { reply(nil, error as? DocError == .missing ? "missing" : "failed") }
        }
      }
    }
    switch op {
    case "hello": reply(["claude": false], nil)   // asking comes with the relay client (Task 6)
    case "list": docs { try store.list(path).mapValues { String(decoding: $0, as: UTF8.self) } }
      if path == "concepts" { queue.async { DispatchQueue.main.async { Self.probeSnapshot() } } }   // PROBE: after the reply above
    case "set": docs { try store.set(path, json); return nil }
    case "update": docs { try store.update(path, json); return nil }
    case "delete": docs { try store.delete(path); return nil }
    case "library":
      navigationController?.pushViewController(LibraryController(reader: reader), animated: true)
      reply(nil, nil)
    case "openPDF":
      openPDF(b["file"] as? String ?? "", name: b["name"] as? String ?? "", page: b["page"] as? Int)
      reply(nil, nil)
    default: reply(nil, "failed")
    }
  }

  /// A course file's PDF from the shared folder, in Margin's reader, at `page` (from 1; nil keeps the reader's place).
  func openPDF(_ file: String, name: String, page: Int?) {
    guard let folder else { return say("No shared folder", "Choose the folder Margin shares its chats through to open course PDFs.") }
    guard let url = Materials.pdf("materials/\(file).pdf", in: folder) else { return say("Could not open \(name)") }
    reader.adjust = { r in
      if let page { r.page = page - 1; r.y = 0 }
      if r.folder == nil { r.folder = "Course files" }
    }
    reader.load(url, name: name, bookmark: nil, ownFile: nil, scoped: false)
    navigationController?.setNavigationBarHidden(false, animated: false)   // the reader's Back and Box live there
    navigationController?.pushViewController(reader, animated: true)
  }

  // MARK: carrel://app/

  static let bundled: Set = ["lib.js", "tree.js", "marked.min.js", "purify.min.js", "tex-svg-full.js", "math.min.js"]
  static let types = ["html": "text/html", "js": "text/javascript", "json": "application/json", "md": "text/markdown"]

  func webView(_ w: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
    let path = String(url.path.dropFirst())
    var data: Data?, headers: [String: String] = [:]
    if path == "index.html" {
      data = Bundle.main.url(forResource: "index", withExtension: "html")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map { Data(appPage($0).utf8) }
    } else if Self.bundled.contains(path) {
      data = Bundle.main.url(forResource: path, withExtension: nil).flatMap { try? Data(contentsOf: $0) }
    } else if path.hasPrefix("materials/") {
      data = materials.url(String(path.dropFirst("materials/".count))).flatMap { try? Data(contentsOf: $0) }
      headers["Cache-Control"] = "no-store"
    }
    if let t = Self.types[(path as NSString).pathExtension] { headers["Content-Type"] = t + "; charset=utf-8" }
    task.didReceive(HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    task.didReceive(data ?? Data())
    task.didFinish()
  }

  func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}   // every answer above is given at once
}
