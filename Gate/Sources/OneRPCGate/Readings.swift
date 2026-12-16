import Foundation
import OneGate

// What the gate reads in a program's output or in a file, given as text: no program runs here.

/// The tests a Swift file declares: a line that starts with @Test.
public func swiftTestsDeclared(in text: String) -> Int {
  text.split(separator: "\n").count {
    let line = $0.drop { $0 == " " }
    return line == "@Test" || line.hasPrefix("@Test ") || line.hasPrefix("@Test(")
  }
}

/// Refused unless each test the files of `folder` declare was built: one an #if leaves out on one system is in no list
/// of that system's tests, and its run passes.
public func refuseTestsBuiltOtherThanDeclared(_ built: Int, declared: Int, in folder: String) throws
{
  guard built != declared else { return }
  let why =
    built < declared
    ? "one is under an #if this system does not meet, so make both systems run it, or a line of a text starts with "
      + "@Test, so write that text another way"
    : "a test's @Test does not start its line, so write @Test before @MainActor and any other attribute"
  throw Refused(
    "\(folder) declares \(declared) tests, each a line that starts with @Test, and \(built) were built: \(why)"
  )
}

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
