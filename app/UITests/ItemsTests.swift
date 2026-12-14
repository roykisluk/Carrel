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

  /// The saved explanation: its equation drawn by MathJax (no "$" left), its plot drawn by math.js (no code left);
  /// nothing loaded from outside the app.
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
    XCTAssertEqual(js("performance.getEntriesByType('resource').map((e) => e.name).filter((n) => !n.startsWith('carrel:')).join(' ')"), "")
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
    sleep(3)   // WebKit writes localStorage a moment later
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

  /// The contract `shim.js` relies on: WebKit rejects a post the app answers with an error as an Error whose message
  /// is the code.
  func testRejectedPost() {
    launch()
    let r = js("webkit.messageHandlers.carrel.postMessage({op: 'update', path: 'concepts/none', json: '{}'}).then(() => 'resolved', (e) => typeof e + ' ' + (e instanceof Error) + ' ' + e.message)")
    XCTAssertEqual(r, "object true missing")
  }
}
