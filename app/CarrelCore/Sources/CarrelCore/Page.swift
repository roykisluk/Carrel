import Foundation
import MarginCore

/// `index.html` as the app serves it: the four libraries from the app's own files, no web fonts.
public func appPage(_ html: String) -> String {
  html.replacingOccurrences(of: #"https://cdnjs\.cloudflare\.com/ajax/libs/[^"']+/([^/"']+\.js)"#, with: "$1", options: .regularExpression)
    .replacingOccurrences(of: "\"tex-svg.min.js\"", with: "\"tex-svg-full.js\"")   // the full one never autoloads a TeX extension
    .replacingOccurrences(of: #"<link[^>]*fonts\.googleapis[^>]*>\n?"#, with: "", options: .regularExpression)
}

/// The relay answers 400 without a system prompt.
public let askSystem = "You are the assistant inside a study app. Follow the instructions in the first message."

/// The body for POST /v1/messages; nil unless `messages` is a JSON array whose last turn is a user turn.
public func askBody(messages: Data, explain: Bool) -> Data? {
  guard let list = (try? JSONSerialization.jsonObject(with: messages)) as? [[String: Any]],
        list.last?["role"] as? String == "user" else { return nil }
  let body: [String: Any] = [
    "model": claudeModel, "max_tokens": 16000, "stream": true,
    "output_config": ["effort": explain ? "high" : "medium"], "system": askSystem, "messages": list,
  ]
  return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
}

/// The code the page shows a line for.
public func askCode(_ error: Error) -> String {
  if error is CancellationError || (error as? URLError)?.code == .cancelled { return "cancelled" }
  switch error as? AskError {
  case .busy?: return "rate_limited"
  case .refused?: return "refused"
  case .offline?: return "offline"
  default: return "failed"
  }
}
