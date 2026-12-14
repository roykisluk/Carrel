import XCTest
import MarginCore
@testable import CarrelCore

final class PageTests: XCTestCase {
  /// An address outside the app: in a `src=` or `href=` attribute, or a `.src = "…"` assignment.
  let outside = try! NSRegularExpression(pattern: #"(\bsrc|\bhref)\s*=\s*["']?https?://"#)

  func hits(_ s: String) -> Int { outside.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s)) }

  func testNoOutsideAddress() throws {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }   // the file, then Tests/CarrelCoreTests/CarrelCore/app
    let html = try String(contentsOf: root.appendingPathComponent("index.html"), encoding: .utf8)
    XCTAssertGreaterThanOrEqual(hits(html), 5)   // the four libraries and the fonts: the test would pass on nothing otherwise
    let page = appPage(html)
    XCTAssertEqual(hits(page), 0)
    for name in ["tex-svg-full.js", "marked.min.js", "purify.min.js", "math.min.js"] {
      XCTAssertTrue(page.contains("\"\(name)\""), name)
    }
    XCTAssertFalse(page.contains("fonts.googleapis"))
    XCTAssertTrue(page.contains("\"http://www.w3.org/2000/svg\""))   // a name, not an address: left alone
  }

  func testAskBody() throws {
    let messages = json(#"[{"role": "user", "content": "What is $\\rho$?"}, {"role": "assistant", "content": "A rate."}, {"role": "user", "content": [{"type": "text", "text": "And β?"}]}]"#)
    for (explain, effort) in [(true, "high"), (false, "medium")] {
      let body = try XCTUnwrap(askBody(messages: messages, explain: explain))
      let o = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
      XCTAssertEqual(o["model"] as? String, claudeModel)
      XCTAssertEqual(o["max_tokens"] as? Int, 16000)
      XCTAssertEqual(o["stream"] as? Bool, true)
      XCTAssertEqual((o["output_config"] as? [String: Any])?["effort"] as? String, effort)
      XCTAssertEqual(o["system"] as? String, askSystem)
      XCTAssertEqual(o["messages"] as? NSArray, try JSONSerialization.jsonObject(with: messages) as? NSArray)
    }
    XCTAssertNil(askBody(messages: json(#"[{"role": "user", "content": "q"}, {"role": "assistant", "content": "a"}]"#), explain: false))
    XCTAssertNil(askBody(messages: json("[]"), explain: false))
    XCTAssertNil(askBody(messages: json(#"{"role": "user"}"#), explain: false))
    XCTAssertNil(askBody(messages: json("not json"), explain: false))
  }

  func testAskCode() {
    XCTAssertEqual(askCode(AskError.busy), "rate_limited")
    XCTAssertEqual(askCode(AskError.refused), "refused")
    XCTAssertEqual(askCode(AskError.offline), "offline")
    XCTAssertEqual(askCode(CancellationError()), "cancelled")
    XCTAssertEqual(askCode(URLError(.cancelled)), "cancelled")
    XCTAssertEqual(askCode(AskError.other("x")), "failed")
    XCTAssertEqual(askCode(AskError.badKey), "failed")
  }
}
