import ProcessRunner

/// The files of the consumer's package README.md's code blocks make, by path: a block whose first line is
/// `// <path>.swift` is that file, one whose second line starts `// Package.swift:` is the manifest, and the `sh`
/// block holding the line `swift run generate` is `commands.sh`.
func consumerFiles(readme: String) -> [String: String] {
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
