import Foundation
import ProcessRunner
import Testing

@testable import readme_package

@Test func theReadmesCodeBlocksAreTheConsumersFiles() throws {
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
    swift build
    ```
    ```swift
    // not a path.swift
    ```
    """
  #expect(
    try consumerFiles(readme: readme) == [
      "Schema/v1/Notes.swift": "// Schema/v1/Notes.swift\nstruct Note {}\n",
      "Package.swift":
        "// swift-tools-version: 6.2\n// Package.swift: the manifest\nlet package = 1\n",
      "commands.sh": "swift run generate\nswift test\n",
    ])
}

/// Such a block is looked at by the test of README.md's blocks as any other of its language.
@Test(arguments: [
  ("ts", "// Schema/v1/Notes.swift"), ("text", "// tools\n// Package.swift: the manifest"),
  ("swift", "// ../a.swift"), ("swift", "// Sources/../../a.swift"), ("swift", "// /a.swift"),
  ("swift", "// ./a.swift"), ("swift", "// Sources//a.swift"),
])
func aBlockOfAnotherLanguageAndAPathOutOfThePackageMakeNoFile(language: String, start: String)
  throws
{
  #expect(try consumerFiles(readme: "```\(language)\n\(start)\n```\n") == [:])
}

@Test(arguments: [
  (
    "swift", "// Sources/generate/main.swift", "Sources/generate/main.swift",
    "// Sources/generate/main.swift"
  ),
  (
    "swift", "// tools\n// Package.swift: the manifest", "Package.swift",
    "// Package.swift: the manifest"
  ),
  ("sh", "swift run generate", "commands.sh", "swift run generate"),
])
func twoBlocksOfOneFileAreRefusedWithTheirLinesAndWhatToDo(
  language: String, start: String, path: String, mark: String
) {
  let first = "a\n```\(language)\n\(start)\none\n```\n"
  let refused = #expect(throws: Refused.self) {
    try consumerFiles(readme: first + "```\(language)\n\(start)\ntwo\n```\n")
  }
  let second = first.split(separator: "\n").count + 1
  #expect(
    refused?.description
      == "README.md's blocks at lines 2 and \(second) are both \(path) of the consumer's package, and a file is built of one: make them one block, or take the line \"\(mark)\" out of the one that is not the file"
  )
}

private let files = [
  "Schema/v1/Notes.swift": "", "Sources/generate/main.swift": "",
  "Tests/GenerateTests/GenerateTests.swift": "", "commands.sh": "",
  "Package.swift":
    #"[.package(url: "https://github.com/at-least/one-rpc.git", .upToNextMinor(from: "0.23.0"))]"#,
]

@Test func theManifestDependsOnTheCheckoutInPlaceOfAVersion() throws {
  #expect(
    try consumerFiles(files, dependingOn: "../one-rpc")["Package.swift"]
      == #"[.package(path: "../one-rpc")]"#)
}

@Test func aFileNoBlockMakesAndAManifestOfNoVersionAreRefused() {
  var lacking = files
  lacking["commands.sh"] = nil
  #expect(throws: Refused.self) { try consumerFiles(lacking, dependingOn: "../one-rpc") }
  var another = files
  another["Package.swift"] = #"[.package(path: "../one-rpc")]"#
  #expect(throws: Refused.self) { try consumerFiles(another, dependingOn: "../one-rpc") }
}
