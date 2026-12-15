import XCTest

/// The items page in the app, on the seeded items of `-items` (see `ItemsController.setUpTest`). The web view is hidden
/// from XCTest: the tests type JavaScript into the field `js` and read the answer from `js-out`.
final class ItemsTests: XCTestCase {
  var app: XCUIApplication!

  override func setUp() { continueAfterFailure = false }

  func launch(_ args: [String] = []) {
    app = XCUIApplication()
    app.launchArguments = ["-demo", "-stub", "-items"] + args
    app.launch()
    XCTAssertTrue(app.textFields["js"].waitForExistence(timeout: 10))
  }

  /// Evaluates `s` in the page and gives back its value, typing it again until `ok` holds (the page draws only once
  /// the app has answered it).
  @discardableResult
  func js(_ s: String, timeout: TimeInterval = 20, until ok: (String) -> Bool = { _ in true }) -> String {
    let field = app.textFields["js"], out = app.staticTexts["js-out"], end = Date().addingTimeInterval(timeout)
    var last = ""
    repeat {
      field.tap()
      field.typeText(s + "\n")
      let t = Date().addingTimeInterval(5)
      while Date() < t, !(out.exists && !out.label.isEmpty) { usleep(200_000) }
      last = out.exists ? out.label : ""
      if last.hasPrefix("="), ok(String(last.dropFirst())) { return String(last.dropFirst()) }
      sleep(1)
    } while Date() < end
    XCTFail("\(s) gave \(last)")
    return last
  }

  /// Types `s` into the page without waiting for its value: for a click that leaves the page (the reader, the library).
  func run(_ s: String) {
    app.textFields["js"].tap()
    app.textFields["js"].typeText(s + "\n")
  }

  func shot(_ name: String) {
    let a = XCTAttachment(screenshot: app.screenshot())
    a.name = name
    a.lifetime = .keepAlways
    add(a)
  }

  func testListShowsSeededItems() {
    launch()
    let rows = js("T.rows()") { $0.split(separator: "|").count == 4 }
    XCTAssertEqual(Set(rows.split(separator: "|")), ["Discount rate", "Steady state", "Consumer surplus", "Price elasticity"])
    shot("list")
  }

  /// The saved explanation: its equation drawn by MathJax (no "$" left), its plot drawn by math.js (no code left).
  func testExplanationDrawsEquationAndPlot() {
    launch()
    js(#"T.click('#list .crow[data-id="c1"]')"#) { $0 == "ok" }
    js("document.querySelectorAll('#view .prose mjx-container').length") { Int($0) ?? 0 > 0 }
    let text = js("T.text('#view .prose')") { $0.contains("Intuition") }
    XCTAssertFalse(text.contains("$"), text)
    js("document.querySelectorAll('#view .prose code.language-plot').length + ' ' + document.querySelectorAll('#view .prose svg').length") {
      $0.hasPrefix("0 ") && $0 != "0 0"
    }
    // review focus 4: everything the page loaded came from the app
    shot("explanation")
  }

  /// Check 1 of the design: the open item (the page's localStorage under carrel://) and a changed status (the
  /// app's files) are both still there after the app is ended and started again.
  func testRestartKeepsOpenItemAndStatus() {
    launch()
    js(#"T.click('#list .crow[data-id="c2"]')"#) { $0 == "ok" }
    js("T.text('.crow.on .t')") { $0 == "Steady state" }
    js(#"T.click('#view .seg button[data-s="got"]')"#) { $0 == "ok" }
    js(#"T.text('.crow[data-id="c2"] .pill')"#) { $0 == "Got it" }
    sleep(3)   // a precaution: it also passed once with no wait
    app.terminate()
    launch(["-keep"])
    js("T.text('.crow.on .t')") { $0 == "Steady state" }
    js(#"T.text('.crow[data-id="c2"] .pill')"#) { $0 == "Got it" }
    shot("after restart")
  }

  /// "Open the PDF" on the item with a source opens Margin's reader at slide 2's page (page index 1).
  func testOpenPDFAtSlidePage() {
    launch()
    js(#"T.click('#list .crow[data-id="c2"]')"#) { $0 == "ok" }
    js(#"document.querySelectorAll('#view button[title="Open the PDF here"]').length"#) { $0 == "1" }
    run(#"T.click('#view button[title="Open the PDF here"]')"#)
    let place = app.staticTexts["place"]
    XCTAssertTrue(place.waitForExistence(timeout: 10))
    let e = expectation(for: NSPredicate(format: "label BEGINSWITH '1 '"), evaluatedWith: place)
    wait(for: [e], timeout: 10)
    shot("reader at slide 2")
  }

  /// "Library" shows Margin's library; Back returns to the items.
  func testLibraryAndBack() {
    launch()
    js("document.querySelectorAll('#docs button').length") { $0 == "1" }
    run("T.click('#docs button')")
    XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
    app.navigationBars["Library"].buttons["Back"].tap()
    XCTAssertTrue(app.textFields["js"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.navigationBars["Library"].exists)
    js("T.rows()") { $0.split(separator: "|").count == 4 }
  }

  // MARK: asking (answers from Margin's `StubAnswers`: "Answer n: …" in eight pieces half a second apart; n counts
  // from 1 at each launch). The page's script is closed to the tests, so they click its buttons and read what it
  // saved through `window.claude` and `CatchupLib.chatStore`, as the page does.

  /// Opens item `id` once the page can ask Claude.
  func openForAsking(_ id: String) {
    js("app.dataset.claude") { $0 == "on" }
    js(#"T.click('#list .crow[data-id="\#(id)"]')"#) { $0 == "ok" }
  }

  /// Clicks the button `label` in the open item: under the explanation (`root`), or anywhere in the item.
  func click(_ label: String, root: Bool = false) {
    let scope = root ? "document.querySelector('#view [data-tq-root]').parentElement.querySelectorAll(':scope > .tq-acts button')"
                     : "document.querySelectorAll('#view button')"
    js("[...\(scope)].find((b) => b.textContent === '\(label)').click(); 'ok'") { $0 == "ok" }
  }

  /// The start of item `id`'s saved explanation.
  func explanation(_ id: String, until ok: (String) -> Bool) {
    js("claude.use('db').then((db) => db.collection('concepts').get()).then((r) => (r.docs.find((d) => d.id === '\(id)').data().explanation || '').slice(0, 9))", until: ok)
  }

  /// Item `id`'s saved chat: `what` of each turn, joined by "|".
  func chat(_ id: String, _ what: String, until ok: (String) -> Bool) {
    js("claude.use('db').then((db) => CatchupLib.chatStore(db, '\(id)', 'test').load()).then((t) => t.map((x) => \(what)).join('|'))", until: ok)
  }

  /// Explain streams "Answer 1" into the item in pieces, saves it, and it is still there after a restart.
  func testExplainStreamsAndKeeps() {
    launch()
    openForAsking("c3")
    js("const e = document.querySelector('#view [data-tq-root] .prose'); window.seen = []; new MutationObserver(() => seen.push(e.textContent)).observe(e, {subtree: true, childList: true, characterData: true}); 'ok'") { $0 == "ok" }
    click("Explain")
    explanation("c3") { $0 == "Answer 1:" }
    // streamed: the page showed the start of the answer before its end
    js("seen.some((t) => t.includes('Answer 1') && !t.includes('patient'))") { $0 == "true" }
    js("T.text('#view [data-tq-root] .prose')") { $0.contains("patient household") }
    shot("explained")
    app.terminate()
    launch(["-keep"])
    js("T.text('.crow.on .t')") { $0 == "Consumer surplus" }
    js("T.text('#view [data-tq-root] .prose')") { $0.contains("Answer 1") && $0.contains("patient household") }
  }

  /// A follow-up on the explanation gets "Answer 2"; a second question from the explanation makes a branch
  /// ("Answer 3"): two questions with the same parent.
  func testFollowUpAndBranch() {
    launch()
    openForAsking("c3")
    click("Explain")
    explanation("c3") { $0 == "Answer 1:" }
    click("Simpler", root: true)
    chat("c3", "x.role === 'user' ? 'q' : x.content.slice(0, 8)") { $0 == "q|Answer 2" }
    click("Worked example", root: true)
    chat("c3", "x.role === 'user' ? 'q' : x.content.slice(0, 8)") { $0 == "q|Answer 2|q|Answer 3" }
    chat("c3", "x.role + ':' + (x.parent || 'root')") { $0.hasPrefix("user:root|") && $0.components(separatedBy: "user:root").count == 3 }
    shot("branch")
  }

  /// Stop during an answer: the question stays, with the page's "Stopped." line, and no answer is saved.
  func testStopLeavesQuestion() {
    launch()
    openForAsking("c1")
    // Stop as soon as the start of the answer is shown, from inside the page: typing this takes seconds, longer than
    // the stub's answer, so it is set up before the question is asked
    js("window.stopper = new Promise((ok) => { const t = setInterval(() => { const l = document.querySelector('#view .tq-live'); if (!l || !l.textContent.includes('Answer 1')) return; clearInterval(t); [...document.querySelectorAll('#view .tq-btn')].find((b) => b.textContent === 'Stop').click(); ok('stopped'); }, 100); }); 'ok'") { $0 == "ok" }
    click("Simpler", root: true)
    js("stopper") { $0 == "stopped" }
    js("T.text('#view')") { $0.contains("Stopped.") }
    chat("c1", "x.role") { $0 == "user" }
    sleep(3)   // the rest of the stub's answer would have come by now
    chat("c1", "x.role") { $0 == "user" }
    shot("stopped")
  }

  /// With no connection the page shows its offline line; Retry then gets an answer.
  func testOfflineThenRetry() {
    launch(["-offline"])
    openForAsking("c1")
    click("Simpler", root: true)
    js("T.text('#view')") { $0.contains("No connection to Claude.") }
    shot("offline")
    click("Retry")
    chat("c1", "x.role === 'user' ? 'q' : x.content.slice(0, 8)") { $0 == "q|Answer 2" }
  }

  /// The contract `shim.js` relies on: WebKit rejects a post the app answers with an error as an Error whose message
  /// is the code.
  func testRejectedPost() {
    launch()
    let r = js("webkit.messageHandlers.carrel.postMessage({op: 'update', path: 'concepts/none', json: '{}'}).then(() => 'resolved', (e) => typeof e + ' ' + (e instanceof Error) + ' ' + e.message)")
    XCTAssertEqual(r, "object true missing")
  }

  // Drag to reorder, through synthetic drag events (`T.drag`): XCUITest's long-press drags on the web view start no
  // HTML drag in the simulator. Each `T.drag` gives the line shown while dragging, then what is left after the drop.
  func openSections() {
    js("document.getElementById('navBtn').click(), document.querySelectorAll('details.course').forEach((d) => d.open = true), 1")
  }

  /// An item dropped below the last row goes to the end of the list; a section header dropped on the top half of
  /// another section goes above it; both kept after a restart, with orders 1..4.
  func testDragToEndAndSectionReorder() {
    launch()
    js("T.rows()") { $0.split(separator: "|").count == 4 }
    openSections()
    XCTAssertEqual(js("T.drag('.crow[data-id=c1]', '.crow[data-id=c4]', 0.1)"), "c4.drop-before left:-")   // the middle of another section
    js("T.saved()") { $0 == "c2:Growth:1|c3:Micro:2|c1:Micro:3|c4:Micro:4" }
    XCTAssertEqual(js("T.drag('.crow[data-id=c1]', '.crow[data-id=c4]', 0.9)"), "c4.drop-after left:-")
    js("T.saved()") { $0 == "c2:Growth:1|c3:Micro:2|c4:Micro:3|c1:Micro:4" }
    XCTAssertEqual(js("T.rows()"), "Steady state|Consumer surplus|Price elasticity|Discount rate")
    XCTAssertEqual(js("T.drag('details.course[data-course=Micro] summary', 'details.course[data-course=Growth]', 0.1)"),
                   "Growth.drop-before left:-")
    js("T.saved()") { $0 == "c3:Micro:1|c4:Micro:2|c1:Micro:3|c2:Growth:4" }
    shot("after drags")
    sleep(1)
    app.terminate()
    launch(["-keep"])
    js("T.rows()") { $0 == "Consumer surplus|Price elasticity|Discount rate|Steady state" }
    js("T.saved()") { $0 == "c3:Micro:1|c4:Micro:2|c1:Micro:3|c2:Growth:4" }
  }

  /// The other drops: before a row in another section, into a folded section (its end), a section to the last place,
  /// and the ones that change nothing (on itself, outside the list, cancelled), each leaving no line behind.
  func testDragEdges() {
    launch()
    js("T.rows()") { $0.split(separator: "|").count == 4 }
    openSections()
    XCTAssertEqual(js("T.drag('.crow[data-id=c4]', '.crow[data-id=c1]', 0.1)"), "c1.drop-before left:-")
    js("T.saved()") { $0 == "c4:Growth:1|c1:Growth:2|c2:Growth:3|c3:Micro:4" }
    XCTAssertEqual(js("T.drag('.crow[data-id=c4]', '.crow[data-id=c1]', 0.9)"), "c2.drop-before left:-")   // down within a section
    js("T.saved()") { $0 == "c1:Growth:1|c4:Growth:2|c2:Growth:3|c3:Micro:4" }
    XCTAssertEqual(js("T.drag('.crow[data-id=c2]', '.crow[data-id=c1]', 0.1)"), "c1.drop-before left:-")   // up to the top
    js("T.saved()") { $0 == "c2:Growth:1|c1:Growth:2|c4:Growth:3|c3:Micro:4" }
    XCTAssertEqual(js("T.drag('.crow[data-id=c1]', '.crow[data-id=c1]', 0.2)"), "c1.drop-before left:-")
    XCTAssertEqual(js("T.drag('details.course[data-course=Growth] summary', 'details.course[data-course=Growth]', 0.2)"), "- refused left:-")
    XCTAssertEqual(js("T.drag('.crow[data-id=c1]', '#navBtn', 0.5)"), "- refused left:-")
    XCTAssertEqual(js("T.drag('.crow[data-id=c1]', '.crow[data-id=c3]', 0.9, false)"), "c3.drop-after left:-")
    js("T.saved()") { $0 == "c2:Growth:1|c1:Growth:2|c4:Growth:3|c3:Micro:4" }
    js("document.querySelector('details.course[data-course=Micro]').open = false, 1")
    XCTAssertEqual(js("T.drag('.crow[data-id=c4]', 'details.course[data-course=Micro] summary')"), "Micro.drop left:-")
    js("T.saved()") { $0 == "c2:Growth:1|c1:Growth:2|c3:Micro:3|c4:Micro:4" }
    XCTAssertEqual(js("T.drag('details.course[data-course=Growth] summary', 'details.course[data-course=Micro]', 0.9)"),
                   "Micro.drop-after left:-")
    js("T.saved()") { $0 == "c3:Micro:1|c4:Micro:2|c2:Growth:3|c1:Growth:4" }
    // the room under the last row is the end of the list too
    XCTAssertEqual(js("T.drag('.crow[data-id=c3]', '#list', 0.99)"), "c1.drop-after left:-")
    js("T.saved()") { $0 == "c4:Micro:1|c2:Growth:2|c1:Growth:3|c3:Growth:4" }
  }
}
