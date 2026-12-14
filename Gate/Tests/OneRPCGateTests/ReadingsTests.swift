import Foundation
import OneRPCGate
import Testing

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

private func text(_ path: String) throws -> String {
  try String(contentsOfFile: "\(root)/\(path)", encoding: .utf8)
}

/// Swift Testing counts a test given arguments as one test: so does the gate, which compares the counts of a run
/// with what the files declare.
@Test func eachLineThatStartsWithTestIsOneTest() {
  let file = """
    @Test func a() {}
      @Test(arguments: [1, 2]) func b(n: Int) {}
        @Test
        fun c() {}
    // @Test func commented()
    @Testable
    """
  #expect(declaredTests(in: file) == 3)
}

@Test func aSwiftRunPassesWhenEachCountRanAndPassedAndNoneRanNothing() {
  let two = """
    ✔ Test run with 23 tests in 2 suites passed after 0.2 seconds.
    ✔ Test run with 1 test in 1 suite passed after 0.1 seconds.
    """
  #expect(swiftTestsPassed(two, counts: [23, 1]))
  #expect(!swiftTestsPassed(two, counts: [22, 1]), "a test that did not run passes")
  #expect(!swiftTestsPassed(two, counts: []), "no count is no run")
  #expect(!swiftTestsPassed(two, counts: [23]), "a run of another target passes")
  #expect(
    !swiftTestsPassed(String(two.split(separator: "\n")[0]), counts: [23, 23]),
    "one run stands for two")
  #expect(!swiftTestsPassed(two + "\n◇ Test run with 0 tests in 0 suites passed", counts: [23, 1]))
  #expect(
    !swiftTestsPassed("✘ Test run with 23 tests in 2 suites failed after 0.2 seconds", counts: [23])
  )
  #expect(someSwiftTestsPassed(two))
  #expect(!someSwiftTestsPassed("Test run with 0 tests in 0 suites passed"))
}

@Test func aKotlinRunPassesWhenItsReportsHoldEveryTestAndNoFailure() {
  func report(_ tests: Int, failures: Int = 0, skipped: Int = 0) -> String {
    #"<?xml version="1.0"?>\#n<testsuite name="app.api.T" tests="\#(tests)" skipped="\#(skipped)" failures="\#(failures)" errors="0" time="1">"#
  }
  #expect(kotlinTestsPassed(reports: [report(11), report(13)], tests: 24))
  #expect(!kotlinTestsPassed(reports: [report(11), report(13)], tests: 25))
  #expect(!kotlinTestsPassed(reports: [report(11), report(13, failures: 1)], tests: 24))
  #expect(!kotlinTestsPassed(reports: [report(11, skipped: 1), report(13)], tests: 24))
  #expect(!kotlinTestsPassed(reports: [], tests: 0), "no report is no run")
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

@Test func whyIsTheFailingLinesOrTheLastOnes() {
  #expect(why("a\n✘ Test b failed\nc\nerror: d") == "✘ Test b failed\nerror: d")
  let many = (1...30).map(String.init).joined(separator: "\n")
  #expect(why(many) == (11...30).map(String.init).joined(separator: "\n"))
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
