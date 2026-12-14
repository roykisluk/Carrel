import Foundation
import CarrelCore

// carrel-import <export.json> <folder> [--materials <dir>] [--replace]
var args = Array(CommandLine.arguments.dropFirst())
let replace = args.contains("--replace")
args.removeAll { $0 == "--replace" }
var materials: URL?
if let i = args.firstIndex(of: "--materials"), i + 1 < args.count {
  materials = URL(fileURLWithPath: args[i + 1]); args.removeSubrange(i...i + 1)
}
guard args.count == 2 else {
  FileHandle.standardError.write(Data("usage: carrel-import <export.json> <folder> [--materials <dir>] [--replace]\n".utf8))
  exit(2)
}
let folder = URL(fileURLWithPath: args[1])
do {
  let r = try importExport(Data(contentsOf: URL(fileURLWithPath: args[0])), into: folder,
                           materials: materials ?? folder.appendingPathComponent("Carrel/materials"), replace: replace)
  print(r.text)
  exit(r.failed ? 1 : 0)
} catch {
  FileHandle.standardError.write(Data("carrel-import: \(error)\n".utf8))
  exit(1)
}
