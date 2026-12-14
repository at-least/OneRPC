import Foundation

// What the gate reads in a program's output or in a file, given as text: no program runs here.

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

/// The line of Runtime.kt that ends the runtime: what is below it is the generator's output for the smallest schema.
public let runtimeEnd = "// OneRPC writes what is above into every Kotlin file as it is"

/// Runtime.kt as its runtime, without the blank lines before the line that ends it, and the part from that line on;
/// nil when no line starts with `runtimeEnd`. `joinedRuntime` puts them back with one blank line between.
public func splitRuntime(_ text: String) -> (runtime: String, schema: String)? {
  var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
  guard let end = lines.firstIndex(where: { $0.hasPrefix(runtimeEnd) }) else { return nil }
  let schema = lines[end...].joined(separator: "\n")
  lines.removeSubrange(end...)
  while lines.last?.allSatisfy(\.isWhitespace) == true {
    lines.removeLast()
  }
  return (lines.joined(separator: "\n") + "\n", schema)
}

public func joinedRuntime(_ runtime: String, _ schema: String) -> String {
  runtime + "\n" + schema
}

/// Whether detekt's output reports the println and the platform type `kotlinPlant` plants, by its 2.0 format
/// `File.kt:line:column message [Rule]`.
public func detektReportsThePlants(_ output: String) -> Bool {
  let lines = output.split(separator: "\n")
  func reported(_ place: String, _ rule: String) -> Bool {
    lines.contains { $0.contains("LintPlant.kt:\(place) ") && $0.hasSuffix("[\(rule)]") }
  }
  return reported("4:5", "ForbiddenMethodCall") && reported("7:1", "HasPlatformType")
}

/// A file of main code whose `println` and Java platform type detekt reports only while its type-resolving rules
/// work: they are silent, with no error, when its classpath or JDK is wrong.
public let kotlinPlant = """
  package app.api

  internal fun lintPlant() {
      println("plant")
  }

  fun lintPlantOfJava() = System.getProperty("plant")

  """
