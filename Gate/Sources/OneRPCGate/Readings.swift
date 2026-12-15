import Foundation

// What the gate reads in a program's output or in a file, given as text: no program runs here.

/// The tests a TypeScript file declares: a line that starts with test(".
public func typeScriptTestsDeclared(in text: String) -> Int {
  text.split(separator: "\n").count { $0.hasPrefix("test(\"") }
}

/// The files of the consumer's package README.md's code blocks make, by path: a block whose first line is
/// `// <path>.swift` is that file, one whose second line starts `// Package.swift:` is the manifest, and the `sh`
/// block holding the line `swift run generate` is `commands.sh`.
public func consumerFiles(readme: String) -> [String: String] {
  var files: [String: String] = [:]
  var block: [Substring]?
  var fence = Substring()
  for line in readme.split(separator: "\n", omittingEmptySubsequences: false) {
    guard line.hasPrefix("```") else {
      block?.append(line)
      continue
    }
    guard let lines = block else {
      block = []
      fence = line
      continue
    }
    block = nil
    let first = lines.first ?? ""
    let path: String
    if first.hasPrefix("// "), first.hasSuffix(".swift"),
      first.dropFirst(3).allSatisfy({ $0.isLetter || $0.isNumber || $0 == "/" || $0 == "." })
    {
      path = String(first.dropFirst(3))
    } else if lines.count > 1, lines[1].hasPrefix("// Package.swift:") {
      path = "Package.swift"
    } else if fence == "```sh", lines.contains("swift run generate") {
      path = "commands.sh"
    } else {
      continue
    }
    files[path] = lines.map { "\($0)\n" }.joined()
  }
  return files
}
