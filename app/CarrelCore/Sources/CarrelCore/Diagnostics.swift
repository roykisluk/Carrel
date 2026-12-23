import Foundation
import MetricKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The app's log: what it did and what failed, for finding a bug afterwards. One file on the device, never uploaded.
/// The system's own log is not enough: on iOS an app reads back only its running process (OSLogStore), so a crash takes
/// everything with it. The crash and hang reports themselves come from the system (MetricKit), at the next launch.
/// Nothing personal can get in: a line is words written in the source (StaticString), whole numbers, and an error's
/// domain and code, never its description. Each app holds its own copy of this file: change them together.
public enum Diagnostics {
  /// Application Support/<app>/diagnostics.log
  public static var file: URL {
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
    return URL.applicationSupportDirectory.appending(path: "\(name)/diagnostics.log")
  }

  /// First thing at launch; again does nothing. Until then (in tests) nothing is written.
  public static func start() { started }
  private static let started: Void = {
    open(file)
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let built = Bundle.main.executableURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    write("launch version=\(version) built=\(built.map(stamp) ?? "?") os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
    #if canImport(UIKit)
    let moments: [(Notification.Name, StaticString)] = [
      (UIApplication.didBecomeActiveNotification, "active"), (UIApplication.didEnterBackgroundNotification, "background"),
      (UIApplication.didReceiveMemoryWarningNotification, "memory warning"), (UIApplication.willTerminateNotification, "quit")]
    #else
    let moments: [(Notification.Name, StaticString)] = [
      (NSApplication.didBecomeActiveNotification, "active"), (NSApplication.didResignActiveNotification, "inactive"),
      (NSApplication.willTerminateNotification, "quit")]
    #endif
    for (name, what) in moments {
      _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in note(what) }
    }
    MXMetricManager.shared.add(reports)
  }()

  /// `note("sync refused", ["status": 401])`, `note("save failed", error: error)`
  public static func note(_ what: StaticString, _ numbers: KeyValuePairs<StaticString, Int> = [:], error: Error? = nil) {
    var line = "\(what)" + numbers.map { " \($0.key)=\($0.value)" }.joined()
    if let e = error as NSError? { line += " error=\(e.domain):\(e.code)" }
    write(line)
  }

  // MARK: the file

  private static let queue = DispatchQueue(label: "diagnostics", qos: .utility)
  nonisolated(unsafe) private static var url: URL?  // touched on the queue only

  static func open(_ file: URL?) { queue.async { url = file } }
  static func flush() { queue.sync {} }

  static func stamp(_ d: Date) -> String { d.ISO8601Format(.init(includingFractionalSeconds: true, timeZone: .current)) }

  private static func write(_ line: String) {
    let text = Data("\(stamp(Date())) \(line.replacingOccurrences(of: "\n", with: " "))\n".utf8)
    queue.async { if let url { append(text, to: url) } }
  }

  /// Over the cap the older half goes.
  static func append(_ text: Data, to url: URL, cap: Int = 256 * 1024) {
    let fm = FileManager.default
    if !fm.fileExists(atPath: url.path) {
      try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      fm.createFile(atPath: url.path, contents: nil)
    }
    guard let h = try? FileHandle(forWritingTo: url) else { return }
    defer { try? h.close() }
    guard let size = try? h.seekToEnd(), (try? h.write(contentsOf: text)) != nil, Int(size) + text.count > cap,
          let kept = (try? Data(contentsOf: url))?.suffix(cap / 2), let end = kept.firstIndex(of: 10) else { return }
    try? kept.suffix(from: end + 1).write(to: url, options: .atomic)
  }

  // MARK: crash and hang reports

  private static let reports = Reports()
  private final class Reports: NSObject, MXMetricManagerSubscriber, Sendable {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
      for p in payloads {
        for c in p.crashDiagnostics ?? [] {
          write("crash before \(stamp(p.timeStampEnd)) exception=\(c.exceptionType ?? 0) code=\(c.exceptionCode ?? 0) signal=\(c.signal ?? 0)"
            + " reason=\((c.terminationReason ?? "").prefix(600)) frames=\(frames(c.callStackTree.jsonRepresentation()))")
        }
        for h in p.hangDiagnostics ?? [] {
          write("hang before \(stamp(p.timeStampEnd)) seconds=\(h.hangDuration.converted(to: .seconds).value)"
            + " frames=\(frames(h.callStackTree.jsonRepresentation()))")
        }
      }
    }
  }

  /// The blamed thread as `binary+offset`, for `atos -offset`.
  static func frames(_ json: Data) -> String {
    let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
    let stacks = (root?["callStackTree"] as? [String: Any] ?? root)?["callStacks"] as? [[String: Any]] ?? []
    let stack = stacks.first { $0["threadAttributed"] as? Bool == true } ?? stacks.first
    var next = (stack?["callStackRootFrames"] as? [[String: Any]])?.first, out: [String] = []
    while let f = next, out.count < 120 {
      out.append("\(f["binaryName"] as? String ?? "?")+0x\(String(f["offsetIntoBinaryTextSegment"] as? Int ?? 0, radix: 16))")
      next = (f["subFrames"] as? [[String: Any]])?.first
    }
    return out.joined(separator: " ")
  }
}
