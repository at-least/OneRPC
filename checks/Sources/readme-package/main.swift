import Foundation
import ProcessRunner

// The package README.md tells a consumer to write, made of its own code blocks with its dependency pointed at this
// checkout, and its commands run as they are written; then its program is given a misspelt release, to be refused, and
// release. It stays in .build/readme/ with its build products. Run from the repository's root.

/// How long one command may run. The first builds swift-syntax, which takes minutes, and many times that on a machine that
/// other builds keep busy: the bound is for a command that hangs. Each of the others may build too, once a file has changed.
let commandBound: Duration = .seconds(2 * 60 * 60)

/// Runs a program of the package and shows what it prints, its output and its errors in one text, in the order they were
/// written: swift tells of a build in both.
func passing(_ words: [String], in folder: String, stoppingAfter bound: Duration, fix: String)
  throws -> String
{
  print("readme-package: \(words.joined(separator: " "))")
  let (end, log) = try attemptInOneLog(words, in: folder, stoppingAfter: bound)
  print(log)
  guard end == .exited(0) else {
    // the end is last, as that of a program past its bound is several sentences
    throw Refused("\(fix): \(words.joined(separator: " ")) ended with \(end)")
  }
  return log
}

func readmePackagePasses(root: String) throws {
  let files = FileManager.default
  let blocks = try consumerFiles(
    consumerFiles(readme: try String(contentsOfFile: "\(root)/README.md", encoding: .utf8)),
    dependingOn: "../one-rpc")
  let consumer = "\(root)/.build/readme/server"
  try files.createDirectory(atPath: consumer, withIntermediateDirectories: true)
  for name in try files.contentsOfDirectory(atPath: consumer) where name != ".build" {
    try files.removeItem(atPath: "\(consumer)/\(name)")
  }
  // a package is known by its folder's name
  let link = "\(root)/.build/readme/one-rpc"
  try? files.removeItem(atPath: link)
  try files.createSymbolicLink(atPath: link, withDestinationPath: root)
  for (name, text) in blocks {
    let file = "\(consumer)/\(name)"
    try files.createDirectory(
      atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try text.write(toFile: file, atomically: true, encoding: .utf8)
  }
  let mend =
    "mend README.md's code blocks, whose package (in .build/readme/server) is to build, generate and pass its one test"
  let tested = try passing(
    ["sh", "-e", "commands.sh"], in: consumer, stoppingAfter: commandBound, fix: mend)
  guard tested.contains(/Test run with 1 test .*passed/) else {
    throw Refused("README.md's commands ran no test that passed: \(mend)")
  }
  let (misspelt, said) = try attemptInOneLog(
    ["swift", "run", "generate", "relase"], in: consumer, stoppingAfter: commandBound)
  guard misspelt == .exited(1), said.contains("does not take \"relase\"") else {
    throw Refused(
      "swift run generate relase in .build/readme/server is to be refused; it said:\n\(said)\nand ended with \(misspelt)"
    )
  }
  _ = try passing(
    ["swift", "run", "generate", "release"], in: consumer, stoppingAfter: commandBound,
    fix: "mend generateMain, whose word release is to write Schema/v1/API.released.txt")
  let record = "\(consumer)/Schema/v1/API.released.txt"
  guard files.fileExists(atPath: record) else {
    throw Refused(
      "swift run generate release in .build/readme/server passed and wrote no \(record)")
  }
  print(
    "readme-package: the package of README.md's code blocks generates, its test of the generated files passes, and its "
      + "program refuses a misspelt release and writes the record for release")
}

do {
  try readmePackagePasses(root: FileManager.default.currentDirectoryPath)
} catch {
  FileHandle.standardError.write(Data("readme-package: error: \(error)\n".utf8))
  exit(1)
}
