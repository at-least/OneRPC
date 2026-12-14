import Foundation

// What the gate reads in a program's output or in a file, given as text: no program runs here.

/// The lines of `output` that say why a Swift build or test run failed, or its last lines when none does.
public func why(_ output: String, marks: [String] = ["✘", "↳", "error:", "Test run with"]) -> String
{
  let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
  let marked = lines.filter { line in marks.contains { line.contains($0) } }
  return (marked.isEmpty ? Array(lines.suffix(20)) : Array(marked.prefix(60))).joined(
    separator: "\n")
}

/// How many tests a Swift or Kotlin test file declares: each line that starts with `@Test` is one, a test given
/// arguments too, as Swift Testing counts it.
public func declaredTests(in text: String) -> Int {
  text.split(separator: "\n").filter {
    let words = $0.drop { $0 == " " }
    return words == "@Test" || words.hasPrefix("@Test ") || words.hasPrefix("@Test(")
  }.count
}

/// Whether `output` of `swift test` says one run passed for each count, with exactly that many tests, and no other
/// run: a test target that ran no test would exit 0 too, and one run cannot stand for two targets of one count.
public func swiftTestsPassed(_ output: String, counts: [Int]) -> Bool {
  !counts.isEmpty && !output.contains("Test run with 0 tests")
    && passedRuns(output).sorted() == counts.sorted()
}

/// Whether `output` of `swift test` says that some tests ran and passed, and that no run held none.
public func someSwiftTestsPassed(_ output: String) -> Bool {
  !output.contains("Test run with 0 tests") && passedRuns(output).contains { $0 > 0 }
}

/// The count of each "Test run with N tests … passed" line.
private func passedRuns(_ output: String) -> [Int] {
  output.split(separator: "\n").compactMap { line in
    guard let start = line.range(of: "Test run with "), line.contains(" passed") else { return nil }
    return Int(line[start.upperBound...].prefix { $0.isNumber })
  }
}

/// Whether Gradle's JUnit reports, each a file's text, say `tests` tests ran in all and none failed, errored or was
/// skipped.
public func kotlinTestsPassed(reports: [String], tests: Int) -> Bool {
  var ran = 0
  for report in reports {
    guard let suite = report.range(of: "<testsuite ") else { return false }
    let tag = report[suite.lowerBound...].prefix { $0 != ">" }
    func count(_ name: String) -> Int? {
      guard let start = tag.range(of: " \(name)=\"") else { return nil }
      return Int(tag[start.upperBound...].prefix { $0 != "\"" })
    }
    guard let n = count("tests"), count("skipped") == 0, count("failures") == 0,
      count("errors") == 0
    else {
      return false
    }
    ran += n
  }
  return !reports.isEmpty && ran == tests
}

/// What each failing Kotlin test wanted and got, and how many tests each class ran: the reports alone say it.
public func kotlinWhy(reports: [String]) -> String {
  reports.flatMap { report in
    report.split(separator: "\n").compactMap { line -> String? in
      for mark in ["<failure message=\"", "<testsuite name=\""] {
        if let start = line.range(of: mark) {
          return String(line[start.lowerBound...].prefix(240))
        }
      }
      return nil
    }
  }.prefix(20).joined(separator: "\n")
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
