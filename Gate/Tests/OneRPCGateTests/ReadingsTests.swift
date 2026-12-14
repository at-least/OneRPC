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
    make test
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

@Test func runtimeKtSplitsAtItsEndAndJoinsBackWithOneBlankLine() throws {
  let file = "package app.api\n\nfun a() = 1\n\n\n\(runtimeEnd) …\nfun schema() = 2\n"
  let (runtime, schema) = try #require(splitRuntime(file))
  #expect(runtime == "package app.api\n\nfun a() = 1\n")
  #expect(schema == "\(runtimeEnd) …\nfun schema() = 2\n")
  #expect(
    joinedRuntime(runtime, schema)
      == "package app.api\n\nfun a() = 1\n\n\(runtimeEnd) …\nfun schema() = 2\n")
  #expect(splitRuntime("fun a() = 1\n") == nil)
}

@Test func detektsPlantsAreReadInItsTwoPointZeroFormat() {
  let both = """
    /tmp/x/src/main/kotlin/app/api/LintPlant.kt:4:5 Print does not belong in code. [ForbiddenMethodCall]
    /tmp/x/src/main/kotlin/app/api/LintPlant.kt:7:1 Function has a platform type. [HasPlatformType]
    """
  #expect(detektReportsThePlants(both))
  #expect(!detektReportsThePlants(String(both.split(separator: "\n")[0])))
  #expect(
    !detektReportsThePlants(both.replacingOccurrences(of: ":4:5 ", with: ":4:5: ")), "1.23's format"
  )
  #expect(
    kotlinPlant.split(separator: "\n", omittingEmptySubsequences: false)[3]
      == "    println(\"plant\")")
}

@Test func theReadmeNamesEachStepOfTheAppsPart() throws {
  let readme = try text("README.md")
  for step in AppStep.allCases.map(\.rawValue) {
    #expect(
      readme.contains("- \(step)") || readme.contains(", \(step):"),
      "README.md's Tests section has no \(step)")
  }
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
          before.hasSuffix("env -u ONERPC_UPDATE ")
            || before.hasSuffix(#""env", "-u", "ONERPC_UPDATE", "#)
            || (before.split(separator: "\n").last ?? "").drop { $0 == " " }.hasPrefix("///"),
          "Gate/Sources/OneRPCGate/\(file) runs swift test after \"…\(before.suffix(40))\": unset ONERPC_UPDATE"
        )
      }
    }
  }
}
