import Foundation
import OneRPCGate
import Testing

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

private func text(_ path: String) throws -> String {
  try String(contentsOfFile: "\(root)/\(path)", encoding: .utf8)
}

@Test func theReadmesCodeBlocksAreTheConsumersFiles() {
  let readme = """
    ```swift
    // Schema/v1/Notes.swift
    struct Note {}
    ```
    ```swift
    // swift-tools-version: 6.2
    // Package.swift: the manifest
    let package = 1
    ```
    ```sh
    swift run generate
    swift test
    ```
    ```sh
    gate test
    ```
    ```swift
    // not a path.swift
    ```
    """
  #expect(
    consumerFiles(readme: readme) == [
      "Schema/v1/Notes.swift": "// Schema/v1/Notes.swift\nstruct Note {}\n",
      "Package.swift":
        "// swift-tools-version: 6.2\n// Package.swift: the manifest\nlet package = 1\n",
      "commands.sh": "swift run generate\nswift test\n",
    ])
}

@Test func theReadmeNamesEachStepOfTheAppsPart() throws {
  let readme = try text("README.md")
  for step in AppStep.allCases.map(\.rawValue) {
    // a step begins an item, "- kotlin:", or is the second an item names, "- swift-linux, swift-darwin:"
    let namings = ["- \(step)", ", \(step):"].filter { readme.contains($0) }
    #expect(!namings.isEmpty, "README.md's Tests section has no \(step)")
  }
}

/// Whether the code before a spelling of swift test unsets ONERPC_UPDATE for it, or is a comment's, which runs nothing.
private func unsetsTheUpdateVariable(_ before: String) -> Bool {
  before.hasSuffix("env -u ONERPC_UPDATE ")
    || before.hasSuffix(#""env", "-u", "ONERPC_UPDATE", "#)
    || (before.split(separator: "\n").last ?? "").drop { $0 == " " }.hasPrefix("///")
}

/// With ONERPC_UPDATE exported, a gate run would rewrite a stale integration/ and pass.
@Test func everySwiftTestTheGateRunsHasTheUpdateVariableUnset() throws {
  #expect(
    swiftTest(["--skip-build"]) == ["env", "-u", "ONERPC_UPDATE", "swift", "test", "--skip-build"])
  let sources = try FileManager.default.contentsOfDirectory(
    atPath: "\(root)/Gate/Sources/OneRPCGate")
  for file in sources {
    let code = try text("Gate/Sources/OneRPCGate/\(file)")
    for spelling in ["swift test", #""swift", "test""#] {
      for before in code.components(separatedBy: spelling).dropLast() {
        #expect(
          unsetsTheUpdateVariable(before),
          "Gate/Sources/OneRPCGate/\(file) runs swift test after \"…\(before.suffix(40))\": unset ONERPC_UPDATE"
        )
      }
    }
  }
}
