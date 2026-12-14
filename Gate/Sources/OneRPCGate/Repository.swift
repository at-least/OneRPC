import Foundation
import OneGate

/// The checkout the gate runs in, the folder make runs it from, and what the gate reads of its user's home.
public struct Repository: Sendable {
  public let root: String
  /// Where the Kotlin tools' jars are kept once fetched.
  let tools: String
  /// The shared detekt configuration, every Kotlin project's, kept in the Kotlin style's folder.
  let sharedDetekt: String

  public init(root: String, home: String, cache: String?) throws {
    guard FileManager.default.fileExists(atPath: "\(root)/Gate/Package.swift") else {
      throw Refused("\(root) is not OneRPC's checkout: run the gate from its root, by make")
    }
    self.root = root
    tools = "\(cache ?? "\(home)/.cache")/onerpc-gate"
    sharedDetekt = "\(home)/dotfiles/claude/skills/style/detekt.yml"
  }

  public func path(_ relative: String) -> String { "\(root)/\(relative)" }

  public func text(_ relative: String) throws -> String {
    try String(contentsOfFile: path(relative), encoding: .utf8)
  }

  /// The files under each folder given (or the file itself) whose name ends in `suffix`, as paths from the root,
  /// sorted; build folders and Gradle's are never read. A path given that does not exist is refused: a moved folder
  /// would otherwise go unchecked.
  public func files(under folders: [String], endingIn suffix: String) throws -> [String] {
    var found: [String] = []
    for folder in folders {
      guard FileManager.default.fileExists(atPath: path(folder)) else {
        throw Refused("\(folder) does not exist: give the gate the path it moved to")
      }
      if folder.hasSuffix(suffix) {
        found.append(folder)
        continue
      }
      let walk = FileManager.default.enumerator(atPath: path(folder))
      while let name = walk?.nextObject() as? String {
        let parts = name.split(separator: "/")
        if parts.contains(where: { [".build", ".gradle", ".kotlin", "build"].contains($0) }) {
          continue
        }
        if name.hasSuffix(suffix) { found.append("\(folder)/\(name)") }
      }
    }
    return found.sorted()
  }

  /// The Swift files swift-format holds to `.swift-format`: what is written by hand, not what a writer generates.
  public var swiftFilesWrittenByHand: [String] {
    get throws {
      try files(
        under: [
          "Package.swift", "Sources", "Tests", "Gate/Package.swift", "Gate/Sources", "Gate/Tests",
          "integration/swift/Package.swift", "integration/swift/Schema",
          "integration/swift/Tests/ServerTests",
          "integration/swift/Tests/AppTests/APIClientTests.swift", "integration/reduced",
        ], endingIn: ".swift"
      ).filter { !$0.hasSuffix(".generated.swift") }
    }
  }
}

/// `swift test` with what follows it, run with ONERPC_UPDATE unset: the gate checks `integration/` and never
/// rewrites it.
public func swiftTest(_ more: [String] = []) -> [String] {
  ["env", "-u", "ONERPC_UPDATE", "swift", "test"] + more
}

/// The text of `swift test` and its end, refused unless it ended with 0 and `passed` reads its output as passed;
/// the refusal holds the lines that say why.
func swiftTestPassing(_ words: [String], what: String, passed: (String) -> Bool) throws {
  let (end, output) = try attempt(words)
  guard end == .exited(0), passed(output) else {
    throw Refused("\(why(output))\n\(what)")
  }
}
