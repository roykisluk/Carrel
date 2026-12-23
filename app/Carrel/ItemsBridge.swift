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
    func docs(_ failed: StaticString, _ work: @escaping () throws -> Any?) {
      queue.async {
        var r: Any?, code: String?
        do { r = try work() } catch {
          code = error as? DocError == .missing ? "missing" : "failed"
          Diagnostics.note(failed, error: error)
        }
        DispatchQueue.main.async {
          reply(r, code)
          if op != "list" { self.awaitingSave = false; self.reloadIfDue() }   // the page's save of the answer
        }
      }
    }
    switch op {
    case "hello": reply(["claude": ReaderController.relay != nil], nil)
    case "ask":
      guard let id = b["id"] as? String, let relay = ReaderController.relay,
            let body = askBody(messages: Data((b["messages"] as? String ?? "").utf8), explain: b["explain"] as? Bool ?? false)
      else { return reply(nil, "failed") }
      ask(id, body, relay, reply)
    case "stop":
      asks[b["id"] as? String ?? ""]?.cancel()
      reply(nil, nil)
    case "list": docs("list failed") { try store.list(path).mapValues { String(decoding: $0, as: UTF8.self) } }
    case "set": docs("set failed") { try store.set(path, json); return nil }
    case "update": docs("update failed") { try store.update(path, json); return nil }
    case "delete": docs("delete failed") { try store.delete(path); return nil }
    case "library":
      navigationController?.pushViewController(LibraryController(reader: reader), animated: true)
      reply(nil, nil)
    case "openPDF":
      openPDF(b["file"] as? String ?? "", name: b["name"] as? String ?? "", page: b["page"] as? Int)
      reply(nil, nil)
    case "shareLog": shareLog(); reply(nil, nil)
    case "pageError":
      Diagnostics.note("page error", ["line": b["line"] as? Int ?? 0, "column": b["column"] as? Int ?? 0])
      reply(nil, nil)
    default: reply(nil, "failed")
    }
  }

  /// One answer through the relay, as Margin's reader asks: each new piece goes to the page as it comes
  /// (`CarrelApp._piece`), then the reply, or the code of what went wrong. `stop` cancels the task, which ends the
  /// stream's loop without throwing.
  func ask(_ id: String, _ body: Data, _ relay: URL, _ reply: @escaping (Any?, String?) -> Void) {
    asks[id] = Task {
      var code: String?
      do {
        for try await piece in MarginCore.ask(body: body, key: "relay", base: relay, session: ReaderController.session) {
          _ = try? await web.callAsyncJavaScript("CarrelApp._piece(id, text)", arguments: ["id": id, "text": piece], contentWorld: .page)
        }
        if Task.isCancelled { code = "cancelled" }
      } catch {
        code = askCode(error)
        if code != "cancelled" { Diagnostics.note("ask failed", error: error) }
      }
      asks[id] = nil
      awaitingSave = code == nil   // the page saves an answer once it has drawn it (a tool round's end sets it too)
      reply(nil, code)
      askEnded()
    }
  }

  /// New material waits until no answer streams and the page has sent its save of the last answer that ended
  /// (drawing Markdown and MathJax first can take seconds), then reloads the page; 30 s at most for that save.
  // ponytail: any write after the last answer stands in for its save; with two answers ending close together, the
  // first one's save may be the one that lets the reload through.
  func askEnded() {
    guard asks.isEmpty, reloadLater else { return }
    reloadFallback?.cancel()
    let f = DispatchWorkItem { [self] in awaitingSave = false; reloadIfDue() }
    reloadFallback = f
    DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: f)
    reloadIfDue()
  }

  func reloadIfDue() {
    guard asks.isEmpty, reloadLater, !awaitingSave else { return }
    reloadLater = false
    reloadFallback?.cancel()
    queue.async { DispatchQueue.main.async { self.web.reload() } }   // after the writes the page sent meanwhile
  }

  /// A course file's PDF from the shared folder, in Margin's reader, at `page` (from 1; nil keeps the reader's place).
  func openPDF(_ file: String, name: String, page: Int?) {
    guard let folder else { return say("No shared folder", "To open course PDFs, choose the shared folder: in the Library, open the gear menu and pick “Chats Folder…”.") }
    guard let url = Materials.pdf("materials/\(file).pdf", in: folder) else { Diagnostics.note("course PDF not there"); return say("Could not open \(name)") }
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
    if data == nil { Diagnostics.note(path.hasPrefix("materials/") ? "material file missing" : "page file missing", ["status": 404]) }
    task.didReceive(HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    task.didReceive(data ?? Data())
    task.didFinish()
  }

  func webView(_ w: WKWebView, stop task: WKURLSchemeTask) {}   // every answer above is given at once
}
