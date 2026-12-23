import UIKit
import WebKit
import UniformTypeIdentifiers
import MarginCore
import CarrelCore

/// Carrel's first screen: `index.html` in a web view, served from the app under `carrel://app/` (`ItemsBridge`), with
/// `shim.js` standing in for `window.claude`. Nothing loads from the network; a link opens in the browser. Items live
/// in a `DocStore`, shared through `<folder>/Carrel/db`; course material is copied from `<folder>/Carrel/materials`.
final class ItemsController: UIViewController, WKNavigationDelegate, UIDocumentPickerDelegate {
  let reader: ReaderController
  var web: WKWebView!
  var store: DocStore
  var materials: Materials
  /// The shared folder (Margin's chats folder): the store syncs through it, material and PDFs come from it.
  var folder: URL?
  let queue = DispatchQueue(label: "carrel.docs")   // every DocStore call the page makes, in order, off the main thread
  let syncQueue = DispatchQueue(label: "carrel.sync")   // the sync with the shared folder: never holds the page's calls back
  var testing = false                               // `-items`: made-up folders, never the real ones
  var asks: [String: Task<Void, Never>] = [:]       // the answers streaming now, by the page's id
  var reloadLater = false                           // new material came while an answer streamed
  var awaitingSave = false                          // an answer ended and the page has not sent its save yet
  var reloadFallback: DispatchWorkItem?             // reloads anyway if that save never comes
  static let askedKey = "carrelAskedFolder"
  static var support: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Carrel")
  }

  init(reader: ReaderController) {
    self.reader = reader
    store = DocStore(local: Self.support.appendingPathComponent("db"), shared: nil)
    materials = Materials(local: Self.support.appendingPathComponent("materials"))
    super.init(nibName: nil, bundle: nil)
    #if DEBUG
    if CommandLine.arguments.contains("-items") { setUpTest() }
    #endif
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let config = WKWebViewConfiguration(), page = config.userContentController
    config.setURLSchemeHandler(self, forURLScheme: "carrel")
    page.addScriptMessageHandler(self, contentWorld: .page, name: "carrel")   // kept by WebKit: this screen lives as long as the app
    let shim = try! String(contentsOf: Bundle.main.url(forResource: "shim", withExtension: "js")!, encoding: .utf8)
    page.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = self
    web.isOpaque = false
    web.backgroundColor = .systemBackground
    web.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(web)
    let g = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      web.leadingAnchor.constraint(equalTo: g.leadingAnchor), web.trailingAnchor.constraint(equalTo: g.trailingAnchor),
      web.topAnchor.constraint(equalTo: g.topAnchor), web.bottomAnchor.constraint(equalTo: g.bottomAnchor),
    ])
    NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) {
      [weak self] _ in self?.sync()
    }
    if !testing { useFolder() }
    sync()
    #if DEBUG
    if testing { setUpTestView() }
    #endif

    let blockAll = """
    [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
     {"trigger": {"url-filter": "^carrel:"}, "action": {"type": "ignore-previous-rules"}}]
    """
    WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "carrel-page", encodedContentRuleList: blockAll) { [weak self] list, error in
      if let error { Diagnostics.note("page rules not compiled", error: error) }
      guard let self else { return }
      if let list { web.configuration.userContentController.add(list) }
      let load = { _ = self.web.load(URLRequest(url: URL(string: "carrel://app/index.html")!)) }
      #if DEBUG
      if testing && !CommandLine.arguments.contains("-keep") {   // the page's saved place goes too
        return WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast, completionHandler: load)
      }
      #endif
      load()
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.setNavigationBarHidden(true, animated: animated)
    if !testing, reader.shared != folder {   // a folder picked in the library's menu meanwhile
      useFolder()
      sync()
    }
  }

  /// With no folder picked, offers one, once.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !testing, reader.shared == nil, !UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
    UserDefaults.standard.set(true, forKey: Self.askedKey)
    let a = UIAlertController(title: "Choose the shared folder",
                              message: "Items, chats and course material are kept in the shared folder. Pick the same iCloud Drive folder on each device.",
                              preferredStyle: .alert)
    a.addAction(UIAlertAction(title: "Not Now", style: .cancel))
    a.addAction(UIAlertAction(title: "Choose…", style: .default) { [weak self] _ in self?.pickFolder() })
    present(a, animated: true)
  }

  func pickFolder() {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.delegate = self
    present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { return }
    do {
      try reader.share(url)
      useFolder()
      sync()
    } catch { Diagnostics.note("folder not usable", error: error); say("Could not use \(url.lastPathComponent)", error.localizedDescription) }
  }

  /// The store made again for the folder picked now (or none).
  func useFolder() {
    folder = reader.shared
    store = DocStore(local: Self.support.appendingPathComponent("db"), shared: folder?.appendingPathComponent("Carrel/db"))
  }

  /// Merges the two copies of the items and brings course material over, off the main thread; then tells the page
  /// what changed, or reloads it if the material did (once no answer streams: `askEnded`). At launch, on coming to the front, and when the folder changes.
  func sync(retry: Int = 0) {
    let store = store, materials = materials, folder = folder
    syncQueue.async { [weak self] in
      let fm = FileManager.default
      if let folder, fm.fileExists(atPath: folder.path) {   // a picked folder that is there gets its Carrel/db
        do { try fm.createDirectory(at: folder.appendingPathComponent("Carrel/db"), withIntermediateDirectories: true) }
        catch { Diagnostics.note("shared folder not writable", error: error) }
      } else { Diagnostics.note("no shared folder to sync with", ["picked": folder == nil ? 0 : 1]) }
      let changed = store.sync()
      let report = folder.map { materials.report(from: $0) } ?? (copied: false, waiting: 0), fresh = report.copied
      let waiting = store.waiting + report.waiting   // files iCloud has not brought down yet: look again in 30 s
      Diagnostics.note("synced", ["collections": changed.count, "material": fresh ? 1 : 0, "waiting": waiting, "retry": retry])
      DispatchQueue.main.async {
        if waiting > 0, retry < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.sync(retry: retry + 1) } }
        guard let self, let web = self.web, web.url != nil else { return }
        if fresh, !self.asks.isEmpty { self.reloadLater = true } else if fresh { web.reload() } else if !changed.isEmpty {
          web.callAsyncJavaScript("CarrelApp._changed(list)", arguments: ["list": Array(changed)], in: nil, in: .page)
        }
      }
    }
  }

  func shareLog() {
    let share = UIActivityViewController(activityItems: [Diagnostics.file], applicationActivities: nil)
    share.popoverPresentationController?.sourceView = view
    share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    share.popoverPresentationController?.permittedArrowDirections = []
    present(share, animated: true)
  }

  func say(_ title: String, _ message: String? = nil) {
    let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
    a.addAction(UIAlertAction(title: "OK", style: .default))
    present(a, animated: true)
  }

  // MARK: navigation

  /// Only the app's own pages load here; a link goes to the browser.
  func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = a.request.url else { return decisionHandler(.cancel) }
    if url.scheme == "carrel" { return decisionHandler(.allow) }
    if a.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
    decisionHandler(.cancel)
  }

  func webViewWebContentProcessDidTerminate(_ w: WKWebView) { Diagnostics.note("page process ended, reloading"); w.reload() }
}

#if DEBUG
/// For the UI tests (`-demo -stub -items`): folders under the temporary directory, never the real ones. A store with
/// no shared folder, seeded with two sections of two items; course material with one lecture of three slides (slide
/// 2 on page 2) and its PDF (Margin's demo PDF) in a made-up shared folder. `-keep` keeps all of it, and the page's
/// saved data, from the last launch. The web view is hidden from the tests (XCTest hung on queries of `<details>`
/// rows in Margin); they drive the page through the text field `js` (Return evaluates it in the page) and read the
/// result from the label `js-out`, prefixed with "=", or "!" and the error. The page gets helpers in `T`.
extension ItemsController: UITextFieldDelegate {
  func setUpTest() {
    testing = true
    let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("CarrelItems")
    let keep = CommandLine.arguments.contains("-keep")
    if !keep { try? fm.removeItem(at: tmp) }
    store = DocStore(local: tmp.appendingPathComponent("db"), shared: nil)
    materials = Materials(local: tmp.appendingPathComponent("materials"))
    folder = tmp.appendingPathComponent("Shared")
    if keep { return }
    let m = folder!.appendingPathComponent("Carrel/materials")
    try? fm.createDirectory(at: m.appendingPathComponent("demo"), withIntermediateDirectories: true)
    try? Data(#"""
    {"files": [{"id": "demo/lecture-1", "course": "Growth", "title": "Lecture 1", "kind": "lecture", "bytes": 300, "pdf": true,
      "sections": [{"n": 1, "title": "Households", "page": 1}, {"n": 2, "title": "Discounting", "page": 2},
                   {"n": 3, "title": "Steady state", "page": 3}]}]}
    """#.utf8).write(to: m.appendingPathComponent("index.json"))
    try? Data("""
    ## Slide 1 — Households
    A household chooses consumption in each year.

    ## Slide 2 — Discounting
    Next year's utility is weighed by the discount factor beta, so the discount rate is rho = 1/beta - 1.

    ## Slide 3 — Steady state
    In the steady state capital per worker is constant.
    """.utf8).write(to: m.appendingPathComponent("demo/lecture-1.md"))
    try? ReaderController.demoData().write(to: m.appendingPathComponent("demo/lecture-1.pdf"))
    materials.refresh(from: folder!)
    let explanation = #"""
    ## Intuition
    A patient household cares almost as much about next year as about this one, so its discount rate is low: $\rho = 1/\beta - 1$.

    ```plot
    {"x": [0.5, 1], "xlabel": "beta", "curves": [{"f": "1/x - 1", "label": "$\\rho$"}]}
    ```

    ## In depth
    With $\beta = 0.96$ the rate is about four per cent.
    """#
    let items: [(String, [String: Any])] = [
      ("c1", ["title": "Discount rate", "course": "Growth", "explanation": explanation, "sources": []]),
      ("c2", ["title": "Steady state", "course": "Growth", "explanation": NSNull(),
              "sources": [["file": "demo/lecture-1", "from": 2, "to": 2]]]),
      ("c3", ["title": "Consumer surplus", "course": "Micro", "explanation": NSNull(), "sources": []]),
      ("c4", ["title": "Price elasticity", "course": "Micro", "explanation": NSNull(), "sources": []]),
    ]
    for (i, (id, d)) in items.enumerated() {
      let doc = d.merging(["note": "", "status": "new", "order": i + 1, "createdAt": 1_700_000_000_000 + i]) { a, _ in a }
      try? store.set("concepts/\(id)", JSONSerialization.data(withJSONObject: doc))
    }
  }

  func setUpTestView() {
    web.accessibilityElementsHidden = true
    web.configuration.userContentController.addUserScript(WKUserScript(source: """
    window.T = {
      rows: () => [...document.querySelectorAll("#list .crow")].map((r) => r.querySelector(".t").textContent.trim()).join("|"),
      open: (i) => T.click("#list .crow", i),
      text: (s) => { const e = document.querySelector(s); return e ? e.textContent : null; },
      click: (s, i = 0) => { const e = document.querySelectorAll(s)[i]; if (!e) return "none"; e.click(); return "ok"; },
      // the saved items, id:section:order, in order
      saved: () => claude.use("db").then((db) => db.collection("concepts").get()).then((r) => r.docs.map((d) => [d.id, d.data()])
        .sort((a, b) => a[1].order - b[1].order).map(([id, d]) => id + ":" + d.course + ":" + d.order).join("|")),
      rect: (s) => { const b = document.querySelector(s).getBoundingClientRect(); return [b.left, b.top, b.width, b.height].map(Math.round).join(","); },
      // the drop indicators now on the page: id or section, then the class
      marks: () => [...document.querySelectorAll(".drop, .drop-before, .drop-after")]
        .map((e) => (e.dataset.id || e.dataset.course) + "." + e.className.match(/drop[-a-z]*/)[0]).join(","),
      // A drag made of synthetic events, from s to the point f of the way down t (outside t when f < 0 or f > 1):
      // dragstart, dragover, drop (unless drop is false or the dragover was refused), dragend. Gives the indicator
      // the dragover showed and what is left on the page after dragend.
      drag: (s, t, f = 0.5, drop = true) => {
        const a = document.querySelector(s), b = document.querySelector(t); if (!a || !b) return "none";
        const r = b.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height * f, dt = new DataTransfer();
        const fire = (el, type) => { const e = new DragEvent(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, dataTransfer: dt }); el.dispatchEvent(e); return e; };
        fire(a, "dragstart");
        const at = document.elementFromPoint(x, y) || b, ok = fire(at, "dragover").defaultPrevented, shown = T.marks();
        if (ok && drop) fire(at, "drop");
        fire(a, "dragend");
        return (shown || "-") + (ok ? "" : " refused") + " left:" + (T.marks() || "-");
      },
    };
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    let field = UITextField(frame: CGRect(x: (view.bounds.width - 300) / 2, y: 40, width: 300, height: 30))   // top centre: no keyboard over it, the bar's ends uncovered
    field.accessibilityIdentifier = "js"
    field.borderStyle = .roundedRect
    field.autocorrectionType = .no
    field.autocapitalizationType = .none
    field.smartQuotesType = .no
    field.smartDashesType = .no
    field.spellCheckingType = .no
    field.delegate = self
    field.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
    let out = UILabel(frame: CGRect(x: (view.bounds.width - 300) / 2, y: 72, width: 300, height: 30))
    out.accessibilityIdentifier = "js-out"
    out.tag = 7
    out.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin]
    view.addSubview(field)
    view.addSubview(out)
  }

  func textFieldShouldReturn(_ field: UITextField) -> Bool {
    let out = view.viewWithTag(7) as! UILabel, js = field.text ?? ""
    out.text = ""
    field.text = ""
    web.callAsyncJavaScript("""
    const v = await eval(js);
    return typeof v === "string" ? v : JSON.stringify(v) ?? "undefined";
    """, arguments: ["js": js], in: nil, in: .page) { r in
      switch r {
      case .success(let v): out.text = "=" + (v as? String ?? "\(v)")
      case .failure(let e): out.text = "!" + ((e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)
      }
    }
    return false
  }
}
#endif
