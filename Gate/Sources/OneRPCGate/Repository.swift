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

  /// The Swift files swift-format holds to `.swift-format`: what is written by hand, not what a writer generates.
  public var swiftFilesWrittenByHand: [String] {
    get throws {
      try files(
        under: [
          "Package.swift", "Sources", "Tests", "Gate/Package.swift", "Gate/Sources", "Gate/Tests",
          "integration/swift/Package.swift", "integration/swift/Schema",
          "integration/swift/Tests/ServerTests",
          "integration/swift/Tests/AppTests/APIClientTests.swift", "integration/reduced",
        ], endingIn: ".swift", repository: root
      ).filter { !$0.hasSuffix(".generated.swift") }
    }
  }
}

/// `swift test` with what follows it, run with ONERPC_UPDATE unset: the gate checks `integration/` and never
/// rewrites it.
public func swiftTest(_ more: [String] = []) -> [String] {
  ["env", "-u", "ONERPC_UPDATE", "swift", "test"] + more
}
