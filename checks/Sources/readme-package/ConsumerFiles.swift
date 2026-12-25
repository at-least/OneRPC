import ProcessRunner

/// The files of the consumer's package README.md's code blocks make, by path: a `swift` block whose first line is
/// `// <path>.swift`, a path that stays in the package, is that file, one whose second line starts `// Package.swift:` is
/// the manifest, and the `sh` block holding the line `swift run generate` is `commands.sh`. Two blocks of one file are refused, as one of them would
/// be built by nobody.
func consumerFiles(readme: String) throws(Refused) -> [String: String] {
  var files: [String: (line: Int, text: String)] = [:]
  var block: [Substring]?
  var fence = Substring()
  var start = 0
  let lines = readme.split(separator: "\n", omittingEmptySubsequences: false)
  for (index, line) in lines.enumerated() {
    guard line.hasPrefix("```") else {
      block?.append(line)
      continue
    }
    guard let lines = block else {
      block = []
      fence = line
      start = index + 1
      continue
    }
    block = nil
    let first = lines.first ?? ""
    // each step begins with a letter or a digit, so none is ..
    let named = first.wholeMatch(
      of: /\/\/ ((?:[A-Za-z0-9][A-Za-z0-9.]*\/)*[A-Za-z0-9][A-Za-z0-9.]*\.swift)/)
    let path: String
    /// The line that makes the block this file.
    let mark: Substring
    if fence == "```swift", let named {
      path = String(named.output.1)
      mark = first
    } else if fence == "```swift", lines.count > 1, lines[1].hasPrefix("// Package.swift:") {
      path = "Package.swift"
      mark = lines[1]
    } else if fence == "```sh", lines.contains("swift run generate") {
      path = "commands.sh"
      mark = "swift run generate"
    } else {
      continue
    }
    if let other = files[path] {
      throw Refused(
        "README.md's blocks at lines \(other.line) and \(start) are both \(path) of the consumer's package, and a file is built of one: make them one block, or take the line \"\(mark)\" out of the one that is not the file"
      )
    }
    files[path] = (start, lines.map { "\($0)\n" }.joined())
  }
  return files.mapValues(\.text)
}

/// `files` with the manifest's dependency on a version of OneRPC made one on `checkout`, a path from the package.
func consumerFiles(_ files: [String: String], dependingOn checkout: String) throws(Refused)
  -> [String: String]
{
  let missing = [
    "Schema/v1/Notes.swift", "Package.swift", "Sources/generate/main.swift",
    "Tests/GenerateTests/GenerateTests.swift", "commands.sh",
  ].filter { files[$0] == nil }
  guard missing.isEmpty else {
    throw Refused("README.md has no code block of: \(missing.joined(separator: ", "))")
  }
  let dependency =
    #/\.package\(url: "https://github\.com/at-least/one-rpc\.git", \.upToNextMinor\(from: "[0-9.]*"\)\)/#
  guard let manifest = files["Package.swift"], manifest.contains(dependency) else {
    throw Refused(
      "README.md's Package.swift has no line .package(url: \"https://github.com/at-least/one-rpc.git\", "
        + ".upToNextMinor(from: \"<version>\")) to point at this checkout")
  }
  var pointed = files
  pointed["Package.swift"] = manifest.replacing(
    dependency, with: ".package(path: \"\(checkout)\")")
  return pointed
}
